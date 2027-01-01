import SwiftUI

// Only one scan per open sheet. Toggling a category recomputes the total from
// buckets, never by rescanning on the main thread. A changed root list cancels it.
private final class ScopeState:ObservableObject {
    @Published var estimate:BackupEstimate?
    @Published var focus=""
    @Published var page=0
    @Published var failed=false
    private var scan:Progress?
    func cancel() {scan?.cancel();scan=nil}
    func start(_ sources:[Source]) {
        cancel();estimate=nil;failed=false
        let token=Progress(totalUnitCount:1);scan=token
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let result=try? BackupEstimate.scan(sources,excludingApp:bundle,cancelled:{token.isCancelled})
            DispatchQueue.main.async { [weak self] in
                guard let self,self.scan === token,!token.isCancelled else {return}
                self.estimate=result;self.failed=result==nil;self.scan=nil
            }
        }
    }
}

struct ScopeView:View {
    @ObservedObject var m:Model
    @StateObject private var state=ScopeState()
    private var apps:[AppGroup] {m.groups.filter{m.selected.contains($0.id)}}
    private var app:AppGroup? {apps.first{$0.id==state.focus} ?? apps.first}
    private var summary:String {
        guard let stats=state.estimate else {return state.failed ? "无法估算，请检查权限":"正在估算文件大小…"}
        return (stats.partial ? "仅已统计的文件  ":"压缩前约  ")+size(stats.bytes(in:m.scope))
    }
    private func size(_ n:Int64) -> String {n==0 ? "0 KB":ByteCountFormatter.string(fromByteCount:n,countStyle:.file)}
    private func tab(_ index:Int,_ title:String) -> some View {
        Button {state.page=index} label:{
            Text(title).font(.system(size:13,weight:.semibold)).foregroundColor(state.page==index ? accent:muted)
                .padding(.bottom,8).overlay(alignment:.bottom){Capsule().fill(state.page==index ? accent:.clear).frame(height:3)}
        }.buttonStyle(.plain)
    }
    private func option(_ group:String,_ part:BackupPart,_ stats:BackupEstimate) -> some View {
        HStack {
            Toggle(part.label,isOn:Binding(get:{m.scope.includes(group,part)},set:{enabled in
                m.scope.set(group,part,enabled:enabled);m.inventory=nil
            })).toggleStyle(.checkbox)
            Spacer()
            Text(size(stats.bytes(group,part:part))).foregroundStyle(muted).monospacedDigit().font(.system(size:12))
        }.frame(height:24)
    }
    private var categories:some View {
        HStack(alignment:.top,spacing:14) {
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(apps) { group in
                        Button {state.focus=group.id} label:{
                            HStack(spacing:7) {
                                if let icon=group.icon {Image(nsImage:icon).resizable().scaledToFit().frame(width:23,height:23)}
                                Text(group.name).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.86)
                                Spacer(minLength:0)
                            }.padding(.horizontal,9).frame(height:37).contentShape(Rectangle()).enamel(group.id==app?.id ? .picked:.card,11,1)
                        }.buttonStyle(.plain)
                    }
                }.cellPadding()
            }.frame(width:176)
            Divider()
            VStack(alignment:.leading,spacing:9) {
                if let app {
                    Text(app.name).font(.headline).foregroundStyle(accent)
                    if let stats=state.estimate {
                        let options=stats.parts(app.id)
                        ScrollView {
                            VStack(alignment:.leading,spacing:6) {
                                ForEach(BackupPart.allCases.filter{options.contains($0) || !m.scope.includes(app.id,$0)},id:\.rawValue) { part in
                                    option(app.id,part,stats)
                                }
                                if options.isEmpty {Text("没有找到可统计的文件，请核对文件位置和访问权限。").foregroundStyle(muted)}
                                if !m.scope.includes(app.id,.attachments) && m.scope.includes(app.id,.sessions) {
                                    Text("不带附件时，部分聊天图片和文件可能无法打开。").foregroundStyle(caution)
                                }
                                if !m.scope.includes(app.id,.settings) || !m.scope.includes(app.id,.runtime) || !m.scope.includes(app.id,.plugins) {
                                    Text("缺少设置、插件或运行组件时，换机后可能需要重新安装或配置。").foregroundStyle(caution)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,9)
                        }
                    } else {Text(summary).foregroundStyle(muted);Spacer()}
                } else {Text("没有勾选应用。可返回首页选择，或在「文件位置」里添加其他目录。").foregroundStyle(muted);Spacer()}
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var locations:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:9) {
                Text("应用目录由程序识别。其他项目可手动添加，单独保存，换机后不会覆盖同名文件夹。").foregroundStyle(muted)
                HStack {Text("另外添加的文件夹 · \(m.extras.count)").font(.headline);Spacer();Button("添加目录") {m.selectFolder(extra:true)}.buttonStyle(SmallButton())}
                ForEach(m.extras) { s in
                    HStack {Text(verbatim:s.url.path).textSelection(.enabled);Spacer();Button("移除"){m.extras.removeAll{$0.id==s.id}}}
                }
                if !m.inaccessible.isEmpty {
                    Text("以下位置无法检查，本次不会备份：").foregroundStyle(caution)
                    Text(m.inaccessible.joined(separator:"\n")).textSelection(.enabled)
                }
                ForEach(apps) {group in
                    Divider();Text(group.name).font(.headline).foregroundStyle(accent)
                    ForEach(group.sources) {source in
                        Text(verbatim:source.url.path).textSelection(.enabled).font(.system(size:12))
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
        }
    }
    private func instruction(_ title:String,_ text:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.headline).foregroundStyle(accent)
            Text(text).fixedSize(horizontal:false,vertical:true).lineSpacing(3)
        }.padding(.vertical,4)
    }
    private var authorizations:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:7) {
                instruction("1　请先确认在新电脑上能登录","登录状态、系统钥匙串和已知密钥文件不能在这里打包。先确认账号可用，必要时在原客户端单独办理加密导出。不要把密码、密钥发给 Agent。")
                Divider()
                instruction("2　有单独导出功能时，请在原客户端里完成","如果两台电脑都安装并信任第三方 DSH Config Manager，可在它的「设置 → 备份与迁移」中单独加密导出，新机上也用该插件预览导入。不要把它的压缩包当作 AgentPort 备份。")
                Divider()
                instruction("3　保留新电脑上原有的授权","优先挑选会话、任务和文件还原，不要替换整个应用目录。设备配对、系统权限和部分插件仍需在新电脑重新确认。")
            }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {Text("自定义备份内容").font(.title2.bold());Spacer();Text(summary).font(.headline).foregroundStyle(state.estimate?.partial==true ? caution:accent)}
            HStack(spacing:22) {
                tab(0,"按应用选择");tab(1,"文件位置和附加目录");tab(2,"登录与授权")
                Spacer();Button {state.start(m.picked)} label:{Label("重新估算",systemImage:"arrow.clockwise")}.buttonStyle(.plain).foregroundStyle(accent)
            }
            VStack(alignment:.leading,spacing:0) {
                if state.page==0 {categories} else if state.page==1 {locations} else {authorizations}
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            Text(state.page==0 ? "只列出能按位置识别的类别，共用数据库不拆分。取消工作区也会去掉里面的运行组件和缓存。" : "其他配置和聊天记录仍可能包含敏感内容，请妥善保管备份和密码。").font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack {
                Button("恢复推荐设置") {m.scope=BackupScope();m.omitWorkspaces=[];m.inventory=nil}.buttonStyle(SmallButton())
                Spacer()
                if m.scope.limited(to:m.picked).customized {Text("只保存所选内容，不能整包覆盖已有目录").font(.system(size:11)).foregroundStyle(caution)}
                Button("完成") {m.showPaths=false}.keyboardShortcut(.defaultAction)
            }
        }.padding(23).frame(width:684,height:528).foregroundStyle(ink).background(surface)
        .onAppear {if apps.isEmpty {state.page=1};state.start(m.picked)}
        .onDisappear {state.cancel()}
        .onChange(of:m.picked.map(\.url)) {_ in state.start(m.picked)}
    }
}
