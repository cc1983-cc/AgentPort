import Foundation

@main struct Checks {
    static func main() throws {
        let base = fm.temporaryDirectory.child("AgentPort-Fixture-" + UUID().uuidString)
        try mkdirPrivate(base)
        defer { try? fm.removeItem(at: base) }
        let src = base.child("Alice"), dest = base.child("Bob"), out = base.child("USB")
        let app = CommandLine.arguments.count > 1 ? URL(fileURLWithPath:CommandLine.arguments[1]) : base.child("AgentPort.app")
        for u in [src,dest,out] { try mkdirPrivate(u) }
        if CommandLine.arguments.count == 1 { try mkdirPrivate(app) }
        let pass = "样例迁移🪴2027", noop: ProgressSink = { _,_ in }
        func set(_ root: URL, _ path: String, _ data: Data) throws {
            let u = root.child(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        func expect(_ truth: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try truth() else { throw Failure(label) }
            print("PASS",label)
        }
        func reject(_ label: String, _ f: () throws -> Void) throws {
            do { try f() } catch { print("PASS",label); return }
            throw Failure("未拒绝："+label)
        }
        let bytes = Data((0..<2300000).map { _ in UInt8.random(in: 0...255) }) + Data(repeating: 7, count: 3_000_000)
        let small = Data("中文任务 #1".utf8)
        try set(src,".dsh/sessions/中文 # 100%.json",small)
        try set(src,".dsh/profiles/desktop/node_modules/module/exec",small)
        try set(src,".dsh/.credentials.yaml",small)
        let exe = ".dsh/profiles/desktop/node_modules/module/exec"
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:src.child(exe).path)
        try fm.createSymbolicLink(atPath: src.child(".dsh/sessions/link").path, withDestinationPath: "../profiles/desktop/node_modules/module/exec")
        try fm.createSymbolicLink(atPath: src.child(".dsh/outside").path, withDestinationPath: "../../outside")
        try fm.createSymbolicLink(atPath: src.child(".dsh/indirect").path, withDestinationPath: "sessions/../outside")
        try set(src,".workbuddy/tasks/000.db",bytes)
        try set(src,support+"DoubaoWork/Default/IndexedDB/data",small)
        try set(src,".codex/skills/empty",Data())
        try set(src,"Library/Preferences/com.openai.codex.plist", small)
        try set(src,"extra/data",small)
        try set(dest,".dsh/old",small)
        let inputs = discover(src) + [Source(id:"extra:custom",url:src.child("extra"))]
        try expect(inputs.count == 6,"四款工具、偏好文件和扩展目录识别")
        try reject("密码太短") { _ = try makeKit(inputs,home:src,parent:out,app:app,password:"123",progress:noop) }
        try reject("递归输出") { try checkSources(inputs, output:src.child(".dsh")) }
        let (kit, report) = try makeKit(inputs,home:src,parent:out,app:app,password:pass,progress:noop)
        let file = kit.child(kit.lastPathComponent + ".aport")
        try expect(report.stats.skipped == 3 && fm.fileExists(atPath:kit.child("AgentPort.app").path),"便携套件与跳过计数")
        if CommandLine.arguments.count > 1 {
            let check = Process(); check.executableURL = URL(fileURLWithPath:"/usr/bin/codesign")
            check.arguments = ["--verify","--strict","--all-architectures",kit.child("AgentPort.app").path]
            try check.run(); check.waitUntilExit()
            try expect(check.terminationStatus == 0 && fm.fileExists(atPath:kit.child("使用说明.txt").path),"真实随包 App 副本签名及说明")
        }
        try reject("取消打包") { _ = try makeKit(inputs,home:src,parent:out,app:app,password:pass,progress:{ _,_ in throw Failure("取消") }) }
        try expect(try fm.contentsOfDirectory(atPath:out.path).count == 1,"取消后清理未完成的套件")
        try reject("错误密码") { _ = try readPack(file,password:"wrong",progress:noop) }
        let damaged = out.child("broken.aport")
        var blob = try Data(contentsOf:file)
        try expect(blob.range(of:small) == nil && blob.count < bytes.count,"加密与压缩")
        blob[320] ^= 1; try blob.write(to:damaged)
        try reject("篡改密文") { _ = try readPack(damaged,password:pass,progress:noop) }
        blob[320] ^= 1; try blob.dropLast(1).write(to:damaged)
        let bad = RestorePlan(home:dest,file:damaged,report:report,tag:timestamp())
        try reject("截断包还原") { _ = try bad.run(password:pass,app:app,beforeCommit:{},progress:noop) }
        try expect(try Data(contentsOf:dest.child(".dsh/old")) == small && !fm.fileExists(atPath:bad.work.path),"坏包不改原件，且清理暂存")
        let plan = RestorePlan(home:dest,file:file,report:report,tag:timestamp())
        try reject("还原包在目标内") { _ = try plan.inspect(app:dest.child(".dsh/app")) }
        try reject("故障注入：第二项切换失败") {
            _ = try plan.run(password:pass,app:app,beforeCommit:{ try fm.removeItem(at:plan.work.child("1")) },progress:noop)
        }
        try expect(try Data(contentsOf:dest.child(".dsh/old")) == small,"多目录失败自动回滚")
        guard let recovery = try plan.run(password:pass,app:app,beforeCommit:{},progress:noop) else { throw Failure("旧副本丢失") }
        try expect(try Data(contentsOf:recovery.child("0/old")) == small,"旧内容保留")
        try expect(try Data(contentsOf:dest.child(".workbuddy/tasks/000.db")) == bytes,"跨分块大文件逐字节还原")
        try expect(try Data(contentsOf:dest.child(".dsh/sessions/中文 # 100%.json")) == small,"跨用户与中文路径")
        try expect(try Data(contentsOf:dest.child(".dsh/sessions/link")) == small && fm.isExecutableFile(atPath:dest.child(exe).path),"插件内部链接与执行位")
        try expect(try info(dest.child(".dsh/outside")) == nil && info(dest.child(".dsh/.credentials.yaml")) == nil,"跳过越界链接及独立凭据")
        try expect(try Data(contentsOf:plan.targets.last!.child("data")) == small,"自选目录隔离导入")
        try reject("非法归档根路径") { try Overview(ids:["extra:../escape"],date:Date(),origin:"test").validate() }
        try reject("目标上层目录是符号链接") {
            let linked = base.child("Linked"); try mkdirPrivate(linked)
            try fm.createSymbolicLink(at:linked.child("Library"),withDestinationURL:dest)
            _ = try RestorePlan(home:linked,file:file,report:report,tag:timestamp()).inspect(app:app)
        }
        try reject("伪造跨层文件名") { if !safeName("../escape") { throw corrupt } }
        print("ALL PASSED")
    }
}
