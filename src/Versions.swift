import Foundation

// Read metadata only. Never launch a backed-up executable or evaluate a shell profile.
struct ClientVersion: Codable, Equatable {
    let version: String
    var build: String? = nil
    var cli = false
    var text: String {
        let suffix = build.flatMap { $0 == version ? nil : " (\($0))" } ?? ""
        return (cli ? "CLI " : "") + version + suffix
    }
    static func valid(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 96 && s.unicodeScalars.allSatisfy { (32...126).contains($0.value) } && s.contains(where: \.isNumber)
    }
    var valid: Bool { Self.valid(version) && (build.map(Self.valid) ?? true) }
}

func clientID(_ path: String) -> String? {
    guard let p = catalog[path] else { return nil }
    if p.id != "projects" { return p.id }
    switch path {
    case "WorkBuddy": return "buddy"
    case "Documents/Codex": return "codex"
    case "Documents/deepseek-harness/default-workspace": return "dsh"
    default: return nil
    }
}

struct ClientProbe {
    let home: URL
    func installedApp(_ id:String) -> URL? {
        guard let p = products.first(where:{$0.id == id}), !["claude","gemini"].contains(id) else { return nil }
        for root in [home.child("Applications"),global.child("Applications")] {
            for name in p.apps {
                let url = root.child(name+".app")
                if metadata(url.child("Contents/Info.plist")) != nil { return url }
            }
        }
        return nil
    }
    private var global: URL {
        #if UI_TEST || TEST_FIXTURES
        return home.child("MockSystem")
        #else
        return URL(fileURLWithPath:"/")
        #endif
    }
    private func metadata(_ file: URL) -> Data? {
        guard let st = try? info(file), st.st_mode & S_IFMT == S_IFREG, st.st_size < 2_097_152 else { return nil }
        return try? Data(contentsOf:file)
    }
    private func lookup(_ p: Product) -> ClientVersion? {
        if !["claude","gemini"].contains(p.id) {
            for root in [home.child("Applications"),global.child("Applications")] {
                for name in p.apps {
                    guard let data = metadata(root.child(name+".app/Contents/Info.plist")),
                          let dict = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any] else { continue }
                    func field(_ key: String) -> String? {
                        let value = (dict[key] as? String ?? (dict[key] as? NSNumber)?.stringValue ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                        return ClientVersion.valid(value) ? value : nil
                    }
                    let build = field("CFBundleVersion")
                    if let v = field("CFBundleShortVersionString") ?? build { return ClientVersion(version:v,build:build) }
                }
            }
        }
        let packages = ["gemini":"@google/gemini-cli", "claude":"@anthropic-ai/claude-code", "codex":"@openai/codex", "dsh":"@deepseek-ai/dsh"]
        guard let package = packages[p.id] else { return nil }
        for prefix in [home.child(".npm-global"),home.child(".local"),global.child("opt/homebrew"),global.child("usr/local")] {
            guard let raw = metadata(prefix.child("lib/node_modules/\(package)/package.json")),
                  let dict = try? JSONSerialization.jsonObject(with:raw) as? [String:Any], dict["name"] as? String == package,
                  let v = dict["version"] as? String, ClientVersion.valid(v) else { continue }
            return ClientVersion(version:v,cli:true)
        }
        return nil
    }
    func snapshot(_ paths: [String]) -> [String:ClientVersion] {
        let ids = Set(paths.compactMap(clientID))
        var result = [String:ClientVersion]()
        for p in products where ids.contains(p.id) { result[p.id] = lookup(p) }
        return result
    }
    func compare(_ meta: Overview) -> [VersionRow] {
        let ids = Set(meta.ids.compactMap(clientID)), now = snapshot(meta.ids)
        return products.filter { ids.contains($0.id) }.map { p in
            VersionRow(id:p.id,name:p.name,then:meta.clients?[p.id],now:now[p.id],legacy:meta.clients == nil)
        }
    }
}

struct VersionRow: Identifiable, Equatable {
    let id: String, name: String, then: ClientVersion?, now: ClientVersion?, legacy: Bool
    enum Status: String { case same = "一致", changed = "版本不同", build = "构建不同", unknown = "无法核对", kind = "类型不同" }
    var status: Status {
        guard let then, let now else { return .unknown }
        if then.cli != now.cli { return .kind }
        if then.version != now.version { return .changed }
        if then.build != now.build { return then.build == nil || now.build == nil ? .unknown : .build }
        return .same
    }
    var source: String { then?.text ?? (legacy ? "旧包未记录" : "未检测到") }
    var local: String { now?.text ?? "未检测到" }
}

extension Array where Element == VersionRow {
    var risk: String? {
        let changed = filter { $0.status == .changed || $0.status == .build }.count
        let other = filter { $0.status == .unknown || $0.status == .kind }.count
        var parts = [String]()
        if changed > 0 { parts.append("\(changed) 款版本或构建不同") }
        if other > 0 { parts.append("\(other) 款无法核对") }
        return parts.isEmpty ? nil : parts.joined(separator:"，") + "。数据可能不兼容，建议先安装与备份时相同的版本。"
    }
}
