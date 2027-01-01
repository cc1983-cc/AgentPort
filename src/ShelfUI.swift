import SwiftUI
import AppKit

struct ShelfView:View {
    @ObservedObject var m:Model
    @ObservedObject var flow:MergeFlow
    private var only:Bool {flow.plan?.archiveOnly==true}
    private var tools:[String] {
        let appIDs=Set(flow.sources.flatMap{$0.report.overview.ids}.compactMap(clientID))
        return Set(flow.rows.map(\.product)).union(products.filter{appIDs.contains($0.id)}.map(\.name)).sorted()
    }
    private var toolbar:some View {
        HStack(spacing:10) {
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(muted)
                TextField("搜会话正文、提示词、插件或路径",text:Binding(get:{flow.search},set:{flow.find($0)})).textFieldStyle(.plain)
                if !flow.search.isEmpty {Button {flow.find("")} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(muted)}.buttonStyle(.plain)}
            }.padding(.horizontal,12).frame(height:34).enamel(.field,12,0)
            Picker("应用",selection:$flow.product){ForEach(["全部工具"]+tools,id:\.self){p in Text(p).tag(p)}}.labelsHidden().frame(width:158).onChange(of:flow.product){_ in flow.directory="" }
            Button {flow.page=0;flow.clearPlan();m.showLibrary=true;m.reloadLibrary()} label:{Label("添加备份",systemImage:"plus")}.buttonStyle(SmallButton()).disabled(!flow.selected.isEmpty).help("已有勾选时，请先清空选择")
            Button("登录与授权"){m.showAccess=true}.buttonStyle(SmallButton())
        }
    }
    private func icon(_ title:String) -> String {
        switch title {
        case "全部":return "square.grid.2x2"
        case "定时任务":return "clock"
        case "会话":return "bubble.left.and.bubble.right"
        case "工作区","附加目录":return "folder"
        case "插件","插件数据":return "puzzlepiece.extension"
        case "有冲突":return "arrow.triangle.branch"
        case "附件":return "paperclip"
        case "数据库":return "cylinder"
        case "原始日志":return "doc.text"
        case "已勾选":return "checkmark.square"
        case "仅另存":return "tray.and.arrow.down"
        default:return "slider.horizontal.3"
        }
    }
    private var sidebar:some View {
        let rows=flow.rows.filter{flow.product=="全部工具" || $0.product==flow.product}
        var counts=[String:Int](),tabs=["全部"]+Shelf.categories
        for row in rows {if counts[row.category]==nil && !tabs.contains(row.category) {tabs.append(row.category)};counts[row.category,default:0]+=1}
        tabs += ["有冲突","已勾选"];counts["有冲突"]=rows.filter(\.conflict).count;counts["已勾选"]=rows.filter{flow.selected.contains($0.id)}.count;counts["全部"]=rows.count
        let sums=counts
        return ScrollView {
            VStack(spacing:4){ForEach(tabs,id:\.self){ c in
                let active=flow.category==c
                Button {flow.category=c;flow.directory=""} label:{
                    HStack(spacing:6){Image(systemName:icon(c)).frame(width:20);Text(c=="仅另存" ? "其他文件":c);Spacer();Text("\(sums[c] ?? 0)").font(.caption).monospacedDigit()}
                        .font(.system(size:12,weight:active ? .bold:.medium)).foregroundStyle(active ? accent:ink).padding(.horizontal,10).frame(height:31).background{if active { Color.clear.enamel(.picked,10,1)}}.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }}.padding(5)
        }.frame(width:161).enamel(.field,14,0)
    }
    private func item(_ r:MergeRow) -> some View {
        let on=flow.selected.contains(r.id),index=flow.shelf
        let bytes=r.versions.filter{$0.source>=0}.reduce(Int64(0)){$0+$1.bytes}
        let label=r.separate ? "仅另存":r.label
        return HStack(spacing:10) {
            Button{flow.update([r.id],include:!on)} label:{Tick(selected:on)}.buttonStyle(.plain).help(on ? "取消勾选":"勾选此项")
            Button {flow.detail=r} label:{
                HStack(spacing:8){
                    VStack(alignment:.leading,spacing:4){
                        HStack(spacing:5){
                            Text(verbatim:index.caption(r)).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                            if flow.extra.contains(r.id) {Text("关联").font(.caption2).foregroundStyle(accent)}
                            if index.missing[r.id] != nil {Image(systemName:"paperclip.badge.ellipsis").foregroundStyle(caution)}
                        }
                        Text(verbatim:r.product+"  ·  "+(r.category=="仅另存" ? "其他文件":r.category)+"  ·  "+index.subtitle(r)).font(.system(size:11)).foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    VStack(alignment:.trailing,spacing:4){
                        Text(r.conflict && !only ? "有冲突":label).font(.system(size:11,weight:.semibold)).foregroundColor(r.conflict && !only ? caution:r.separate ? accent:success)
                        Text(ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)).font(.caption2).foregroundStyle(muted)
                    }
                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(accent)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(r.product+" · "+r.key+"\n点击查看内容与来源")
        }.padding(.horizontal,12).frame(height:51).enamel(on ? .picked:.card,13,1.5)
    }
    private func actions(_ list:[MergeRow]) -> some View {
        let all = !list.isEmpty && list.allSatisfy {flow.selected.contains($0.id)}
        return HStack(spacing:12) {
            Text(flow.searching ? "正在查找…":"\(flow.sources.count) 份备份 · \(list.count) 项").lineLimit(1)
            if !flow.shelf.folders.isEmpty {
                Button{ flow.showFolders=true } label:{Label(flow.directory.isEmpty ? "按文件夹":(flow.directory as NSString).lastPathComponent,systemImage:"folder")}.lineLimit(1).truncationMode(.middle).frame(maxWidth:123).foregroundStyle(accent)
            }
            Spacer(minLength:0)
            Button(all ? "取消本页全选":"全选结果"){flow.update(Set(list.map(\.id)),include:!all)}.disabled(list.isEmpty)
            Button("清空选择"){flow.selected=[];flow.extra=[];flow.choices=[:]}.disabled(flow.selected.isEmpty)
            if !only {Button {flow.recommend()} label:{Label("推荐选择",systemImage:"wand.and.stars")}.foregroundStyle(accent).help("选择有差异的会话、任务和工作文件；不主动选设置和插件")}
        }.buttonStyle(.plain).font(.system(size:12,weight:.medium)).foregroundStyle(muted).frame(height:25)
    }
    private var hint:String {
        if only {return "只读浏览 · 未与本机比对。勾选后可另行导出，不会写入客户端。"}
        if flow.product=="WorkBuddy" && ["全部","会话","原始日志"].contains(flow.category) {return "WorkBuddy 会话可预览、搜索和导出，不写回客户端。原始日志和数据库另列，数量不等于会话数。"}
        if flow.category=="插件" {return "列出 DSH 桌面直接依赖。可提取文件或重装说明，不能直接安装。点名称看版本差异。"}
        if flow.category=="会话" {return "点击标题查看可识别的对话和提示词。明确引用的附件会一起勾选；缺失或截断时请查看详情。"}
        if let out=flow.exportURL {return "已导出未加密副本："+out.lastPathComponent}
        return "点标题看详情，勾选后可单独导出。仅另存的项目不会写回客户端。跳过链接等 \(flow.plan?.skipped ?? 0) 项。"
    }
    private var empty:String {
        if flow.searching {return "正在搜索已解锁的备份…"}
        if !flow.search.isEmpty || !flow.directory.isEmpty {return "当前筛选下没有匹配结果。请更换关键词或清除筛选。"}
        if flow.category=="会话" {
            if flow.product=="WorkBuddy" {
                let sources=flow.sources.filter{$0.report.overview.ids.contains(".workbuddy")}
                if sources.isEmpty {return "这份备份没有包含 WorkBuddy 主数据目录。请在旧机的「文件位置」核对是否选中 .workbuddy。"}
                if sources.allSatisfy({$0.report.overview.scope?.includes("buddy",.sessions)==false}) {return "备份范围中排除了聊天记录。请检查是否有其他包含会话的备份。"}
                return "没有识别出可阅读的 WorkBuddy 会话。请查看「原始日志」和「数据库」。只有索引、云端记录或不支持的格式时，无法从本地还原对话正文。"
            }
            return "未识别到可单独浏览的会话。请核对备份范围。共享数据库或云端记录不能按会话拆分。"
        }
        if flow.category=="定时任务" {return "没有可单独处理的定时任务。目前支持 DSH 第三版任务表，其他应用可能保存在数据库中。"}
        if flow.category=="插件" {return "未识别到可单独查看的插件。目前支持 DSH 桌面插件；其他应用请查看「插件数据」或「其他文件」。"}
        return "此分类暂无可单独列出的项目。分类数量只统计已识别的条目。"
    }
    var body:some View {
        let list=flow.visible
        return VStack(spacing:10){
            toolbar
            HStack(alignment:.top,spacing:15){
                sidebar
                VStack(spacing:6){
                    actions(list)
                    Divider()
                    ScrollView {
                        LazyVStack(spacing:7){ForEach(list){r in item(r)}}.cellPadding()
                        if list.isEmpty {Text(empty).foregroundStyle(muted).multilineTextAlignment(.center).lineSpacing(5).frame(maxWidth:425).padding(.horizontal,24).padding(.top,40)}
                    }.id(flow.category+flow.directory+flow.product)
                }
            }
            HStack{Image(systemName:"info.circle");Text(hint).lineLimit(2);Spacer()}.font(.system(size:12)).foregroundStyle(muted)
        }.sheet(isPresented:$flow.showFolders){FolderBrowser(flow:flow)}
    }
}

private struct FolderBrowser:View {
    @ObservedObject var flow:MergeFlow
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            HStack{Text("按文件夹浏览").font(.title2.bold());Spacer();Button("显示全部"){flow.category="全部";flow.directory="";flow.showFolders=false};Button("关闭"){flow.showFolders=false}}
            Text("点路径查看文件；也可以一次勾选整个文件夹及所有下级文件。").foregroundStyle(muted)
            ScrollView {LazyVStack(spacing:6){ForEach(flow.shelf.folders.keys.sorted(),id:\.self){ key in
                let ids=Set(flow.shelf.folders[key] ?? []),on=ids.isSubset(of:flow.selected)
                HStack{Button{flow.update(ids,include:!on)} label:{Tick(selected:on)}.buttonStyle(.plain)
                    Button{flow.product="全部工具";flow.category="全部";flow.find("");flow.directory=key;flow.showFolders=false} label:{HStack{Image(systemName:"folder");Text(verbatim:key).lineLimit(1).truncationMode(.middle);Spacer();Text("\(ids.count) 项");Image(systemName:"chevron.right")}.contentShape(Rectangle())}.buttonStyle(.plain).help(key)
                }.padding(10).enamel(.card,10,1)
            }}.cellPadding()}
        }.padding(24).frame(width:650,height:425).foregroundStyle(ink).background(surface)
    }
}

struct AccessChecklist:View {
    @ObservedObject var m:Model
    let items=[("账号与设备","在新机的官方客户端登录。设备绑定的账号需重新配对。"),("模型与 API 授权","优先保留本机授权。只用服务商或客户端提供的安全导入或重新授权。"),("插件与 MCP","逐一确认来源与权限。检查外部程序路径，必要时重新授权。"),("macOS 权限","在系统设置中按需授予访问权限，不复制旧机的权限设置。")]
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            HStack {Text("登录与授权").font(.title2.bold());Spacer();Text("手动核对  \(m.accessDone.count) / \(items.count)").foregroundStyle(accent)}
            Text("这里只是本次打开应用时的核对清单。勾选表示你已检查，不会读取、保存或迁入任何密码，也不会验证登录是否成功。").foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            ForEach(items.indices,id:\.self){ i in
                let title=items[i].0
                Toggle(isOn:Binding(get:{m.accessDone.contains(title)},set:{if $0 {m.accessDone.insert(title)} else {m.accessDone.remove(title)}})){
                    VStack(alignment:.leading,spacing:5){Text(title).font(.headline);Text(items[i].1).foregroundStyle(muted).font(.system(size:12))}
                }.toggleStyle(.checkbox).padding(12).frame(maxWidth:.infinity,alignment:.leading).enamel(.card,12,1)
            }
            HStack{Text("选项还原不替换独立授权文件。高级替换可能需要重新登录。").font(.caption).foregroundStyle(caution);Spacer();Button("完成"){m.showAccess=false}.keyboardShortcut(.defaultAction)}
        }.padding(25).frame(width:605).foregroundStyle(ink).background(surface)
    }
}

struct ReviewSummary:View {
    @ObservedObject var flow:MergeFlow
    @ObservedObject var m:Model
    var body:some View {
        let active=flow.changes.filter{!$0.separate},groups=Dictionary(grouping:active,by:\.category)
        let missing=flow.changes.reduce(0){$0+(flow.shelf.missing[$1.id] ?? 0)+(flow.shelf.links[$1.id] ?? []).subtracting(flow.selected).count}
        let summary=groups.keys.sorted().map{$0+" \(groups[$0]?.count ?? 0)"}.joined(separator:"　")
        return VStack(alignment:.leading,spacing:7){
            Text(active.isEmpty ? "仅另存副本，不写入客户端":"写入范围  ·  "+summary).font(.headline)
            Text("跳过或保留本机 \(flow.chosen.count-flow.changes.count) 项  ·  去重 \(flow.chosen.reduce(0){$0+$1.duplicates}) 个版本  ·  替换前自动保留原件").foregroundStyle(muted)
            if missing>0 {Text("有 \(missing) 个关联项缺失或未勾选。附件可能无法打开，插件可能需要重新安装。").foregroundStyle(caution)}
            if flow.changes.contains(where:{$0.category=="插件"}) {Text("插件只留档，不替换本机版本。请按随附说明在 DSH 中安装并授权。").foregroundStyle(caution)}
            if !flow.keepActive.isEmpty {Text("有 \(flow.keepActive.count) 个任务将保持启用，启动 DSH 后可能自动运行。").foregroundStyle(caution)}
            HStack {Text("独立授权文件保留在本机；请核对登录、系统权限和外部程序。");Spacer();Button("登录与授权"){m.showAccess=true}.buttonStyle(.plain).foregroundStyle(accent)}
        }.font(.system(size:12)).padding(12).enamel(.note,12,1)
    }
}
