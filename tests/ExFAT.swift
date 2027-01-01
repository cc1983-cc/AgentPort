import Foundation

@main struct ExFATChecks {
    static func main() {
        setbuf(stdout,nil)
        do {try run()} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        let root=URL(fileURLWithPath:fm.currentDirectoryPath),home=root.child("home"),disk=root.child("mount")
        guard root.path.hasPrefix("/private/tmp/AgentPort-ExFAT."),ProcessInfo.processInfo.environment["HOME"]==home.path,
              try info(disk)?.st_dev != info(root)?.st_dev else {throw Failure("invalid test volume")}
        func expect(_ ok:Bool,_ what:String)throws {guard ok else {throw Failure(what)};print("PASS",what)}
        let mode=CommandLine.arguments[1],pw="fixture-195b",part=".workbuddy/archive.bin",source=home.child(part)
        let target=disk.child("正常备份"),app=target.child("AgentPort.app"),noop:ProgressSink={_ in}
        if mode=="restore" {
            let dest=root.child("fresh");try mkdirPrivate(dest)
            let files=try BackupItem.scan(target)
            try expect(files.count==1 && files[0].validHeader,"重新挂载后发现唯一完整的备份")
            let file=files[0].file,report=try readDelivery(file,home:dest,password:pw,progress:noop)
            try expect(report.stats.files==2,"重新挂载后重新验证 ZIP、密码和全部密文")
            _=try RestorePlan(home:dest,file:file,report:report,tag:timestamp()).run(password:pw,app:app,beforeCommit:{},progress:noop)
            try expect(fm.contentsEqual(atPath:source.path,andPath:dest.child(part).path) && fm.contentsEqual(atPath:home.child(".dsh/文件").path,andPath:dest.child(".dsh/文件").path),"空白主目录完整还原，逐字节核对两个来源")
            return
        }
        try mkdirPrivate(home.child(".workbuddy"));try mkdirPrivate(home.child(".dsh"))
        try Data("sample".utf8).write(to:home.child(".dsh/文件"))
        var block=Data(count:1<<20);block.withUnsafeMutableBytes{arc4random_buf($0.baseAddress!,$0.count)}
        let stream=try createFile(source);for _ in 0..<4 {try stream.write(contentsOf:block)};try stream.close()
        let selected=discover(home)
        for kind in ["cancel","replace","size","content","lateReplace"] {
            let folder=disk.child(kind),fake=folder.child("AgentPort.app"),kept=folder.child("moved")
            try mkdirPrivate(folder);try mkdirPrivate(fake)
            var file:URL?,triggered=false,notes=[String]()
            do {
                let (result,report)=try makeDelivery(selected,home:home,parent:folder,app:fake,password:pw,notice:{notes.append($0)},progress:{u in
                    let writing=u.label=="写入目标盘 ZIP",reading=u.label=="回读目标盘 ZIP"
                    guard !triggered,(writing || reading) else {return}
                    if file==nil {file=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).first{["partial","zip"].contains($0.pathExtension)}}
                    guard let path=file else {throw Failure("missing output")}
                    if kind=="cancel",writing,u.stats.bytes>0 {triggered=true;throw Failure("cancel-test")}
                    if kind=="replace" && writing && u.stats.bytes==0 || kind=="lateReplace" && reading && u.stats.bytes==u.total?.bytes {
                        guard rename(path.path,kept.path)==0 else {throw Failure("test move failed")}
                        try Data("unrelated".utf8).write(to:path,options:.withoutOverwriting);triggered=true
                    }
                    if reading && (kind=="size" || kind=="content") {
                        let h=try FileHandle(forWritingTo:path);defer{try? h.close()}
                        if kind=="size" {try h.truncate(atOffset:12)} else {try h.write(contentsOf:Data([0]))}
                        triggered=true
                    }
                })
                let code=kind=="content" ? "D06":kind=="size" ? "D08":"D07"
                print(kind,notes)
                try expect(try triggered && result.within(home) && notes.contains{$0.contains("["+code+"]")} && readDelivery(result,home:home,password:pw,progress:noop)==report,kind+" · "+code+" 且本机回退包完整可读")
                if let file,code=="D07" {try expect(try Data(contentsOf:file)==Data("unrelated".utf8),"不覆盖或删除被换入的其他文件 · "+kind)}
            } catch where kind=="cancel" {
                try expect(try triggered && error.localizedDescription=="cancel-test" && notes.isEmpty && fm.contentsOfDirectory(atPath:folder.path)==["AgentPort.app"],"首次写入后取消，不留下半包或误报成功")
            }
        }
        if mode=="large" {
            let h=try FileHandle(forWritingTo:source);try h.seekToEnd()
            for _ in 4..<5062 {try h.write(contentsOf:block)};try h.close()
        }
        try mkdirPrivate(target);try mkdirPrivate(app)
        let before=try Set(fm.contentsOfDirectory(atPath:home.path))
        var notes=[String](),initial:ino_t?,after:ino_t?,checked:Int64=0
        let (file,_)=try makeDelivery(selected,home:home,parent:target,app:app,password:pw,notice:{notes.append($0)},progress:{u in
            // ExFAT can defer allocation. Sample again after sync, not just at the first chunk.
            if u.stats.bytes==0,["写入目标盘 ZIP","回读目标盘 ZIP"].contains(u.label),let path=try fm.contentsOfDirectory(at:target,includingPropertiesForKeys:nil).first(where:{["zip","partial"].contains($0.pathExtension)}) {
                if u.label=="写入目标盘 ZIP" {initial=try info(path)?.st_ino} else {after=try info(path)?.st_ino}
            }
            if u.label=="回读目标盘 ZIP" {checked=u.stats.bytes}
        })
        print("ExFAT inode",initial as Any,"->",after as Any,"verified bytes",checked,"notes",notes)
        try expect(initial != nil && after != nil,"记录空文件和同步后的实际文件编号")
        if mode=="small" {try expect(initial != after,"确认复现旧版误判条件：同一文件写入后编号已改变")}
        try expect(try file.within(target) && notes.isEmpty && Set(fm.contentsOfDirectory(atPath:home.path))==before,"写入成功，无 D06 误报、无多余本机副本")
        try expect(try checked==info(file)?.st_size && checked>0 && (mode != "large" || checked>Int64(UInt32.max)),"已回读全部字节，大小校验通过")
    }
}
