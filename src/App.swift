import SwiftUI
import AppKit

#if UI_TEST
let home = URL(fileURLWithPath:CommandLine.arguments[1]).child("Demo")
let bundle = URL(fileURLWithPath:CommandLine.arguments[2])
#else
let home = fm.homeDirectoryForCurrentUser
let bundle = Bundle.main.bundleURL
#endif
let appVersion = Bundle(url:bundle)?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.95b"

struct AgentPortLogo: View {
    @Environment(\.colorScheme) private var scheme
    let width: CGFloat
    static let light = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort-Logo.png"))
    static let dark = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort-Logo-Dark.png"))
    var body: some View {
        if let logo = scheme == .dark ? Self.dark : Self.light {
            Image(nsImage:logo).resizable().renderingMode(.original).interpolation(.high)
                .scaledToFit().frame(width:width).accessibilityLabel("AgentPort")
        } else {
            Text("AgentPort").font(.system(size:21,weight:.bold,design:.rounded))
        }
    }
}

func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(nsColor: NSColor(name:nil) { appearance in
        let rgb = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha:1)
    })
}

func warning(_ ids: [String]) throws {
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

// The window observes job identity only. Per-file activity must never invalidate
// the library, changing layout or re-filtering thousands of rows under a panel.
final class Job: ObservableObject {
    @Published private(set) var event:TransferUpdate?
    @Published var title = ""
    var clock=TransferClock()
    let cancel = Progress(totalUnitCount: 1)
    var last: TimeInterval = 0
    var phase: TransferUpdate.Phase?
    private var cleaning=false
    func sink(_ model: Model) -> ProgressSink {
        { [self] update in
            if cancel.isCancelled { throw Failure("操作已取消。") }
            let now = ProcessInfo.processInfo.systemUptime
            let isCleanup=update.phase == .verify && update.label=="试还原 · 清理本机暂存"
            if now - last >= 0.10 || phase != update.phase || cleaning != isCleanup || update.label=="正在写入最后一块数据" {
                last = now; phase = update.phase;cleaning=isCleanup
                DispatchQueue.main.async {
                    guard model.job === self else { return }
                    self.clock.observe(update,at:now)
                    if !model.committing && self.title != update.phase.rawValue { self.title = update.phase.rawValue }
                    self.event = update
                }
            }
        }
    }
}

struct AppGroup: Identifiable {
    let id: String, name: String, sources: [Source]
    let icon:NSImage?
    var initials:String { ["dsh":"DSH","buddy":"WB","doubao":"豆工","doubaoDesktop":"豆包","claude":"CC","codex":"CX","cursor":"Cu","gemini":"G"][id] ?? String(name.prefix(2)) }
}

final class Model: ObservableObject {
    @Published var merging = false
    let flow = MergeFlow()
    @Published var restore = false
    @Published var step = 0
    @Published var versions = [String:ClientVersion]()
    @Published var comparison = [VersionRow]()
    @Published var acknowledged = false
    @Published var groups: [AppGroup] = []
    @Published var selected: Set<String> = []
    @Published var parent = bundle.deletingLastPathComponent()
    @Published var archive: URL?
    @Published var libraryFolder = bundle.deletingLastPathComponent()
    @Published var backups = [BackupItem]()
    @Published var listing = false
    @Published var libraryError = ""
    @Published var checkedArchive:URL?
    @Published var checkSummary=""
    @Published var showLibrary = false
    private var generation=UUID()
    private var launchScan=true
    @Published var pass = "" {didSet {if oldValue != pass {checkedArchive=nil;checkSummary=""}}}
    @Published var repeatPass = ""
    @Published var plan: RestorePlan?
    @Published var preview = [String]()
    var status:String { get {job?.title ?? ""} set {job?.title=newValue} }
    var update:TransferUpdate? {job?.event}
    @Published var job: Job?
    @Published var committing = false
    @Published var message = ""
    @Published var result = ""
    @Published var resultURL: URL?
    @Published var showPaths = false
    @Published var extras = [Source]()
    @Published var omitWorkspaces = Set<String>()
    @Published var inaccessible = [String]()
    @Published var audit = [String]()
    @Published var showAudit = false
    @Published var scope = BackupScope()
    @Published var showAccess = false
    @Published var accessDone = Set<String>()
    @Published var inventory:DSHInventory?
    @Published var showEnvironment = false
    @Published var environmentPage = 0
    @Published var policy:LocalPolicy?
    @Published var consent = false
    @Published var health:HealthReport?
    @Published var restored:Overview?
    @Published var repairReceipt:URL?
    var currentScope:BackupScope { scope.limited(to:picked) }
    var supportsEnvironment:Bool { picked.contains { $0.id==".dsh" } }
    var flavor:BackupFlavor { supportsEnvironment ? .environment : .full }
    func showReport(_ page:Int=0) {environmentPage=page;showEnvironment=true}
    var motionPhase:Double? {
        #if UI_TEST
        return phase
        #else
        return nil
        #endif
    }
    #if UI_TEST
    @Published var previewMode:MigrationMode = .direct
    @Published var phase:Double? = 0.44
    #endif
    var picked: [Source] { groups.filter { selected.contains($0.id) }.flatMap(\.sources).filter { !omitWorkspaces.contains($0.id) } + extras }
    var active: [AppGroup] { groups.filter { !$0.sources.isEmpty } }
    var ready: Bool {
        guard job == nil else { return false }
        if step == 3 { return resultURL != nil }
        if restore {
            guard archive != nil && !pass.isEmpty else { return false }
            return step == 0 ? !listing : (plan != nil && policy != nil && (comparison.risk == nil || acknowledged) && (step != 2 || policy?.needsConsent != true || consent))
        }
        return !picked.isEmpty && (step == 0 || (pass.count >= 8 && pass == repeatPass)) && (step != 2 || flavor != .environment || inventory != nil)
    }
    func advance() {
        guard ready else { return }
        launchScan=false
        switch (restore,step) {
        case (_,3): if let resultURL { if restore { NSWorkspace.shared.open(resultURL) } else { NSWorkspace.shared.activateFileViewerSelecting([resultURL]) } }
        case (true,0):
            guard let archive else {return}
            let secret=pass
            useForMerge(archive);flow.password=secret;flow.add(self,browse:true)
        case (_,2): start()
        case (false,1):
            do {
                try validateDestination(picked,parent:parent,app:bundle)
                if flavor == .environment { scanSource(review:true) }
                else { inventory=nil;step=2 }
            }
            catch { message = error.localizedDescription }
        default: step += 1
        }
    }
    func scanSource(review:Bool) {
        guard supportsEnvironment,job==nil else {return}
        launchScan=false
        let ids=picked.map(\.id)
        perform("正在核对 DSH 环境") { [self] j in
            let data=try DSHInventory.scan(home:home,ids:ids)
            guard !j.cancel.isCancelled else {throw Failure("操作已取消。")}
            return { self.inventory=data; if review {self.step=2} else {self.showReport()} }
        }
    }
    func back() {
        guard job == nil, step > 0 else { return }
        if step == 3 { reset(); return }
        step -= 1
        consent=false
        if restore && step == 0 { clearReview() }
    }
    func clearReview() {
        plan = nil; preview = []; comparison = []; acknowledged = false; policy=nil;consent=false
        inventory=nil;restored=nil;health=nil;repairReceipt=nil;showEnvironment=false
    }
    func recheck() {
        guard let plan else { return }
        comparison = ClientProbe(home:home).compare(plan.report.overview)
        acknowledged = false
    }
    init() {
        detect()
        reloadLibrary()
    }
    func choose(_ file:URL?) {
        checkedArchive=nil;checkSummary=""
        pass=""; repeatPass=""; clearReview(); archive=file
    }
    func verifyOnly() {
        guard job==nil,let file=archive,!pass.isEmpty else {return}
        let secret=pass
        checkedArchive=nil;checkSummary=""
        perform("只校验，不还原") { [self] job in
            let result=try readDelivery(file,home:home,password:secret,progress:job.sink(self))
            return { self.checkedArchive=file;self.checkSummary="校验通过 · "+result.stats.text+" · 未写入客户端" }
        }
    }
    func reloadLibrary(_ folder:URL?=nil, prefer:URL?=nil) {
        let token=UUID();generation=token
        let location=folder ?? libraryFolder
        if location.path != libraryFolder.path {
            libraryFolder=location;backups=[]
            if restore && step == 0 { choose(nil) }
        }
        listing=true;libraryError=""
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let scan=Result { try BackupItem.scan(location) }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==token else {return}
                let previous=self.backups.first { $0.file==self.archive }
                self.listing=false
                switch scan {
                case .success(let items): self.backups=items
                case .failure: self.backups=[];self.libraryError="无法读取此目录，请检查访问权限或切换目录。"
                }
                let launch=self.launchScan;self.launchScan=false
                guard self.job==nil,!self.merging,self.step==0,!self.showPaths else {return}
                if launch && (!self.backups.isEmpty || !self.libraryError.isEmpty) { self.restore=true }
                guard self.restore else {return}
                if let prefer, self.backups.contains(where:{$0.file.path==prefer.path && $0.validHeader}) { self.choose(prefer);return }
                let current=self.backups.first { $0.file.path==self.archive?.path && $0.validHeader }
                if current == nil || current != previous { self.choose(current?.file ?? self.backups.first(where:\.validHeader)?.file) }
            }
        }
    }
    func openLibrary(prefer:URL?=nil) {
        reset();restore=true;reloadLibrary(prefer:prefer)
    }
    func chooseLibraryFolder() {
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.allowsMultipleSelection=false
        p.prompt="查看这里的备份";p.directoryURL=libraryFolder
        if p.runModal() == .OK,let dir=p.url { reloadLibrary(dir) }
    }
    func useForMerge(_ file:URL) {
        guard job == nil else {return}
        if !merging {reset();merging=true}
        flow.file=file;flow.password="";showLibrary=false
    }
    func detect() {
        var missing = [String]()
        let found = discover(home,onError:{ missing.append($0) })
        inaccessible = missing
        let probe = ClientProbe(home:home)
        versions = probe.snapshot(found.map(\.id))
        groups = products.compactMap { p in
            let src = found.filter { $0.group == p.id }
            guard !src.isEmpty else { return nil }
            let icon = probe.installedApp(p.id).flatMap { url -> NSImage? in
                #if UI_TEST
                return NSImage(contentsOf:url.child("Contents/Resources/icon.icns"))
                #else
                return NSWorkspace.shared.icon(forFile:url.path)
                #endif
            }
            return AppGroup(id:p.id, name:p.name, sources:src, icon:icon)
        }
        omitWorkspaces.removeAll()
        selected = Set(active.map(\.id))
    }
    func reset() { launchScan=false; pass = ""; repeatPass = ""; clearReview(); step = 0; result = ""; resultURL = nil; audit=[]; showAudit=false }
    func selectFolder(extra: Bool) {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.canCreateDirectories = true; p.showsHiddenFiles = extra; p.allowsMultipleSelection = false
        p.directoryURL = extra ? home : parent
        p.prompt = extra ? "添加目录" : "存到这里"
        if p.runModal() == .OK, let u = p.url?.resolvingSymlinksInPath() {
            if !extra { parent = u; return }
            let id = "extra:" + u.lastPathComponent
            guard u.pathComponents.count > 2, !home.within(u), !extras.contains(where: { $0.id == id || $0.url.within(u) || u.within($0.url) }), !groups.flatMap(\.sources).contains(where: { $0.url.within(u) || u.within($0.url) }) else {
                message = "请选择独立的 Agent 数据目录，不要选择主目录、重复名称或已列出的目录及其上下层。"; return
            }
            let src = Source(id:id, url:u)
            extras.append(src)
        }
    }
    func perform(_ title: String, _ task: @escaping (Job) throws -> (() -> Void)) {
        let j = Job(); j.title = title; job = j; committing = false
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
    func advancedReplacement() {
        guard restore,step==0,ready,!merging else { return }
        launchScan=false;start()
    }
    private func start() {
        let password = pass
        if restore, let file = archive {
            if let plan { confirm(plan); return }
            perform("正在解锁备份") { [self] j in
                let report = try readDelivery(file, home:home, password:password, progress:j.sink(self))
                let target = RestorePlan(home:home, file:file, report:report, tag:timestamp())
                let list = try target.inspect(app:bundle)
                let rows = ClientProbe(home:home).compare(report.overview)
                let protection=try target.policy()
                return { self.plan = target; self.preview = list; self.comparison = rows; self.acknowledged = false; self.step = 1
                    self.policy=protection;self.consent=false;self.inventory=report.overview.inventory }
            }
        } else {
            let sources = picked, folder = parent, mode=flavor, snapshot=inventory, filter=scope
            do { try warning(sources.map(\.id)) } catch { message = error.localizedDescription; return }
            perform("正在准备备份") { [self] j in
                var notices=[String]()
                let (kit, report) = try makeDelivery(sources,home:home,parent:folder,app:bundle,password:password,flavor:mode,reviewedInventory:snapshot,scope:filter,notice:{notices.append($0)},beforePublish:{
                    try DispatchQueue.main.sync {
                        if j.cancel.isCancelled { throw Failure("操作已取消。") }
                        try warning(sources.map(\.id))
                    }
                },progress:j.sink(self))
                return {
                    self.reset(); self.resultURL = kit; self.step = 3
                    self.reloadLibrary(kit.deletingLastPathComponent())
                    self.inventory=report.overview.inventory
                    let note=notices.isEmpty ? "请携带 AgentPort \(appVersion) 和所需 ZIP，密码分开保管。登录和授权需单独核对。" : notices.joined(separator:"\n")
                    self.result = "已从最终 ZIP 试还原并校验通过\n\(report.stats.text) · 按规则跳过 \(report.stats.skipped) 项\n\n" + note + "\n\n" + kit.path
                    if !notices.isEmpty {self.message=note}
                }
            }
        }
    }
    private func confirm(_ target: RestorePlan) {
        let password = pass, ids = target.report.overview.ids
        let reviewed = comparison, locations = preview
        guard let protection=policy, !protection.needsConsent || consent else {return}
        guard ClientProbe(home:home).compare(target.report.overview) == reviewed else {
            recheck(); step = 1; message = "本机客户端版本已变化，请重新核对。"; return
        }
        do {
            let current = try target.inspect(app:bundle)
            let latest=try target.policy()
            if protection != latest {policy=latest;consent=false;message="本机授权文件状态已变化，请重新核对。";return}
            if current != locations { preview = current; message = "还原位置的状态已改变，请重新核对新建及替换范围。"; return }
        } catch { message = error.localizedDescription; return }
        do { try warning(ids) } catch { message = error.localizedDescription; return }
        let alert = NSAlert(); alert.messageText = "确认替换预览中的数据？"
        alert.informativeText = (reviewed.risk.map { $0 + "\n\n" } ?? "") + "请确认备份来自你信任的设备，插件和任务可能运行代码。退出对应程序并停止命令行任务。将整目录替换，不合并；旧数据保留在主目录。"
        if protection.needsConsent {alert.informativeText += "\n本机原有授权只留在旧副本中，新环境需重新授权。"}
        alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"确认还原").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        perform("正在准备还原") { [self] j in
            let copy = try target.run(password:password,reviewed:protection,app:bundle,beforeCommit:{
                guard ClientProbe(home:home).compare(target.report.overview) == reviewed, try target.inspect(app:bundle) == locations else {
                    throw Failure("客户端版本或目标状态已变化，未替换数据。请返回上一步重新核对。")
                }
                try DispatchQueue.main.sync {
                    guard !j.cancel.isCancelled else { throw Failure("操作已取消。") }
                    try warning(ids); self.committing = true; self.status = "正在切换目录，请勿退出"
                }
            },progress:j.sink(self))
            DispatchQueue.main.async {self.status="数据已写入，正在核对本机环境"}
            let meta=target.report.overview
            let health=HealthReport.inspect(meta,home:home)
            return {
                self.reset(); self.resultURL = copy ?? home; self.step = 3
                self.restored=meta;self.inventory=meta.inventory;self.health=health
                self.audit=postflight(ids,home:home)
                self.result = "已还原 \(target.report.stats.text)\n" + (protection.needsConsent ? "原授权留在旧副本中，需在官方客户端重新授权。" : "文件已写入，插件与授权尚未验证。") + "\n" + (copy.map { "原数据保留在：\n"+$0.path } ?? "没有替换旧目录。") + (ids.contains(where: { $0.hasPrefix("extra:") }) ? "\n自选目录已存入主目录的 AgentPort 导入文件夹。" : "")
                self.detect()
            }
        }
    }
}

extension View {
    func input() -> some View {
        self.textFieldStyle(.plain).padding(.horizontal,14).frame(height:40).enamel(.field,14,0)
    }
}
struct TransferCard: View {
    @ObservedObject var m: Model
    @ObservedObject var job: Job
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
    private var counts: String {
        guard let u = job.event else { return "正在准备数据" }
        if let total = u.total { return total.files>0 ? "\(u.stats.files) / \(total.files) 个文件" : "ZIP 数据流" }
        return "\(u.stats.files) 个文件"
    }
    private var amount: String {
        guard let u = job.event else { return "" }
        if u.label=="试还原 · 清理本机暂存" {return "仅清理本机试还原副本"}
        if let total = u.total { return "\(size(u.stats.bytes)) / \(size(total.bytes))" }
        return size(u.stats.bytes)
    }
    private var icon: String {
        switch job.event?.phase {
        case .scan: return "folder.badge.questionmark"
        case .verify: return "checkmark.shield.fill"
        case .extract, .commit: return "arrow.down.doc.fill"
        case .done: return "checkmark.circle.fill"
        default: return "shippingbox.fill"
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Tile(icon:icon,style:.sun,size:46)
                VStack(alignment:.leading,spacing:4) {
                    Text(job.title).font(.system(size:17,weight:.semibold)).minimumScaleFactor(0.75)
                    Text(job.event?.label ?? "请稍候").font(.system(size:12)).foregroundStyle(muted).truncationMode(.middle)
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).help(job.event?.label ?? job.title)
                TimelineView(.periodic(from:.now,by:0.20)) { _ in
                    let state=job.clock.display(at:ProcessInfo.processInfo.systemUptime)
                    VStack(alignment:.trailing,spacing:3) {
                        Text("\(Int(state.fraction*100))%").font(.system(size:28,weight:.bold,design:.rounded)).foregroundStyle(accent)
                        Text(state.eta).font(.system(size:12,weight:.medium)).minimumScaleFactor(0.82).foregroundStyle(muted)
                    }.lineLimit(1).monospacedDigit().frame(width:164,alignment:.trailing)
                }
            }.frame(height:56)
            VStack(spacing:9) {
                TransferRail(job:job)
                HStack(spacing:6) {
                    Text(counts).frame(maxWidth:.infinity,alignment:.leading)
                    Text(amount).frame(maxWidth:.infinity,alignment:.trailing)
                }.lineLimit(1).minimumScaleFactor(0.76).frame(height:17).monospacedDigit().foregroundStyle(muted).font(.system(size:12))
            }
            Divider()
            HStack {
                Label(m.committing && !job.cancel.isCancelled ? "切换目录期间请勿退出" : "请保持硬盘连接", systemImage:"externaldrive").font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                Button(job.cancel.isCancelled ? "正在取消…" : "取消操作") { job.cancel.cancel(); m.committing = true }.buttonStyle(SmallButton()).disabled(m.committing)
            }
        }.padding(27).frame(width:504,height:232).enamel(.panel,26,5).shadow(color:.black.opacity(0.20),radius:20,y:8)
            .transaction{$0.animation=nil}
    }
}
// One stable drawing surface, including at zero. Neither end of the track is
// measured from its text or from the changing width of a SwiftUI subview.
struct TransferRail:View {
    let job:Job
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/60)) { _ in
            let state=job.clock.display(at:ProcessInfo.processInfo.systemUptime)
            Canvas { ctx,size in
                let rect=CGRect(x:2,y:2,width:(size.width-4)*state.fraction,height:12)
                guard rect.width>0 else {return}
                let path=Path(roundedRect:rect,cornerRadius:min(6,rect.width/2))
                ctx.fill(path,with:.linearGradient(Gradient(colors:[Color(red:0.20,green:0.87,blue:0.80),Color(red:0,green:0.65,blue:0.63)]),startPoint:CGPoint(x:0,y:2),endPoint:CGPoint(x:0,y:14)))
            }.accessibilityElement().accessibilityLabel("总进度").accessibilityValue("\(Int(state.fraction*100))% · \(state.eta)")
        }.frame(height:17).enamel(.field,9,0)
    }
}
final class PortHost:NSHostingView<Root> {
    override var safeAreaInsets:NSEdgeInsets { NSEdgeInsetsZero }
}
@MainActor func mainWindow(_ model:Model) -> NSWindow {
    let bounds=NSRect(origin:.zero,size:windowSize)
    let window=NSWindow(contentRect:bounds,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
    window.title="AgentPort";window.isReleasedWhenClosed=false
    window.tabbingMode = .disallowed;window.titleVisibility = .hidden
    window.titlebarAppearsTransparent=true;window.isMovableByWindowBackground=true
    let host=PortHost(rootView:Root(m:model));host.sizingOptions=[.minSize]
    if #available(macOS 13.3,*) { host.safeAreaRegions=[] }
    host.frame=bounds;window.contentView=host
    window.setFrame(bounds,display:false)
    window.contentMinSize=windowSize
    return window
}
class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var busy = false
    var window:NSWindow?
    func windowShouldClose(_ sender:NSWindow) -> Bool { !Self.busy }
    func applicationWillFinishLaunching(_ notification:Notification) { NSWindow.allowsAutomaticWindowTabbing = false }
    func applicationDidFinishLaunching(_ notification:Notification) {
        DeferredCleanup.onFailure={message in
            let alert=NSAlert();alert.alertStyle = .warning;alert.messageText="暂存清理未完成";alert.informativeText=message;alert.runModal()
        }
        let bar=NSMenu()
        func menu(_ name:String) -> NSMenu {
            let item=NSMenuItem();bar.addItem(item);let menu=NSMenu(title:name);item.submenu=menu;return menu
        }
        let app=menu("AgentPort")
        app.addItem(withTitle:"关于 AgentPort",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(withTitle:"隐藏 AgentPort",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出 AgentPort",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=menu("编辑")
        for (name,sel,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] { edit.addItem(withTitle:name,action:NSSelectorFromString(sel),keyEquivalent:key) }
        let win=menu("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu=bar
        let w=mainWindow(Model());window=w;w.delegate=self;w.center();w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.busy { NSSound.beep(); return .terminateCancel }
        Self.lab?.retire();Self.lab=nil
        if DeferredCleanup.pending {
            window?.orderOut(nil)
            DeferredCleanup.whenIdle {sender.reply(toApplicationShouldTerminate:true)}
            return .terminateLater
        }
        return .terminateNow
    }
    static weak var lab:MergeLab?
}
#if !UI_TEST
@main struct AgentPort {
    @MainActor static func main() {
        let app=NSApplication.shared, delegate=Delegate()
        app.setActivationPolicy(.regular); app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
