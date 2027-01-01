import Foundation

@main enum InventoryChecks {
    static func main() {
        do {try run()} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        guard CommandLine.arguments.count==2 else {throw Failure("Run tests/inventory.sh")}
        let root=URL(fileURLWithPath:CommandLine.arguments[1]), home=root.child("home")
        let expected="/private/tmp/"+root.lastPathComponent
        guard root.lastPathComponent.hasPrefix("AgentPort-Inventory."),CommandLine.arguments[1]==expected,expected+"/home"==ProcessInfo.processInfo.environment["HOME"],home.within(root) else {throw Failure("Invalid sandbox")}
        let user=home.child("Alice"), other=home.child("Bob"), work=DSHInventory.workspaceID
        let profile=".dsh/profiles/desktop/",mods=profile+"node_modules/",ids=[".dsh",work]
        func check(_ valid:Bool,_ label:String) throws {
            guard valid else {throw Failure(label)};print("PASS",label)
        }
        func put(_ base:URL,_ path:String,_ text:String) throws {
            let file=base.child(path)
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:file)
        }
        func link(_ base:URL,_ path:String,_ destination:String) throws {
            let file=base.child(path)
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.createSymbolicLink(atPath:file.path,withDestinationPath:destination)
        }
        try put(user,profile+"package.json",#"{"dependencies":{"@sample/alpha":"^1.2.3","beta":"~2.4.1-rc.1","remote":"https://fake:SECRET@example.org/x","@sample/empty":"file:../../SECRET","outside":"3.0.0","loop":"4.0","broken":"^3","../SECRET":"1.0.0"},"optionalDependencies":{"extra":"latest"},"postinstall":"SECRET"}"#)
        try put(user,profile+"cordis.patch.yml","SECRET")
        try put(user,mods+".pnpm/@sample+alpha@1.2.3/node_modules/@sample/alpha/package.json",#"{"name":"@sample/alpha","version":"1.2.3"}"#)
        try link(user,mods+"@sample/alpha","../.pnpm/@sample+alpha@1.2.3/node_modules/@sample/alpha")
        try put(user,mods+"beta/package.json",#"{"name":"beta","version":"2.4.1-rc.1"}"#)
        try put(user,mods+"broken/package.json",#"{"name":"wrong","version":"3.0.0"}"#)
        try put(user,mods+"remote/package.json",#"{"name":"remote","version":"1.0.0+SECRET"}"#)
        try put(other,"package.json",#"{"name":"outside","version":"3.0.0"}"#)
        try link(user,mods+"outside",other.path)
        try link(user,mods+"loop","loop")
        try link(user,mods+"@sample/empty","../../../../../../Bob")
        try put(user,".dsh/sessions/p/s/session.v3.jsonl.zstd","SECRET")
        try put(user,".dsh/sessions/p/s/session.jsonl","SECRET")
        try put(user,".dsh/sessions/p/t/session.v4.jsonl","SECRET")
        try put(user,".dsh/sessions/p/z/temp.jsonl","SECRET")
        try put(user,".dsh/storages/schedule.json",#"{"unit":{"name":"schedule","version":3},"tables":{"tasks":{"one":{"record":{"prompt":"SECRET"}}}}}"#)
        try put(user,".dsh/attachments/v1/objects/23/file","SECRET")
        try put(user,work+"/deliverables/nested/demo.txt","SECRET")
        try link(user,work+"/deliverables/external",other.path)
        try put(user,"MockSystem/opt/homebrew/Cellar/node/bin/node","not a real executable")
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:user.child("MockSystem/opt/homebrew/Cellar/node/bin/node").path)
        try link(user,"MockSystem/opt/homebrew/bin/node","../Cellar/node/bin/node")
        try put(user,"MockSystem/usr/bin/python3","not executable")
        let inventory=try DSHInventory.scan(home:user,ids:ids)
        let bytes=try JSONEncoder().encode(inventory),text=String(decoding:bytes,as:UTF8.self)
        try check(try JSONDecoder().decode(DSHInventory.self,from:bytes)==inventory,"环境清单序列化可逆")
        try check(inventory.profile && inventory.workspace && inventory.manifest && inventory.patch && inventory.modules && inventory.partial && inventory.packages.count==8,"桌面清单、用户补丁、依赖目录、非标准依赖提示")
        try check(inventory.packages.first{$0.name=="@sample/alpha"}?.installed=="1.2.3","识别 pnpm 目录内安全相对链接与作用域包")
        try check(inventory.packages.first{$0.name=="beta"}?.declared=="~2.4.1-rc.1" && inventory.packages.first{$0.name=="beta"}?.installed=="2.4.1-rc.1","识别本地预发布版本和版本声明")
        try check(inventory.packages.filter{$0.installed != nil}.count==2,"拒绝越界链接、循环、包名不符和不可披露版本")
        try check(!text.contains("SECRET") && !text.contains("https") && !text.contains(home.path) && !inventory.lines.joined().contains("SECRET"),"不记录路径、脚本、密钥样例或清单 URL")
        try check(inventory.tools==["node"],"仅识别标准路径中的可执行文件，未运行工具")
        try check(inventory.sessions==2 && inventory.tasks==1 && inventory.attachments==1 && inventory.deliverables==1,"按会话目录去重，识别 JSON 任务、附件和交付物")
        let workspace=try DSHInventory.scan(home:user,ids:[work]), profileOnly=try DSHInventory.scan(home:user,ids:[".dsh"])
        try check(workspace.packages.isEmpty && workspace.tasks==nil && workspace.deliverables==1 && profileOnly.deliverables==nil,"只查本次选择的 DSH 位置")
        let skip=try DSHInventory.scan(home:user,ids:[".codex"])
        try check(skip.packages.isEmpty && skip.tools.isEmpty && skip.lines.joined().contains("不适用"),"未选 DSH 时不套用 DSH 检查")
        try put(other,profile+"package.json",#"{"dependencies":{"beta":"^4","new-one":"1.0.0"}}"#)
        try put(other,mods+"beta/package.json",#"{"name":"beta","version":"4.0.0"}"#)
        try put(other,".dsh/storages/schedule.json",#"{"unit":{"name":"schedule","version":999},"tables":{"tasks":{}}}"#)
        let comparison=try DSHInventory.scan(home:other,ids:ids)
        try check(comparison.tasks==nil,"未知存储格式不当成 0 任务")
        let lines=inventory.compare(to:comparison).joined(separator:"\n")
        try check(lines.contains("版本变化") && lines.contains("声明变化") && lines.contains("@sample/alpha") && lines.contains("new-one") && lines.contains("node"),"逐包比较版本变化、缺失和新增以及外部程序提示")
        let linked=home.child("Linked");try link(linked,".dsh",user.child(".dsh").path)
        let protected=try DSHInventory.scan(home:linked,ids:ids)
        try check(!protected.manifest && protected.sessions==nil,"根目录链接不跟随")
        try put(other,profile+"package.json",String(repeating:"1",count:1_100_000))
        try check(try !DSHInventory.scan(home:other,ids:ids).manifest,"过大清单不读取")
        do {try inventory.validate(ids:[work]);throw Failure("mismatched ids")} catch let error as Failure {guard error.errorDescription==corrupt.errorDescription else {throw error}}
        print("PASS 拒绝清单与备份范围不一致")
        for (field,raw) in [("cpu","injected\ntext" as Any),("sessions",250001 as Any),("tools",["node","node"] as Any),("packages",[["name":"../../fake"]] as Any),("packages",[["name":"abc","declared":"https://SECRET.example.org"]] as Any),("packages",Array(repeating:["name":"sample"],count:513) as Any)] {
            var data=try JSONSerialization.jsonObject(with:bytes) as! [String:Any];data[field]=raw
            let forged=try JSONDecoder().decode(DSHInventory.self,from:JSONSerialization.data(withJSONObject:data))
            do {try forged.validate();throw Failure("forged inventory accepted")} catch let error as Failure {guard error.errorDescription==corrupt.errorDescription else {throw error}}
        }
        print("PASS 拒绝六种无效或越限清单数据")
        print("ALL INVENTORY CHECKS PASSED")
    }
}
