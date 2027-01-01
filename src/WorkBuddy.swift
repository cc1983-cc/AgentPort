import Foundation
import CryptoKit
import SQLite3

// WorkBuddy stores the local transcript under projects/<project>/<id>.jsonl.
// sessions/ is a process registry, *.ndjson is a rollback journal, and nested
// subagents/ and tool-results/ are not conversations. Never replay any of them.
struct BuddyShelf {
    private typealias Object = [String:Any]
    private static let noFollow = O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY
    private static func directory(_ url:URL) -> Bool {
        let fd=open(url.path,noFollow | O_DIRECTORY)
        guard fd >= 0 else {return false}
        close(fd);return true
    }
    private static func input(_ url:URL) -> FileHandle? {
        let fd=open(url.path,noFollow)
        guard fd >= 0 else {return nil}
        var st=stat()
        guard fstat(fd,&st)==0,st.st_mode & S_IFMT==S_IFREG,st.st_nlink==1 else {close(fd);return nil}
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    private static let context = try! NSRegularExpression(pattern:#"(?is)<(system-reminder|system_prompt|teammate-message|task-notification|monitor-event|message_quote|panel_tabs|user_references|attached_files|environment_context|environment_details|tool_result|tool_call|function_call|function_call_result|thinking|think|reasoning)\b[^>]*>.*?(?:</\1\s*>|\z)"#)
    private static let sensitive = try! NSRegularExpression(pattern:#"(?i)(?:(?:\b(?:[a-z0-9_-]*api[_-]?key|[a-z0-9_-]*token|authorization|password|client[_-]?secret|cookie|secret[_-]?key)|密码|密钥|令牌)["']?\s*[:：=]\s*(?:bearer\s+)?(?:"[^"\r\n]*"?|'[^'\r\n]*'?|[^\s"',;}{]+)|\bbearer\s+[a-z0-9._~+/-]{6,}=*|\bsk-[a-z0-9_-]{10,}|-----BEGIN [^\r\n]*PRIVATE KEY-----[\s\S]*?(?:-----END [^\r\n]*PRIVATE KEY-----|\z))"#)
    private static func visible(_ value:String,user:Bool=false) -> String {
        var text=context.stringByReplacingMatches(in:value,range:NSRange(value.startIndex...,in:value),withTemplate:"")
        if user,let start=text.range(of:"<user_query>",options:.caseInsensitive) {
            let tail=text[start.upperBound...]
            guard let end=tail.range(of:"</user_query>",options:.caseInsensitive) else {return ""}
            text=String(tail[..<end.lowerBound])
        }
        text=sensitive.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:"[敏感值已遮盖]")
        return text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private struct Index {
        var custom="", title="", deleted=false
    }
    // Only read the authenticated, private extraction. SQLite never opens an
    // archive path or creates sidecars: deserialize a bounded, non-WAL snapshot
    // into a private read-only buffer. On failure fall back to JSONL alone.
    private static func catalog(_ root:URL, ids:Set<String>,tick:() throws -> Void) throws -> [String:Index] {
        let file=root.child("workbuddy.db")
        guard !ids.isEmpty, let handle=input(file) else {return [:]}
        defer {try? handle.close()}
        var st=stat()
        guard fstat(handle.fileDescriptor,&st)==0,(100...64<<20).contains(st.st_size),
              (try? info(root.child("workbuddy.db-wal"))) == nil,
              (try? info(root.child("workbuddy.db-journal"))) == nil,
              let mem=sqlite3_malloc64(UInt64(st.st_size)) else {return [:]}
        defer {sqlite3_free(mem)}
        var offset=0
        while offset<Int(st.st_size) {
            try tick()
            let n=read(handle.fileDescriptor,mem.advanced(by:offset),min(1<<20,Int(st.st_size)-offset))
            guard n>0 else {return [:]};offset+=n
        }
        let raw=mem.assumingMemoryBound(to:UInt8.self)
        guard Data(bytes:raw,count:16)==Data("SQLite format 3\0".utf8),raw[18]==1,raw[19]==1 else {return [:]}
        var db:OpaquePointer?
        defer {sqlite3_close(db)}
        guard sqlite3_open(":memory:",&db)==SQLITE_OK,
              sqlite3_deserialize(db,"main",raw,st.st_size,st.st_size,UInt32(SQLITE_DESERIALIZE_READONLY))==SQLITE_OK,
              sqlite3_exec(db,"PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY;",nil,nil,nil)==SQLITE_OK else {return [:]}
        sqlite3_limit(db,SQLITE_LIMIT_LENGTH,1<<20)
        sqlite3_limit(db,SQLITE_LIMIT_COLUMN,256)
        var budget=5000
        return try withUnsafeMutablePointer(to:&budget) { pointer in
            sqlite3_progress_handler(db,1000,{opaque in
                guard let remaining=opaque?.assumingMemoryBound(to:Int.self) else {return 1}
                remaining.pointee-=1;return remaining.pointee>0 ? 0:1
            },pointer)
            defer {sqlite3_progress_handler(db,0,nil,nil)}
            var statement:OpaquePointer?
            defer {sqlite3_finalize(statement)}
            guard sqlite3_prepare_v2(db,"PRAGMA main.table_list('sessions')",-1,&statement,nil)==SQLITE_OK,
                  sqlite3_step(statement)==SQLITE_ROW,let kind=sqlite3_column_text(statement,2),String(cString:kind)=="table" else {return [:]}
            sqlite3_finalize(statement);statement=nil
            sqlite3_set_authorizer(db,{ _,action,table,column,_,context in
                if action==SQLITE_SELECT && context==nil {return SQLITE_OK}
                guard action==SQLITE_READ,context==nil,let table,let column,String(cString:table)=="sessions",
                      ["id","title","custom_title","deleted_at"].contains(String(cString:column)) else {return SQLITE_DENY}
                return SQLITE_OK
            },nil)
            let sql="SELECT id,title,custom_title,deleted_at FROM main.sessions NOT INDEXED LIMIT 50000"
            guard sqlite3_prepare_v2(db,sql,-1,&statement,nil)==SQLITE_OK,sqlite3_stmt_readonly(statement) != 0 else {return [:]}
            func field(_ i:Int32)->String {
                guard let utf=sqlite3_column_text(statement,i),sqlite3_column_bytes(statement,i)<=1024 else {return ""}
                return String(cString:utf)
            }
            var result=[String:Index]()
            while sqlite3_step(statement)==SQLITE_ROW {
                try tick();let id=field(0)
                guard ids.contains(id) else {continue}
                result[id]=Index(custom:visible(field(2)),title:visible(field(1)),deleted:sqlite3_column_int64(statement,3)>0)
            }
            return result
        }
    }

    // A projection, not a rewritten client transcript. Copy no provider fields,
    // actions, hidden reasoning, payloads or identifiers to this new file.
    private struct Projection {
        var lines=Data(),count=0,custom="",title="",partial=false
        mutating func append(_ raw:Data) throws {
            guard !raw.isEmpty else {return}
            guard let item=(try? JSONSerialization.jsonObject(with:raw)) as? Object else {partial=true;return}
            let kind=item["type"] as? String
            guard item["isMeta"] as? Bool != true,item["isSidechain"] as? Bool != true,item["hidden"] as? Bool != true else {return}
            if kind=="custom-title" || kind=="ai-title" {
                if let text=(item["customTitle"] ?? item["aiTitle"] ?? item["title"]) as? String,text.utf8.count<4096 {
                    if kind=="custom-title" {custom=visible(text)} else {title=visible(text)}
                }
                return
            }
            guard kind=="message",let role=item["role"] as? String,["user","assistant"].contains(role),
                  ["","final"].contains(item["channel"] as? String ?? "") else {return}
            let user=role=="user"
            var content=item["content"] as? String ?? ""
            if let blocks=item["content"] as? [Any] {
                content=blocks.compactMap{ block -> String? in
                    guard let b=block as? Object,let type=b["type"] as? String,type=="text" || type==(user ? "input_text":"output_text"),
                          b["hidden"] as? Bool != true,b["channel"] as? String != "analysis" else {return nil}
                    return b["text"] as? String
                }.joined(separator:"\n")
            }
            guard !content.isEmpty else {return}
            let text=visible(content,user:user)
            guard !text.isEmpty else {return}
            var message:Object=["type":"message","role":role,"content":text]
            if let n=item["timestamp"] as? NSNumber,n.doubleValue>0,n.doubleValue<32503680000000 {message["timestamp"]=n}
            else if let t=item["timestamp"] as? String,t.utf8.count<48,t.range(of:#"^[\d:.+TZ-]+$"#,options:.regularExpression) != nil {message["timestamp"]=t}
            let bytes=try JSONSerialization.data(withJSONObject:message,options:[.sortedKeys,.withoutEscapingSlashes])
            guard lines.count+bytes.count<16<<20,bytes.count<8<<20,count<50000 else {partial=true;return}
            lines.append(bytes);lines.append(10);count+=1
        }
    }
    private static func project(_ url:URL,_ tick:() throws -> Void) throws -> Projection? {
        guard let handle=input(url) else {return nil}
        defer {try? handle.close()}
        var bytes=0,buffer=Data(),skip=false,value=Projection()
        while let chunk=try handle.read(upToCount:65536),!chunk.isEmpty {
            try tick();bytes+=chunk.count
            if bytes>128<<20 || value.count>=50000 {value.partial=true;break}
            var start=chunk.startIndex
            while start<chunk.endIndex {
                let end=chunk[start...].firstIndex(of:10) ?? chunk.endIndex
                if !skip {
                    if buffer.count+end-start>8<<20 {skip=true;value.partial=true}
                    else {buffer.append(chunk[start..<end])}
                }
                if end<chunk.endIndex {
                    if !skip {try autoreleasepool {try value.append(buffer)}}
                    buffer.removeAll(keepingCapacity:true);skip=false
                }
                start=end+1
            }
        }
        if !skip && !buffer.isEmpty && bytes<=128<<20 {try value.append(buffer)}
        return value.count>0 ? value:nil
    }

    static func rows(sources:[MergeSource],progress:ProgressSink) throws -> [MergeRow] {
        var created=[URL](),result=[String:MergeRow](),done=false
        defer {if !done {for path in created where path.lastPathComponent.hasPrefix("lib-buddy-") {try? fm.removeItem(at:path)}}}
        for (src,source) in sources.enumerated() {
            guard let index=source.report.overview.ids.firstIndex(of:".workbuddy") else {continue}
            let root=source.dir.child(String(index)),projects=root.child("projects")
            guard directory(projects),let children=try? fm.contentsOfDirectory(atPath:projects.path) else {continue}
            var files=[URL](),number=0
            func tick() throws {
                let ratio=Double(number)/Double(max(1,files.count))
                try progress(TransferUpdate(.scan,"读取 WorkBuddy 本地会话",Stats(files:number),nil,(Double(src)+ratio)/Double(sources.count)))
            }
            for name in children.sorted() where safeName(name) && !name.hasPrefix(".") && !["subagents","tool-results"].contains(name.lowercased()) && files.count<50000 {
                try tick();let dir=projects.child(name)
                guard directory(dir),let entries=try? fm.contentsOfDirectory(atPath:dir.path) else {continue}
                for leaf in entries.sorted() where files.count<50000 && leaf.range(of:#"\A[A-Za-z0-9_-]{1,128}\.jsonl\z"#,options:.regularExpression) != nil {
                    files.append(dir.child(leaf))
                }
            }
            guard !files.isEmpty else {continue}
            let ids=Set(files.map{$0.deletingPathExtension().lastPathComponent})
            let titles=try catalog(root,ids:ids,tick:tick)
            let dir=source.dir.child("lib-buddy-"+UUID().uuidString)
            try mkdirPrivate(dir);created.append(dir)
            var seen=Set<String>()
            for file in files {
                defer {number+=1}
                try tick()
                let id=file.deletingPathExtension().lastPathComponent,meta=titles[id] ?? Index()
                guard !meta.deleted,let value=try project(file,tick) else {continue}
                let identity=seen.insert(id).inserted ? id:file.deletingLastPathComponent().lastPathComponent+"/"+id
                let leaf=SHA256.hash(data:Data(identity.utf8)).map{String(format:"%02x",$0)}.joined()+".jsonl"
                let projection=dir.child(leaf),key=".workbuddy/AgentPort-会话/"+leaf
                let label=[meta.custom,value.custom,meta.title,value.title].first{!$0.isEmpty} ?? ""
                let title=String(label.prefix(120))
                let output=try createFile(projection)
                do {
                    if !title.isEmpty {
                        try output.write(contentsOf:JSONSerialization.data(withJSONObject:["type":"session/title","data":["title":title]] as Object,options:[.sortedKeys,.withoutEscapingSlashes]))
                        try output.write(contentsOf:Data([10]))
                    }
                    try output.write(contentsOf:value.lines);try output.close()
                } catch {try? output.close();throw error}
                var v=try variant(src,projection,tick)
                v.guidance=(value.partial ? "日志部分内容不可读或已超限，仅展示可识别部分。":"")+"WorkBuddy 本地会话，仅提取用户与助手可见文字供查阅和导出，不覆盖共享数据库。云端独有的正文请在原客户端查看。"
                var row=result[key] ?? MergeRow(key:key,root:".workbuddy",category:"会话",name:title.isEmpty ? "WorkBuddy 本地会话":title,separate:true)
                row.versions.append(v);result[key]=row
            }
            try tick()
        }
        done=true
        return result.values.sorted {($0.name,$0.key)<($1.name,$1.key)}
    }
}
