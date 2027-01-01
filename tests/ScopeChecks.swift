import Foundation

@main struct ScopeChecks {
    static func main() {
        setbuf(stdout,nil)
        do {try run()} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),src=root.child("Source"),target=root.child("Target"),carry=root.child("USB")
        let app=carry.child("AgentPort.app"),pass="Scope-fixture-93",noop:ProgressSink={_ in}
        guard root.path.hasPrefix("/private/tmp/AgentPort-Scope.") else {throw Failure("fixture required")}
        for dir in [src,target,carry,app] {try mkdirPrivate(dir)}
        let workspace=DSHInventory.workspaceID,profile=".dsh/profiles/desktop/"
        func put(_ path:String,_ text:String="fixture",home:URL?=nil) throws {
            let file=(home ?? src).child(path)
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:file)
        }
        func check(_ condition:@autoclosure () throws -> Bool,_ label:String) throws {
            guard try condition() else {throw Failure(label)};print("PASS",label)
        }
        func reject(_ label:String,_ body:() throws -> Void) throws {
            do {try body()} catch {print("PASS",label);return};throw Failure(label)
        }
        try put(profile+"package.json",#"{"dependencies":{"demo-plugin":"1.0.0"}}"#)
        try put(profile+"node_modules/demo-plugin/package.json",#"{"name":"demo-plugin","version":"1.0.0"}"#)
        try put(profile+"cordis.patch.yml","project: local")
        try put(".dsh/storages/schedule.json",#"{"unit":{"name":"schedule","version":3},"tables":{"tasks":{}}}"#)
        try put(".dsh/storages/meta.json")
        try put(".dsh/sessions/aa/ab/session.jsonl")
        try put(".dsh/attachments/one.jpg")
        try put(".dsh/skills/tools/SKILL.md")
        try put(".dsh/.credentials.yaml","DO NOT EXPORT")
        try put(".dsh/.env")
        try put(".dsh/.cache/big")
        try put(".dsh/models/large.gguf")
        try put(workspace+"/deliverables/summary.pdf")
        try put(workspace+"/src/node_modules/test/file")
        try put(workspace+"/src/.venv/runtime")
        try put(workspace+"/src/.cache/temp")
        try put(".codex/sessions/abc.jsonl")
        try put(".codex/config.toml")
        try put(".codex/.env.local")
        try put(".workbuddy/tasks/first")
        try put(".workbuddy/projects/demo/local.jsonl")
        try put(".workbuddy/auth/fixture")
        try put(".workbuddy/SECURITY/sample")
        try put("Library/Preferences/com.deepseek.dsh.plist")
        try put("Extra/project.txt")
        try fm.createDirectory(at:src.child(".dsh/empty"),withIntermediateDirectories:true)
        try fm.createSymbolicLink(atPath:src.child(".dsh/outside").path,withDestinationPath:"../../outside")
        let inputs=discover(src)+[Source(id:"extra:Extra",url:src.child("Extra"))]
        let estimate=try BackupEstimate.scan(inputs,excludingApp:app)
        try check(estimate.bytes("buddy",part:.sessions)>0,"WorkBuddy 项目日志计入会话范围")
        try check(!estimate.partial && estimate.parts("dsh")==BackupPart.allCases,"分类识别覆盖 11 类常用位置")
        try reject("取消容量估算不继续访问文件") {_=try BackupEstimate.scan(inputs,cancelled:{true})}
        let before=try DSHInventory.scan(home:src,ids:inputs.map(\.id))
        let (full,all)=try makeDelivery(inputs,home:src,parent:carry,app:app,password:pass,flavor:.environment,reviewedInventory:before,progress:noop)
        try check(all.overview.scope==nil && all.overview.inventory==before,"默认自动保留完整范围和环境清单")
        try check(estimate.bytes(in:BackupScope())==all.stats.bytes,"默认估算原始文件总量与归档一致")
        try check(!full.lastPathComponent.contains("环境迁移") && !full.lastPathComponent.contains("自定义"),"默认文件名不展示旧版备份模式")
        var scope=BackupScope()
        for part in [BackupPart.sessions,.attachments,.plugins,.runtime,.models,.cache,.tasks] {scope.set("dsh",part,enabled:false)}
        scope.set("buddy",.tasks,enabled:false)
        scope.set("buddy",.sessions,enabled:false)
        scope.set("codex",.settings,enabled:false)
        try check(scope.customized && scope.details.count==3 && scope.summary.contains("10"),"按应用独立勾选及显示取消的项目")
        try check(try JSONDecoder().decode(BackupScope.self,from:JSONEncoder().encode(scope))==scope,"范围元数据可完整往返")
        try check(!scope.limited(to:inputs.filter{$0.id.hasPrefix("extra:")}).customized,"未选择应用的旧范围不影响新备份")
        let (zip,report)=try makeDelivery(inputs,home:src,parent:carry,app:app,password:pass,flavor:.environment,reviewedInventory:before,scope:scope,progress:noop)
        let readback=try readDelivery(zip,home:target,password:pass,progress:noop)
        try check(estimate.bytes(in:scope)==report.stats.bytes && report.stats.bytes<all.stats.bytes,"自定义估算按所选内容实时计算且与打包一致")
        try check(readback==report && readback.overview.scope==scope,"加密归档回读后仍可核对范围")
        try check(!zip.lastPathComponent.contains("WorkBuddy") && zip.lastPathComponent.contains("自定义") && !report.overview.ids.contains(".workbuddy"),"整款工具无所选内容时不产生空来源或错误文件名")
        try check(try BackupItem.scan(carry).contains(where:{$0.title.hasPrefix("自定义") && $0.validHeader}),"备份库可识别新自定义包及摘要")
        guard let inventory=report.overview.inventory else {throw Failure("missing source environment")}
        try check(inventory.modules==false && inventory.packages.first?.installed==nil && inventory.packages.first?.name=="demo-plugin","省略插件后保留清单声明，不再标为已打包安装版本")
        try check(inventory.sessions==nil && inventory.tasks==nil && inventory.attachments==nil && inventory.deliverables==1,"环境清单不展示已排除类别的数量")
        let restore=RestorePlan(home:target,file:zip,report:report,tag:timestamp())
        _=try restore.run(password:pass,app:app,beforeCommit:{},progress:noop)
        func has(_ path:String) -> Bool {(try? info(target.child(path))) != nil}
        try check(has(".dsh/storages/meta.json") && !has(".dsh/storages/schedule.json") && !has(".dsh/sessions") && !has(".dsh/attachments"),"单独省略会话、任务和附件，不漏掉共享目录内其他文件")
        try check(has(profile+"package.json") && !has(profile+"node_modules") && has(".dsh/skills/tools/SKILL.md"),"保留设置与技能，不带插件安装目录")
        try check(!has(workspace+"/src") && !has(".dsh/empty") && !has(".workbuddy") && has(workspace+"/deliverables/summary.pdf"),"过滤后的空嵌套目录和空根目录不会出现")
        try check(!has(".dsh/.env") && !has(".dsh/.credentials.yaml") && !has(".dsh/outside") && !has(".codex/.env.local"),"自定义不可绕过授权与链接排除项")
        try check(!has(".codex/config.toml") && has(".codex/sessions/abc.jsonl"),"客户端之间的会话和配置范围相互独立")
        try check(try Data(contentsOf:restore.targets.last!.child("project.txt"))==Data("fixture".utf8),"附加目录单独导入，不受其他应用筛选影响")
        try reject("自定义包拒绝直接覆盖已有目录") {_=try restore.inspect(app:app)}
        let stale=root.child("Race");try mkdirPrivate(stale)
        let race=RestorePlan(home:stale,file:zip,report:report,tag:timestamp())
        try reject("提交前目标被占用时拒绝覆盖") {_=try race.run(password:pass,app:app,beforeCommit:{try put(".codex/keep","mine",home:stale)},progress:noop)}
        try check(try Data(contentsOf:stale.child(".codex/keep"))==Data("mine".utf8) && info(stale.child(".dsh"))==nil,"冲突后没有残留半套数据")
        var omit=BackupScope();omit.set("dsh",.workspace,enabled:false);omit.set("dsh",.settings,enabled:false)
        let (_,trim)=try makeDelivery(inputs,home:src,parent:carry,app:app,password:pass,flavor:.environment,scope:omit,progress:noop)
        try check(trim.overview.inventory?.workspace==false && trim.overview.inventory?.manifest==false && trim.overview.inventory?.packages.isEmpty==true,"省略工作区和设置时对应清单同步裁剪")
        try check(!trim.overview.ids.contains("Library/Preferences/com.deepseek.dsh.plist") && !trim.overview.ids.contains(workspace) && estimate.bytes(in:omit)==trim.stats.bytes,"按类别移除独立偏好文件和工作区中的所有组件")
        let modulesOnly=root.child("ModulesOnly");try mkdirPrivate(modulesOnly)
        let modulePack=carry.child("modules.aport")
        let dshOnly=inputs.filter{$0.id==".dsh"}
        let pluginReport=try pack(dshOnly,home:src,output:modulePack,password:pass,scope:omit,progress:noop)
        _=try RestorePlan(home:modulesOnly,file:modulePack,report:pluginReport,tag:timestamp()).run(password:pass,app:app,beforeCommit:{},progress:noop)
        try check(try info(modulesOnly.child(profile+"node_modules/demo-plugin/package.json")) != nil && info(modulesOnly.child(profile+"package.json"))==nil,"取消软件设置不误删共享目录中的插件文件")
        var none=BackupScope();for part in BackupPart.allCases {none.set("dsh",part,enabled:false)}
        try reject("全不选时不给用户生成无用空包") {_=try makeDelivery(inputs.filter{$0.group=="dsh"},home:src,parent:carry,app:app,password:pass,flavor:.environment,scope:none,progress:noop)}
        let (_,remaining)=try makeDelivery(inputs,home:src,parent:carry,app:app,password:pass,flavor:.environment,scope:none,progress:noop)
        try check(remaining.overview.inventory==nil && remaining.overview.flavor == .full && remaining.overview.ids.allSatisfy{clientID($0) != "dsh"},"DSH 无可备份内容时不保留多余环境清单")
        for part in BackupPart.allCases {none.set("dsh",part,enabled:true)}
        try check(none==BackupScope() && !none.customized,"恢复推荐后可再次执行默认范围备份")
        print("ALL SCOPE CHECKS PASSED")
    }
}
