import Foundation

// Only synthetic workspaces and archives. No session DB format is assumed here.
@main struct MergeChecks {
    static func main() {
        setbuf(stdout,nil)
        do { try verify() } catch { print("FAILED",error); exit(1) }
    }

    static func verify() throws {
        guard CommandLine.arguments.count == 2 else { throw Failure("请运行 bash tests/merge.sh") }
        let base = URL(fileURLWithPath:CommandLine.arguments[1])
        guard base.deletingLastPathComponent().path == "/private/tmp", base.lastPathComponent.hasPrefix("AgentPort-Merge."),
              ProcessInfo.processInfo.environment["HOME"] == base.child("home").path,
              fm.currentDirectoryPath == base.path else { throw Failure("必须在独立测试目录运行") }
        let a = base.child("Source-A"), b = base.child("Source-B"), dest = base.child("Target")
        let app = base.child("AgentPort.app"), fa = base.child("A.aport"), fb = base.child("B.aport")
        let pa = "fixture-only-A", pb = "fixture-only-B", noop: ProgressSink = { _ in }
        let prefix = "Documents/Codex/"
        func path(_ home:URL, _ leaf:String) -> URL { home.child(prefix + leaf) }
        func put(_ home:URL, _ leaf:String, _ value:String) throws {
            let f = path(home,leaf)
            try fm.createDirectory(at:f.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(value.utf8).write(to:f)
        }
        func text(_ home:URL, _ leaf:String) throws -> String {
            try String(contentsOf:path(home,leaf),encoding:.utf8)
        }
        func check(_ ok:@autoclosure () throws -> Bool, _ label:String) throws {
            guard try ok() else { throw Failure(label) }
            print("PASS",label)
        }
        func reject(_ label:String, _ run:() throws -> Void) throws {
            do { try run() } catch { print("PASS",label); return }
            throw Failure("应当拒绝：" + label)
        }
        func row(_ plan:MergePlan,_ leaf:String) throws -> MergeRow {
            let matches = plan.rows.filter { $0.key == prefix + leaf }
            guard matches.count == 1, let item = matches.first else { throw Failure("合并行缺失或不唯一："+leaf) }
            return item
        }
        func contents(_ folder:URL) throws -> [Data] {
            var result = [Data]()
            for file in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
                guard let stat = try info(file) else { throw Failure("副本路径不存在") }
                switch stat.st_mode & S_IFMT {
                case S_IFDIR: result += try contents(file)
                case S_IFREG: result.append(try Data(contentsOf:file))
                default: break // Never follow links while checking copies.
                }
            }
            return result
        }
        func names(_ home:URL) throws -> [String] { try fm.contentsOfDirectory(atPath:home.path).sorted() }
        func withSources(_ home:URL, _ run:(MergePlan) throws -> Void) throws {
            let lab = try MergeLab(home:home)
            defer { lab.close() }
            try lab.add(file:fa,password:pa,progress:noop)
            try lab.add(file:fb,password:pb,progress:noop)
            try run(lab.analyze(progress:noop))
        }
        let shared = ["both.txt","both-new.txt","only-a.txt","only-b.txt","local.txt","skip.txt","untouched.txt"]
        for (home,tag) in [(a,"A"),(b,"B"),(dest,"local")] {
            for leaf in shared where tag != "local" || leaf != "both-new.txt" {
                try put(home,leaf,tag+":"+leaf)
            }
        }
        let uniqueA = "项目甲/清单 #100%.txt", uniqueB = "项目乙/同名.txt"
        try put(a,uniqueA,"A-中文"); try put(b,uniqueB,"B-中文")
        try put(a,"duplicate.txt","identical"); try put(b,"duplicate.txt","identical")
        try put(b,"excluded.txt","not requested")
        try put(dest,"local-only.txt","local data")
        for (home,file,password) in [(a,fa,pa),(b,fb,pb)] {
            _ = try pack(discover(home),home:home,output:file,password:password,progress:noop)
        }
        let packedA = try Data(contentsOf:fa), packedB = try Data(contentsOf:fb)
        let corruptFile = base.child("truncated.aport")
        try packedB.dropLast(1).write(to:corruptFile)
        let originalNames = try names(dest)
        do {
            let lab = try MergeLab(home:dest)
            defer { lab.close() }
            try reject("错误密码不能添加来源") { try lab.add(file:fa,password:pb,progress:noop) }
            try reject("截断包不能成为合并来源") { try lab.add(file:corruptFile,password:pb,progress:noop) }
            var interrupted = false
            try reject("解锁中取消") {
                try lab.add(file:fa,password:pa,progress:{ _ in interrupted = true; throw Failure("取消测试") })
            }
            try check(interrupted,"取消事件确实触发")
            try lab.add(file:fa,password:pa,progress:noop)
            let single = try lab.analyze(progress:noop)
            try check(single.rows.contains { $0.key == prefix + uniqueA } && !single.rows.contains { $0.key == prefix + uniqueB },"失败重试后单包可分析，没有混入失败来源")
        }
        try check(try names(dest) == originalNames,"关闭单包分析后本机主目录无新增项")
        try withSources(dest) { plan in
            let replace = try row(plan,"only-b.txt"), add = try row(plan,uniqueA)
            var reached = false
            try reject("提交前取消合并") {
                _ = try plan.apply([replace.id:.only(1),add.id:.both],app:app,beforeCommit:{
                    reached = true; throw Failure("模拟提交前取消")
                },progress:noop)
            }
            try check(reached,"进入最终提交检查点后才模拟取消")
            try check(try text(dest,"only-b.txt") == "local:only-b.txt" && info(path(dest,uniqueA)) == nil,"取消后替换和新增均未写入")
        }
        try check(try names(dest) == originalNames,"取消并关闭后无残留暂存区和结果目录")
        try withSources(dest) { plan in
            let replace = try row(plan,"only-b.txt"), add = try row(plan,uniqueB)
            try put(dest,"only-b.txt","preview changed by local user")
            try reject("分析后本机文件变化，拒绝使用过期预览覆盖") {
                _ = try plan.apply([replace.id:.only(1),add.id:.both],app:app,beforeCommit:{},progress:noop)
            }
            try check(try text(dest,"only-b.txt") == "preview changed by local user" && info(path(dest,uniqueB)) == nil,"保留预览后的本机修改且不部分写入")
        }
        try put(dest,"only-b.txt","local:only-b.txt")
        try withSources(dest) { plan in
            let first = try row(plan,"only-a.txt"), second = try row(plan,"only-b.txt")
            var observed = false
            try reject("切换过程中第二个文件已变化，拒绝覆盖") {
                _ = try plan.apply([first.id:.only(0),second.id:.only(1)],app:app,beforeCommit:{
                    try put(dest,"only-b.txt","concurrent change")
                },progress:{ update in
                    if update.phase == .commit && update.stats.files == 1 {
                        observed = try text(dest,"only-a.txt") == "A:only-a.txt"
                    }
                })
            }
            try check(observed,"故障注入前已实际切换第一项")
            try check(try text(dest,"only-a.txt") == "local:only-a.txt" && text(dest,"only-b.txt") == "concurrent change","逆序恢复已替换的第一项，保留第二项外部修改")
        }
        try put(dest,"only-b.txt","local:only-b.txt")
        let linked = base.child("Linked"), outside = base.child("Outside")
        try mkdirPrivate(linked); try mkdirPrivate(outside)
        try fm.createSymbolicLink(at:linked.child("Documents"),withDestinationURL:outside)
        // A linked parent may be rejected during analysis, selection, or commit.
        try reject("目标父目录是符号链接时不允许写入") {
            try withSources(linked) { plan in
                let add = try row(plan,uniqueA)
                _ = try plan.apply([add.id:.both],app:app,beforeCommit:{},progress:noop)
            }
        }
        try check(try names(outside).isEmpty && fm.destinationOfSymbolicLink(atPath:linked.child("Documents").path) == outside.path,"链接指向的目录和链接本身未被修改")
        try withSources(dest) { plan in
            try check(Set(plan.rows.map(\.id)).count == plan.rows.count,"每个可选数据项都有唯一标识")
            try check(try row(plan,"both.txt").conflict && row(plan,"both-new.txt").conflict,"识别含本机及仅来源间的两类冲突")
            let same = try row(plan,"duplicate.txt")
            try check(same.duplicates == 1 && !same.conflict,"两来源同路径同内容仅保留一项，标记为重复而非冲突")
            try check(try text(dest,"both.txt") == "local:both.txt" && info(path(dest,uniqueA)) == nil,"分析阶段不修改目标文件")
            var choices = [String:MergeChoice]()
            for leaf in [uniqueA,uniqueB,"both.txt","both-new.txt","duplicate.txt"] { choices[try row(plan,leaf).id] = .both }
            choices[try row(plan,"only-a.txt").id] = .only(0)
            choices[try row(plan,"only-b.txt").id] = .only(1)
            choices[try row(plan,"local.txt").id] = .only(-1)
            choices[try row(plan,"skip.txt").id] = .skip
            let result = try plan.apply(choices,app:app,beforeCommit:{},progress:noop)
            try check(try text(dest,uniqueA) == "A-中文" && text(dest,uniqueB) == "B-中文","双来源不同密码，按需合并嵌套中文路径")
            try check(try text(dest,"duplicate.txt") == "identical","相同数据成功导入")
            try check(try text(dest,"both.txt") == "local:both.txt" && text(dest,"both-new.txt") == "A:both-new.txt","保留全部时优先本机，无本机时首来源生效")
            try check(try text(dest,"only-a.txt") == "A:only-a.txt" && text(dest,"only-b.txt") == "B:only-b.txt","指定保留 A 或 B 后写入正确版本")
            try check(try text(dest,"local.txt") == "local:local.txt" && text(dest,"skip.txt") == "local:skip.txt","保留本机和显式跳过均不替换")
            try check(try text(dest,"untouched.txt") == "local:untouched.txt" && text(dest,"local-only.txt") == "local data" && info(path(dest,"excluded.txt")) == nil,"未选新增、未选冲突和本机独有文件均保持原状")
            let copies = try contents(result.folder)
            try check(["A:both.txt","B:both.txt","B:both-new.txt"].allSatisfy { copies.contains(Data($0.utf8)) },"保留全部时可找回其他来源的每一份差异数据")
            try check(["local:only-a.txt","local:only-b.txt"].allSatisfy { copies.contains(Data($0.utf8)) },"被替换的本机文件已留存原件")
        }
        try check(try Data(contentsOf:fa) == packedA && Data(contentsOf:fb) == packedB && text(a,"both.txt") == "A:both.txt" && text(b,"both.txt") == "B:both.txt","两份加密包和原设备工作区均未改变")
        try scheduleTests(base,app)
        print("ALL MERGE CHECKS PASSED")
    }

    static func scheduleTests(_ base:URL,_ app:URL) throws {
        typealias Object = [String:Any]
        typealias Tasks = [String:Object]
        let target = base.child("Tasks-Local"), folder = ".dsh/storages/schedule.json"
        let config = ".codex/config.toml", session = ".dsh/sessions/", suffix = "/same-id/session.v3.jsonl"
        let noop: ProgressSink = { _ in }, password = "fixture-DSH"
        func check(_ ok:@autoclosure () throws -> Bool,_ msg:String) throws {
            guard try ok() else { throw Failure(msg) }; print("PASS",msg)
        }
        func write(_ user:URL,_ key:String,_ data:Data) throws {
            let f=user.child(key)
            try fm.createDirectory(at:f.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:f)
        }
        func task(_ id:String,_ tag:String) -> Object {
            let record:Object = ["id":id,"kind":"at","title":"示例 \(id)","prompt":"内容-\(tag)-\(id)","scheduledAt":"2099-01-01T01:00:00.000Z"]
            return ["record":record,"target":["kind":"new","create":["destination":["kind":"default"]]] as Object,"status":"active"]
        }
        func read() throws -> Tasks {
            let data=try Data(contentsOf:target.child(folder))
            guard let root=try JSONSerialization.jsonObject(with:data) as? Object,
                  let tables=root["tables"] as? Object, let rows=tables["tasks"] as? Tasks else { throw Failure("任务表损坏") }
            return rows
        }
        func field(_ item:Object?,_ key:String) -> String? { (item?["record"] as? Object)?[key] as? String }
        try mkdirPrivate(target)
        let lab=try MergeLab(home:target); defer { lab.close() }
        for tag in ["本机","A","B"] {
            let user = tag == "本机" ? target : base.child("Tasks-"+tag)
            var tasks:Tasks = [:]
            for id in ["fork","overwrite","untouched"] { tasks[id]=task(id,tag) }
            if tag != "本机" { tasks["unselected"]=task("unselected",tag) }
            let json:Object = ["unit":["name":"schedule","version":3] as Object,"global":NSNull(),"tables":["tasks":tasks]]
            try write(user,folder,JSONSerialization.data(withJSONObject:json))
            try write(user,config,Data("model = \"\(tag)\"".utf8))
            try write(user,session+tag+suffix,Data("{\"fixture\":\"\(tag)\"}\n".utf8))
            if tag != "本机" {
                let file=base.child("tasks-\(tag).aport")
                _ = try pack(discover(user),home:user,output:file,password:password,progress:noop)
                try lab.add(file:file,password:password,progress:noop)
            }
        }
        let plan=try lab.analyze(progress:noop)
        guard let fork=plan.rows.first(where:{$0.taskID == "fork"}),
              let replace=plan.rows.first(where:{$0.taskID == "overwrite"}),
              let conf=plan.rows.first(where:{$0.key == config}),
              let chat=plan.rows.first(where:{$0.key == session+"本机/same-id"}) else { throw Failure("未识别 DSH 任务、跨项目会话或配置") }
        try check(fork.conflict && fork.unique.count == 3,"DSH v3 同 ID 三份不同内容构成单一冲突")
        try check(chat.conflict && chat.unique.count == 3 && plan.rows.filter{$0.key.hasPrefix(session)}.count == 1,"跨项目同 ID 会话聚合为一项并匹配本机位置")
        try check(conf.conflict && !conf.separate && conf.local != nil,"配置冲突包括本机版本")
        _ = try plan.apply([fork.id:.both,replace.id:.only(1),chat.id:.both,conf.id:.only(0)],app:app,beforeCommit:{},progress:noop)
        let rows=try read(), copies=rows.filter{!["fork","overwrite","untouched"].contains($0.key)}
        try check(copies.count == 2 && copies.allSatisfy { field($0.value,"id") == $0.key && $0.value["status"] as? String == "paused" } && Set(copies.values.compactMap{field($0,"prompt")}) == ["内容-A-fork","内容-B-fork"],"保留全部生成两份独立任务 ID，保留内容并默认暂停")
        try check(rows["fork"]?["status"] as? String == "active" && field(rows["fork"],"prompt") == "内容-本机-fork" && field(rows["untouched"],"prompt") == "内容-本机-untouched" && rows["unselected"] == nil,"保留本机任务运行状态、未选既有项，不引入未选新任务")
        try check(field(rows["overwrite"],"prompt") == "内容-B-overwrite" && rows["overwrite"]?["status"] as? String == "paused","指定 B 替换同 ID 任务并暂停")
        try check(try String(contentsOf:target.child(config),encoding:.utf8) == "model = \"A\"" && info(target.child(session+"A"+suffix)) == nil && info(target.child(session+"B"+suffix)) == nil,"配置按选择写入，同 ID 会话不在不同项目重复激活")
        let previous=try Data(contentsOf:target.child(folder))
        let again=try lab.analyze(progress:noop)
        _ = try again.apply([fork.id:.both],app:app,beforeCommit:{},progress:noop)
        try check(try Data(contentsOf:target.child(folder)) == previous,"重复合并同一批任务不产生额外副本")
        let unknown=base.child("Unsupported"), file=base.child("unsupported.aport"), bytes=Data(#"{"unit":{"name":"schedule","version":99}}"#.utf8)
        try write(unknown,folder,bytes)
        _ = try pack(discover(unknown),home:unknown,output:file,password:password,progress:noop)
        let other=try MergeLab(home:target); defer { other.close() }
        try other.add(file:file,password:password,progress:noop)
        let fallback=try other.analyze(progress:noop)
        guard let opaque=fallback.rows.first, opaque.separate && opaque.taskID == nil else { throw Failure("未知格式没有降级另存") }
        let saved=try fallback.apply([opaque.id:.both],app:app,beforeCommit:{},progress:noop)
        try check(try saved.saved == 1 && Data(contentsOf:target.child(folder)) == previous && Data(contentsOf:saved.folder.child("另存/"+sourceName(0)+"/"+folder)) == bytes,"未知任务格式原样另存，不替换本机任务表")
    }
}
