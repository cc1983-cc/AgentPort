import SwiftUI
import AppKit

struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.padding(.horizontal,21).frame(height:42)
            .foregroundColor(enabled ? buttonInk : muted)
            .background(enabled ? primaryButton : canvas,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).stroke(enabled ? Color.clear : stroke))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct Root: View {
    @ObservedObject var m: Model
    private var steps: [String] {
        m.restore ? ["打开备份包", "核对客户端版本", "确认还原范围", "还原完成"] : ["选择备份内容", "设置位置与密码", "确认备份信息", "备份完成"]
    }
    private var hints: [String] {
        m.restore ? ["选择文件并解锁", "检查兼容性", "查看新建与替换项", "检查迁移数据"] : ["选择工具和工作区", "保护迁移数据", "检查范围并打包", "拷贝到新设备"]
    }
    private var next: String {
        if m.step == 3 { return "打开文件夹" }
        return (m.restore ? ["校验并预览", "下一步：还原范围", "开始还原"] : ["下一步：位置与密码", "下一步：确认信息", "开始备份"])[m.step]
    }
    private var rail: some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:9) {
                AgentPortLogo(width:176)
                HStack {
                    Text("智能体迁移助手").font(.system(size:12)).foregroundStyle(muted)
                    Spacer()
                    Text(appVersion).font(.system(size:11,weight:.semibold)).foregroundStyle(accent).padding(.horizontal,8).padding(.vertical,3).background(pale,in:Capsule())
                }
            }
            Divider().padding(.vertical,17)
            Text(m.restore ? "还原到这台 Mac" : "从这台 Mac 备份").font(.system(size:12,weight:.medium)).foregroundStyle(muted).padding(.bottom,20)
            ForEach(0..<4,id:\.self) { i in
                let active = m.step == i, done = i < m.step || m.step == 3
                HStack(spacing:13) {
                    ZStack {
                        Circle().fill(active ? primaryButton : done ? pale : Color.clear)
                        Circle().stroke(active || done ? Color.clear : stroke,lineWidth:1.3)
                        if done { Image(systemName:"checkmark").font(.system(size:13,weight:.bold)) }
                        else { Text("\(i+1)").font(.system(size:14,weight:.semibold,design:.rounded)) }
                    }.foregroundColor(active ? buttonInk : done ? accent : muted).frame(width:31,height:31)
                    VStack(alignment:.leading,spacing:5) {
                        Text(steps[i]).font(.system(size:14,weight:active ? .bold : .medium)).foregroundColor(active ? accent : done ? ink : muted)
                        Text(hints[i]).font(.system(size:11)).foregroundStyle(muted)
                    }
                }.accessibilityElement(children:.combine)
                if i < 3 { Rectangle().fill(done ? accent.opacity(0.65) : stroke).frame(width:1.5,height:30).padding(.leading,15).padding(.vertical,5) }
            }
            Spacer()
            Label("离线处理  ·  AES-256",systemImage:"lock.shield").foregroundStyle(muted).font(.system(size:12))
            Button { NSWorkspace.shared.open(bundle.child("Contents/Resources/使用说明.txt")) } label: {
                Label("使用说明",systemImage:"questionmark.circle")
            }.buttonStyle(.plain).foregroundStyle(accent).padding(.top,16)
        }.padding(.horizontal,24).padding(.vertical,29).frame(width:226,alignment:.leading).background(canvas)
    }
    private func mode(_ restore: Bool) -> some View {
        let on = m.restore == restore
        return Button {
            guard !on else { return }
            m.reset(); m.restore = restore
        } label: {
            Label(restore ? "还原" : "备份",systemImage:restore ? "arrow.down.to.line" : "arrow.up.to.line")
                .font(.system(size:13,weight:.semibold)).frame(width:78,height:31)
                .foregroundColor(on ? accent : muted).background(on ? surface : Color.clear,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(on ? stroke : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var header: some View {
        HStack {
            VStack(alignment:.leading,spacing:7) {
                Text(m.step == 3 ? "全部完成" : "第 \(m.step+1) 步  /  共 4 步").font(.system(size:12,weight:.medium)).foregroundStyle(accent)
                Text(steps[m.step]).font(.system(size:25,weight:.semibold))
            }
            Spacer()
            HStack(spacing:2) {
                mode(false); mode(true)
                Button { m.reset(); m.merging = true } label: {
                    Label("选择迁移与合并",systemImage:"square.stack.3d.up").font(.system(size:13,weight:.semibold)).fixedSize(horizontal:true,vertical:false).padding(.horizontal,9).frame(height:31).foregroundStyle(accent)
                }.buttonStyle(.plain)
            }.padding(4).background(canvas,in:RoundedRectangle(cornerRadius:11))
        }
    }
    private func note(_ text: String, warning: Bool = false) -> some View {
        HStack(alignment:.top,spacing:9) {
            Image(systemName:warning ? "exclamationmark.triangle.fill" : "info.circle").foregroundColor(warning ? caution : accent)
            Text(text).font(.system(size:12)).lineSpacing(4).fixedSize(horizontal:false,vertical:true).foregroundColor(warning ? caution : muted)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(13).background(warning ? caution.opacity(0.10) : pale,in:RoundedRectangle(cornerRadius:10))
    }
    private func sourceRow(_ group: Group) -> some View {
        let on = m.selected.contains(group.id), empty = group.sources.isEmpty
        let custom = group.id.hasPrefix("extra:")
        return Button {
            if on { m.selected.remove(group.id) } else { m.selected.insert(group.id) }
        } label: {
            HStack(spacing:13) {
                Image(systemName:group.symbol).font(.system(size:17)).foregroundColor(on ? accent : muted).frame(width:35,height:35).background(surface,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(group.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                    Text(empty ? "未检测到本地数据" : custom ? "自选目录 · 独立导入" : "\(group.sources.count) 处数据  ·  \(group.sources[0].url.lastPathComponent)").font(.system(size:11)).foregroundStyle(muted).lineLimit(1)
                }
                Spacer()
                if !empty && !custom && group.id != "projects" {
                    Text(m.versions[group.id]?.text ?? "版本未知").font(.system(size:12)).foregroundStyle(muted).lineLimit(1).help(m.versions[group.id]?.text ?? "未获取到客户端版本")
                }
                Image(systemName:on ? "checkmark.circle.fill" : "circle").font(.system(size:19)).foregroundColor(on ? accent : muted)
            }.padding(.horizontal,13).frame(height:55).background(on ? pale : canvas,in:RoundedRectangle(cornerRadius:11)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(empty).opacity(empty ? 0.62 : 1).help(group.sources.map(\.url.path).joined(separator:"\n"))
    }
    private var sources: some View {
        VStack(spacing:13) {
            HStack(spacing:16) {
                Text("已选 \(m.selected.count) 项，含 \(m.picked.count) 处数据").foregroundStyle(muted)
                Spacer()
                Button(!m.active.isEmpty && m.selected.count == m.active.count ? "全不选" : "全选") { m.selected = m.selected.count == m.active.count ? [] : Set(m.active.map(\.id)) }.disabled(m.active.isEmpty)
                Button { m.detect() } label: { Label("重新检测",systemImage:"arrow.clockwise") }.help("刷新版本并重新全选")
            }.buttonStyle(.plain).foregroundStyle(accent)
            ScrollView {
                VStack(spacing:7) { ForEach(m.groups) { sourceRow($0) } }.padding(.trailing,5)
            }
            HStack {
                Button { m.selectFolder(extra:true) } label: { Label("添加目录",systemImage:"plus.circle") }
                Spacer()
                Button("查看已选位置") { m.showPaths = true }.disabled(m.picked.isEmpty)
            }.buttonStyle(.plain).foregroundStyle(accent)
        }
    }
    private var settings: some View {
        VStack(alignment:.leading,spacing:14) {
            Label(m.restore ? "加密备份包" : "保存位置",systemImage:m.restore ? "doc.zipper" : "externaldrive").font(.headline)
            let location = m.restore ? m.archive?.path : m.parent.path
            Button { if m.restore { m.selectArchive() } else { m.selectFolder(extra:false) } } label: {
                HStack {
                    Text(location ?? "请选择 .aport 文件").lineLimit(1).truncationMode(.middle)
                    Spacer(); Text(location == nil ? "选择文件" : "更改").foregroundStyle(accent)
                }.input().contentShape(Rectangle())
            }.buttonStyle(.plain).help(location ?? "")
            Text(m.restore ? "请选择可信设备生成的备份。校验只读取数据，不会替换文件。" : "请选择源目录以外的位置。将自动创建含应用、加密包和说明的文件夹。") .foregroundStyle(muted).font(.system(size:12))
            Divider().padding(.vertical,5)
            Label(m.restore ? "输入备份密码" : "设置备份密码",systemImage:"lock").font(.headline)
            SecureField(m.restore ? "备份时设置的密码" : "至少 8 个字符，建议使用长密码",text:$m.pass).input()
            if !m.restore {
                SecureField("再次输入密码",text:$m.repeatPass).input()
                let mismatch = !m.repeatPass.isEmpty && m.repeatPass != m.pass
                Text(mismatch ? "两次输入的密码不一致。" : "密码不会随包保存，遗忘后无法找回。请单独保管。") .foregroundColor(mismatch ? caution : muted).font(.system(size:12))
            }
            Spacer(minLength:2)
            note(m.restore ? "下一步将对比备份包与本机的客户端版本。之后还可逐项查看将被替换的目录。" : "备份包含所选的本地配置、插件、任务和会话，不含钥匙串及部分登录文件。")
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
                versionLine("客户端", "备份时", "这台 Mac", "对比结果",muted).foregroundStyle(muted).background(canvas,in:RoundedRectangle(cornerRadius:8))
                ScrollView {
                    VStack(spacing:1) {
                        ForEach(m.comparison) { row in
                            versionLine(row.name,row.source,row.local,row.status.rawValue,row.status == .same ? success : caution).frame(minHeight:39)
                            Divider()
                        }
                    }
                }
                if let risk = m.comparison.risk {
                    note(risk,warning:true)
                    Toggle("我已了解兼容性风险，继续查看还原范围",isOn:$m.acknowledged).toggleStyle(.checkbox)
                } else { note("检测到的客户端版本一致。还原前请退出相关程序，并确认备份来自可信设备。") }
            }
        }
    }
    private var review: some View {
        VStack(alignment:.leading,spacing:14) {
            if let plan = m.plan {
                Text(plan.report.overview.date.formatted(date:.abbreviated,time:.shortened) + "  ·  " + plan.report.stats.text + "  ·  跳过 \(plan.report.stats.skipped) 项").foregroundStyle(muted)
                if let risk = m.comparison.risk { note(risk,warning:true) }
            } else {
                Label(m.parent.path,systemImage:"folder").lineLimit(1).truncationMode(.middle).help(m.parent.path)
                Text("已选 \(m.selected.count) 项  ·  \(m.picked.count) 处数据  ·  已设置加密密码").foregroundStyle(muted)
            }
            Divider()
            let lines = m.restore ? m.preview : m.picked.map { $0.url.path }
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    ForEach(lines.indices,id:\.self) { i in
                        let line = lines[i]
                        Text(line).font(.system(size:12,design:.monospaced)).foregroundColor(line.hasPrefix("替换") ? caution : ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
            note(m.restore ? "请退出相关工具和命令行任务。已有目录将整体替换，不合并；旧数据保留在主目录。配置中的绝对路径可能需要手动修改。" : "请先保存工作，按 ⌘Q 退出所选工具并停止相关命令行任务。备份完成后会自动回读校验。")
        }
    }
    private var completed: some View {
        VStack(spacing:22) {
            Spacer()
            Image(systemName:"checkmark.seal.fill").font(.system(size:54)).foregroundStyle(accent)
            ScrollView { Text(m.result).multilineTextAlignment(.center).lineSpacing(6).textSelection(.enabled).frame(maxWidth:.infinity) }.frame(maxHeight:230)
            Spacer()
        }
    }
    private var controls: some View {
        HStack {
            if m.step > 0 { Button(m.step == 3 ? "返回首页" : "上一步") { m.back() }.buttonStyle(.plain).foregroundStyle(accent) }
            else { Text(m.restore ? "校验不会更改本机数据" : "仅迁移本地数据，不含客户端安装包").font(.system(size:12)).foregroundStyle(muted) }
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
            if m.merging { MergeWizard(m:m,flow:m.flow) } else {
            HStack(spacing:0) {
                rail
                Rectangle().fill(stroke).frame(width:1)
                VStack(alignment:.leading,spacing:19) {
                    header
                    Divider()
                    VStack(alignment:.leading,spacing:0) {
                        switch m.step {
                        case 0: if m.restore { settings } else { sources }
                        case 1: if m.restore { comparison } else { settings }
                        case 2: review
                        default: completed
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    Divider()
                    controls
                }.padding(.horizontal,32).padding(.vertical,26).background(surface)
            }.disabled(m.job != nil)
            }
            if let job = m.job {
                Color.black.opacity(0.42).ignoresSafeArea()
                TransferCard(m:m,job:job)
            }
        }.frame(width:890,height:610).foregroundStyle(ink).tint(accent)
        .onChange(of:m.job != nil) { busy in
            Delegate.busy = busy
            NSApp.windows.first(where: { $0.title == "AgentPort" })?.standardWindowButton(.closeButton)?.isEnabled = !busy
        }
        .sheet(isPresented:$m.showPaths) {
            VStack(alignment:.leading,spacing:15) {
                Label("将备份的位置",systemImage:"folder").font(.headline)
                ScrollView { Text(m.picked.map(\.url.path).joined(separator:"\n\n")).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                Text("自选目录会导入独立文件夹，不自动覆盖原路径。配置仍可能包含敏感信息，请妥善保管。") .foregroundStyle(muted)
                HStack { Spacer(); Button("完成") { m.showPaths = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width:580,height:420).background(surface)
        }
        .alert("操作未完成",isPresented:Binding(get:{ !m.message.isEmpty }, set:{ if !$0 { m.message = "" } })) { Button("知道了") {} } message: { Text(m.message) }
    }
}
