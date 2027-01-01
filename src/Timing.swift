import Foundation

// One instance per job. Input and display timestamps are monotonic uptime, not wall time.
// Keep no file names or measurements between jobs. No timer-based fabricated progress.
struct TransferClock {
    private enum Step { case discovery, pack, seal, crc, trial, cleanup, driveWrite,driveCheck,expandZip, extract, verify, index, copy, merge, commit, finish }
    private struct Point {
        let time:Double, files:Double, mib:Double, fraction:Double
        init(_ e:TransferUpdate,_ time:Double) {
            self.time=time;files=Double(e.stats.files);mib=Double(e.stats.bytes)/1048576;fraction=e.fraction
        }
    }
    // Each sample estimates seconds = files * metadata cost + MiB * streaming cost.
    // Fit normalized interval costs with exponential forgetting. A prior on the
    // ratio handles a constant file-size distribution (rank-one measurements).
    private struct Cost {
        var xx=0.0,xy=0.0,yy=0.0,xt=0.0,yt=0.0
        var seconds=0.0, weight=0.0
        mutating func add(files:Double,mib:Double,dt:Double,unit:Double) {
            let sum=files*unit+mib
            guard sum>0,dt>0 else {return}
            let a=files*unit/sum,b=mib/sum
            // Compare like with like: a byte-heavy sample is not a slow batch
            // of tiny files. Downweight isolated I/O pauses rather than feeding
            // their whole delay into the expected cost of every following item.
            let predicted=time(files:files,mib:mib,unit:unit)
            let coverage=xx*a*a+yy*b*b+2*xy*a*b
            let robust=coverage>1.5 && predicted>0 && seconds>2 ? min(predicted*2.5,max(predicted*0.4,dt)):dt
            let t=robust/sum
            let w=min(0.65,robust),decay=exp(-min(1,dt)/16)
            xx=xx*decay+w*a*a;xy=xy*decay+w*a*b;yy=yy*decay+w*b*b
            xt=xt*decay+w*a*t;yt=yt*decay+w*b*t
            seconds=seconds*decay+robust;weight=weight*decay+sum
        }
        func time(files:Double,mib:Double,unit:Double) -> Double {
            let prior=seconds/max(1e-12,weight),r=0.002*(xx+yy)
            let det=(xx+r)*(yy+r)-xy*xy
            guard det>0 else {return 0}
            let x=((xt+r*prior)*(yy+r)-(yt+r*prior)*xy)/det
            let y=((yt+r*prior)*(xx+r)-(xt+r*prior)*xy)/det
            return files*unit*max(prior*0.02,x)+mib*max(prior*0.02,y)
        }
    }
    private var step:Step?, sample:Point?, cost=Cost(), total:Stats?
    private var target=0.0, shown=0.0, lastTick:Double?, updated=0.0, moved=0.0
    private var deadline:Double?, rate=0.0, warm=0.0, backup=false, phaseOnly=false, done=false
    private var trialSeconds=0.0, cleanupSeconds=0.0
    private var restoreTotal:Stats?
    private var external=false,visible:Int?,lastTextTime = -Double.infinity
    private var residuals=[Double]()
    private var lastLabel=""
    private var bigDeviationSince:Double?
    private(set) var remainingSeconds:Double?
    init() {}

    private func classify(_ e:TransferUpdate) -> Step {
        if e.label=="写入目标盘 ZIP" {return .driveWrite}
        if e.label=="回读目标盘 ZIP" {return .driveCheck}
        switch e.phase {
        case .scan:return e.total == nil && e.fraction<0.06 ? .discovery:.index
        case .pack:return .pack
        case .verify:
            if backup && e.label.hasPrefix("试还原 · 清理") {return .cleanup}
            if backup {return e.label.contains("CRC") ? .crc:.trial}
            return .verify
        case .extract:return e.label.contains("ZIP") && e.total?.files==0 ? .expandZip:.extract
        case .copy:return backup ? (e.fraction>=0.98 ? .finish:.seal):.copy
        case .merge:return .merge
        case .commit:return .commit
        case .done:return .finish
        }
    }
    mutating func observe(_ event:TransferUpdate,at now:TimeInterval) {
        guard now.isFinite,!done,lastTick==nil || now>=updated else {return}
        if event.phase == .done && event.fraction>=1 {done=true;target=1;return}
        if event.label=="本机暂存 · 目标盘" {external=true}
        let p=Point(event,now),next=classify(event)
        if lastTick==nil {lastTick=now}
        target=max(target,min(0.995,p.fraction))
        if next == .pack {
            backup=true;restoreTotal=event.total
            // Even a sub-second pack can have a measurable cleanup phase.
            if let t=event.total,cleanupSeconds==0 {cleanupSeconds=Double(t.files)*0.000035}
        }
        let changed=step != next || event.total != total || p.files < (sample?.files ?? 0) || p.mib < (sample?.mib ?? 0)
        if changed || sample == nil {
            cost=Cost();step=next;sample=p;rate=0;warm=0;total=event.total;moved=now;updated=now
            phaseOnly=external || next == .expandZip || next == .index || next == .merge
            residuals=[];bigDeviationSince=nil
            if !backup || external || next == .finish {deadline=nil;visible=nil;lastLabel=""}
            if next == .cleanup && cleanupSeconds>0 && !external && deadline==nil {deadline=now+cleanupSeconds}
            return
        }
        guard let prev=sample else {return}
        let dt=now-prev.time, df=p.files-prev.files, db=p.mib-prev.mib,dr=p.fraction-prev.fraction
        guard dt>=0.18,df>0 || db>0 || dr>1e-9 else {return}
        sample=p;moved=now
        let elapsed=now-updated;updated=now
        // Do not treat time spent blocked on a sleeping disk as a steady rate.
        if dt>5 {cost=Cost();rate=0;warm=0;deadline=nil;residuals=[];visible=nil;lastLabel="";return}
        warm+=dt
        let unit:Double
        switch next {
        case .pack:unit=1.0/32
        case .extract,.trial:unit=1.0/8
        case .seal,.crc,.expandZip,.driveWrite,.driveCheck:unit=0
        default:unit=1.0/256
        }
        cost.add(files:df,mib:db,dt:dt,unit:unit)
        if dr>0 {rate=rate<=0 ? dr/dt:rate+(dr/dt-rate)*(1-exp(-dt/3))}
        guard warm>=1.2,next != .discovery,next != .finish else {return}
        let current:Double
        if let t=total,cost.weight>0 {
            current=cost.time(files:max(0,Double(t.files)-p.files),mib:max(0,Double(t.bytes)/1048576-p.mib),unit:unit)
        } else if rate>0 {current=max(0,1-p.fraction)/rate}
        else {return}
        var estimate=current
        // The final ZIP is fully unpacked before publishing. Forecast unseen
        // phases separately, replacing priors with live samples as each starts.
        if backup,!external,let t=restoreTotal {
            let f=Double(t.files),b=Double(t.bytes)/1048576
            if next == .pack {
                let packTime=cost.time(files:f,mib:b,unit:unit)
                let factor=min(5,max(0.3,packTime/max(0.001,f*0.000025+b*0.006)))
                trialSeconds=(f*0.000077+b*0.002)*sqrt(factor)+0.16
                cleanupSeconds=f*0.000035*sqrt(factor)
                estimate+=trialSeconds+cleanupSeconds+b*0.002
            } else if next == .seal {
                estimate+=trialSeconds+cleanupSeconds+cost.time(files:0,mib:Double(total?.bytes ?? 0)/1048576,unit:0)
            } else if next == .crc {estimate+=trialSeconds+cleanupSeconds}
            else if next == .trial {
                // Directory removal scales with entry count rather than bytes.
                if f>0,b/f<0.02 {
                    let perEntry=cost.time(files:1,mib:0,unit:unit)
                    cleanupSeconds=f*min(0.0002,max(0.00001,0.45*perEntry))
                }
                estimate+=cleanupSeconds
            }
        }
        guard estimate.isFinite,estimate>0,estimate<31_536_000 else {return}
        // Median of deadlines (not durations): a steadily falling countdown is
        // preserved. Small corrections slew slowly; a persistent speed change
        // gets a fresh warmup rather than a wildly jumping headline number.
        residuals.append(now+estimate);if residuals.count>5 {residuals.removeFirst()}
        let candidate=residuals.sorted()[residuals.count/2]
        if let old=deadline,old>now {
            let delta=candidate-old
            if abs(delta)>max(5,estimate*0.35) {
                if bigDeviationSince==nil {bigDeviationSince=now}
                if now-(bigDeviationSince ?? now)>2 {
                    deadline=nil;visible=nil;warm=0;lastLabel="";bigDeviationSince=nil;residuals=[];return
                }
            } else {bigDeviationSince=nil}
            let alpha=1-exp(-elapsed/(estimate<8 ? 0.8:4.0))
            let bound=elapsed*max(1.3,estimate*0.015)
            deadline=old+min(bound,max(-bound,alpha*delta))
        } else {deadline=candidate}
    }
    mutating func display(at now:TimeInterval)->(fraction:Double,eta:String) {
        remainingSeconds=nil
        if done {shown=1;return (1,"已完成")}
        guard let last=lastTick,now.isFinite else {return (0,"正在估算剩余时间…")}
        let dt=max(0,min(1.0/30,now-last));lastTick=max(now,last)
        let gap=max(0,target-shown)
        shown+=min(gap*(1-exp(-dt/0.24)),dt*0.32)
        if target-shown<0.0001 {shown=target}
        if step == .discovery {return (shown,"正在统计文件，稍后估算时间…")}
        if step == .finish {return (shown,"正在收尾…")}
        if now-moved>5 {visible=nil;lastLabel="";return (shown,step == .cleanup ? "正在清理暂存…":"正在等待数据，稍后重新估算…")}
        guard let deadline else {return (shown,step == .cleanup ? "正在清理暂存…":"正在估算剩余时间…")}
        let left=deadline-now
        guard left>0 else {return (shown,target>=0.97 ? "正在收尾…":"正在更新剩余时间…")}
        remainingSeconds=left
        let prefix=phaseOnly ? "本阶段约剩 ":"预计剩余 "
        if now-lastTextTime<0.98 && !lastLabel.isEmpty {return (shown,lastLabel)}
        let unit=left>=900 ? 60:left>=180 ? 15:left>=60 ? 5:1
        let rounded=Int(ceil(left/Double(unit)))*unit
        // Do not oscillate across 59s / 60s or between adjacent buckets.
        if let old=visible,rounded>old,left<Double(old)+Double(max(2,unit))/2 {return (shown,lastLabel)}
        let value=rounded<3 ? "几秒":rounded<60 ? "\(rounded) 秒":rounded<3600 ? "\(rounded/60) 分"+(rounded%60==0 ? "钟":" \(rounded%60) 秒"):"\(rounded/3600) 小时 \(rounded/60%60) 分钟"
        visible=rounded;lastLabel=prefix+value;lastTextTime=now
        return (shown,lastLabel)
    }
}
