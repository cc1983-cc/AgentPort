import Foundation
import SQLite3

@main struct BuddyChecks {
    static func main() {
        do {try run()} catch {print("FAILED",error);exit(1)}
    }
    static func run() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        guard root.path.hasPrefix("/private/tmp/AgentPort-Buddy."),fm.currentDirectoryPath==root.path,ProcessInfo.processInfo.environment["HOME"]==root.child("home").path else {throw Failure("fixture required")}
        let noop:ProgressSink={_ in}
        func write(_ dir:URL,_ path:String,_ text:String)throws {
            let file=dir.child(path);try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:file)
        }
        func check(_ ok:@autoclosure () throws->Bool,_ name:String)throws {guard try ok() else {throw Failure(name)};print("PASS",name)}
        func mockDB(_ url:URL)throws {
            var db:OpaquePointer?
            defer {sqlite3_close(db)}
            let sql="CREATE TABLE sessions(id TEXT PRIMARY KEY,title TEXT,custom_title TEXT,deleted_at INT); INSERT INTO sessions VALUES('demo','机读标题','自定义标题',-1),('cloud','仅云端',NULL,NULL),('gone','已删除',NULL,111);"
            guard sqlite3_open(url.path,&db)==SQLITE_OK,sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else {throw Failure("模拟索引无法创建")}
        }
        let text=[
            #"{"type":"ai-title","title":"自动摘要"}"#,
            #"{"type":"message","role":"user","timestamp":1798171200000,"content":[{"type":"input_text","text":"<system-reminder><user_query>不包含系统</user_query></system-reminder><user_query>准备周报</user_query>"},{"type":"tool_result","text":"不包含工具"}]}"#,
            #"{"type":"message","role":"assistant","timestamp":1798171200100,"content":[{"type":"output_text","text":"计划完成。"},{"type":"reasoning_text","text":"不包含推理"}]}"#,
            #"{"type":"message","role":"assistant","channel":"analysis","content":"不包含分析"}"#,
            #"{"type":"function_call_result","role":"assistant","content":"不包含工具"}"#,
            #"{"type":"reasoning","role":"assistant","content":"不包含思考"}"#,
            #"{"type":"message","role":"user","content":"<panel_tabs>不包含界面</panel_tabs>请遮盖 password=fake-value token='含 空格'"}"#,
            #"{"type":"message","role":"assistant","content":"收到<system-reminder>不包含截断内容"}"#
        ].joined(separator:"\n")
        let a=root.child("A"),b=root.child("B"),db=a.child("0/workbuddy.db"),out=root.child("Exports")
        let path="0/projects/示例/demo.jsonl"
        try mkdirPrivate(out);try write(a,path,text);try write(b,path,text+"\n"+#"{"type":"message","role":"user","content":"新增一条"}"#)
        for other in ["0/projects/示例/gone.jsonl","0/projects/示例/demo.file-rollback.ndjson","0/projects/示例/demo.meta.json","0/projects/示例/demo/subagents/a.jsonl","0/projects/示例/demo/tool-results/a.jsonl","0/sessions/13.json","0/tasks/3.json"] {try write(a,other,text)}
        try write(a,"0/projects/示例/broken.jsonl","bad")
        try write(a,"0/projects/示例/empty.jsonl",#"{"type":"function_call_result","role":"user","content":"不要导出"}"#)
        try fm.createSymbolicLink(at:a.child("0/projects/示例/link.jsonl"),withDestinationURL:a.child(path))
        try fm.createSymbolicLink(at:a.child("0/projects/展开"),withDestinationURL:a.child("0/projects/示例"))
        try mockDB(db);let original=try Data(contentsOf:db)
        let sources=[a,b].map{MergeSource(file:$0.child("fake.aport"),dir:$0,report:Report(overview:Overview(ids:[".workbuddy"],date:Date(),origin:"sample"),stats:Stats()))}
        let rows=try BuddyShelf.rows(sources:sources,progress:noop)
        try check(rows.count==1,"仅索引主会话：跳过纯云端、删除项、子代理、工具结果、链接、注册与回滚记录")
        let row=rows[0],v=row.versions[0]
        try check(row.category=="会话" && row.root==".workbuddy" && row.product=="WorkBuddy" && row.separate,"WorkBuddy 统一分类、只另存不写回")
        try check(row.conflict && row.versions.count==2 && row.versions.map(\.source)==[0,1],"两个来源同 ID 会话按版本聚合")
        try check(row.key.hasPrefix(".workbuddy/AgentPort-会话/") && !row.key.contains("demo") && v.file.within(a),"只在来源私有暂存生成独立且匿名的 JSONL")
        guard let transcript=Transcript.read(v.file),let newer=Transcript.read(row.versions[1].file) else {throw Failure("无法读取")}
        try check(transcript.title=="自定义标题" && newer.title=="自动摘要","SQLite 只读内存索引与无库 JSONL 标题回退")
        try check(transcript.messages.count==4 && newer.messages.count==5 && !transcript.dates.isEmpty,"可见消息数与毫秒时间戳")
        try check(transcript.messages.first?.text=="准备周报" && transcript.messages[1].text=="计划完成。","提取 user_query 和 output_text 正文")
        let data=try String(contentsOf:v.file)
        try check(!data.contains("不包含") && !data.contains("fake-value") && data.contains("敏感值已遮盖"),"不导出系统上下文、推理、工具结果及模拟口令")
        try check(!data.contains("空格"),"尽力遮盖带空格的引号令牌值")
        try check(try Data(contentsOf:db)==original && String(contentsOf:a.child(path))==text && info(a.child("0/workbuddy.db-shm"))==nil,"原始数据库及日志不变，不产生共享锁副本")
        let copy=try LibraryExport.run(rows,into:out,sources:sources,progress:noop)
        let exported=copy.child("来源 1/会话/WorkBuddy/"+v.file.lastPathComponent)
        try check(try String(contentsOf:exported)==data && fm.contentsOfDirectory(atPath:copy.path).count==2,"按来源单独导出通用会话文件")
        try write(a,"0/workbuddy.db-wal","not readable")
        let fallback=try BuddyShelf.rows(sources:[sources[0]],progress:noop)
        try check(fallback.contains{$0.key==row.key && $0.name=="自动摘要"},"检测到 WAL 降级为仅用 JSONL，不拼接不同时间点的索引")
        let before=try Set(fm.contentsOfDirectory(atPath:b.path))
        var cancelled=false
        do {_=try BuddyShelf.rows(sources:[sources[1]],progress:{_ in if try fm.contentsOfDirectory(atPath:b.path).count>before.count {throw Failure("取消")}})} catch {cancelled=error.localizedDescription=="取消"}
        try check(try cancelled && Set(fm.contentsOfDirectory(atPath:b.path))==before,"取消清除本次生成内容，不删除历史暂存")
        print("ALL WORKBUDDY CHECKS PASSED")
    }
}
