import Foundation

@main struct MixedTest {
    static func main() {
        do {try run();print("ALL STRESS CHECKS PASSED")} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        let root=URL(fileURLWithPath:fm.currentDirectoryPath)
        guard root.path.hasPrefix("/private/tmp/AgentPort-Mixed."),ProcessInfo.processInfo.environment["HOME"]==root.child("home").path else {throw Failure("wrong root")}
        func pass(_ ok:Bool,_ text:String)throws {guard ok else {throw Failure(text)};print("PASS",text)}
        func now()->Double {ProcessInfo.processInfo.systemUptime}
        let passcode="synthetic-external",home=root.child("home"),dir=home.child(".workbuddy"),target=root.child("MockDrive-normal"),app=target.child("AgentPort.app")
        for folder in [dir,target,app] {try mkdirPrivate(folder)}
        let sources=discover(home)
        let marker=Data("sample-marker".utf8)
        try marker.write(to:dir.child("file"))
        func verifyLocal(_ url:URL) throws ->Bool {
            guard url.within(home),let result=try? readDelivery(url,home:home,password:passcode,progress:{_ in}) else {return false}
            return result.stats.files==1
        }
        func partial(_ disk:URL)throws ->URL? {
            try fm.contentsOfDirectory(at:disk,includingPropertiesForKeys:nil).first{$0.pathExtension=="partial"}
        }
        for mode in ["noRename","unplug","cancel","race","corruption","missingApp"] {
            let disk=root.child("MockDrive-"+mode),fake=disk.child("AgentPort.app")
            try mkdirPrivate(disk);try mkdirPrivate(fake)
            var triggered=false,notes=[String](),occupied:URL?
            do {
                let (file,_)=try makeDelivery(sources,home:home,parent:disk,app:mode=="missingApp" ? root.child("absent.app"):fake,password:passcode,notice:{notes.append($0)},progress:{u in
                    if triggered {return}
                    if u.label=="写入目标盘 ZIP" {
                        if mode=="cancel" {throw Failure("cancel-test")}
                        if mode=="unplug" {triggered=true;try moveNew(disk,root.child("ejected"))}
                    }
                    if u.label=="回读目标盘 ZIP" {
                        triggered=true
                        if mode=="corruption",let temp=try partial(disk) {let h=try FileHandle(forWritingTo:temp);try h.write(contentsOf:Data([0]));try h.close()}
                        if mode=="race" {
                            let date=Date()
                            for delta in -5...0 {
                                let url=disk.child(backupName(sources,at:date.addingTimeInterval(Double(delta))))
                                try marker.write(to:url,options:.withoutOverwriting);occupied=url
                            }
                        }
                    }
                })
                try pass(triggered,"进入模拟目标盘发布分支 · "+mode)
                switch mode {
                case "noRename":try pass(try file.within(disk) && notes.isEmpty && partial(disk)==nil && readDelivery(file,home:home,password:passcode,progress:{_ in}).stats.files==1,"无独占重命名支持时以独占新建完成并复核副本")
                case "missingApp":try pass(file.within(disk) && !notes.isEmpty,"同行应用缺失不会使已核验的 ZIP 失效")
                case "unplug":try pass(try verifyLocal(file) && info(disk)==nil && !notes.isEmpty && partial(root.child("ejected"))==nil,"模拟断开时不重建挂载点，本机加密包仍可解锁")
                case "corruption":try pass(try verifyLocal(file) && !notes.isEmpty && partial(disk)==nil,"模拟写入后字节改变，拒绝发布并保留可解锁本机副本")
                case "race":try pass(try verifyLocal(file) && !notes.isEmpty && occupied != nil && Data(contentsOf:disk.child(file.lastPathComponent))==marker && partial(disk)==nil,"并发同名文件不覆盖，改存本机并提示")
                default:throw Failure("cancel did not stop")
                }
            } catch where mode=="cancel" {
                try pass(try error.localizedDescription=="cancel-test" && partial(disk)==nil && fm.contentsOfDirectory(atPath:disk.path)==["AgentPort.app"] && notes.isEmpty,"取消不转为保存成功，清理未完成副本")
            }
        }
        var clock=TransferClock(),updates=0,lastChange = -100.0,text="",previous=0.0
        clock.observe(TransferUpdate(.scan,"本机暂存 · 目标盘",Stats(),nil,0),at:0)
        for i in 0...1100 {
            let time=Double(i)/10
            let progress=Double(i+(i%2==0 ? 0:1))/1200.0
            clock.observe(TransferUpdate(.copy,"写入目标盘 ZIP",Stats(bytes:Int64(progress*1e9)),Stats(bytes:1000000000),0.79+0.12*progress),at:time)
            let display=clock.display(at:time)
            guard display.fraction>=previous else {throw Failure("backwards")};previous=display.fraction
            if display.eta.hasPrefix("本阶段"),display.eta != text {
                guard time-lastChange>=0.97 else {throw Failure("clock chatter")};text=display.eta;lastChange=time;updates+=1
            }
        }
        try pass(updates>8 && updates<110,"模拟交替快慢写入，数字按阶段显示，跨分钟边界不反复闪动")
        try pass(clock.display(at:117).eta.contains("等待"),"断流后撤回失效的倒计时")
        let block=Data((0..<(1<<20)).map{_ in UInt8.random(in:0...255)})
        for n in 0..<48000 {
            let folder=dir.child("s-\(n/100)")
            if n%100==0 {try mkdirPrivate(folder)}
            try Data(repeating:UInt8(n%255),count:(n%23)*41).write(to:folder.child("entry-\(n)"))
            if n%1000==0 {var bytes=Data();for _ in 0..<4 {bytes.append(block)};try bytes.write(to:folder.child("large.bin"))}
        }
        let rootCount=48049
        var last=0.0,lastSample = -10.0,steps=0,cleanup=0,counts=[Int](),phases=Set<String>()
        var timer=TransferClock(),stage="",estimate=[(String,Double,Double)](),ends=[String:Double]()
        let start=now()
        let (file,report)=try makeDelivery(sources,home:home,parent:target,app:app,password:passcode,progress:{u in
            guard u.fraction>=last else {throw Failure("non-monotonic \(u.label) \(u.fraction) after \(last)")};last=u.fraction
            if u.label.contains("清理本机") {cleanup+=1;counts.append(u.stats.files)}
            let t=now()-start,key=u.phase.rawValue+u.label
            if t-lastSample>=0.10 || key != stage {
                if key != stage {ends[stage]=t};stage=key;lastSample=t;timer.observe(u,at:t);steps+=1
                let d=timer.display(at:t)
                if let value=timer.remainingSeconds,d.eta.contains("本阶段") {estimate.append((key,t,value))}
            }
            phases.insert(u.label)
        })
        let duration=now()-start
        let errors=estimate.compactMap { key,t,e in ends[key].map{abs($0-t-e)} }
        print("MIXED",report.stats.text,"elapsed",duration,"samples",steps,"ETA samples",errors.count,"stage MAE",errors.reduce(0,+)/Double(max(1,errors.count)))
        try pass(report.stats.files==rootCount && !errors.isEmpty && phases.contains("写入目标盘 ZIP") && phases.contains("回读目标盘 ZIP") && last==1,"48000 个空/小文件、48 个 4 MiB 大文件及标记文件，模拟外接盘备份全程单调")
        try pass(cleanup>350 && counts==counts.sorted() && counts.last==rootCount,"清理按真实文件更新，非静态等待")
        try pass(try Set(fm.contentsOfDirectory(atPath:target.path))==[file.lastPathComponent,app.lastPathComponent] && partial(target)==nil,"应用所在盘仅有应用和加密 ZIP")
        let lab=try MergeLab(home:home)
        try lab.add(file:file,password:passcode,progress:{_ in})
        try pass(lab.sources.first?.report==report,"重新解密模拟外接盘 ZIP 并核对整个清单")
        let t=now();lab.retire();let elapsed=now()-t
        let newLab=try MergeLab(home:home)
        try pass(elapsed<0.10 && DeferredCleanup.pending,"关闭请求主线程耗时 \(String(format:"%.3f",elapsed*1000)) ms，旧目录后台清理")
        var completed=false;DeferredCleanup.whenIdle {completed=true}
        var pulses=0
        while !completed && now()-t<45 {RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01));pulses+=1}
        try pass(try completed && pulses>0 && info(lab.dir)==nil && info(newLab.dir) != nil,"清理完成后退出回调可达，运行循环响应 \(pulses) 次，不影响新会话")
        newLab.close()
    }
}
