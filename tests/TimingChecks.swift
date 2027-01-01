import Foundation

@main struct TimingChecks {
    static func main() {
        func pass(_ valid:Bool,_ description:String) {
            guard valid else {print("FAILED",description);exit(1)}
            print("PASS",description)
        }
        var clock=TransferClock()
        pass(clock.display(at:0).eta.contains("估算"),"无样本不编造数字")
        clock.observe(TransferUpdate(.scan,"检查",Stats(),nil,0.01),at:0)
        pass(clock.display(at:1).eta.contains("统计"),"未统计完文件总数时明确说明")
        clock.observe(TransferUpdate(.extract,"区域 A",Stats(),Stats(files:1000),0.2),at:1)
        pass(clock.display(at:1.01).eta.contains("估算"),"冷启动不以单个文件猜测耗时")
        var monotonic=true, smooth=true, before=clock.display(at:1.01).fraction
        for i in 1...240 {
            let t=1+Double(i)/30
            if i%3==0 {clock.observe(TransferUpdate(.extract,"区域 \(i)",Stats(files:i),Stats(files:1000),0.2+0.76*Double(i)/1000),at:t)}
            let current=clock.display(at:t).fraction
            monotonic = monotonic && current>=before
            smooth = smooth && current-before<=0.02
            before=current
        }
        pass(monotonic && smooth,"主线程每秒 30 帧采样，大跳变分帧追赶且不倒退")
        pass(abs((clock.remainingSeconds ?? -1)-760.0/30)<0.5,"区域名称变化不重置小文件采样")
        pass(clock.display(at:16).eta.contains("等待") && clock.remainingSeconds==nil,"磁盘长时间停滞时撤回过期数字")
        clock.observe(TransferUpdate(.extract,"区",Stats(files:241),Stats(files:1000),0.36),at:17)
        pass(clock.display(at:17).fraction>=before && clock.remainingSeconds==nil,"新样本回退不倒走，阻塞后重新估算")
        clock.observe(TransferUpdate(.commit,"切换",Stats(files:1000),Stats(files:1000),1),at:18)
        for i in 1...300 {_=clock.display(at:18+Double(i)/30)}
        pass(clock.display(at:29).fraction<1,"事务提交未确认前绝不显示 100%")
        clock.observe(TransferUpdate(.done,"完成",Stats(),nil,1),at:30)
        pass(clock.display(at:30).fraction==1 && clock.display(at:30).eta=="已完成","仅完成事件显示 100%")

        func replay(_ name:String,phase:TransferUpdate.Phase,parts:[(Int,Int64,Double)],label:String="解压",unknown:Bool=false,scale:Double=1) {
            var model=TransferClock()
            let n=parts.reduce(0){$0+$1.0},b=parts.reduce(Int64(0)){$0+$1.1},duration=parts.reduce(0){$0+$1.2}
            let total=Stats(files:n,bytes:b)
            func status(_ files:Int,_ bytes:Int64,_ now:Double) {
                let fraction=now/duration*scale
                model.observe(TransferUpdate(phase,label,Stats(files:files,bytes:bytes),unknown ? nil:total,fraction),at:now)
                _=model.display(at:now)
            }
            var files=0,bytes:Int64=0,now=0.0,errors=[Double]()
            status(0,0,0)
            for part in parts {
                let steps=Int(part.2*10)
                for i in 1...steps {
                    let t=now+part.2*Double(i)/Double(steps)
                    status(files+part.0*i/steps,bytes+part.1*Int64(i)/Int64(steps),t)
                    if t>duration*0.25,t<duration*0.9,let eta=model.remainingSeconds {errors.append(abs(eta/(duration-t)-1))}
                }
                files+=part.0;bytes+=part.1;now+=part.2
            }
            let average=errors.reduce(0,+)/Double(max(1,errors.count))
            print("SIM",name,"n",errors.count,"MAPE",average)
            pass(!errors.isEmpty && average<0.10,"模拟时钟 "+name+" 中段平均相对误差 < 10%")
        }
        replay("12 万空文件",phase:.extract,parts:[(120000,0,48)])
        replay("百万小文件",phase:.extract,parts:[(1000000,16000000,200)])
        replay("单个 8 GiB 文件",phase:.extract,parts:[(0,8589934592,62)])
        replay("文件及字节成本交替",phase:.extract,parts:Array(repeating:[(1000,0,1.0),(0,1024*1024*500,2.0)],count:15).flatMap{$0})
        replay("旧版无总量的稳定流",phase:.verify,parts:[(0,100000000,20)],unknown:true)
        replay("按项合并",phase:.merge,parts:[(10000,0,40)],scale:0.88)
        replay("按项分析",phase:.scan,parts:[(90000,0,55)],label:"比对文件与任务",scale:0.55)
        replay("导出",phase:.copy,parts:[(1000,50000000,20)],label:"正在导出备份内容",scale:0.98)
        var backup=TransferClock()
        let packed=Stats(files:120000,bytes:70000000)
        for i in 0...40 {
            backup.observe(TransferUpdate(.pack,"打包",Stats(files:i*2000,bytes:Int64(i)*1000000),packed,0.06+Double(i)/60*0.49),at:Double(i)/10)
        }
        pass(backup.display(at:4).eta.contains("预计") && (backup.remainingSeconds ?? 0)>2,"打包阶段预留实际解压、校验和清理时间")
        backup.observe(TransferUpdate(.copy,"封装加密数据 ZIP",Stats(),Stats(files:1,bytes:30000000),0.55),at:6)
        backup.observe(TransferUpdate(.verify,"回读 ZIP · 校验 CRC",Stats(),Stats(bytes:30000000),0.60),at:7)
        for i in 0...90 {
            backup.observe(TransferUpdate(.verify,"试还原 · 示例",Stats(files:i*1000,bytes:Int64(i)*500000),packed,0.65+0.33*Double(i)/120),at:8+Double(i)/5)
        }
        _=backup.display(at:26)
        pass((14...19).contains(backup.remainingSeconds ?? 0),"试还原阶段按实测速率预测剩余提取 6 秒和清理约 11 秒")
        backup.observe(TransferUpdate(.verify,"试还原 · 清理暂存",packed,packed,0.98),at:32)
        pass(backup.display(at:41).eta.contains("清理"),"清理暂存超时不假报倒计时")
        do {try realTransfer()} catch {print("FAILED",error);exit(1)}
        print("ALL TIMING CHECKS PASSED")
    }
    static func realTransfer() throws {
        let base=URL(fileURLWithPath:fm.currentDirectoryPath),source=base.child("Source"),destination=base.child("Target")
        guard base.path.hasPrefix("/private/tmp/AgentPort-Timing."),ProcessInfo.processInfo.environment["HOME"]==base.child("home").path else {throw Failure("wrong fixture")}
        let app=base.child("AgentPort.app"),count=64000
        let data=Data(repeating:42,count:160)
        for n in 0..<count {
            let dir=source.child(".dsh/sessions/\(n/100)")
            if n%100==0 {try fm.createDirectory(at:dir,withIntermediateDirectories:true)}
            try data.write(to:dir.child("\(n).json"))
        }
        try mkdirPrivate(destination)
        func time()->Double {ProcessInfo.processInfo.systemUptime}
        func measure<T>(_ name:String,_ run:(@escaping ProgressSink)throws->T)throws->T {
            var samples=[(Double,Double,Double)](),clock=TransferClock(),last=0.0,stage=TransferUpdate.Phase.done,cleaning=false
            let start=time()
            let value=try run { event in
                let now=time()
                let cleanup=event.label=="试还原 · 清理本机暂存"
                if stage != event.phase || now-last>=0.10 || cleanup != cleaning || event.label=="正在写入最后一块数据" {
                    if stage != event.phase || cleanup != cleaning {print("REAL",name,event.phase.rawValue,event.label,"elapsed",now-start)}
                    stage=event.phase;last=now;cleaning=cleanup
                    clock.observe(event,at:now)
                    _=clock.display(at:now)
                    if let left=clock.remainingSeconds {samples.append((now-start,left,event.fraction))}
                }
            }
            let duration=time()-start
            let errors=samples.filter{$0.0>duration*0.2 && $0.0<duration*0.9}.map{abs($0.1-(duration-$0.0))}.sorted()
            for (t,eta,fraction) in samples {print(String(format:"TRACE %@ %.2f%% t=%.2f predicted=%.2f actual=%.2f",name,fraction*100,t,eta,duration-t))}
            if !errors.isEmpty {
                print(String(format:"REAL %@ files=%d total=%.3fs samples=%d MAE=%.3fs median=%.3fs",name,count,duration,errors.count,errors.reduce(0,+)/Double(errors.count),errors[errors.count/2]))
            } else {print("REAL",name,"completed before ETA warmup",duration)}
            return value
        }
        let (file,report)=try measure("备份含试还原"){sink in try makeDelivery(discover(source),home:source,parent:base,app:app,password:"timing-fixture",progress:sink)}
        let plan=RestorePlan(home:destination,file:file,report:report,tag:timestamp())
        _=try measure("整包还原"){sink in try plan.run(password:"timing-fixture",app:app,beforeCommit:{},progress:sink)}
        guard report.stats.files==count,try Data(contentsOf:destination.child(".dsh/sessions/639/63999.json"))==data else {throw Failure("small file transfer")}
        print("PASS 64000 个 160 字节文件实际加密、封装、试还原及完整还原")
    }
}
