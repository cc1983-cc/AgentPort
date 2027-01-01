import Foundation

struct Product: Identifiable {
    let id: String, name: String, paths: [String], apps: [String]
    init(_ id: String, _ name: String, _ paths: [String], _ apps: [String]) {
        self.id = id; self.name = name; self.paths = paths; self.apps = apps
    }
}
let support = "Library/Application Support/"
let products = [
    Product("dsh", "DeepSeek Harness", [".dsh", support + "@deepseek-ai/dsh-desktop", support + "DeepSeek Harness", "Library/Preferences/com.deepseek.dsh.plist"], ["DeepSeek Harness"]),
    Product("buddy", "WorkBuddy", [".workbuddy", support + "WorkBuddy", support + "com.tencent.workbuddy.mac", "Library/Preferences/com.tencent.workbuddy.mac.plist"], ["WorkBuddy"]),
    Product("doubao", "豆包工作", [support + "DoubaoWork", support + "Doubao Work", ".doubaowork", "DoubaoWork"], ["DoubaoWork", "Doubao Work", "豆包工作"]),
    Product("codex", "Codex", [".codex", support + "Codex", support + "com.openai.codex", "Library/Preferences/com.openai.codex.plist"], ["Codex"]),
    Product("projects", "默认工作区", ["Documents/deepseek-harness/default-workspace", "WorkBuddy", "Documents/Codex"], ["DeepSeek Harness", "WorkBuddy", "Codex"]),
    Product("doubaoDesktop", "豆包桌面版", [support + "Doubao", "Doubao"], ["Doubao", "豆包"]),
    Product("claude", "Claude Code", [".claude", ".claude.json"], ["Claude"]),
    Product("cursor", "Cursor", [".cursor", support + "Cursor/User"], ["Cursor"]),
    Product("gemini", "Gemini CLI", [".gemini"], ["Gemini"])
]
let catalog = Dictionary(uniqueKeysWithValues: products.flatMap { product in product.paths.map { ($0, product) } })
extension URL {
    func child(_ path: String) -> URL { appendingPathComponent(path, isDirectory: false) }
    func within(_ root: URL) -> Bool {
        // Keep this check lexical. standardizedFileURL may strip /private from
        // existing paths but not from their as-yet nonexistent children.
        func components(_ url: URL) -> [String] {
            var result = [String]()
            for part in url.path.lowercased().split(separator:"/") {
                if part == ".." { _ = result.popLast() }
                else if part != "." { result.append(String(part)) }
            }
            if result.count > 1, result[0] == "private", ["tmp","var","etc"].contains(result[1]) { result.removeFirst() }
            return result
        }
        return components(self).starts(with:components(root))
    }
}
func info(_ url: URL) throws -> stat? {
    var st = stat()
    if lstat(url.path, &st) == 0 { return st }
    if errno == ENOENT { return nil }
    throw Failure("无法检查 \(url.path)：\(String(cString: strerror(errno)))")
}
func safeName(_ s: String) -> Bool {
    !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.contains("\0") && s.utf8.count <= 1024
}
private func safeLink(_ link: String, depth: Int) -> Bool {
    guard !link.hasPrefix("/"), !link.isEmpty, !link.contains("\0") else { return false }
    var level = depth
    var descended = false
    for component in link.split(separator: "/") {
        // A preceding named component can itself be a symlink. Never count it
        // as a real directory that would make a later '..' safe.
        if component == ".." {
            guard !descended else { return false }
            level -= 1
        } else if component != "." { descended = true }
        if level < 0 { return false }
    }
    return true
}
struct Source: Identifiable {
    let id: String, url: URL
    var group: String { clientID(id) ?? id }
    var workspace: Bool { catalog[id]?.id == "projects" }
    var title: String { products.first(where: { $0.id == group })?.name ?? url.lastPathComponent }
}
func discover(_ home: URL, onError:(String)->Void = {_ in}) -> [Source] {
    products.flatMap { product in product.paths.compactMap { path -> Source? in
        let url = home.child(path)
        do { guard try info(url) != nil else { return nil } }
        catch { onError(path); return nil }
        return Source(id: path, url: url)
    }}
}
enum BackupFlavor:String,Codable,CaseIterable {
    case light, full, environment
    var name:String { switch self { case .light:return "轻量备份"; case .full:return "完整备份"; case .environment:return "环境迁移" } }
    var hint:String { switch self {
    case .light:return "不含 node_modules、.venv 和常用缓存。仅还原到空白位置，已有数据请用合并。"
    case .full:return "包含所选目录中的插件与本地依赖，不另建环境清单。系统工具和登录授权需单独处理。"
    case .environment:return "完整备份 + DSH 桌面插件与依赖清单。还原后自动对比，授权须在官方客户端处理。"
    } }
}
struct Overview: Codable, Equatable {
    let ids: [String], date: Date, origin: String
    // nil means an older archive; an empty map means no matching metadata was found.
    var clients: [String:ClientVersion]? = nil
    var flavor:BackupFlavor? = nil
    var inventory:DSHInventory? = nil
    func validate() throws {
        guard !ids.isEmpty, ids.count <= 128, Set(ids).count == ids.count else { throw corrupt }
        guard (flavor == .environment) == (inventory != nil) else { throw corrupt }
        if let inventory {
            guard ids.contains(".dsh") else {throw corrupt}
            try inventory.validate(ids:ids)
        }
        if let clients {
            let allowed = Set(ids.compactMap(clientID))
            guard clients.allSatisfy({ allowed.contains($0.key) && $0.value.valid }) else { throw corrupt }
        }
        for id in ids where catalog[id] == nil {
            guard id.hasPrefix("extra:"), safeName(String(id.dropFirst(6))), !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw corrupt }
        }
    }
}
struct Stats: Codable, Equatable {
    var files = 0, bytes: Int64 = 0, skipped = 0
    var text: String { "\(files) 个文件 · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
struct Report: Equatable { let overview: Overview, stats: Stats }
private struct Entry: Codable {
    let kind: String, name: String
    var size: Int64 = 0, permissions: UInt16 = 0, modified: Double = 0, link: String = ""
}
struct TransferUpdate {
    enum Phase: String { case scan = "统计范围", pack = "加密打包", verify = "完整性校验", copy = "生成迁移包", extract = "解压数据", commit = "切换目录", merge = "合并数据", done = "已完成" }
    let phase: Phase, label: String, stats: Stats, total: Stats?, fraction: Double
    init(_ phase: Phase, _ label: String, _ stats: Stats, _ total: Stats?, _ fraction: Double) {
        self.phase = phase; self.label = label; self.stats = stats; self.total = total
        self.fraction = min(1, max(0, fraction))
    }
    var percent: Int { Int((fraction * 100).rounded(.down)) }
}
typealias ProgressSink = (TransferUpdate) throws -> Void
private extension Stats {
    // Small and empty files also incur per-file I/O and metadata work.
    var units: Double { Double(bytes) + 4096 * Double(files) }
    func ratio(to total: Stats) -> Double { min(1, units / max(1, total.units)) }
}

private let ignored: Set<String> = ["Cookies", "Cookies-journal", "Login Data", "Login Data-journal", "SingletonLock", "SingletonSocket", "SingletonCookie", "DevToolsActivePort", "lockfile", ".DS_Store", ".credentials.yaml", ".credentials.json", "relay-device-credentials.json", "auth.json", "oauth_creds.json", "keyblob", "login-device-nonce"]
private let foldedIgnore = Set(ignored.map { $0.lowercased() })
private let lightOmissions:Set<String> = ["node_modules",".venv","__pycache__",".cache","GPUCache","Code Cache"]
private func excluded(_ root: String, _ name: String, _ depth: Int, _ flavor:BackupFlavor) -> Bool {
    let folded=name.lowercased()
    if foldedIgnore.contains(folded) && (catalog[root]?.id != "projects" && catalog[root] != nil || folded != "lockfile") { return true }
    if folded == ".env" || folded == ".env.local" {return true}
    if flavor == .light && lightOmissions.contains(name) { return true }
    if root == ".workbuddy" && depth == 1 && ["auth", "security", "machine-id"].contains(name) { return true }
    if name.hasSuffix(".aport") || name == "AgentPort.app" || (name.hasPrefix("AgentPort 1.") && name.hasSuffix(".app")) || (name.hasPrefix("AgentPort_备份_") && name.hasSuffix(".zip")) { return true }
    return false
}

func checkSources(_ inputs: [Source], output: URL) throws {
    let out = output.resolvingSymlinksInPath()
    var seen = [URL]()
    for src in inputs {
        let url = src.url.resolvingSymlinksInPath()
        guard !out.within(url) else { throw Failure("请把备份存到所选目录之外，例如下载文件夹或移动硬盘。") }
        guard !seen.contains(where: { url.within($0) || $0.within(url) }) else { throw Failure("所选目录有重复或嵌套，请只保留上层目录。") }
        seen.append(url)
    }
}

func pack(_ inputs: [Source], home: URL, output: URL, password: String, excludingApp:URL?=nil, flavor:BackupFlavor = .full, reviewedInventory:DSHInventory?=nil, progress: ProgressSink) throws -> Report {
    try checkSources(inputs, output: output.deletingLastPathComponent())
    let activeApp=try excludingApp.flatMap { try info($0.resolvingSymlinksInPath()) }
    let ids = inputs.map(\.id)
    let inventoryChanged=Failure("DSH 环境与预览不一致，请返回上一步重新扫描后再备份。")
    var inventory:DSHInventory?
    if flavor == .environment {
        guard ids.contains(".dsh"), inputs.allSatisfy({ catalog[$0.id] == nil || $0.url.path == home.child($0.id).path }) else {throw Failure("环境迁移需要选中 DSH 默认数据目录。")}
        try progress(TransferUpdate(.scan,"核对 DSH 环境",Stats(),nil,0))
        inventory = try DSHInventory.scan(home:home,ids:ids)
        if let reviewedInventory,inventory != reviewedInventory {throw inventoryChanged}
    }
    let meta = Overview(ids:ids, date:Date(), origin:home.path, clients:ClientProbe(home:home).snapshot(ids),flavor:flavor,inventory:inventory)
    try meta.validate()
    var stats = Stats()
    var total = Stats(), rootIndex = 0
    var writer: PackWriter?
    // Compare both walks, including empty directories and same-size changes.
    struct Mark:Equatable {
        let inode:ino_t, size:off_t, mode:mode_t, seconds:Int, nanos:Int
        init(_ s:stat) { inode=s.st_ino; size=s.st_size; mode=s.st_mode; seconds=s.st_mtimespec.tv_sec; nanos=s.st_mtimespec.tv_nsec }
    }
    var scanned=[String:Mark]()
    func visit(_ url: URL, root: String, depth: Int) throws {
        guard depth < 256, let st = try info(url) else { throw Failure("文件消失或层级过深：\(url.path)。请退出相关程序后重试。") }
        if let activeApp,st.st_dev==activeApp.st_dev,st.st_ino==activeApp.st_ino {
            guard depth>0 else {throw Failure("不能把 AgentPort 自身作为备份来源。")}
            stats.skipped += 1;return
        }
        let name = depth == 0 ? "root" : url.lastPathComponent
        if writer == nil { scanned[url.path] = Mark(st) }
        else if scanned.removeValue(forKey:url.path) != Mark(st) { throw Failure("扫描后数据已变化：\(url.path)。请退出客户端和后台任务后重新备份。") }
        guard safeName(name) else { throw Failure("文件名无效：\(url.path)") }
        let title = catalog[root]?.name ?? String(root.dropFirst(6))
        func tick() throws {
            if writer == nil {
                try progress(TransferUpdate(.scan, "\(title) · 第 \(rootIndex+1)/\(inputs.count) 处", stats, nil, 0.05 * Double(rootIndex) / Double(inputs.count)))
            } else {
                try progress(TransferUpdate(.pack, title, stats, total, 0.05 + 0.70 * stats.ratio(to: total)))
            }
        }
        try tick()
        let kind = st.st_mode & S_IFMT
        let date = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
        if kind == S_IFDIR {
            try writer?.record(Entry(kind: "d", name: name, modified: date))
            for item in try fm.contentsOfDirectory(atPath: url.path) {
                if excluded(root, item, depth+1, flavor) { stats.skipped += 1; continue }
                try autoreleasepool { try visit(url.child(item), root: root, depth: depth+1) }
            }
            guard let after = try info(url), Mark(st) == Mark(after) else { throw Failure("目录正在变化：\(url.path)。请停止写入后重试。") }
            try writer?.record(Entry(kind: "end", name: ""))
        } else if kind == S_IFREG {
            guard let w = writer else { stats.bytes += st.st_size; stats.files += 1; return }
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw Failure("无法读取 \(url.path)：\(String(cString: strerror(errno)))") }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var current = stat()
            func unchanged() -> Bool {
                fstat(fd, &current) == 0 && current.st_ino == st.st_ino && current.st_dev == st.st_dev && current.st_size == st.st_size && current.st_mtimespec.tv_sec == st.st_mtimespec.tv_sec && current.st_mtimespec.tv_nsec == st.st_mtimespec.tv_nsec
            }
            let changed = Failure("文件正在变化：\(url.path)。请退出相关程序后重试。")
            guard unchanged() else { throw changed }
            try w.record(Entry(kind: "f", name: name, size: st.st_size, permissions: st.st_mode & 0o777, modified: date))
            var left = st.st_size
            while left > 0 {
                let n = Int(min(left, 1 << 20))
                try autoreleasepool {
                    guard let chunk = try file.read(upToCount: n), chunk.count == n else { throw changed }
                    try w.append(chunk)
                }
                left -= Int64(n); stats.bytes += Int64(n)
                if left > 0 { try tick() }
            }
            guard unchanged() else { throw changed }
            stats.files += 1
        } else if depth == 0 {
            throw Failure("数据根目录是链接或特殊文件：\(url.path)。请改为手动选择真实目录。")
        } else if kind == S_IFLNK {
            var target = try fm.destinationOfSymbolicLink(atPath: url.path)
            if target.hasPrefix("/"), let src = inputs.first(where: { $0.id == root }), target.hasPrefix(src.url.path + "/") {
                target = String(repeating: "../", count: depth-1) + target.dropFirst(src.url.path.count+1)
            }
            guard safeLink(target, depth: depth-1) else { stats.skipped += 1; return }
            try writer?.record(Entry(kind: "l", name: name, link: target)); stats.files += 1
        } else { stats.skipped += 1 }
    }
    for (i, src) in inputs.enumerated() {
        rootIndex = i; try visit(src.url, root: src.id, depth: 0)
    }
    total = stats; stats = Stats()
    try progress(TransferUpdate(.pack, "准备加密", stats, total, 0.05))
    let w = try PackWriter(output, password)
    writer = w
    var complete = false
    defer { if !complete { try? fm.removeItem(at: output) } }
    try w.record(meta)
    for src in inputs { try visit(src.url, root: src.id, depth: 0) }
    guard scanned.isEmpty, stats == total else { throw Failure("扫描后文件数量或大小发生变化，请退出相关程序后重试。") }
    if let inventory, try DSHInventory.scan(home:home,ids:ids) != inventory {throw inventoryChanged}
    try progress(TransferUpdate(.pack, "正在写入最后一块数据", stats, total, 0.75))
    try w.record(stats); try w.finish(); complete = true
    return Report(overview: meta, stats: stats)
}

func mkdirPrivate(_ url: URL) throws {
    guard mkdir(url.path, 0o700) == 0 else { throw Failure("无法新建目录 \(url.path)：\(String(cString: strerror(errno)))") }
}

// Decode into a newly created private staging area only. Directory boundaries
// are structural, not paths from the archive. Existing entries are never opened.
func readPack(_ file: URL, password: String, expected: Report? = nil, staging: URL? = nil, progress: ProgressSink) throws -> Report {
    let r = try PackReader(file, password)
    let meta: Overview = try r.record()
    try meta.validate()
    if let expected, expected.overview != meta { throw Failure("备份已改变，请重新校验。") }
    var stats = Stats()
    var label = ""
    func tick() throws {
        let ratio = expected.map { stats.ratio(to: $0.stats) } ?? r.fraction
        let fraction = staging != nil ? 0.96 * ratio : (expected == nil ? 0.99 * ratio : 0.75 + 0.23 * ratio)
        try progress(TransferUpdate(staging == nil ? .verify : .extract, label, stats, expected?.stats, fraction))
    }
    func readEntry(_ e: Entry, _ url: URL?, depth: Int) throws {
        guard depth < 256, safeName(e.name), e.size >= 0, abs(e.modified) < 1e12 else { throw corrupt }
        try tick()
        switch e.kind {
        case "d":
            if let url { try mkdirPrivate(url) }
            while true {
                let item: Entry = try r.record()
                if item.kind == "end" { break }
                guard safeName(item.name) else { throw corrupt }
                try autoreleasepool { try readEntry(item, url?.child(item.name), depth: depth+1) }
            }
        case "f":
            let dest = try url.map(createFile)
            defer { try? dest?.close() }
            var left = e.size
            while left > 0 {
                let n = Int(min(left, 1 << 20))
                try autoreleasepool {
                    let data = try r.take(n)
                    try dest?.write(contentsOf: data)
                }
                left -= Int64(n); stats.bytes += Int64(n)
                if left > 0 { try tick() }
            }
            try dest?.close()
            if let url { try fm.setAttributes([.posixPermissions: Int(e.permissions & 0o755) | 0o600], ofItemAtPath: url.path) }
            stats.files += 1
        case "l":
            guard depth > 0, safeLink(e.link, depth: depth-1) else { throw corrupt }
            if let url { try fm.createSymbolicLink(atPath: url.path, withDestinationPath: e.link) }
            stats.files += 1; return
        default: throw corrupt
        }
        if let url { try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: e.modified)], ofItemAtPath: url.path) }
    }
    for (i, id) in meta.ids.enumerated() {
        label = catalog[id]?.name ?? String(id.dropFirst(6))
        let e: Entry = try r.record()
        let isFile = id.hasPrefix("Library/Preferences/") || id == ".claude.json"
        guard e.name == "root", e.kind == (isFile ? "f" : "d") else { throw corrupt }
        try readEntry(e, staging?.child(String(i)), depth: 0)
    }
    let recorded: Stats = try r.record()
    guard recorded.files == stats.files, recorded.bytes == stats.bytes, recorded.skipped >= 0 else { throw corrupt }
    try r.finish()
    let result = Report(overview: meta, stats: recorded)
    if let expected, result != expected { throw Failure("备份已改变，请重新校验。") }
    if expected == nil && staging == nil { try progress(TransferUpdate(.done, "校验通过", recorded, recorded, 1)) }
    return result
}
