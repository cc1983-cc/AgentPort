import SwiftUI
import AppKit
import UniformTypeIdentifiers

#if UI_TEST
let home = URL(fileURLWithPath:CommandLine.arguments[1]).child("Demo")
let bundle = URL(fileURLWithPath:CommandLine.arguments[2])
#else
let home = fm.homeDirectoryForCurrentUser
let bundle = Bundle.main.bundleURL
#endif
private func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(nsColor: NSColor(name:nil) { appearance in
        let rgb = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha:1)
    })
}
private let accent = adaptive(0x125ECD,0x79B9FF)
private let primaryButton = adaptive(0x125ECD,0x2169C6)
private let ink = adaptive(0x14263D,0xF0F4FC)
private let muted = adaptive(0x57667D,0xB2C1D7)
private let pale = adaptive(0xEFF5FC,0x24344A)
private let surface = adaptive(0xFFFFFF,0x1B2432)
private let canvas = adaptive(0xF9FAFD,0x0F151F)
private let stroke = adaptive(0xDBE3EE,0x354458)

private func warning(_ ids: [String]) throws {
    var names = Set<String>()
    for id in ids {
        if let product = catalog[id] {
            if product.id == "projects" { names.insert(id == "WorkBuddy" ? "WorkBuddy" : (id == "Documents/Codex" ? "Codex" : "DeepSeek Harness")) }
            else { names.formUnion(product.apps) }
        }
    }
    let active = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
        let name = app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
        return names.contains(name) ? name : nil
    }
    if !active.isEmpty { throw Failure("请先用 ⌘Q 完全退出以下应用，再重试：\n\n" + Set(active).sorted().joined(separator: "、") + "\n\n也请停止相关命令行任务和后台服务。只关闭窗口可能不会退出应用。") }
}

final class Job {
    let cancel = Progress(totalUnitCount: 1)
    var last: TimeInterval = 0
    var phase: TransferUpdate.Phase?
    func sink(_ model: Model) -> ProgressSink {
        { [self] update in
            if cancel.isCancelled { throw Failure("操作已取消。") }
            let now = ProcessInfo.processInfo.systemUptime
            if now - last > 0.10 || phase != update.phase {
                last = now; phase = update.phase
                DispatchQueue.main.async {
                    guard model.job === self else { return }
                    model.status = update.phase.rawValue; model.update = update
                }
            }
        }
    }
}

struct Group: Identifiable {
    let id: String, name: String, sources: [Source]
    var symbol: String {
        switch id {
        case "dsh": return "square.stack.3d.up.fill"
        case "buddy": return "briefcase.fill"
        case "codex": return "terminal.fill"
        case "doubao", "doubaoDesktop": return "bubble.left.and.bubble.right.fill"
        case "projects": return "folder.fill"
        default: return "shippingbox.fill"
        }
    }
    var color: Color {
        switch id {
        case "dsh": return accent
        case "buddy": return .teal
        case "codex": return ink
        case "projects": return .orange
        default: return .indigo
        }
    }
}

final class Model: ObservableObject {
    @Published var restore = false
    @Published var groups: [Group] = []
    @Published var selected: Set<String> = []
    @Published var parent = home.child("Downloads")
    @Published var archive: URL?
    @Published var pass = ""
    @Published var repeatPass = ""
    @Published var plan: RestorePlan?
    @Published var preview = [String]()
    @Published var status = ""
    @Published var update: TransferUpdate?
    @Published var job: Job?
    @Published var committing = false
    @Published var message = ""
    @Published var result = ""
    @Published var resultURL: URL?
    @Published var showPaths = false
    var extras = [Source]()
    var picked: [Source] { groups.filter { selected.contains($0.id) }.flatMap(\.sources) }
    var active: [Group] { groups.filter { !$0.sources.isEmpty } }
    var ready: Bool {
        restore ? (archive != nil && !pass.isEmpty) : (!picked.isEmpty && pass.count >= 8 && pass == repeatPass)
    }
    init() {
        detect()
        let nearby = (try? fm.contentsOfDirectory(at: bundle.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles))?.filter { $0.pathExtension.lowercased() == "aport" } ?? []
        if nearby.count == 1 { archive = nearby.first; restore = true }
    }
    func detect() {
        let found = discover(home)
        groups = products.compactMap { p in
            let src = found.filter { $0.group == p.id }
            if src.isEmpty && !["dsh","buddy","codex","doubao"].contains(p.id) { return nil }
            return Group(id:p.id, name:p.name, sources:src)
        } + extras.map { Group(id:$0.id, name:$0.title, sources:[$0]) }
        selected = Set(active.map(\.id))
    }
    func reset() { pass = ""; repeatPass = ""; plan = nil; preview = [] }
    func selectFolder(extra: Bool) {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.canCreateDirectories = true; p.showsHiddenFiles = extra; p.allowsMultipleSelection = false
        p.directoryURL = extra ? home : parent
        p.prompt = extra ? "添加目录" : "存到这里"
        if p.runModal() == .OK, let u = p.url?.resolvingSymlinksInPath() {
            if !extra { parent = u; return }
            let id = "extra:" + u.lastPathComponent
            guard u.pathComponents.count > 2, !home.within(u), !extras.contains(where: { $0.id == id }), !groups.flatMap(\.sources).contains(where: { $0.url.within(u) || u.within($0.url) }) else {
                message = "请选择独立的 Agent 数据目录，不要选择主目录、重复名称或已列出的目录及其上下层。"; return
            }
            let src = Source(id:id, url:u)
            extras.append(src); groups.append(Group(id:id, name:src.title, sources:[src])); selected.insert(id)
        }
    }
    func selectArchive() {
        let p = NSOpenPanel(); p.prompt = "打开备份包"; p.allowsMultipleSelection = false
        if let type = UTType(filenameExtension: "aport") { p.allowedContentTypes = [type] }
        if p.runModal() == .OK, let url = p.url { reset(); archive = url }
    }
    func perform(_ title: String, _ task: @escaping (Job) throws -> (() -> Void)) {
        let j = Job(); job = j; status = title; update = nil; committing = false
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            let activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated, .idleSystemSleepDisabled], reason:"AgentPort 迁移")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let finish = try task(j)
                DispatchQueue.main.async { self.job = nil; finish() }
            } catch {
                DispatchQueue.main.async { self.job = nil; self.message = error.localizedDescription }
            }
        }
    }
    func start() {
        let password = pass
        if restore, let file = archive {
            if let plan { confirm(plan); return }
            perform("正在解锁备份") { [self] j in
                let report = try readPack(file, password:password, progress:j.sink(self))
                let target = RestorePlan(home:home, file:file, report:report, tag:timestamp())
                let list = try target.inspect(app:bundle)
                return { self.plan = target; self.preview = list }
            }
        } else {
            let sources = picked, folder = parent
            do { try warning(sources.map(\.id)) } catch { message = error.localizedDescription; return }
            perform("正在准备备份") { [self] j in
                let (kit, report) = try makeKit(sources,home:home,parent:folder,app:bundle,password:password,progress:j.sink(self))
                return {
                    self.reset(); self.resultURL = kit
                    self.result = "已完成备份和完整性校验\n\(report.stats.text) · 跳过 \(report.stats.skipped) 项\n\n请将整个文件夹拷到新 Mac，打开其中的 AgentPort。请单独保管密码。\n\n" + kit.path
                }
            }
        }
    }
    func confirm(_ target: RestorePlan) {
        let password = pass, ids = target.report.overview.ids
        do { try warning(ids) } catch { message = error.localizedDescription; return }
        let alert = NSAlert(); alert.messageText = "确认替换预览中的数据？"
        alert.informativeText = "请确认备份来自你信任的设备，插件和任务可能运行代码。退出对应程序并停止命令行任务。将整目录替换，不合并；旧数据保留在主目录。"
        alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"确认还原").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        perform("正在准备还原") { [self] j in
            let copy = try target.run(password:password,app:bundle,beforeCommit:{
                try DispatchQueue.main.sync {
                    guard !j.cancel.isCancelled else { throw Failure("操作已取消。") }
                    try warning(ids); self.committing = true; self.status = "正在切换目录，请勿退出"
                }
            },progress:j.sink(self))
            return {
                self.reset(); self.resultURL = copy ?? home
                self.result = "已还原 \(target.report.stats.text)\n请检查工作区路径，并在需要时重新登录。\n\n" + (copy.map { "原数据保留在：\n"+$0.path } ?? "没有替换旧目录。") + (ids.contains(where: { $0.hasPrefix("extra:") }) ? "\n自选目录已存入主目录的 AgentPort 导入文件夹。" : "")
                self.detect()
            }
        }
    }
}

private extension View {
    func panel() -> some View {
        self.padding(19).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .background(surface,in:RoundedRectangle(cornerRadius:17)).overlay(RoundedRectangle(cornerRadius:17).stroke(stroke))
            .shadow(color:.black.opacity(0.055),radius:6,y:3)
    }
    func input() -> some View {
        self.textFieldStyle(.plain).padding(.horizontal,12).frame(height:37).background(pale.opacity(0.7),in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(stroke))
    }
}
private struct TransferCard: View {
    @ObservedObject var m: Model
    let job: Job
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
    private var counts: String {
        guard let u = m.update else { return "正在准备数据" }
        if let total = u.total { return "\(u.stats.files) / \(total.files) 个文件" }
        return "\(u.stats.files) 个文件"
    }
    private var amount: String {
        guard let u = m.update else { return "" }
        if let total = u.total { return "\(size(u.stats.bytes)) / \(size(total.bytes))" }
        return size(u.stats.bytes)
    }
    private var icon: String {
        switch m.update?.phase {
        case .scan: return "folder.badge.questionmark"
        case .verify: return "checkmark.shield.fill"
        case .extract, .commit: return "arrow.down.doc.fill"
        case .done: return "checkmark.circle.fill"
        default: return "shippingbox.fill"
        }
    }
    var body: some View {
        let fraction = m.update?.fraction ?? 0
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:icon).font(.system(size:20)).foregroundStyle(accent)
                    .frame(width:44,height:44).background(pale,in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:4) {
                    Text(m.status).font(.system(size:17,weight:.semibold))
                    Text(m.update?.label ?? "请稍候").foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text("\(m.update?.percent ?? 0)%").font(.system(size:28,weight:.bold,design:.rounded)).monospacedDigit().foregroundStyle(accent)
            }
            VStack(spacing:9) {
                GeometryReader { g in
                    ZStack(alignment:.leading) {
                        Capsule().fill(stroke)
                        Capsule().fill(LinearGradient(colors:[primaryButton,adaptive(0x2E99F2,0x67CFFF)],startPoint:.leading,endPoint:.trailing))
                            .frame(width:g.size.width * fraction).animation(.easeOut(duration:0.12),value:fraction)
                    }
                }.frame(height:10).accessibilityElement().accessibilityLabel("总进度").accessibilityValue("\(m.update?.percent ?? 0)%")
                HStack { Text(counts); Spacer(); Text(amount) }.monospacedDigit().foregroundStyle(muted).font(.system(size:12))
            }
            Divider()
            HStack {
                Label(m.committing && !job.cancel.isCancelled ? "切换目录期间请勿退出" : "请保持硬盘连接", systemImage:"externaldrive").font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                Button(job.cancel.isCancelled ? "正在取消…" : "取消操作") { job.cancel.cancel(); m.committing = true }.disabled(m.committing)
            }
        }.padding(25).frame(width:442).background(surface,in:RoundedRectangle(cornerRadius:19))
            .overlay(RoundedRectangle(cornerRadius:19).stroke(stroke)).shadow(color:.black.opacity(0.22),radius:20,y:8)
    }
}
struct Root: View {
    @ObservedObject var m: Model
    func heading(_ label: String, _ icon: String) -> some View {
        Label(label,systemImage:icon).font(.system(size:16,weight:.semibold)).foregroundStyle(ink)
    }
    func note(_ text: String, _ symbol: String) -> some View {
        HStack(alignment:.top,spacing:8) {
            Image(systemName:symbol).foregroundColor(accent)
            Text(text).font(.system(size:12)).foregroundStyle(muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(12).background(pale,in:RoundedRectangle(cornerRadius:10))
    }
    var sources: some View {
        VStack(spacing:10) {
            HStack {
                heading("备份范围", "square.stack.3d.up")
                Spacer()
                Button(m.selected.count == m.active.count && !m.active.isEmpty ? "全不选" : "全选") {
                    m.selected = m.selected.count == m.active.count ? [] : Set(m.active.map(\.id))
                }.disabled(m.active.isEmpty)
                Button { m.detect() } label: { Image(systemName:"arrow.clockwise") }.help("重新检测并全选")
            }.buttonStyle(.plain).foregroundColor(accent)
            Divider()
            ScrollView {
                VStack(spacing:5) {
                    ForEach(m.groups) { g in
                        let on = m.selected.contains(g.id)
                        Button {
                            if on { m.selected.remove(g.id) } else { m.selected.insert(g.id) }
                        } label: {
                            HStack(spacing:11) {
                                Image(systemName:g.symbol).font(.system(size:16)).foregroundColor(g.color).frame(width:34,height:34).background(g.color.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                                VStack(alignment:.leading,spacing:3) {
                                    Text(g.name).font(.system(size:14,weight:.medium)).lineLimit(1)
                                    Text(g.sources.isEmpty ? "未检测到本地数据" : (g.id.hasPrefix("extra:") ? "自选目录 · 独立导入" : "\(g.sources.count) 处数据  ·  \(g.sources[0].url.lastPathComponent)" )).font(.system(size:11)).lineLimit(1).foregroundStyle(muted)
                                }
                                Spacer()
                                Image(systemName:on ? "checkmark.circle.fill" : "circle").font(.system(size:18)).foregroundColor(on ? accent : .secondary.opacity(0.4))
                            }.padding(.horizontal,10).frame(height:55).background(on ? pale.opacity(0.75) : Color.clear,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(g.sources.isEmpty).opacity(g.sources.isEmpty ? 0.55 : 1).help(g.sources.map(\.url.path).joined(separator:"\n"))
                    }
                }.padding(.trailing,5)
            }
            Divider()
            HStack {
                Button { m.selectFolder(extra:true) } label: { Label("添加目录",systemImage:"plus.circle") }
                Spacer()
                Button("查看已选位置 (\(m.picked.count))") { m.showPaths = true }.disabled(m.picked.isEmpty)
            }.buttonStyle(.plain).foregroundStyle(accent)
        }.panel()
    }
    var inspection: some View {
        VStack(alignment:.leading,spacing:14) {
            heading("还原预览", "doc.text.magnifyingglass")
            Divider()
            if let plan = m.plan {
                Text(plan.report.overview.date.formatted(date:.abbreviated,time:.shortened)).font(.headline)
                Text("\(plan.report.stats.text) · 备份时跳过 \(plan.report.stats.skipped) 项").foregroundStyle(muted)
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        ForEach(m.preview.indices,id:\.self) { i in Text(m.preview[i]).font(.system(size:12,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                    }
                }
                note(plan.report.overview.origin == home.path ? "目标为当前主目录。已有数据将整目录替换，不会合并。" : "已将根目录映射到当前用户。配置或会话内写死的绝对路径仍需手动调整。", "arrow.triangle.branch")
            } else {
                Spacer()
                VStack(spacing:15) {
                    Image(systemName:"lock.doc.fill").font(.system(size:48)).foregroundStyle(accent).frame(width:98,height:98).background(pale,in:Circle())
                    Text("先校验，再还原").font(.title3.bold())
                    Text("打开加密包并输入密码，查看将要新建\n或替换的位置。校验不会更改本机数据。").foregroundStyle(muted).multilineTextAlignment(.center).lineSpacing(4)
                }.frame(maxWidth:.infinity)
                Spacer()
            }
        }.panel()
    }
    var settings: some View {
        VStack(alignment:.leading,spacing:13) {
            heading(m.restore ? "选择备份包" : "保存位置",m.restore ? "shippingbox" : "externaldrive")
            Button { if m.restore { m.selectArchive() } else { m.selectFolder(extra:false) } } label: {
                HStack {
                    Image(systemName:m.restore ? "doc.zipper" : "folder.fill").foregroundStyle(accent)
                    Text(m.restore ? (m.archive?.lastPathComponent ?? "打开 .aport 文件") : m.parent.path).lineLimit(1).truncationMode(.middle)
                    Spacer(); Text("选择").foregroundStyle(accent)
                }.input().contentShape(Rectangle())
            }.buttonStyle(.plain).help(m.restore ? (m.archive?.path ?? "") : m.parent.path)
            Text(m.restore ? "仅还原自己创建或来源可信的备份。" : "自动创建文件夹，内含应用、加密包和说明。").font(.system(size:12)).foregroundStyle(muted)
            Divider().padding(.vertical,2)
            heading("备份密码", "lock")
            SecureField(m.restore ? "请输入备份时设置的密码" : "至少 8 个字符，建议使用长密码",text:$m.pass).input().disabled(m.plan != nil)
            if !m.restore {
                SecureField("再次输入密码",text:$m.repeatPass).input()
                let mismatch = !m.repeatPass.isEmpty && m.repeatPass != m.pass
                Text(mismatch ? "两次密码不一致" : "密码不随包保存，遗忘后无法找回。").font(.system(size:12)).foregroundColor(mismatch ? .red : muted)
            } else if m.plan != nil {
                Label("完整性校验通过",systemImage:"checkmark.seal.fill").foregroundColor(.green)
            }
            Spacer(minLength:2)
            note(m.restore ? "还原前请退出对应工具。旧数据会保留在主目录，自选目录单独导入。请按需重新登录。" : "请先退出所选工具和命令行任务。含本地配置、插件、任务与会话；不迁移钥匙串和部分登录文件。", "info.circle")
            Button { m.start() } label: {
                Label(m.restore ? (m.plan == nil ? "校验并预览" : "一键还原") : "一键备份", systemImage:m.restore ? "arrow.down.to.line" : "arrow.up.to.line").font(.system(size:15,weight:.semibold)).frame(maxWidth:.infinity).frame(height:43).foregroundStyle(.white).background(m.ready ? primaryButton : primaryButton.opacity(0.55),in:RoundedRectangle(cornerRadius:11))
            }.buttonStyle(.plain).disabled(!m.ready)
        }.panel()
    }
    var body: some View {
        ZStack {
            LinearGradient(colors:[pale,canvas],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
            VStack(spacing:17) {
                HStack(spacing:12) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:54,height:54)
                    VStack(alignment:.leading,spacing:2) {
                        Text("AgentPort").font(.system(size:23,weight:.bold,design:.rounded))
                        Text("智能体数据迁移助手").foregroundStyle(muted).font(.system(size:12))
                    }
                    Spacer()
                    Picker("模式",selection:$m.restore) { Text("备份").tag(false); Text("还原").tag(true) }.labelsHidden().pickerStyle(.segmented).frame(width:200).controlSize(.large).onChange(of:m.restore) { _ in m.reset() }
                }
                HStack(spacing:16) {
                    if m.restore { inspection } else { sources }
                    settings.frame(width:368)
                }
                HStack {
                    Label("离线处理   ·   AES-256 加密",systemImage:"lock.shield.fill").foregroundStyle(muted)
                    Spacer()
                    Button("使用说明") { NSWorkspace.shared.open(bundle.child("Contents/Resources/使用说明.txt")) }.buttonStyle(.plain).foregroundStyle(accent)
                }.font(.system(size:12))
            }.padding(.horizontal,26).padding(.top,12).padding(.bottom,18).disabled(m.job != nil)
            if let job = m.job {
                Color.black.opacity(0.34).ignoresSafeArea()
                TransferCard(m:m, job:job)
            }
        }.frame(width:850,height:600).foregroundStyle(ink).tint(accent)
        .onChange(of:m.job != nil) { busy in
            Delegate.busy = busy
            NSApp.windows.first(where: { $0.title == "AgentPort" })?.standardWindowButton(.closeButton)?.isEnabled = !busy
        }
        .sheet(isPresented:$m.showPaths) {
            VStack(alignment:.leading,spacing:15) {
                heading("将备份的位置", "folder")
                ScrollView { Text(m.picked.map(\.url.path).joined(separator:"\n\n")).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                Text("自选目录会导入独立文件夹，不会自动覆盖原路径。配置中仍可能包含敏感信息，请妥善保管。").foregroundStyle(muted)
                HStack { Spacer(); Button("完成") { m.showPaths = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width:580,height:420)
        }
        .alert("操作未完成",isPresented:Binding(get:{ !m.message.isEmpty }, set:{ if !$0 { m.message = "" } })) { Button("知道了") {} } message: { Text(m.message) }
        .alert("迁移助手",isPresented:Binding(get:{ !m.result.isEmpty }, set:{ if !$0 { m.result = "" } })) {
            Button("打开文件夹") { if let url = m.resultURL { NSWorkspace.shared.open(url) } }; Button("完成",role:.cancel) {}
        } message: { Text(m.result) }
    }
}

private class Delegate: NSObject, NSApplicationDelegate {
    static var busy = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.busy { NSSound.beep(); return .terminateCancel }
        return .terminateNow
    }
}
#if !UI_TEST
@main struct AgentPort: App {
    @StateObject private var model = Model()
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        Window("AgentPort",id:"main") { Root(m:model) }.windowResizability(.contentSize)
    }
}
#endif
