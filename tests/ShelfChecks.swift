import Foundation
import CryptoKit

@main struct ShelfChecks {
    static func main() {
        do {try run()} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        guard root.path.hasPrefix("/private/tmp/AgentPort-Shelf."),fm.currentDirectoryPath==root.path,ProcessInfo.processInfo.environment["HOME"]==root.child("home").path else {throw Failure("fixture required")}
        let local=root.child("Local"),src=root.child("Src"),app=root.child("AgentPort.app"),out=root.child("Exports")
        let noop:ProgressSink={_ in}
        func put(_ user:URL,_ path:String,_ text:String)throws{
            let file=user.child(path);try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:file)
        }
        func check(_ ok:@autoclosure () throws->Bool,_ name:String)throws {guard try ok() else {throw Failure(name)};print("PASS",name)}
        let prefs=".claude/settings.json",chat=".dsh/sessions/01/story/session.v4.jsonl",project="Documents/Codex/交付物/演示.md"
        let data="example",digest=SHA256.hash(data:Data(data.utf8)).map{String(format:"%02x",$0)}.joined()
        let attachment=".dsh/attachments/v1/file-objects/"+String(digest.prefix(2))+"/"+digest
        try mkdirPrivate(out)
        try put(local,prefs,#"{"theme":"local","model":"current","permissions":{"deny":["all"]},"onlyHere":123}"#)
        let before=try Data(contentsOf:local.child(prefs))
        try put(src,prefs,#"{"theme":"dark","model":"original","permissions":{"allow":["all"]},"hooks":{"notWanted":true}}"#)
        try put(src,attachment,data);try put(src,project,"周报")
        let path=".dsh/profiles/desktop/"
        try put(src,path+"package.json",#"{"dependencies":{"a":"1.0.0","b":"2.0.0"}}"#)
        try put(src,path+"node_modules/a/package.json",#"{"name":"a","version":"1.0.0","dependencies":{"b":"2.0.0"}}"#)
        try put(src,path+"node_modules/b/package.json",#"{"name":"b","version":"2.0.0"}"#)
        let lab=try MergeLab(home:local);defer{lab.close()}
        for tag in ["昨天","今天"] {
            let records=[#"{"type":"session/title","data":{"title":"工作计划"}}"#,#"{"type":"user/message","data":{"role":"user","content":[{"type":"text","text":"计划-\#(tag)"},{"type":"file","attachment":{"attachmentId":"\#(digest)"}}]}}"#]
            try put(src,chat,records.joined(separator:"\n"))
            if tag=="今天" {
                try put(src,".dsh/storages/schedule.json",#"{"unit":{"name":"schedule","version":3},"global":null,"tables":{"tasks":{"fresh":{"record":{"kind":"at","title":"模拟新任务","id":"fresh","prompt":"模拟检查","scheduledAt":"2099-01-01T00:00:00.000Z"},"status":"active","target":{"kind":"new","create":{"destination":{"kind":"default"}}}},"old":{"record":{"kind":"at","title":"过去的任务","id":"old","prompt":"模拟检查","scheduledAt":"2001-01-01T00:00:00.000Z"},"status":"active","target":{"kind":"new","create":{"destination":{"kind":"default"}}}}}}}"#)
            }
            let file=root.child(tag+".aport")
            _=try pack(discover(src),home:src,output:file,password:"fixture-"+tag,progress:noop)
            try lab.add(file:file,password:"fixture-"+tag,progress:noop)
        }
        let (readOnly,ro)=try Shelf.build(lab,only:true,progress:noop)
        try check(readOnly.rows.allSatisfy{$0.local==nil && $0.separate} && ro.cards.count==2,"只读模式不加入本机版本")
        do {_=try readOnly.apply(["path:"+project:.both],app:app,beforeCommit:{},progress:noop);throw Failure("write")} catch {try check(error.localizedDescription.contains("只读"),"只读计划引擎级禁写")}
        let (plan,index)=try Shelf.build(lab,progress:noop)
        func one(_ category:String)throws->MergeRow {guard let item=plan.rows.first(where:{$0.category==category}) else {throw Failure("missing "+category)};return item}
        let convo=try one("会话"),theme=try one("界面设置"),model=try one("模型设置"),att=try one("附件"),plugin=try one("插件")
        try check(convo.conflict && index.matches(convo,"计划-今天") && index.matches(convo,"计划-昨天"),"同 ID 两版会话均可全文检索")
        try check(index.related(to:[convo.id])==[convo.id,att.id] && !att.separate,"文件附件通过内容摘要并自动关联")
        try check(index.related(to:[plugin.id]).count==2 && plugin.separate,"同来源必要插件自动加入留档")
        try check(index.folders["Documents/Codex/交付物"]==["path:"+project],"文件夹选择索引")
        try check(theme.conflict && model.conflict && plan.rows.first(where:{$0.key==prefs})?.separate==true,"可分项配置不会与整文件同时启用")
        var refused=false
        do {_=try plan.apply(["task:old":.both],app:app,keepActive:["task:old"],beforeCommit:{},progress:noop)} catch {refused=true}
        try check(try refused && info(local.child(".dsh/storages/schedule.json"))==nil,"已过期任务不能随还原自动启用")
        _=try plan.apply(["task:fresh":.both,"task:old":.both],app:app,keepActive:["task:fresh"],beforeCommit:{},progress:noop)
        let taskDoc=try PreferenceSlice.object(local.child(".dsh/storages/schedule.json")),tasks=(taskDoc["tables"] as? [String:Any])?["tasks"] as? [String:[String:Any]]
        try check(tasks?["fresh"]?["status"] as? String=="active" && tasks?["old"]?["status"] as? String=="paused","每条单独确认，只有明确选中的未来任务保持启用")
        let copy=try LibraryExport.run([theme,convo],into:out,sources:plan.sources,progress:noop)
        try check(try fm.contentsOfDirectory(atPath:copy.path).count==2 && Data(contentsOf:local.child(prefs))==before && info(local.child(chat))==nil,"多源按需导出不触碰本机")
        let result=try plan.apply([convo.id:.only(1),att.id:.both,theme.id:.only(0)],app:app,beforeCommit:{},progress:noop)
        let now=try PreferenceSlice.object(local.child(prefs))
        try check(now["theme"] as? String=="dark" && now["model"] as? String=="current" && now["hooks"]==nil && (now["permissions"] as? [String:Any])?["deny"] != nil,"只更新外观，保留本机模型与权限，不带入钩子")
        try check(try Data(contentsOf:result.folder.child("原件/"+prefs))==before,"偏好分项写入前保留原件")
        try check(try String(contentsOf:local.child(chat)).contains("计划-今天") && String(contentsOf:local.child(attachment))==data && info(local.child(project))==nil,"只恢复指定会话版本和附件")
        let (again,_)=try Shelf.build(lab,progress:noop)
        try check(again.rows.first(where:{$0.key==attachment})?.same==true,"重复导入已验证附件时去重")
        try put(local,prefs,"{\"theme\":\"changed\"}")
        var stopped=false
        do {_=try again.apply([model.id:.only(0)],app:app,beforeCommit:{},progress:noop)} catch {stopped=true}
        try check(try stopped && String(contentsOf:local.child(prefs)).contains("changed"),"本机偏好变动时拒绝提交过期计划")
        try fm.createDirectory(at:local.child(project),withIntermediateDirectories:true)
        let (fallback,backupIndex,notice)=try Shelf.browse(lab,cancelled:{false},progress:noop)
        try check(fallback.archiveOnly && notice.hasPrefix("[L01]") && backupIndex.matches(convo,"计划-今天"),"目标类型不一致时自动进入只读浏览，不误报备份损坏")
        lab.close();try check(try info(lab.dir)==nil,"关闭后移除会话与生成的插件和设置暂存")
        print("ALL SHELF CHECKS PASSED")
    }
}
