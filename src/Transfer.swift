import Foundation

func timestamp() -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: Date()) + "-" + UUID().uuidString.prefix(5)
}
func moveNew(_ src: URL, _ dst: URL) throws {
    guard renamex_np(src.path, dst.path, UInt32(RENAME_EXCL)) == 0 else {
        throw Failure("不能移动到 \(dst.path)：\(String(cString: strerror(errno)))。请检查权限，并确保数据和主目录在同一宗卷。")
    }
}
#if TEST_FIXTURES
// Only the legacy regression suite still constructs 1.7-style application kits.
func makeKit(_ sources: [Source], home: URL, parent: URL, app: URL, password: String, progress: ProgressSink) throws -> (URL, Report) {
    guard password.count >= 8 else { throw Failure("密码至少需要 8 个字符。") }
    try checkSources(sources, output: parent)
    guard !parent.resolvingSymlinksInPath().within(app.resolvingSymlinksInPath()) else { throw Failure("不能把备份放进应用本身。") }
    let name = "AgentPort-" + timestamp()
    let tmp = parent.child("." + name + ".building"), kit = parent.child(name)
    try mkdirPrivate(tmp)
    var finished = false
    defer { if !finished { try? fm.removeItem(at: tmp) } }
    let file = tmp.child(name + ".aport")
    let report = try pack(sources, home: home, output: file, password: password, progress: progress)
    _ = try readPack(file, password: password, expected: report, progress: progress)
    try progress(TransferUpdate(.copy, "正在复制应用", report.stats, report.stats, 0.98))
    try fm.copyItem(at: app, to: tmp.child("AgentPort.app"))
    let help = app.child("Contents/Resources/使用说明.txt")
    if fm.fileExists(atPath: help.path) { try fm.copyItem(at: help, to: tmp.child("使用说明.txt")) }
    try progress(TransferUpdate(.copy, "正在保存迁移包", report.stats, report.stats, 0.99))
    try moveNew(tmp, kit); finished = true
    try? progress(TransferUpdate(.done, "已保存迁移包", report.stats, report.stats, 1))
    return (kit, report)
}
#endif

struct RestorePlan {
    let home: URL, file: URL, report: Report, tag: String
    var work: URL { home.child(".AgentPort-stage-" + tag) }
    var recovery: URL { home.child("AgentPort 还原前副本 " + tag) }
    var targets: [URL] {
        report.overview.ids.map { id in
            if catalog[id] != nil { return home.child(id) }
            return home.child("AgentPort 导入 " + tag).child(String(id.dropFirst(6)))
        }
    }
    func inspect(app: URL) throws -> [String] {
        var lines = [String]()
        for dest in targets {
            for protected in [file, app] where protected.resolvingSymlinksInPath().within(dest.resolvingSymlinksInPath()) {
                throw Failure("当前应用或备份包位于将被替换的目录内。请先把整套迁移包移到下载文件夹或移动硬盘，再从那里打开。")
            }
            try checkParents(dest, create: false)
            let existing = try info(dest)
            #if !GUARD_OLD_ENGINE
            if existing != nil && (report.overview.flavor == .light || report.overview.scope?.customized == true) {
                throw Failure("自定义或旧版轻量备份只保存了部分文件，不能替换本机已有数据。请从「我的备份」中挑选需要的内容还原。")
            }
            #endif
            if let st = existing, ![S_IFREG, S_IFDIR].contains(st.st_mode & S_IFMT) { throw Failure("目标是链接或特殊文件，已停止：\(dest.path)") }
            lines.append((existing == nil ? "新建  " : "替换  ") + "~" + dest.path.dropFirst(home.path.count))
        }
        return lines
    }
    private func checkParents(_ dest: URL, create: Bool) throws {
        var path = home
        guard dest.within(home), dest != home else { throw Failure("目标不在允许的主目录内，已停止还原。") }
        for component in dest.pathComponents.dropFirst(home.pathComponents.count).dropLast() {
            path = path.child(component)
            if let st = try info(path) {
                guard st.st_mode & S_IFMT == S_IFDIR else { throw Failure("目标上层不是普通目录：\(path.path)") }
            } else if create { try mkdirPrivate(path) }
        }
    }
    func run(password: String, reviewed:LocalPolicy?=nil, keepLocal:Bool=false, app: URL, beforeCommit: () throws -> Void, progress: ProgressSink) throws -> URL? {
        _ = try inspect(app: app)
        let approved=try validatedPolicy(reviewed,keepLocal:keepLocal)
        try mkdirPrivate(work)
        var keepWork = false
        defer { if !keepWork { try? fm.removeItem(at: work) } }
        _ = try readDelivery(file, home:home, password: password, expected: report, staging: work, progress: progress)
        try progress(TransferUpdate(.commit, "正在检查还原目标", report.stats, report.stats, 0.96))
        let lines = try inspect(app: app)
        for i in targets.indices {try approved.checkBeforeSwap(i,plan:self)}
        try beforeCommit()
        guard try inspect(app:app)==lines, try policy()==approved else {throw Failure("还原位置或授权状态已变化，请重新预览。")}
        try mkdirPrivate(recovery)
        let log = recovery.child("目录对照.txt")
        let paths = targets
        var old = [Int](), applied = [Int]()
        do {
            let note = lines.enumerated().map { "\($0.offset)  →  \($0.element)" }.joined(separator: "\n")
            // Complete the recovery map in the private folder before any swap.
            // Foundation's atomic writer may otherwise use a different volume's scratch area.
            let map = try createFile(log)
            try map.write(contentsOf:Data(("退出所有相关应用后，按编号将旧文件或目录放回对应位置。新建项没有旧副本。\n\n" + note).utf8))
            try map.synchronize(); try map.close()
            for (i, dest) in paths.enumerated() {
                try checkParents(dest, create: true)
                try approved.checkBeforeSwap(i,plan:self)
                let exists=try info(dest) != nil
                #if !GUARD_OLD_ENGINE
                if exists && (report.overview.flavor == .light || report.overview.scope?.customized == true) {throw Failure("自定义或旧版轻量备份不能替换已有目录。请改为挑选还原。")}
                #endif
                if exists {
                    try moveNew(dest, recovery.child(String(i))); old.append(i)
                }
                try approved.checkOriginal(i,plan:self,moved:exists)
                try moveNew(work.child(String(i)), dest); applied.append(i)
                // After commit begins, a cancellation must never interrupt the swap.
                try? progress(TransferUpdate(.commit, "已切换 \(i+1)/\(paths.count) 处", report.stats, report.stats, 0.96 + 0.03 * Double(i+1) / Double(paths.count)))
            }
        } catch {
            var failed = false
            for i in applied.reversed() {
                do { try moveNew(paths[i], work.child(String(i))) } catch { failed = true }
            }
            for i in old.reversed() {
                do { try moveNew(recovery.child(String(i)), paths[i]) } catch { failed = true }
            }
            if failed {
                keepWork = true
                throw Failure("自动回滚未完成。请勿启动相关应用。检查旧副本：\(recovery.path) 和暂存目录：\(work.path)")
            }
            try? fm.removeItem(at: log); try? fm.removeItem(at: recovery)
            throw Failure("还原中止，已回滚。\n" + error.localizedDescription)
        }
        try? progress(TransferUpdate(.done, "已还原全部目录", report.stats, report.stats, 1))
        if old.isEmpty { try? fm.removeItem(at: log); try? fm.removeItem(at: recovery); return nil }
        return recovery
    }
}
