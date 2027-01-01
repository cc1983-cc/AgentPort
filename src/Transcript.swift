import Foundation

#if PORT_ZSTD
@_silgen_name("port_zstd_open") private func portOpen() -> OpaquePointer?
@_silgen_name("port_zstd_close") private func portClose(_ s:OpaquePointer)
@_silgen_name("port_zstd_decode") private func portDecode(_ s:OpaquePointer,_ source:UnsafeRawPointer,_ size:Int,_ position:UnsafeMutablePointer<Int>,_ target:UnsafeMutableRawPointer,_ capacity:Int,_ written:UnsafeMutablePointer<Int>) -> Int32
#endif

// Read only the visible message surface. This is a preview, not session replay:
// no source events are modified, no subprocess, plugin or attachment is opened.
struct Transcript {
    let title:String, messages:[Line], dates:String, warning:String?, attachments:[String]
    struct Line { let role:String, text:String, time:String }

    static func read(_ file:URL) -> Transcript? {
        guard file.isFileURL, !file.path.utf8.contains(0) else { return nil }
        let flags=O_RDONLY|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW_ANY
        let fd=open(file.path,flags)
        guard fd>=0 else {return nil};defer {close(fd)}
        var statbuf=stat();guard fstat(fd,&statbuf)==0 else {return nil}
        let reader=ConversationReader()
        if statbuf.st_mode & S_IFMT == S_IFDIR {
            // Highest canonical numeric generation wins, never concatenate
            // earlier migrations or silently fall back to stale conversations.
            let copy=dup(fd);guard copy>=0 else {return nil}
            guard let stream=fdopendir(copy) else {close(copy);return nil}
            defer {closedir(stream)}
            var best = -1, count=0, name=""
            while true {
                errno=0
                guard let item=readdir(stream) else {if errno != 0 {return nil}; break}
                count+=1
                if count>10000 {return reader.result("会话目录项目过多，未读取正文。")}
                guard let leaf=withUnsafeBytes(of:&item.pointee.d_name,{String(bytes:$0.prefix(Int(item.pointee.d_namlen)),encoding:.utf8)}) else {continue}
                let base=leaf.hasSuffix(".zstd") ? String(leaf.dropLast(5)):leaf
                guard base.hasPrefix("session"),base.hasSuffix(".jsonl") else {continue}
                let stem=base.dropLast(6)
                let version:Int
                if stem=="session" {version=0}
                else if stem.hasPrefix("session.v"), let n=Int(stem.dropFirst(9)),n>0,stem=="session.v\(n)" {version=n}
                else {continue}
                if version==best {reader.notice("存在同版本的两种日志，仅展示其中一种。")}
                if version>best || (version==best && leaf<name) {name=leaf;best=version}
            }
            guard best>=0 else {return nil}
            if best>4 {reader.notice("会话格式较新，仅展示可识别的消息。")}
            let log=openat(fd,name,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
            guard log>=0 else {return reader.result("会话文件不可读或为链接。")};defer {close(log)}
            return reader.load(log,compressed:name.hasSuffix(".zstd"))
        }
        let name=file.lastPathComponent.lowercased()
        guard statbuf.st_mode & S_IFMT == S_IFREG, name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zstd") else {return nil}
        return reader.load(fd,compressed:name.hasSuffix(".zstd"))
    }
}

private final class ConversationReader {
    typealias Dict=[String:Any]
    // Limit both storage and expansion; stop retaining text well before the
    // decoded byte cap. A single huge row must not hide later small messages.
    private let fileLimit=128<<20, rowLimit=8<<20, textLimit=16<<20
    private var lines=[Transcript.Line](),codexFallback=[Transcript.Line]()
    private var codexSurface=false, title="", warnings=[String](), ids=[String](), seen=Set<String>()
    private var partial=Data(), skipRow=false, decoded=0, visible=0, rowCount=0
    private var stop=false
    private let formatter:DateFormatter = {
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd HH:mm";return f
    }()
    private lazy var iso=ISO8601DateFormatter()
    private lazy var precise:ISO8601DateFormatter={let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds];return f}()
    private static let objectPath=try! NSRegularExpression(pattern:#"(?:^|/)attachments/v1/(?:file-)?objects/([0-9a-fA-F]{2})/([0-9a-fA-F]{64})(?![a-zA-Z0-9._-])"#)
    // Best effort only: ordinary conversations can contain personal data.
    private static let secret=try! NSRegularExpression(pattern:#"(?i)(?:\b(?:[a-z0-9_-]*api[_-]?key|access[_-]?token|authorization|password|client[_-]?secret|refresh[_-]?token)[\"']?\s*[:=]\s*(?:bearer\s+)?[\"']?[^\s\"',;}{]+|\bbearer\s+[a-z0-9._~+/-]{8,}=*|\bsk-[a-z0-9_-]{12,}|-----BEGIN [^\r\n]*PRIVATE KEY-----[\s\S]*?(?:-----END [^\r\n]*PRIVATE KEY-----|\z))"#)
    private func masked(_ input:String) -> String {
        Self.secret.stringByReplacingMatches(in:input,range:NSRange(input.startIndex...,in:input),withTemplate:"[敏感值已遮盖]")
    }
    func notice(_ text:String) {if !warnings.contains(text) {warnings.append(text)}}
    func result(_ extra:String?=nil) -> Transcript {
        if let extra {notice(extra)}
        if !codexSurface && lines.isEmpty {lines=codexFallback}
        if lines.isEmpty && warnings.isEmpty {notice("未识别到可显示的用户或助手正文。")}
        let dates=lines.lazy.map(\.time).filter{!$0.isEmpty}
        let first=dates.first ?? "",last=dates.last ?? ""
        let fallback=lines.first(where:{$0.role=="user"})?.text ?? lines.first?.text ?? "未命名会话"
        let label=String((title.isEmpty ? fallback:title).prefix(120)).split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        return Transcript(title:label,messages:lines,dates:first==last ? first:first+" – "+last,warning:warnings.isEmpty ? nil:warnings.joined(separator:" "),attachments:ids)
    }
    func load(_ fd:Int32,compressed:Bool) -> Transcript {
        var st=stat();guard fstat(fd,&st)==0,st.st_mode & S_IFMT==S_IFREG else {return result("不是普通会话日志。")}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:false)
        var size=0
        #if PORT_ZSTD
        let decoder=compressed ? portOpen():nil
        if compressed && decoder==nil {return result("无法创建解码器。")}
        defer {if let decoder {portClose(decoder)}}
        var status:Int32=1,buffer=[UInt8](repeating:0,count:1<<17)
        #else
        if compressed {return result("此构建不支持 Zstandard 压缩会话。")}
        #endif
        do {
            while !stop,let data=try handle.read(upToCount:65536),!data.isEmpty {
                size+=data.count
                if size>fileLimit {notice("原日志超过 128 MiB，仅显示前段。 ");break}
                #if PORT_ZSTD
                if let decoder {
                    var used=0
                    while !stop && used<data.count {
                        var made=0
                        let prior=used
                        status=data.withUnsafeBytes { src in buffer.withUnsafeMutableBytes { dst in
                            portDecode(decoder,src.baseAddress!,src.count,&used,dst.baseAddress!,dst.count,&made)
                        }}
                        guard status>=0,used != prior || made>0 else {return result("会话压缩帧损坏、超限或无法解码，内容可能不完整。")}
                        if made>0 {feed(Data(buffer.prefix(made)))}
                    }
                    continue
                }
                #endif
                feed(data)
            }
        } catch {return result("读取会话中断，仅显示已读取的消息。")}
        #if PORT_ZSTD
        if compressed && !stop && status != 0 {return result("会话压缩帧不完整，仅显示已读取的消息。")}
        #endif
        if !stop && !skipRow && !partial.isEmpty {parse(partial)}
        return result()
    }
    private func feed(_ data:Data) {
        decoded+=data.count
        guard decoded<=fileLimit else {notice("解压后超过 128 MiB，仅显示前段。");stop=true;return}
        var start=data.startIndex
        while start<data.endIndex && !stop {
            let end=data[start...].firstIndex(of:10) ?? data.endIndex
            if !skipRow {
                if partial.count+end-start>rowLimit {partial.removeAll();skipRow=true;notice("跳过大于 8 MiB 的单条记录。")}
                else {partial.append(data[start..<end])}
            }
            if end != data.endIndex {
                if !skipRow && !partial.isEmpty {autoreleasepool{parse(partial)}}
                partial.removeAll(keepingCapacity:true);skipRow=false
            }
            start=end+1
        }
    }
    private func date(_ stamp:Any?) -> String {
        var value:Date?
        if let n=stamp as? NSNumber,n.doubleValue>0,n.doubleValue<32503680000000 {
            value=Date(timeIntervalSince1970:n.doubleValue/(n.doubleValue>1e11 ? 1000:1))
        } else if let s=stamp as? String, s.utf8.count<=64 {value=precise.date(from:s) ?? iso.date(from:s)}
        return value.map{formatter.string(from:$0)} ?? ""
    }
    private func attachment(_ raw:String) {
        guard raw.utf8.count<=71 else {return}
        let hex=raw.hasPrefix("sha256:") ? String(raw.dropFirst(7)):raw
        guard hex.utf8.count==64,hex.allSatisfy(\.isHexDigit),hex.utf8.allSatisfy({$0<128}) else {return}
        guard ids.count<4096 else {notice("仅记录前 4096 个附件引用。");return}
        if seen.insert(hex.lowercased()).inserted {ids.append(hex.lowercased())}
    }
    private func content(_ raw:Any?) -> String {
        if let text=raw as? String {return text}
        guard let parts=raw as? [Any] else {return ""}
        var text=[String]()
        for part in parts {
            guard let b=part as? Dict,let kind=b["type"] as? String else {continue}
            switch kind {
            case "text","input_text","output_text":if let s=b["text"] as? String {text.append(s)}
            case "file","image","input_image","input_file":
                let ref=(b["attachment"] as? Dict) ?? b
                if let raw=ref["attachmentId"] as? String {attachment(raw)}
                text.append(kind.contains("image") ? "[图片]":"[附件]")
            default:break
            }
        }
        return text.joined(separator:"\n")
    }
    private func parse(_ raw:Data) {
        rowCount+=1
        guard rowCount<=400_000 else {notice("日志记录过多，仅展示前段。");stop=true;return}
        guard let o=(try? JSONSerialization.jsonObject(with:raw)) as? Dict else {notice("跳过无法解析的记录，内容可能不完整。");return}
        let kind=o["type"] as? String ?? "", payload=o["payload"] as? Dict ?? [:], data=o["data"] as? Dict ?? [:]
        var message:Dict,role:String,fallback=false
        switch kind {
        case "session/title": title=masked(data["title"] as? String ?? "");return
        case "custom-title": title=masked(o["customTitle"] as? String ?? "");return
        case "user/message","assistant/message":
            role=kind=="user/message" ? "user":"assistant"
            message=data["message"] as? Dict ?? data
        case "response_item":
            guard payload["type"] as? String=="message",let r=payload["role"] as? String else {return}
            role=r;message=payload
        case "event_msg":
            guard let t=payload["type"] as? String,t=="user_message" || t=="agent_message",let value=payload["message"] as? String else {return}
            role=t=="user_message" ? "user":"assistant";message=["content":value];fallback=true
        case "user","assistant":
            guard o["isMeta"] as? Bool != true,o["isSidechain"] as? Bool != true else {return}
            role=kind;message=o["message"] as? Dict ?? o
        case "message","":
            message=o["message"] as? Dict ?? o
            guard let r=message["role"] as? String else {return};role=r
        default:return
        }
        guard role=="user" || role=="assistant",(message["role"] as? String ?? role)==role,
              message["channel"] as? String != "analysis",o["channel"] as? String != "analysis" else {return}
        if let source=message["source"] as? Dict, let producer=source["kind"] as? String,
           producer != (role=="user" ? "user":"model") {return}
        let text=content(message["content"])
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        if role=="user" && ["<environment_context>","<system-reminder>","<permissions instructions>","# AGENTS.md instructions for ","<local-command-caveat>"].contains(where:text.hasPrefix) {return}
        if kind=="response_item" {codexSurface=true}
        visible+=text.utf8.count
        guard visible<=textLimit, lines.count+codexFallback.count<50_000 else {notice("正文超过 16 MiB 或 5 万条，仅显示前段。");stop=true;return}
        if text.contains("attachments/v1/") {
            Self.objectPath.enumerateMatches(in:text,range:NSRange(text.startIndex...,in:text)) { [self] match,_,done in
                guard let match,let folder=Range(match.range(at:1),in:text),let hash=Range(match.range(at:2),in:text),text[hash].lowercased().hasPrefix(text[folder].lowercased()) else {return}
                attachment(String(text[hash]));if ids.count>=4096 {done.pointee=true}
            }
        }
        let line=Transcript.Line(role:role,text:masked(text),time:date(o["time"] ?? o["timestamp"] ?? message["timestamp"]))
        if fallback {codexFallback.append(line)} else {lines.append(line)}
    }
}
