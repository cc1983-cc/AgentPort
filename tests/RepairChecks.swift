import Foundation

@main struct RepairChecks {
    static func main() {
        setbuf(stdout,nil)
        do {try check()} catch {print("FAILED",error);exit(1)}
    }
    static func check() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),home=root.child("NewMac"), origin="/Users/Original"
        let profile=home.child(".dsh/profiles/desktop"),file=profile.child("cordis.patch.yml")
        let workspace="Documents/deepseek-harness/default-workspace",old=origin+"/"+workspace
        let ids=[".dsh",workspace],local=home.child(workspace),sub=local.child("交付 物")
        guard root.path.hasPrefix("/private/tmp/AgentPort-Repair.") else {throw Failure("fixture only")}
        func expect(_ truth:@autoclosure () throws -> Bool,_ msg:String) throws {
            guard try truth() else {throw Failure(msg)};print("PASS",msg)
        }
        func plan() throws -> PathRepair {try PathRepair.plan(home:home,origin:origin,ids:ids)}
        func applyRejected(_ repair:PathRepair) -> Bool {
            do {_=try repair.apply();return false} catch {return true}
        }
        func rejected() -> Bool {
            do {let r=try plan();return r.count==0 && !r.lines.isEmpty && applyRejected(r)} catch {return true}
        }
        func put(_ text:String) throws {try Data(text.utf8).write(to:file)}
        func read(_ url:URL) throws -> String {try String(contentsOf:url,encoding:.utf8)}
        for path in [profile,sub] {try fm.createDirectory(at:path,withIntermediateDirectories:true)}
        try expect(try plan().count==0,"缺失配置补丁时仅提示")
        let before="# 示例不会输出\r\nconfig:\r\n  cwd: '\(old)'  # \(old)\r\n  workspacePath: \"\(old)/交付 物\"\r\n  rootDir: \(old)   \r\n  credentials:\r\n    path: \(old)\r\n  note: \(old)\r\n"
        let after="# 示例不会输出\r\nconfig:\r\n  cwd: '\(local.path)'  # \(old)\r\n  workspacePath: \"\(sub.path)\"\r\n  rootDir: \(local.path)   \r\n  credentials:\r\n    path: \(old)\r\n  note: \(old)\r\n"
        try put(before)
        let p=try plan()
        try expect(try p.count==3 && read(file)==before && fm.contentsOfDirectory(atPath:home.path).count==2,"只读预览，精确识别三个可修复字段")
        try expect(!p.lines.contains(where:{$0.contains("Original") || $0.contains(home.path) || $0.contains("交付") || $0.contains("示例")}),"预览不显示绝对路径、子目录名或用户原文")
        for path in ["/Users","/Users/Shared","/Users/Original/..","/Users/Original/","/Volumes/Original","/Users/Original\n"] {
            try expect(try PathRepair.plan(home:home,origin:path,ids:ids).count==0,"拒绝非标准迁入主目录")
        }
        for selected in [[".dsh"],[workspace],[".dsh","extra:workspace"]] {
            try expect(try PathRepair.plan(home:home,origin:origin,ids:selected).count==0,"缺少确切还原范围时禁止修复")
        }
        let backup=try p.apply()
        try expect(try read(file)==after && read(backup)==before,"应用后保留原件、注释、引号、CRLF 及无关字段")
        try expect(try info(file)!.st_mode & 0o777==0o600 && info(backup.deletingLastPathComponent())!.st_mode & 0o777==0o700,"私有原件备份及新配置权限")
        try expect(try plan().count==0 && applyRejected(p),"重复检查及过期重放不会二次修改")
        let scenarios:[(String,String)]=[
            ("cwd: \(old)/../default-workspace","遍历"),("cwd: \(old)/.","尾部点"),("cwd: \(old)/missing","缺失工作区子目录"),
            ("cwd: \(old)2","路径前缀混淆"),("cwd: \(old)/$HOME","变量插值"),("cwd: file://\(old)","URL"),
            ("credentials:\n  cwd: \(old)","凭证树"),("- id: credentials\n  config:\n    path: \(old)","凭证插件行"),
            ("tasks:\n  path: \(old)","任务字段"),("command: run\ncwd: \(old)","命令"),
            ("text: |\n  cwd: \(old)","块字符串"),("x: \"\n  cwd: \(old)\n  \"","多行引号"),
            ("path: \(old)\nfoo: !!js test","脚本标签"),("path: \(old)\nfoo: [x]","复杂 YAML"),
            ("cwd: \(old)\ncwd: \(old)","重复字段"),("# cwd: \(old)","注释"),("path: \(old)/链接","工作区内链接")
        ]
        try fm.createSymbolicLink(at:local.child("链接"),withDestinationURL:root)
        try fm.createDirectory(at:home.child(workspace+"2"),withIntermediateDirectories:true)
        for (text,name) in scenarios {try put(text);try expect(try rejected() && read(file)==text,"不改动："+name)}
        let patch="- id: workspace\n  config:\n    workingDirectory: \(old)/交付 物\n"
        try put(patch);let changed=try plan();try expect(changed.count==1,"简单工作区补丁序列路径")
        try put(patch+"# changed\n");try expect(try applyRejected(changed) && read(file)==patch+"# changed\n","预览后文件变化，保留并发改动")
        try put(patch);let changedFolder=try plan()
        try fm.moveItem(at:sub,to:local.child("原文件夹"));try fm.createDirectory(at:sub,withIntermediateDirectories:false)
        try expect(try applyRejected(changedFolder) && read(file)==patch,"预览后工作区子目录被替换，拒绝写入")
        let changedParent=try plan(),moved=home.child("originalProfile")
        try fm.moveItem(at:profile,to:moved);try fm.createSymbolicLink(at:profile,withDestinationURL:moved)
        try expect(try rejected() && applyRejected(changedParent) && read(moved.child(file.lastPathComponent))==patch,"补丁父目录链接不跟随，保留原件")
        try fm.removeItem(at:profile);try fm.moveItem(at:moved,to:profile)
        let target=home.child("target")
        try fm.moveItem(at:file,to:target);try fm.createSymbolicLink(at:file,withDestinationURL:target)
        try expect(try rejected() && read(target)==patch,"补丁本身链接不跟随")
        try fm.removeItem(at:file);try fm.linkItem(at:target,to:file)
        try expect(try rejected() && read(target)==patch,"拒绝硬链接补丁")
        print("ALL REPAIR CHECKS PASSED")
    }
}
