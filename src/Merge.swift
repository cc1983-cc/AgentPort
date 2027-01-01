import Foundation
import CryptoKit

// A source is a successfully authenticated, private extraction, not an active profile.
struct MergeSource {
    let file:URL, dir:URL, report:Report
}
enum MergeChoice: Hashable { case skip, both, only(Int) }
func sourceName(_ i:Int) -> String { i < 0 ? "本机" : "来源 \(i+1)" }
private let schedulePath = ".dsh/storages/schedule.json"
private typealias Object = [String:Any]
private typealias Tasks = [String:Object]
private func canonical(_ o:Any) throws -> Data { try JSONSerialization.data(withJSONObject:o,options:[.sortedKeys,.withoutEscapingSlashes]) }
private func hashText(_ data:Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
private func schedule(_ url:URL) throws -> Tasks {
    guard let st = try info(url), st.st_mode & S_IFMT == S_IFREG, st.st_size < 64*1024*1024,
          let o = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Object,
          o.count == 3, let unit = o["unit"] as? Object, unit.count == 2, unit["name"] as? String == "schedule", unit["version"] as? Int == 3,
          o["global"] is NSNull, let tables = o["tables"] as? Object, tables.count == 1,
          let tasks = tables["tasks"] as? Tasks else { throw Failure("不是可合并的 DSH 第三版任务表。") }
    for (id,item) in tasks {
        guard !id.isEmpty, id.trimmingCharacters(in:.whitespacesAndNewlines) == id,
              let record = item["record"] as? Object, record["id"] as? String == id,
              let title = record["title"] as? String, !title.isEmpty, title.count <= 120,
              let prompt = record["prompt"] as? String, !prompt.isEmpty,
              record["scheduledAt"] is String,
              ["after","at","every","daily","weekly","cron","rrule"].contains(record["kind"] as? String ?? "")
        else { throw Failure("任务字段不完整。") }
    }
    return tasks
}
private func importedTask(_ input:Object,_ id:String) -> Object {
    var item = input, record = item["record"] as! Object
    record["id"] = id; item["record"] = record
    item["status"] = ["ended","inactive"].contains(item["status"] as? String ?? "") ? "ended" : "paused"
    item.removeValue(forKey:"pendingDelivery")
    return item
}
struct MergeVariant {
    let source:Int, file:URL, digest:String, bytes:Int64, detail:String
    fileprivate var task:Object? = nil
    var associatedKeys:[String] = []
    var guidance:String? = nil
    var taskData:Data? {
        guard let task, let id=(task["record"] as? Object)?["id"] as? String else { return nil }
        return try? canonical(importedTask(task,id))
    }
    var taskText:String? { (task?["record"] as? Object)?["prompt"] as? String }
    var taskDate:Date? {
        guard let raw=(task?["record"] as? Object)?["scheduledAt"] as? String else {return nil}
        let iso=ISO8601DateFormatter();iso.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        return iso.date(from:raw) ?? ISO8601DateFormatter().date(from:raw)
    }
    // Only allow explicit opt-in for a fresh future task, with no inherited
    // session, workspace, reservation, or duplicated destination.
    var canKeepActive:Bool {
        guard let task,(task["status"] as? String)=="active",task["pendingDelivery"]==nil,
              let target=task["target"] as? Object,target["kind"] as? String=="new",
              let create=target["create"] as? Object,create.count==1,
              let destination=create["destination"] as? Object,destination.count==1,
              destination["kind"] as? String=="default",let date=taskDate,date.timeIntervalSinceNow>300 else {return false}
        return true
    }
    var excerpt:String? {
        guard ["md","txt","csv","rst","swift","py","js","ts","jsonl"].contains(file.pathExtension.lowercased()),
              let st = try? info(file), st.st_mode & S_IFMT == S_IFREG,
              let handle=try? FileHandle(forReadingFrom:file) else { return nil }
        defer { try? handle.close() }
        guard let bytes=try? handle.read(upToCount:4096), !bytes.contains(0) else { return nil }
        let text=String(decoding:bytes,as:UTF8.self)
        return String(text.prefix(320))+(text.count > 320 || st.st_size > 4096 ? "…" : "")
    }
}
struct MergeRow:Identifiable {
    let key:String, root:String, category:String, name:String, separate:Bool
    var taskID:String? = nil
    var versions:[MergeVariant] = []
    var fragment:PreferenceSlice? = nil
    var id:String { taskID.map { "task:"+$0 } ?? "path:"+key }
    var product:String { products.first(where:{ $0.id == clientID(root) })?.name ?? String(root.dropFirst(6)) }
    var unique:[MergeVariant] {
        var seen = Set<String>()
        return versions.filter { seen.insert($0.digest).inserted }
    }
    var duplicates:Int { versions.count - unique.count }
    var conflict:Bool { unique.count > 1 }
    var local:MergeVariant? { versions.first { $0.source < 0 } }
    var same:Bool { !conflict && local != nil }
    var label:String { same ? "本机已有" : conflict ? "有冲突" : duplicates > 0 ? "自动去重" : separate ? "单独导出" : "可新增" }
    func picked(_ choice:MergeChoice) -> [MergeVariant] {
        switch choice {
        case .skip: return []
        case .both: return unique
        case .only(let i): return versions.filter { $0.source == i }
        }
    }
    func changes(_ choice:MergeChoice) -> Bool {
        picked(choice).contains { $0.source >= 0 && $0.digest != local?.digest }
    }
    func outcome(_ choice:MergeChoice) -> String {
        guard changes(choice) else { return local == nil ? "跳过" : "保留本机" }
        if choice == .both && conflict {
            if taskID != nil { return "保留全部 · 新增副本 ID" }
            return separate ? "分来源另存" : (local == nil ? "首来源写入，其余另存" : "保留本机，其他另存")
        }
        if separate { return "另存到结果目录" }
        let source = picked(choice).first.map { sourceName($0.source) } ?? ""
        return local == nil ? "新增 · "+source : "替换为"+source
    }
}
struct MergeResult { let folder:URL, count:Int, saved:Int, replaced:Int }
private let changedSinceScan = Failure("本机或暂存内容已变化，请返回来源页重新分析。未提交本次合并。")
private func cleanName(_ name:String) -> Bool {
    safeName(name) && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) }
}
// Walk components explicitly: never follow a parent link into an unrelated location.
private func checked(_ base:URL,_ key:String,create:Bool = false) throws -> URL {
    let pieces = key.components(separatedBy:"/")
    guard !pieces.isEmpty, pieces.allSatisfy(cleanName) else { throw Failure("有不安全的目标名称，已停止。") }
    var p = base
    for part in pieces.dropLast() {
        p = p.child(part)
        if let st = try info(p) {
            guard st.st_mode & S_IFMT == S_IFDIR else { throw Failure("上层位置是链接或文件，不能写入：\(p.path)") }
        } else if create { try mkdirPrivate(p) }
    }
    return p.child(pieces.last!)
}
private func fingerprint(_ url:URL,_ tick:() throws -> Void) throws -> (String,Int64) {
    var sha = SHA256(), bytes:Int64 = 0
    func visit(_ u:URL,_ depth:Int) throws {
        try tick()
        guard depth < 256, let st = try info(u) else { throw changedSinceScan }
        switch st.st_mode & S_IFMT {
        case S_IFDIR:
            sha.update(data:Data("D".utf8))
            for child in try fm.contentsOfDirectory(atPath:u.path).sorted() {
                guard cleanName(child) else { throw Failure("名称不安全，不能合并。") }
                sha.update(data:Data("\(child.utf8.count):\(child)".utf8)); try visit(u.child(child),depth+1)
            }
            sha.update(data:Data(";".utf8))
        case S_IFREG:
            sha.update(data:Data("F\(st.st_size):".utf8))
            let h = try FileHandle(forReadingFrom:u); defer { try? h.close() }
            while let d = try h.read(upToCount:1<<20), !d.isEmpty { sha.update(data:d); bytes += Int64(d.count); try tick() }
        default: throw Failure("合并不跟随符号链接或特殊文件：\(u.lastPathComponent)")
        }
    }
    try visit(url,0)
    return (sha.finalize().map { String(format:"%02x",$0) }.joined(),bytes)
}
func variant(_ src:Int,_ url:URL,_ tick:() throws -> Void) throws -> MergeVariant {
    let (hash,size) = try fingerprint(url,tick)
    let st = try info(url)
    let date = Date(timeIntervalSince1970:Double(st?.st_mtimespec.tv_sec ?? 0))
    return MergeVariant(source:src,file:url,digest:hash,bytes:size,detail:ByteCountFormatter.string(fromByteCount:size,countStyle:.file)+" · "+date.formatted(date:.abbreviated,time:.shortened))
}
private func taskVersion(_ source:Int,_ url:URL,_ item:Object,_ id:String) throws -> MergeVariant {
    let rec = item["record"] as! Object
    let data = try canonical(importedTask(item,id))
    let kinds=["after":"延时一次","at":"指定时间","every":"按间隔重复","daily":"每天","weekly":"每周","cron":"自定义周期","rrule":"自定义周期"]
    let raw=rec["scheduledAt"] as? String ?? ""
    let iso=ISO8601DateFormatter();iso.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    let when=(iso.date(from:raw) ?? ISO8601DateFormatter().date(from:raw))?.formatted(date:.abbreviated,time:.shortened) ?? raw
    let state=["paused":"已暂停","ended":"已结束","inactive":"已结束","active":"原机启用"][item["status"] as? String ?? "active"] ?? "状态未知"
    let detail = [kinds[rec["kind"] as? String ?? ""] ?? "任务",when,state].joined(separator:" · ")
    return MergeVariant(source:source,file:url,digest:hashText(data),bytes:Int64(data.count),detail:detail,task:item)
}
// Enqueue only on the main thread. Serial ordering ensures that retiring an
// individual source never races deletion of its enclosing library directory.
enum DeferredCleanup {
    private static let queue=DispatchQueue(label:"local.agentport.retire",qos:.utility)
    private static var active=0
    private static var waiters=[()->Void]()
    static var pending:Bool {active>0}
    static var onFailure:((String)->Void)?
    static func whenIdle(_ done:@escaping ()->Void) {if pending {waiters.append(done)} else {done()}}
    static func enqueue(_ path:URL?,retaining state:Any?=nil) {
        precondition(Thread.isMainThread)
        active+=1
        queue.async {
            let problem:String?=autoreleasepool {
                withExtendedLifetime(state) {
                    guard let path else {return nil}
                    do {try fm.removeItem(at:path);return nil}
                    catch {return "未能清除解密暂存，请手动检查：\n"+path.path+"\n"+error.localizedDescription}
                }
            }
            DispatchQueue.main.async {
                if let problem {onFailure?(problem)}
                active-=1
                if active==0 {let ready=waiters;waiters=[];for done in ready {done()}}
            }
        }
    }
}
final class MergeLab {
    let home:URL, dir:URL
    private(set) var sources:[MergeSource] = []
    private var serial=0
    private var closed = false
    init(home:URL) throws {
        self.home = home; dir = home.child(".ap-m-"+UUID().uuidString.prefix(8))
        try mkdirPrivate(dir)
    }
    func close() { if !closed { closed = true; try? fm.removeItem(at:dir) } }
    func retire(retaining state:Any?=nil) {
        guard !closed else {return};closed=true
        DeferredCleanup.enqueue(dir,retaining:state)
    }
    func retireSource(_ i:Int) {DeferredCleanup.enqueue(sources.remove(at:i).dir)}
    deinit { close() }
    func remove(_ i:Int) { let old = sources.remove(at:i); try? fm.removeItem(at:old.dir) }
    func add(file:URL,password:String,progress:ProgressSink) throws {
        guard !closed, !sources.contains(where:{ $0.file.resolvingSymlinksInPath() == file.resolvingSymlinksInPath() }) else { throw Failure("已添加这个备份，请选择另一个来源。") }
        serial+=1
        let tmp = dir.child(String(serial,radix:36)); try mkdirPrivate(tmp)
        do {
            let report = try readDelivery(file,home:home,password:password,staging:tmp,progress:progress)
            try progress(TransferUpdate(.done,"来源已校验",report.stats,report.stats,1))
            sources.append(MergeSource(file:file,dir:tmp,report:report))
        } catch { try? fm.removeItem(at:tmp); throw error }
    }
    func analyze(archiveOnly:Bool=false,progress:ProgressSink) throws -> MergePlan {
        guard !closed, !sources.isEmpty else { throw Failure("请先添加备份包。") }
        var rows=[String:MergeRow](), skipped=0, processed=Stats(), total=Stats()
        var sessionPaths = [String:String](), indexedSessions = false
        var taskBase:Tasks = [:], taskHash:String?, taskChecked=false, allowTasks=true
        for s in sources { total.files += s.report.stats.files; total.bytes += s.report.stats.bytes }
        func tick() throws {
            try progress(TransferUpdate(.scan,"比对文件与任务",processed,total,min(0.97,0.96*Double(processed.files)/Double(max(1,total.files)))))
        }
        func tasks(_ file:URL,_ src:Int) throws -> Bool {
            if !taskChecked {
                taskChecked = true
                let dest = try archiveOnly ? home.child(schedulePath) : checked(home,schedulePath)
                if !archiveOnly,try info(dest) != nil {
                    if let parsed = try? schedule(dest) { taskBase = parsed; taskHash = try fingerprint(dest,tick).0 }
                    else { allowTasks = false }
                }
            }
            guard allowTasks, let parsed = try? schedule(file) else { return false }
            for (id,item) in parsed {
                let title = (item["record"] as! Object)["title"] as! String
                var row = rows["task:"+id] ?? MergeRow(key:schedulePath,root:".dsh",category:"定时任务",name:title,separate:archiveOnly,taskID:id)
                if row.versions.isEmpty, let local=taskBase[id] { row.versions.append(try taskVersion(-1,home.child(schedulePath),local,id)) }
                row.versions.append(try taskVersion(src,file,item,id)); rows[row.id] = row
            }
            return true
        }
        for (src,s) in sources.enumerated() {
            for (i,root) in s.report.overview.ids.enumerated() {
                let project = catalog[root]?.id == "projects", extra = root.hasPrefix("extra:")
                func scan(_ file:URL,_ key:String,_ depth:Int) throws {
                    try tick()
                    guard let st = try info(file), depth < 256 else { throw changedSinceScan }
                    let kind = st.st_mode & S_IFMT
                    if kind == S_IFLNK { skipped += 1; return }
                    let isDir = kind == S_IFDIR, name = key.components(separatedBy:"/").last!
                    // Old archives may still contain environment files. Never
                    // propose them as an active workspace merge.
                    if [".env",".env.local",".credentials.yaml",".credentials.json","auth.json","oauth_creds.json","relay-device-credentials.json","keyblob","login-device-nonce","cookies","login data"].contains(name.lowercased()) {skipped += 1;return}
                    let lower = key.lowercased()
                    if lower == ".dsh/profiles/desktop/node_modules" { return } // handled by PluginShelf
                    if key == schedulePath, !isDir, try tasks(file,src) { processed.files += 1; return }
                    let sessionDir = isDir && key.hasPrefix(".dsh/sessions/") && depth == 3 && ((try? fm.contentsOfDirectory(atPath:file.path)) ?? []).contains { $0.hasPrefix("session.") && ($0.hasSuffix(".jsonl") || $0.hasSuffix(".jsonl.zstd")) }
                    let opaque = (root.hasPrefix(support) && root != support+"Cursor/User") || ["node_modules",".git",".svn",".hg","cache","caches","indexeddb","leveldb","plugins"].contains(name.lowercased()) || name.lowercased().hasSuffix(".app")
                    if isDir && !sessionDir && !opaque {
                        for child in try fm.contentsOfDirectory(atPath:file.path).sorted() {
                            guard cleanName(child) else { skipped += 1; continue }
                            try scan(file.child(child),key+"/"+child,depth+1)
                        }
                        return
                    }
                    let session = sessionDir || (!isDir && (lower.hasPrefix(".codex/sessions/") || lower.hasPrefix(".codex/archived_sessions/") || lower.hasPrefix(".claude/projects/")) && lower.hasSuffix(".jsonl"))
                    let sensitive = [".db",".db-shm",".db-wal",".sqlite",".sqlite3",".sqlite-wal",".sqlite-shm",".sqlite-journal",".sqlite3-wal",".sqlite3-shm"].contains { lower.hasSuffix($0) }
                    var destination = key
                    if sessionDir && !archiveOnly {
                        if !indexedSessions { sessionPaths = try localSessions(home); indexedSessions = true }
                        destination = sessionPaths[name] ?? key; sessionPaths[name] = destination
                    }
                    let config = [".codex/config.toml",".claude/settings.json",".gemini/settings.json",support+"Cursor/User/settings.json"].contains(key) && !isDir
                    let bucket = lower.hasPrefix(".dsh/attachments/v1/file-objects/") ? "file-objects" : "objects"
                    let attachment = !isDir && name.count==64 && name.allSatisfy(\.isHexDigit) && key == ".dsh/attachments/v1/\(bucket)/"+name.prefix(2)+"/"+name
                    var separate = extra || opaque || sensitive || (!project && !session && !config && !attachment)
                    var category = separate ? "仅另存" : session ? "会话" : config ? "配置" : attachment ? "附件" : "工作区"
                    if separate {
                        if root==".workbuddy" && lower.hasPrefix(".workbuddy/projects/") && (lower.hasSuffix(".jsonl") || lower.hasSuffix(".ndjson")) {category="原始日志"}
                        else if sensitive {category="数据库"}
                        else if lower.contains("/skills/") { category="技能" }
                        else if lower.contains("/agent-presets/") || lower.contains("/agents/") { category="Agent 预设" }
                        else if ["mcp.json","mcp.yml","mcp.yaml",".mcp.json"].contains(name.lowercased()) { category="MCP 服务" }
                        else if ["cordis.patch.yml","package.json","settings.json","config.json","keybindings.json"].contains(name) { category="配置" }
                        else if lower.contains("/storages/") && key != schedulePath { category="插件数据" }
                        else if extra {category="附加目录"}
                    }
                    // Content-addressed objects are immutable. Never replace an existing different object.
                    if archiveOnly {separate=true}
                    var row = rows["path:"+destination] ?? MergeRow(key:destination,root:root,category:category,name:name,separate:separate)
                    guard row.separate == separate, !row.versions.contains(where:{$0.source == src}) else { throw Failure("目标路径冲突，请分开处理："+key) }
                    if !separate && row.versions.isEmpty {
                        let local = try checked(home,destination)
                        if let current = try info(local) {
                            guard current.st_mode & S_IFMT == kind else { throw Failure("本机目标是链接或类型不同："+key) }
                            row.versions.append(try variant(-1,local,tick))
                        }
                    }
                    let v:MergeVariant
                    do { v = try variant(src,file,tick) }
                    catch { if opaque && error.localizedDescription.contains("符号链接") { skipped += 1; return }; throw error }
                    if attachment && !separate {
                        var digest=SHA256();let handle=try FileHandle(forReadingFrom:file);defer{try? handle.close()}
                        while let part=try handle.read(upToCount:1<<20),!part.isEmpty {digest.update(data:part);try tick()}
                        if digest.finalize().map({String(format:"%02x",$0)}).joined() != name || (row.local != nil && row.local?.digest != v.digest) {skipped += 1;return}
                    }
                    processed.files += 1; processed.bytes += v.bytes
                    row.versions.append(v); rows[row.id] = row
                }
                try scan(s.dir.child(String(i)),root,0)
            }
        }
        let list = rows.values.sorted { ($0.separate ? 1:0, $0.taskID == nil ? 1:0, $0.conflict ? 0:1,$0.key,$0.id) < ($1.separate ? 1:0, $1.taskID == nil ? 1:0,$1.conflict ? 0:1,$1.key,$1.id) }
        try progress(TransferUpdate(.done,"分析完成",processed,nil,1))
        return MergePlan(home:home,sources:sources,rows:list,skipped:skipped,base:taskBase,taskHash:taskHash,archiveOnly:archiveOnly)
    }
}

private struct Delivery {
    let key:String, draft:URL, expected:String?, previous:URL
}
// Narrow preference patches: never activate scripting, tool permissions, accounts,
// providers, terminal commands or general user-supplied keys as part of a patch.
struct PreferenceSlice {
    let target:String,category:String,baseHash:String?
    static func object(_ file:URL,missingOK:Bool=false) throws -> [String:Any] {
        guard let st=try info(file) else {if missingOK {return [:]};throw changedSinceScan}
        guard st.st_mode & S_IFMT == S_IFREG,st.st_size < 4<<20,
              let o=try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any] else {throw changedSinceScan}
        return o
    }
    static func fields(_ obj:[String:Any],_ category:String) -> [String:Any] {
        let keys=category=="界面设置" ? ["workbench.colorTheme","workbench.iconTheme","editor.fontSize","editor.fontFamily","editor.lineHeight","window.zoomLevel","theme"] : ["model"]
        return obj.filter { key,value in
            guard keys.contains(key) else {return false}
            if let str=value as? String {return !str.isEmpty && str.utf8.count<=120 && str.rangeOfCharacter(from:.controlCharacters)==nil && !str.contains("://") && !str.hasPrefix("sk-")}
            if let n=value as? NSNumber {return category=="界面设置" && (-8...256).contains(n.doubleValue)}
            return false
        }
    }
    static func split(_ row:MergeRow,sources:[MergeSource],tick:() throws -> Void) throws -> [MergeRow] {
        guard [".claude/settings.json",".gemini/settings.json",support+"Cursor/User/settings.json"].contains(row.key) else {return []}
        var result=[MergeRow]()
        let base=try row.local.map {try object($0.file)} ?? [:]
        for category in ["界面设置","模型设置"] {
            var part=MergeRow(key:row.root+"/AgentPort-偏好/"+category+".json",root:row.root,category:category,name:category+" · "+row.product,separate:row.separate)
            part.fragment=Self(target:row.key,category:category,baseHash:row.local?.digest)
            for v in row.versions {
                let obj=v.source<0 ? base : try object(v.file)
                let selected=fields(obj,category)
                guard !selected.isEmpty else {continue}
                let data=try canonical(selected)
                if v.source<0 {
                    // Hash uses the same framing as a regular file, without copying local values to disk.
                    let hash=hashText(Data("F\(data.count):".utf8)+data)
                    part.versions.append(MergeVariant(source:-1,file:v.file,digest:hash,bytes:Int64(data.count),detail:"仅对比以下字段："+selected.keys.sorted().joined(separator:"、")))
                } else {
                    let dir=sources[v.source].dir.child("lib-settings-"+UUID().uuidString);try mkdirPrivate(dir)
                    let file=dir.child(category+".json");try data.write(to:file,options:.withoutOverwriting)
                    var piece=try variant(v.source,file,tick)
                    piece.guidance="只更新以下字段，其余设置保留："+selected.keys.sorted().joined(separator:"、")+"。目标："+row.key
                    part.versions.append(piece)
                }
            }
            if part.versions.contains(where:{$0.source>=0}) {result.append(part)}
        }
        return result
    }
}
private func localSessions(_ home:URL) throws -> [String:String] {
    var paths = [String:String]()
    let dir = try checked(home,".dsh/sessions")
    guard let st = try info(dir) else { return paths }
    guard st.st_mode & S_IFMT == S_IFDIR else { throw Failure("本机会话目录不是普通目录。") }
    for project in try fm.contentsOfDirectory(atPath:dir.path) where cleanName(project) {
        let sub = dir.child(project)
        guard let ps = try info(sub), ps.st_mode & S_IFMT == S_IFDIR else { continue }
        for name in try fm.contentsOfDirectory(atPath:sub.path) where cleanName(name) {
            guard let s = try info(sub.child(name)), s.st_mode & S_IFMT == S_IFDIR else { continue }
            guard paths[name] == nil else { throw Failure("本机存在重复会话 ID，请先核对："+name) }
            paths[name] = ".dsh/sessions/"+project+"/"+name
        }
    }
    return paths
}
private func exclusiveMove(_ from:URL,_ to:URL) throws {
    guard renamex_np(from.path,to.path,UInt32(RENAME_EXCL)) == 0 else { throw Failure("无法安全切换：\(to.path)。请检查空间、权限及同卷要求。") }
}
struct MergePlan {
    let home:URL, sources:[MergeSource]
    var rows:[MergeRow]
    let skipped:Int
    fileprivate let base:Tasks, taskHash:String?
    let archiveOnly:Bool
    var comparisons:[[VersionRow]] { sources.map { ClientProbe(home:home).compare($0.report.overview) } }
    func apply(_ choices:[String:MergeChoice],app:URL,keepActive:Set<String>=[],beforeCommit:() throws -> Void,progress:ProgressSink) throws -> MergeResult {
        guard !archiveOnly else {throw Failure("只读浏览中不能还原，请使用独立导出。")}
        let selected = rows.filter { $0.changes(choices[$0.id] ?? .skip) }
        let opted=selected.filter{keepActive.contains($0.id)}
        func checkActivation() throws {
            guard opted.count==keepActive.count, opted.allSatisfy({r in
                r.taskID != nil && r.versions.count==1 && r.local==nil && r.versions.first?.canKeepActive==true
            }) else {throw Failure("仅允许明确选中的单来源新任务保持启用，且必须至少 5 分钟后执行并使用默认位置的新会话。请改为暂停后再还原。")}
        }
        try checkActivation()
        guard !selected.isEmpty else { throw Failure("请至少选择一项要迁移的内容。") }
        let folder = home.child("AgentPort 合并结果 "+timestamp())
        let pending = folder.child(".pending")
        try mkdirPrivate(folder)
        var keep = false
        defer { if !keep { try? fm.removeItem(at:folder) } }
        try mkdirPrivate(pending)
        var deliveries = [Delivery](), saved = 0, tasks = base, taskChange = false
        var settings=[String:[(PreferenceSlice,MergeVariant)]]()
        var log = ["合并记录 · 被替换的原件按相对路径保存在「原件」中。恢复前请退出相应客户端。"]
        for (i,source) in sources.enumerated() { log.append(sourceName(i)+"："+source.file.lastPathComponent) }
        var index = 0
        func tick() throws {
            try progress(TransferUpdate(.merge,"准备合并 · \(index) / \(selected.count) 项",Stats(files:index),Stats(files:selected.count),0.88*Double(index)/Double(selected.count)))
        }
        func enqueue(_ key:String,_ draft:URL,_ expected:String?) throws {
            let target = try checked(home,key)
            for protected in [app]+sources.map(\.file) {
                let u = protected.resolvingSymlinksInPath()
                if u.within(target) || target.within(u) { throw Failure("请将 AgentPort 和备份包移出所选目标。") }
            }
            let previous = try checked(folder,"原件/"+key,create:true)
            deliveries.append(Delivery(key:key,draft:draft,expected:expected,previous:previous))
        }
        for row in selected {
            try tick()
            let decision = choices[row.id]!, variants = row.picked(decision)
            log.append("\(row.outcome(decision))  ·  \(row.key)  \(row.taskID ?? "")")
            for (rank,v) in variants.enumerated() where v.source >= 0 && v.digest != row.local?.digest {
                if let id=row.taskID, let item=v.task {
                    let newID = rank == 0 ? id : "agentport-"+String(hashText(Data((id+":"+v.digest).utf8)).prefix(32))
                    var imported = importedTask(item,newID)
                    if keepActive.contains(row.id) {imported["status"]="active";log.append("  用户单独确认保留原机启用状态："+newID)}
                    if rank > 0, let old = tasks[newID] {
                        if try canonical(importedTask(old,newID)) == canonical(imported) { continue }
                        throw Failure("此任务的合并副本已被修改，不能自动覆盖："+row.name)
                    }
                    if rank == 0 && base[id] == nil && tasks[id] != nil { throw Failure("任务编号冲突，请分开处理。") }
                    tasks[newID] = imported; taskChange = true
                    log.append("  \(sourceName(v.source)) → \(newID)")
                } else if let part=row.fragment, !row.separate, rank == 0 {
                    settings[part.target,default:[]].append((part,v))
                } else {
                    let active = !row.separate && rank == 0
                    let output = try active ? pending.child(UUID().uuidString) : checked(folder,"另存/"+sourceName(v.source)+"/"+row.key,create:true)
                    try fm.copyItem(at:v.file,to:output)
                    guard try fingerprint(output,tick).0 == v.digest else { throw changedSinceScan }
                    if active { try enqueue(row.key,output,row.local?.digest) }
                    else { saved += 1; log.append("  另存/"+sourceName(v.source)+"/"+row.key) }
                }
            }
            index += 1
        }
        for (key,fragments) in settings {
            guard let first=fragments.first?.0 else {continue}
            let current=try checked(home,key)
            var document=try PreferenceSlice.object(current,missingOK:true)
            for (part,v) in fragments {
                guard part.baseHash==first.baseHash,try fingerprint(v.file,tick).0==v.digest else {throw changedSinceScan}
                let patch=try PreferenceSlice.object(v.file)
                guard try canonical(PreferenceSlice.fields(patch,part.category))==canonical(patch) else {throw changedSinceScan}
                for (k,value) in patch {document[k]=value}
            }
            let draft=pending.child(UUID().uuidString)
            try canonical(document).write(to:draft,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:draft.path)
            try enqueue(key,draft,first.baseHash)
        }
        if taskChange {
            let draft = pending.child("schedule.json")
            let bytes = try canonical(["unit":["name":"schedule","version":3],"global":NSNull(),"tables":["tasks":tasks]] as Object)
            try bytes.write(to:draft,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:draft.path)
            _ = try schedule(draft)
            try enqueue(schedulePath,draft,taskHash)
        }
        var used = Set<String>()
        for d in deliveries {
            guard used.insert(d.key.lowercased()).inserted else { throw Failure("所选目标含大小写冲突，请分开处理。") }
        }
        for d in deliveries {
            var parent = (d.key as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                guard !used.contains(parent.lowercased()) else { throw Failure("所选文件和文件夹互相覆盖，请分别迁移。") }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        func verify(_ d:Delivery) throws {
            let target = try checked(home,d.key)
            let digest = try info(target) == nil ? nil : try fingerprint(target,{ }).0
            guard digest == d.expected else { throw changedSinceScan }
        }
        try Data(log.joined(separator:"\n").utf8).write(to:folder.child("合并记录.txt"),options:.withoutOverwriting)
        try tick()
        for d in deliveries { try verify(d); try tick() }
        try beforeCommit()
        try checkActivation()
        let sessionWrites = deliveries.filter { $0.key.hasPrefix(".dsh/sessions/") }
        if !sessionWrites.isEmpty {
            let paths = try localSessions(home)
            for d in sessionWrites {
                if let existing = paths[(d.key as NSString).lastPathComponent], existing != d.key { throw changedSinceScan }
            }
        }
        var applied = [Delivery](), moved = [Delivery]()
        do {
            for (i,d) in deliveries.enumerated() {
                try verify(d)
                let target = try checked(home,d.key,create:true)
                if d.expected != nil { try exclusiveMove(target,d.previous); moved.append(d) }
                try exclusiveMove(d.draft,target); applied.append(d)
                try? progress(TransferUpdate(.commit,"切换 \(i+1) / \(deliveries.count)",Stats(files:i+1),Stats(files:deliveries.count),0.90+0.09*Double(i+1)/Double(deliveries.count)))
            }
        } catch {
            var failed = false
            for d in applied.reversed() { do { try exclusiveMove(checked(home,d.key),d.draft) } catch { failed = true } }
            for d in moved.reversed() { do { try exclusiveMove(d.previous,checked(home,d.key)) } catch { failed = true } }
            if failed { keep = true; throw Failure("回滚未完成，请勿启动客户端。请核查原件："+folder.path) }
            throw error
        }
        keep = true; try? fm.removeItem(at:pending)
        try? progress(TransferUpdate(.done,"合并完成",Stats(files:selected.count),nil,1))
        return MergeResult(folder:folder,count:selected.count,saved:saved,replaced:moved.count)
    }
}
