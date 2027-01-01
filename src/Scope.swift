import SwiftUI

struct ScopeView:View {
    @ObservedObject var m:Model
    private func describe(_ s:Source) -> String {
        if s.workspace { return "工作区、项目与交付物" }
        if s.id == ".dsh" { return "配置、插件、任务、会话及附件" }
        if s.id.hasPrefix("Library/Preferences/") { return "偏好设置" }
        if s.id.hasPrefix("Library/") { return "本地应用数据" }
        return "本地配置与数据"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("备份范围与附加目录").font(.title2.bold())
            Text("仅列出已选应用。外部项目需单独添加；还原时，附加目录将导入独立文件夹。").foregroundStyle(muted)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    ForEach(m.groups.filter { m.selected.contains($0.id) }) { g in
                        Text(g.name).font(.headline).foregroundStyle(accent)
                        ForEach(g.sources) { s in
                            VStack(alignment:.leading,spacing:4) {
                                if s.workspace && g.sources.count > 1 {
                                    Toggle(describe(s),isOn:Binding(get:{ !m.omitWorkspaces.contains(s.id) },set:{ enabled in
                                        if enabled { m.omitWorkspaces.remove(s.id) } else { m.omitWorkspaces.insert(s.id) }
                                    })).toggleStyle(.checkbox)
                                } else { Text(describe(s)) }
                                Text(s.url.path).font(.caption).foregroundStyle(muted).textSelection(.enabled)
                            }
                        }
                        Divider()
                    }
                    if !m.extras.isEmpty { Text("附加目录 · 单独导入").font(.headline).foregroundStyle(accent) }
                    ForEach(m.extras) { s in
                        HStack { Text(s.url.path).textSelection(.enabled);Spacer(); Button("移除") { m.extras.removeAll { $0.id==s.id } } }
                    }
                    if !m.inaccessible.isEmpty {
                        Text("以下位置无法检查，未纳入本次备份。请检查访问权限并重新检测。").foregroundStyle(caution)
                        Text(m.inaccessible.joined(separator:"\n")).textSelection(.enabled)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
            }
            Text("不读取钥匙串，跳过已知独立凭证文件；普通配置或历史记录仍可能含敏感信息。").font(.caption).foregroundStyle(muted)
            HStack { Button("添加目录") { m.selectFolder(extra:true) }.buttonStyle(SmallButton());Spacer();Button("完成") { m.showPaths=false }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width:610,height:480).foregroundStyle(ink).background(surface)
    }
}
