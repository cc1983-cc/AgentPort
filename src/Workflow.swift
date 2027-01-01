import SwiftUI
import AppKit

struct Root: View {
    @ObservedObject var m:Model
    var body:some View { PortContent(m:m).modifier(WindowClearance()) }
}
struct PortContent: View {
    @ObservedObject var m: Model
    @Environment(\.traffic) private var traffic
    // Lists use the extra window area for rows and paths, not larger controls.
    // Short forms stay centered at a readable line length on large displays.
    private var listPage:Bool { (m.restore && m.step<3) || m.step==2 }
    private var privacy:some View {
        Label("离线处理  ·  AES-256",systemImage:"lock.shield.fill").font(.system(size:11,weight:.medium)).foregroundStyle(muted)
    }
    private var mergeBrand:some View {
        HStack(spacing:12) {
            AgentPortLogo(width:211).chromeLogo()
            Text(appVersion).versionTag()
            Spacer();privacy
        }.padding(.leading,traffic.right+22).padding(.trailing,25).frame(height:max(60,traffic.height+14))
    }
    private var steps: [String] {
        m.restore ? (m.step==0 ? ["我的备份", "浏览与搜索", "确认还原计划", "完成与检查"] : ["我的备份", "替换前核对版本", "完全替换本机数据", "文件已还原"]) : ["选择备份内容", "保存位置与密码", "确认备份信息", "备份完成"]
    }
    private var hints: [String] {
        m.restore ? (m.step==0 ? ["选择文件并解锁", "可导出，不必还原", "保留原件，按需还原", "检查导入结果"] : ["选择文件并解锁", "检查兼容性", "查看新建与替换项", "检查迁移数据"]) : ["选择本机应用", "保护迁移数据", "检查范围并打包", "拷贝到新设备"]
    }
    private var next: String {
        if m.step == 3 { return m.restore ? "打开文件夹" : "在访达中显示 ZIP" }
        return (m.restore ? ["解锁并浏览", "下一步：替换范围", "确认替换"] : ["下一步：设置密码", "下一步：确认信息", "开始备份"])[m.step]
    }
    private var rail: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack { Spacer();Text(appVersion).font(.system(size:11,weight:.bold,design:.rounded)).foregroundStyle(muted) }
                .frame(height:16).padding(.top,max(0,traffic.center-8)).frame(height:traffic.height,alignment:.top)
            AgentPortLogo(width:217).chromeLogo().frame(maxWidth:.infinity).padding(.top,3)
            Divider().padding(.vertical,19)
            VStack(alignment:.leading,spacing:0) {
            Label(m.restore ? (m.step==0 ? "浏览、导出与还原":"高级 · 整体替换") : "从这台 Mac 备份",systemImage:"laptopcomputer").font(.system(size:13,weight:.semibold)).foregroundStyle(accent).padding(.bottom,17)
            ForEach(0..<4,id:\.self) { i in
                let active = m.step == i, done = i < m.step || m.step == 3
                HStack(spacing:13) {
                    Token(number:i+1,active:active,done:done)
                    VStack(alignment:.leading,spacing:5) {
                        Text(steps[i]).font(.system(size:14,weight:active ? .bold : .medium)).foregroundColor(active || done ? ink : muted)
                        Text(hints[i]).font(.system(size:11)).foregroundStyle(muted)
                    }
                }.accessibilityElement(children:.combine)
                if i < 3 { Capsule().fill(accent.opacity(done ? 0.68 : 0.20)).frame(width:3,height:23).padding(.leading,14.5).padding(.vertical,5) }
            }
            Spacer(minLength:12)
            privacy
            Button { NSWorkspace.shared.open(bundle.child("Contents/Resources/使用说明.txt")) } label: {
                Label("使用说明",systemImage:"questionmark.circle")
            }.buttonStyle(.plain).foregroundStyle(accent).padding(.top,12)
            }.padding(.horizontal,9).padding(.bottom,145).frame(maxWidth:.infinity,alignment:.leading).chromePanel()
        }.padding(.horizontal,17).frame(width:252,alignment:.leading)
            .overlay(alignment:.bottom) { MotionDeck(m:m) }
    }
    private func mode(_ restore: Bool) -> some View {
        let on = m.restore == restore
        return Button {
            guard !on else { return }
            if restore { m.openLibrary() } else { m.reset(); m.restore=false }
        } label: {
            Label(restore ? "我的备份" : "创建备份",systemImage:restore ? "books.vertical" : "arrow.up.to.line")
                .font(.system(size:13,weight:.semibold)).frame(width:112,height:31)
                .foregroundColor(on ? accent : muted).background { if on { Color.clear.enamel(.card,12,2) } }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var header: some View {
        HStack {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:5) {
                    ForEach(0..<4,id:\.self) { i in Capsule().fill(i <= m.step ? accent : stroke).frame(width:i == m.step ? 18:6,height:5) }
                    Text(m.step == 3 ? "全部完成" : "第 \(m.step+1) 步 / 共 4 步").font(.system(size:11,weight:.semibold)).foregroundStyle(accent).padding(.leading,3)
                }
                Text(steps[m.step]).font(.system(size:24,weight:.bold,design:.rounded)).lineLimit(1)
            }
            Spacer()
            HStack(spacing:2) {
                mode(false); mode(true)
            }.padding(5).enamel(.field,16,0)
        }
    }
    private func note(_ text: String, warning: Bool = false) -> some View {
        HStack(alignment:.top,spacing:9) {
            Image(systemName:warning ? "exclamationmark.triangle.fill" : "info.circle").foregroundColor(warning ? caution : accent)
            Text(text).font(.system(size:12)).lineSpacing(4).fixedSize(horizontal:false,vertical:true).foregroundColor(warning ? caution : muted)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(13).enamel(warning ? .alert : .note,14,1.5)
    }
    private func sourceRow(_ group: AppGroup) -> some View {
        let on = m.selected.contains(group.id)
        let count = group.sources.filter { !m.omitWorkspaces.contains($0.id) }.count
        let workspace = group.sources.contains { $0.workspace && !m.omitWorkspaces.contains($0.id) }
        let compact = m.groups.count > 6
        return Button {
            if on { m.selected.remove(group.id) } else { m.selected.insert(group.id) }
        } label: {
            HStack(spacing:11) {
                ZStack {
                    if let image=group.icon { Image(nsImage:image).resizable().interpolation(.high).scaledToFit().padding(2) }
                    else { Text(group.initials).font(.system(size:16,weight:.bold,design:.rounded)).foregroundStyle(accent) }
                }.frame(width:compact ? 42:50,height:compact ? 42:50).enamel(.card,15,2)
                VStack(alignment:.leading,spacing:compact ? 2:5) {
                    Text(group.name).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.84)
                    Text(m.versions[group.id]?.text ?? "本地数据 · 版本未知").font(.system(size:11)).foregroundStyle(muted).lineLimit(1)
                    Text("\(count) 处数据" + (workspace ? " · 含工作区" : "")).font(.system(size:11,weight:.medium)).foregroundStyle(accent)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Tick(selected:on)
            }.padding(.horizontal,13).frame(height:compact ? 66 : m.groups.count > 4 ? 82:98).enamel(on ? .picked : .card,17,2.5).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(on ? "已选" : "未选").help(group.sources.map(\.url.path).joined(separator:"\n"))
    }
    private var sources: some View {
        VStack(spacing:10) {
            HStack(spacing:16) {
                Text("已选 \(m.selected.count) 款应用  ·  \(m.picked.count) 处数据").foregroundStyle(muted)
                Spacer()
                Button(!m.active.isEmpty && m.selected.count == m.active.count ? "全不选" : "全选") { m.selected = m.selected.count == m.active.count ? [] : Set(m.active.map(\.id)) }.disabled(m.active.isEmpty)
                Button { m.detect() } label: { Label("重新检测",systemImage:"arrow.clockwise") }.help("刷新版本并重新全选")
            }.buttonStyle(.plain).foregroundStyle(accent)
            if m.groups.isEmpty {
                Spacer();Text("未检测到受支持的本地数据，可在备份范围里添加目录。").foregroundStyle(muted);Spacer()
            } else {
                let columns=Array(repeating:GridItem(.flexible(),spacing:13),count:2)
                LazyVGrid(columns:columns,spacing:13) { ForEach(m.groups) { sourceRow($0) } }.padding(.top,3)
                Spacer(minLength:0)
                if m.groups.count <= 4 { note(m.currentScope.customized || !m.omitWorkspaces.isEmpty ? "你缩小了备份范围。未勾选的内容不会保存，换机时请用按项还原。" : "默认带走已识别的聊天、任务、设置、插件和工作成果，并记录客户端版本。换机后可只拿回需要的内容。登录和授权请单独处理。") }
            }
            HStack {
                if !m.inaccessible.isEmpty { Text("\(m.inaccessible.count) 处无法检查，请查看范围").foregroundStyle(caution) }
                else if m.supportsEnvironment { Button {m.scanSource(review:false)} label:{Label("DSH 环境预检",systemImage:"list.bullet.clipboard")} }
                else { Text(m.extras.isEmpty ? "其他位置的交付物可在备份范围中添加" : "另含 \(m.extras.count) 个附加目录").foregroundStyle(muted) }
                Spacer()
                Button { m.showPaths=true } label: { Label(m.currentScope.customized ? "自定义备份内容 · 已调整":"自定义备份内容",systemImage:"slider.horizontal.3") }
            }.buttonStyle(.plain).foregroundStyle(accent)
        }
    }
    private var settings: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack { Label(m.currentScope.summary,systemImage:"checkmark.circle").foregroundStyle(accent);Spacer();Button("登录与授权") {m.showAccess=true}.buttonStyle(SmallButton()) }
            Text(m.supportsEnvironment ? "自动记录 DSH 原机环境，换机后帮你找出缺少的插件和版本差异。" : "自动记录可识别的客户端版本。无需事先决定以后还原哪些内容。").foregroundStyle(muted).font(.system(size:12))
            Divider()
            Label("保存位置",systemImage:"externaldrive").font(.headline)
            Button { m.selectFolder(extra:false) } label: {
                HStack {
                    Text(m.parent.path).lineLimit(1).truncationMode(.middle)
                    Spacer(); Text("更改").foregroundStyle(accent)
                }.input().contentShape(Rectangle())
            }.buttonStyle(.plain).help(m.parent.path)
            Text(m.parent.path==bundle.deletingLastPathComponent().path ? "先在本机打包并试还原，再将加密 ZIP 保存到应用旁。" : "先在本机打包并试还原。另存时尽量附上应用，已有相同副本则复用。") .foregroundStyle(muted).font(.system(size:12))
            Divider().padding(.vertical,5)
            Label("设置备份密码",systemImage:"lock").font(.headline)
            SecureField("至少 8 个字符，建议使用长密码",text:$m.pass).input()
            SecureField("再次输入密码",text:$m.repeatPass).input()
            let mismatch = !m.repeatPass.isEmpty && m.repeatPass != m.pass
            Text(mismatch ? "两次输入的密码不一致。" : "密码不会随包保存，遗忘后无法找回。请单独保管。") .foregroundColor(mismatch ? caution : muted).font(.system(size:12))
            Spacer(minLength:2)
            Text("不收集钥匙串、已知独立凭证和 .env 文件。其他配置仍可能含敏感信息。").font(.system(size:12)).foregroundStyle(muted)
        }
    }
    private func versionLine(_ name:String,_ from:String,_ to:String,_ status:String,_ color:Color) -> some View {
        HStack(spacing:8) {
            Text(name).frame(width:150,alignment:.leading)
            Text(from).frame(maxWidth:.infinity,alignment:.leading).help(from)
            Text(to).frame(maxWidth:.infinity,alignment:.leading).help(to)
            Text(status).foregroundColor(color).frame(width:78,alignment:.trailing)
        }.font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle).padding(.horizontal,12).frame(minHeight:34)
    }
    private var comparison: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("备份包校验通过",systemImage:"checkmark.seal.fill").foregroundStyle(success)
                Spacer()
                Button { m.recheck() } label: { Label("重新检测",systemImage:"arrow.clockwise") }.buttonStyle(.plain).foregroundStyle(accent)
            }
            if m.comparison.isEmpty {
                note("此包仅包含自选目录，没有可自动核对的客户端。请自行检查软件版本。")
                Spacer()
            } else {
                versionLine("客户端", "备份时", "这台 Mac", "对比结果",muted).foregroundStyle(muted).enamel(.field,12,0)
                ScrollView {
                    VStack(spacing:9) {
                        ForEach(m.comparison) { row in
                            versionLine(row.name,row.source,row.local,row.status.rawValue,row.status == .same ? success : caution).frame(minHeight:39).enamel(.card,13,2)
                        }
                    }.cellPadding()
                }
                if let risk = m.comparison.risk {
                    note(risk,warning:true)
                    Toggle("我已了解兼容性风险，继续查看还原范围",isOn:$m.acknowledged).toggleStyle(.checkbox)
                } else { note("检测到的客户端版本一致。还原前请退出相关程序，并确认备份来自可信设备。") }
            }
        }
    }
    private var review: some View {
        VStack(alignment:.leading,spacing:11) {
            if let plan = m.plan {
                let mode=plan.report.overview.scope?.summary ?? "整包替换"
                Text(mode+"  ·  "+plan.report.overview.date.formatted(date:.abbreviated,time:.shortened) + "  ·  " + plan.report.stats.text + "  ·  跳过 \(plan.report.stats.skipped) 项").font(.system(size:12)).foregroundStyle(muted)
                if let risk = m.comparison.risk { Text(risk).font(.system(size:12)).foregroundStyle(caution) }
            } else {
                Label(m.parent.path,systemImage:"folder").lineLimit(1).truncationMode(.middle).help(m.parent.path)
                Text(backupName(m.picked,flavor:m.flavor,scope:m.currentScope)).lineLimit(1).truncationMode(.middle).foregroundStyle(accent).help("示例名称，实际以开始时间为准")
                Text("已选 \(m.selected.count) 款  ·  \(m.picked.count) 处数据  ·  已设置加密密码" + (m.inaccessible.isEmpty ? "" : "  ·  \(m.inaccessible.count) 处无法检查，未纳入")).foregroundStyle(m.inaccessible.isEmpty ? muted:caution)
            }
            if m.inventory != nil {ReportBanner(m:m)}
            if m.restore && m.policy?.needsConsent==true {
                VStack(alignment:.leading,spacing:7) {
                    Text("本机授权可能受影响 · 如需保持原登录，请改用按项还原").font(.headline).foregroundStyle(caution)
                    Toggle("我同意原授权仅留在还原前副本中，迁入后重新授权",isOn:$m.consent).toggleStyle(.checkbox)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).enamel(.alert)
            }
            Divider()
            let lines = m.restore ? (m.policy?.lines ?? []) + m.preview : m.currentScope.details + m.picked.map { $0.url.path }
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    ForEach(lines.indices,id:\.self) { i in
                        let line = lines[i]
                        Text(line).font(.system(size:12,design:.monospaced)).foregroundColor(line.hasPrefix("替换") ? caution : ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
            note(m.restore ? "请退出客户端并停止后台任务。整目录替换，不合并；原件未加密。备份中的启用任务可能在启动后运行，请先停用旧机任务。" : "请按 ⌘Q 退出所选应用并停止后台任务。本机需预留打包和解压空间；使用移动硬盘时，请保持连接直到保存完成。")
        }
    }
    private var completed: some View {
        VStack(spacing:22) {
            Spacer()
            Tile(icon:"checkmark.seal.fill",style:.sun,size:68)
            ScrollView { Text(m.result).multilineTextAlignment(.center).lineSpacing(6).textSelection(.enabled).frame(maxWidth:.infinity) }.frame(maxHeight:230)
            if m.inventory != nil || m.restored?.ids.contains(".dsh")==true {ReportBanner(m:m)}
            if m.restore { AuditButton(m:m) }
            else { Button("在备份库中查看") { m.openLibrary(prefer:m.resultURL) }.buttonStyle(SmallButton()) }
            Spacer()
        }
    }
    private var controls: some View {
        HStack {
            if m.step > 0 { Button(m.step == 3 ? "返回首页" : "上一步") { m.back() }.buttonStyle(.plain).foregroundStyle(accent) }
            else if m.restore {
                Menu("高级选项") { Button("完全替换本机数据…") { m.advancedReplacement() }.disabled(!m.ready) }.fixedSize()
                Text("浏览不会替换本机数据").font(.caption).foregroundStyle(muted)
            } else { Text("仅迁移本地数据，不含客户端安装包").font(.system(size:12)).foregroundStyle(muted) }
            Spacer()
            Button { m.advance() } label: {
                HStack(spacing:12) {
                    Text(next).font(.system(size:14,weight:.semibold))
                    Image(systemName:!m.ready ? "lock" : m.step == 3 ? "folder" : "arrow.right")
                }
            }.buttonStyle(ActionStyle()).disabled(!m.ready)
        }
    }
    var body: some View {
        ZStack {
            PortBackground()
            VStack(spacing:0) {
            if m.merging {
            mergeBrand
            MergeWizard(m:m,flow:m.flow).chromeWorkArea().padding(.horizontal,13).padding(.bottom,17) } else {
            HStack(spacing:5) {
                rail
                VStack(alignment:.leading,spacing:13) {
                    header
                    Divider()
                    VStack(alignment:.leading,spacing:0) {
                        switch m.step {
                        case 0: if m.restore { LibraryView(m:m) } else { sources }
                        case 1: if m.restore { comparison } else { settings }
                        case 2: review
                        default: completed
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    Divider()
                    controls
                }.padding(.horizontal,26).padding(.vertical,24).enamel(.panel,24,4).chromeWorkArea().padding(.top,12).padding(.bottom,17)
            }.padding(.trailing,13).frame(maxWidth:listPage ? .infinity:1140,maxHeight:listPage ? .infinity:740).disabled(m.job != nil)
            }
            }
            if let job = m.job {
                Color.black.opacity(0.42).ignoresSafeArea()
                TransferCard(m:m,job:job)
            }
        }.frame(minWidth:windowSize.width,maxWidth:.infinity,minHeight:windowSize.height,maxHeight:.infinity).foregroundStyle(ink).tint(accent)
        .onChange(of:m.job != nil) { busy in
            Delegate.busy = busy
            NSApp.windows.first(where: { $0.title == "AgentPort" })?.standardWindowButton(.closeButton)?.isEnabled = !busy
        }
        .sheet(isPresented:$m.showPaths) { ScopeView(m:m) }
        .sheet(isPresented:$m.showAccess) { AccessChecklist(m:m) }
        .sheet(isPresented:$m.showEnvironment) { EnvironmentSheet(m:m) }
        .sheet(isPresented:$m.showLibrary) { MergeLibrary(m:m) }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if m.job==nil && !m.listing && ((m.restore && m.step==0) || m.showLibrary) { m.reloadLibrary() }
        }
        .sheet(isPresented:$m.showAudit) { AuditView(notes:m.audit,comparison:m.flow.healthNotes) }
        .alert(m.message.hasPrefix("[L01]") ? "已切换为只读浏览":(m.step==3 && !m.restore ? "请核对实际保存位置":"操作未完成"),isPresented:Binding(get:{ !m.message.isEmpty }, set:{ if !$0 { m.message = "" } })) { Button("知道了") {} } message: { Text(m.message) }
    }
}
