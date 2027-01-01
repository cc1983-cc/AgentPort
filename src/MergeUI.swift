import SwiftUI
import AppKit

final class MergeFlow: ObservableObject {
    @Published var page = 0
    @Published var sources:[MergeSource] = []
    @Published var file:URL?
    @Published var password = ""
    @Published var plan:MergePlan?
    @Published var versions:[[VersionRow]] = []
    @Published var selected = Set<String>()
    @Published var choices:[String:MergeChoice] = [:]
    @Published var category = "全部"
    @Published var product = "全部工具"
    @Published var search = ""
    @Published var approved = false
    @Published var result:MergeResult?
    @Published var detail:MergeRow?
    @Published var shelf=Shelf()
    @Published var showFolders=false
    @Published var directory=""
    @Published var exportURL:URL?
    @Published var matchIDs:Set<String>?
    @Published var searching=false
    @Published var extra:Set<String>=[]
    @Published var healthNotes=[String]()
    @Published var keepActive=Set<String>()
    private var queryTask:Progress?
    var lab:MergeLab?
    func find(_ text:String) {
        queryTask?.cancel();search=text;matchIDs=nil;searching=false
        guard !text.isEmpty else {return}
        let index=shelf, items=rows,token=Progress(totalUnitCount:1)
        queryTask=token;searching=true
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+0.18){ [weak self] in
            var matches=Set<String>()
            for r in items {
                if token.isCancelled {return}
                if index.matches(r,text,includeOverflow:true) {matches.insert(r.id)}
            }
            let result=matches
            DispatchQueue.main.async { [weak self] in
                guard let self,self.queryTask===token,!token.isCancelled else {return}
                self.matchIDs=result; self.searching=false
            }
        }
    }
    func update(_ ids:Set<String>,include:Bool) {
        var picked=selected
        if include {picked.formUnion(ids)} else {picked.subtract(ids)}
        let expanded=include ? shelf.related(to:picked):picked
        extra=extra.intersection(expanded).subtracting(ids).union(expanded.subtracting(picked))
        selected=expanded;choices=choices.filter{expanded.contains($0.key)};approved=false
    }
    func export(_ m:Model,_ list:[MergeRow]) {
        guard m.job==nil,!list.isEmpty else {return}
        let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.canCreateDirectories=true;p.allowsMultipleSelection=false
        p.prompt="导出到这里";p.message="将为每个备份创建独立子目录，不写回客户端。导出的内容没有加密，请妥善保管。"
        guard p.runModal() == .OK,let folder=p.url?.resolvingSymlinksInPath() else{return}
        guard !folder.within(bundle), !catalog.keys.contains(where:{folder.within(home.child($0))}) else {m.message="请另选一个不属于客户端或工作区的独立文件夹。";return}
        let source=sources
        m.perform("准备导出") { [self] j in
            let dir=try LibraryExport.run(list,into:folder,sources:source,progress:j.sink(m))
            return {self.exportURL=dir;NSWorkspace.shared.activateFileViewerSelecting([dir])}
        }
    }
    var rows:[MergeRow] { plan?.rows ?? [] }
    var chosen:[MergeRow] { rows.filter { selected.contains($0.id) } }
    var conflicts:[MergeRow] { chosen.filter(\.conflict) }
    var changes:[MergeRow] { chosen.filter { $0.changes(decision($0)) } }
    var outstanding:Int { conflicts.filter { choices[$0.id] == nil }.count }
    func name(_ i:Int) -> String {
        guard sources.indices.contains(i) else { return sourceName(i) }
        let label=sources[i].file.deletingPathExtension().lastPathComponent
        return label.count > 17 ? sourceName(i)+" · …"+String(label.suffix(10)) : sourceName(i)+" · "+label
    }
    var selectedVersions:[[VersionRow]] {
        var identifiers = [Int:Set<String>]()
        for r in changes where !r.separate {
            guard let id=clientID(r.root) else { continue }
            for (rank,v) in r.picked(decision(r)).enumerated() where v.source >= 0 && (rank == 0 || r.taskID != nil) {
                identifiers[v.source,default:[]].insert(id)
            }
        }
        return versions.enumerated().map { i,checks in checks.filter { identifiers[i]?.contains($0.id) == true } }
    }
    var visible:[MergeRow] {
        let folder=Set(shelf.folders[directory] ?? [])
        return rows.filter { r in
            (directory.isEmpty || folder.contains(r.id)) &&
            (category == "全部" || category == r.category || (category == "有冲突" && r.conflict) || (category == "已勾选" && selected.contains(r.id))) &&
            (product == "全部工具" || r.product == product) &&
            (search.isEmpty || (matchIDs?.contains(r.id) ?? (!searching && shelf.matches(r,search))))
        }
    }
    func decision(_ row:MergeRow) -> MergeChoice { choices[row.id] ?? (row.conflict ? .skip : .both) }
    func reset() {
        queryTask?.cancel();queryTask=nil
        if Delegate.lab === lab {Delegate.lab=nil}
        lab?.retire(retaining:(plan,shelf,selected,choices,matchIDs))
        lab=nil;file=nil;password="";sources=[];clearPlan();page=0;result=nil
    }
    func clearPlan() {
        find("");shelf=Shelf();directory="";extra=[];exportURL=nil;healthNotes=[];keepActive=[]
        plan=nil; selected=[]; choices=[:]; approved=false; versions=[]; category="全部"; product="全部工具"; search=""; detail=nil
    }
    func add(_ m:Model,browse:Bool=false) {
        guard let file,!password.isEmpty,m.job==nil else{return}
        do {
            let session=try lab ?? MergeLab(home:home)
            lab=session;Delegate.lab=session
            let secret=password;password=""
            m.perform("解锁并校验来源") { [self] j in
                let sink=j.sink(m)
                try session.add(file:file,password:secret,progress:{event in
                    if browse {try sink(TransferUpdate(.extract,event.label,event.stats,event.total,0.64*event.fraction))} else {try sink(event)}
                })
                if browse {
                    do {
                        let (plan,index,notice)=try Shelf.browse(session,cancelled:{j.cancel.isCancelled},progress:{event in try sink(TransferUpdate(event.phase,event.label,event.stats,event.total,0.64+0.36*event.fraction))})
                        let versions=plan.archiveOnly ? []:plan.comparisons
                        return {self.sources=session.sources;self.file=nil;self.clearPlan();self.plan=plan;self.shelf=index;self.versions=versions;self.page=1;m.message=notice}
                    } catch {
                        if j.cancel.isCancelled {session.remove(session.sources.count-1);throw error}
                        let reason=error.localizedDescription
                        return {self.sources=session.sources;self.file=nil;self.clearPlan();m.message=reason}
                    }
                }
                return {self.sources=session.sources;self.file=nil;self.clearPlan()}
            }
        } catch {m.message=error.localizedDescription}
    }
    func analyze(_ m:Model,only:Bool=false) {
        guard let lab,!sources.isEmpty,file==nil,m.job==nil else{return}
        clearPlan()
        m.perform("整理备份内容") { [self] j in
            let (report,index,notice)=try Shelf.browse(lab,only:only,cancelled:{j.cancel.isCancelled},progress:j.sink(m))
            let check=report.archiveOnly ? []:report.comparisons
            return {self.plan=report;self.versions=check;self.shelf=index;self.page=1;m.message=notice}
        }
    }
    func recommend() {
        selected=[];extra=[];choices=[:];update(Set(rows.filter { !$0.separate && !$0.same && ["定时任务","会话","工作区"].contains($0.category) }.map(\.id)),include:true)
        category="全部"; product="全部工具"; directory="";find("")
    }
    func back() {
        approved=false;keepActive=[]
        if page == 1 { clearPlan() }
        if page == 3 && conflicts.isEmpty { page=1 } else { page=max(0,page-1) }
    }
    func advance(_ m:Model) {
        guard m.job == nil else { return }
        switch page {
        case 0: analyze(m)
        case 1: if plan?.archiveOnly==false && (!changes.isEmpty || !conflicts.isEmpty) { page=conflicts.isEmpty ? 3 : 2 }
        case 2: if outstanding == 0 && !changes.isEmpty { page=3 }
        case 3: if approved && outstanding == 0 && !changes.isEmpty { commit(m) }
        default: if let result { NSWorkspace.shared.open(result.folder) }
        }
    }
    private func commit(_ m:Model) {
        guard let plan,!plan.archiveOnly else { return }
        let checked = selectedVersions, ids=Array(Set(changes.filter { !$0.separate }.map(\.root)))
        func versionsUnchanged() -> Bool {
            let current = plan.comparisons
            return checked.enumerated().allSatisfy { i,rows in rows.allSatisfy { current[i].contains($0) } }
        }
        guard versionsUnchanged() else { approved=false; versions=plan.comparisons; m.message="客户端版本已变化，请重新核对。"; return }
        do { try warning(ids) } catch { m.message=error.localizedDescription; return }
        let decisions = Dictionary(uniqueKeysWithValues:changes.map { ($0.id,decision($0)) })
        let enabled=keepActive
        let alert=NSAlert(); alert.messageText="确认处理 \(decisions.count) 项？"
        let tasks=enabled.isEmpty ? "新导入的 DSH 任务不会自动启用。":"你选择了 \(enabled.count) 个任务保持启用。启动 DSH 后它们将按时运行，可能与旧机重复，请先停用旧机任务。"
        alert.informativeText="只导入可信来源。替换前保留原件。结果目录和原件未加密，请妥善保管。\n\n"+tasks
        alert.addButton(withTitle:"取消"); alert.addButton(withTitle:enabled.isEmpty ? "确认还原":"确认还原并启用").hasDestructiveAction=true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        approved=false
        m.perform("准备合并") { [self] j in
            let receipt = try plan.apply(decisions,app:bundle,keepActive:enabled,beforeCommit:{
                guard versionsUnchanged() else { throw Failure("客户端版本已变化，请重新分析。") }
                try DispatchQueue.main.sync {
                    guard !j.cancel.isCancelled else { throw Failure("操作已取消。") }
                    try warning(ids); m.committing=true; m.status="正在切换所选项目，请勿退出"
                }
            },progress:j.sink(m))
            var notes=[String]()
            if ids.contains(".dsh"),let local=try? DSHInventory.scan(home:home,ids:ids) {
                for (i,s) in plan.sources.enumerated() {
                    if let inventory=s.report.overview.inventory { notes += [sourceName(i)+" · 原机与当前环境（未选项目也可能有差异）"]+inventory.compare(to:local) }
                }
            }
            let audit=postflight(ids,home:home)
            return { self.reset();self.result=receipt;self.healthNotes=notes;self.keepActive=enabled;self.page=4;m.audit=audit;m.detect() }
        }
    }
}

struct MergeWizard:View {
    @ObservedObject var m:Model
    @ObservedObject var flow:MergeFlow
    private let steps=["解锁备份","浏览与选择","处理冲突","还原计划","完成"]
    private var page:Int { flow.page }
    private var header:some View {
        VStack(spacing:11) {
            HStack(spacing:10) {
                Image(systemName:"square.stack.3d.up.fill").font(.system(size:20)).foregroundStyle(accent)
                Text(flow.sources.count>1 ? "我的备份  ·  多来源合并":"我的备份  ·  离线资料库").font(.system(size:20,weight:.semibold))
                Spacer()
                Button { m.merging=false;flow.reset();if m.restore {m.openLibrary()} } label: { Label(page == 4 ? "返回首页" : "关闭资料库",systemImage:"xmark.circle") }.buttonStyle(SmallButton()).disabled(m.job != nil)
            }
            HStack(spacing:10) {
                ForEach(0..<5,id:\.self) { i in
                    let done = page > i || page == 4, active = page == i
                    if i > 0 { Capsule().fill(accent.opacity(i <= page ? 0.68:0.20)).frame(height:3) }
                    HStack(spacing:7) {
                        Token(number:i+1,active:active,done:done,size:27)
                        Text(steps[i]).font(.system(size:13,weight:active ? .bold : .medium)).foregroundColor(active ? accent : muted)
                    }.fixedSize()
                }
            }
        }.padding(.horizontal,24).padding(.top,9).padding(.bottom,12).enamel(.note,20,2).padding(.horizontal,7).padding(.top,7)
    }
    private func note(_ text:String,_ warn:Bool=false) -> some View {
        HStack(alignment:.top,spacing:8) {
            Image(systemName:warn ? "exclamationmark.triangle.fill" : "info.circle")
            Text(text).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading).foregroundColor(warn ? caution : muted).padding(11).enamel(warn ? .alert : .note,14,1.5)
    }
    private var addSources:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("每份备份单独解锁，一起浏览和搜索").font(.system(size:17,weight:.semibold))
            HStack(spacing:12) {
                Button { m.reloadLibrary();m.showLibrary=true } label: {
                    HStack { Image(systemName:"doc.zipper"); Text(flow.file?.lastPathComponent ?? "从备份库选择来源").lineLimit(1).truncationMode(.middle); Spacer(); Image(systemName:"chevron.down") }.input().contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(accent).help(flow.file?.path ?? "选择备份包")
                if flow.file != nil { Button { flow.file=nil; flow.password="" } label: { Image(systemName:"xmark.circle") }.buttonStyle(.plain).help("取消待添加的文件") }
                SecureField("这个包的密码",text:$flow.password).input().frame(width:210).onSubmit { flow.add(m) }
                Button("解锁并添加") { flow.add(m) }.buttonStyle(ActionStyle()).disabled(flow.file == nil || flow.password.isEmpty)
            }
            Divider()
            HStack { Text("已校验来源  ·  \(flow.sources.count)").font(.headline); Spacer();Text("自动与这台 Mac 的现有数据对比").foregroundStyle(muted) }
            if flow.sources.isEmpty {
                Spacer(); VStack(spacing:6) { MotionView(mode:.merge,previewPhase:m.motionPhase).frame(width:236,height:105);Text("逐个添加旧设备的备份，每个包可使用不同密码").foregroundStyle(muted) }.frame(maxWidth:.infinity); Spacer()
            } else {
                ScrollView {
                    VStack(spacing:8) {
                        ForEach(flow.sources.indices,id:\.self) { i in
                            let s=flow.sources[i]
                            HStack(spacing:14) {
                                Tile(icon:"externaldrive.fill",style:i.isMultiple(of:2) ? .teal : .sun)
                                Text(sourceName(i)).font(.headline).foregroundStyle(accent)
                                VStack(alignment:.leading,spacing:5) {
                                    Text(s.file.lastPathComponent).lineLimit(1).truncationMode(.middle).help(s.file.path)
                                    Text(s.report.overview.date.formatted(date:.abbreviated,time:.shortened)+"  ·  "+s.report.stats.text+"  ·  "+s.report.overview.origin).font(.system(size:11)).foregroundStyle(muted).lineLimit(1)
                                }
                                Spacer(); Image(systemName:"checkmark.seal.fill").foregroundStyle(success)
                                Button("移除") {flow.lab?.retireSource(i); flow.sources=flow.lab?.sources ?? []; flow.clearPlan() }.buttonStyle(.plain).foregroundStyle(muted).disabled(m.job != nil)
                            }.padding(14).enamel(.card,16,2.5)
                        }
                    }.cellPadding()
                }
            }
            note("分析不会替换现有数据。解锁需在本机临时存放完整解密内容，请预留空间。正常关闭资料库后清除暂存；旧设备和原始备份不变。")
        }
    }
    private func title(_ r:MergeRow) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(verbatim:flow.shelf.caption(r)).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
            Text(r.product+"  ·  "+r.category+"  ·  "+r.versions.map { flow.name($0.source) }.joined(separator:" / ")).font(.system(size:11)).foregroundStyle(muted).lineLimit(1)
        }.help(r.key)
    }
    private func infoButton(_ r:MergeRow) -> some View {
        Button { flow.detail=r } label: { Image(systemName:"info.circle").font(.system(size:15)).foregroundStyle(accent) }.buttonStyle(.plain).help("比较来源、文件路径和任务内容")
    }
    private func decisionPicker(_ row:MergeRow) -> some View {
        Picker("处理方式",selection:Binding<MergeChoice?>(get:{flow.choices[row.id]},set:{ flow.choices[row.id]=$0 })) {
            Text("请选择处理方式").tag(nil as MergeChoice?)
            Text(row.unique.count > 2 ? "保留全部" : "保留两者").tag(Optional(MergeChoice.both))
            ForEach(row.versions,id:\.source) { v in Text("只保留"+flow.name(v.source)).tag(Optional(MergeChoice.only(v.source))) }
            Text("跳过此项").tag(Optional(MergeChoice.skip))
        }.labelsHidden().frame(width:224)
    }
    private var resolve:some View {
        let conflicts=flow.conflicts
        return VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("\(conflicts.count) 项冲突 · \(flow.outstanding) 项待决定").font(.system(size:17,weight:.semibold));Spacer()
                Button("剩余项全部保留") { var c=flow.choices; for r in conflicts where c[r.id] == nil { c[r.id] = .both };flow.choices=c }.buttonStyle(SmallButton()).disabled(flow.outstanding == 0)
            }
            note("保留两者：同 ID 任务生成新编号并暂停；文件和会话优先保留本机，没有本机版本时写入首个来源，其余放入结果目录。只选一个来源会替换同位置的本机版本。",true)
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(conflicts) { r in
                        VStack(alignment:.leading,spacing:8) {
                            HStack(spacing:12) {
                                Tile(icon:r.taskID != nil ? "clock.fill" : r.category == "会话" ? "bubble.left.fill" : "doc.fill",style:Tile.color(r.category),size:31)
                                title(r); Spacer(); infoButton(r); decisionPicker(r)
                            }
                            if let choice = flow.choices[r.id] { Text(r.outcome(choice)).font(.system(size:12)).foregroundStyle(accent) }
                            else { Text(r.versions.map { sourceName($0.source)+"："+$0.detail }.joined(separator:"   |   ")).lineLimit(2).font(.system(size:11)).foregroundStyle(muted) }
                        }.padding(.horizontal,14).padding(.vertical,10).enamel(flow.choices[r.id] == nil ? .card : .picked,16,2.5)
                    }
                }.cellPadding()
            }
        }
    }
    private var review:some View {
        let rows=flow.changes
        let relevant=flow.selectedVersions
        let replace=rows.filter { $0.local != nil && flow.decision($0) != .both }.count
        return VStack(alignment:.leading,spacing:11) {
            Text("还原计划  ·  处理 \(rows.count) 项  ·  替换 \(replace) 项  ·  仅另存 \(rows.filter(\.separate).count) 项").font(.system(size:17,weight:.semibold))
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9) {
                    ReviewSummary(flow:flow,m:m)
                    ForEach(relevant.indices,id:\.self) { i in
                        let checks=relevant[i]
                        if !checks.isEmpty {
                            Text(flow.name(i)+"  ·  "+checks.map { $0.name+"  "+$0.source+" → "+$0.local+"（"+$0.status.rawValue+"）" }.joined(separator:"   ")).font(.system(size:12)).foregroundColor(checks.risk == nil ? success : caution).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    Divider()
                    ForEach(rows) { r in
                        HStack(spacing:12) { title(r);Spacer();Text(r.outcome(flow.decision(r))).foregroundColor(r.local != nil ? caution : accent);infoButton(r) }
                        if r.taskID != nil && r.versions.count==1 && r.versions.first?.canKeepActive==true {
                            Toggle("保留原机启用状态 · 我已核对指令和时间，确认旧机不会重复执行",isOn:Binding(get:{flow.keepActive.contains(r.id)},set:{on in
                                flow.approved=false
                                if on {flow.keepActive.insert(r.id)} else {flow.keepActive.remove(r.id)}
                            })).toggleStyle(.checkbox).font(.caption).foregroundStyle(caution)
                        }
                        Divider()
                    }
                }.padding(.trailing,6)
            }
            note("请退出对应客户端和后台任务。版本差异可能导致不兼容。新导入任务默认暂停，需核对会话、附件和路径；替换前原件和另存项会保留在未加密的结果目录。",true)
            Toggle("我已核对来源、版本和覆盖范围，确认这些数据可信",isOn:$flow.approved).toggleStyle(.checkbox)
        }
    }
    private var finish:some View {
        VStack(spacing:17) {
            Spacer()
            Tile(icon:"checkmark.seal.fill",style:.sun,size:64)
            if let r=flow.result {
                Text("已处理 \(r.count) 项").font(.title2.bold())
                Text("另存 \(r.saved) 个版本，保留 \(r.replaced) 份本机原件。请查看合并记录，并在客户端中核对任务和会话。")
                Text(r.folder.path).foregroundStyle(muted).textSelection(.enabled)
                note(flow.keepActive.isEmpty ? "旧设备和备份包未作改动。任务需手动检查目标和时间后再启用，避免重复运行。":"有 \(flow.keepActive.count) 个任务按你的选择保持启用。请检查旧设备，避免重复执行。",!flow.keepActive.isEmpty)
                if !flow.healthNotes.isEmpty {Text("已自动对比 DSH 环境，点击下方检查查看差异。").foregroundStyle(accent)}
                HStack {AuditButton(m:m);Button("登录与授权"){m.showAccess=true}.buttonStyle(SmallButton())}
            }
            Spacer()
        }.frame(maxWidth:.infinity)
    }
    private var footer:some View {
        let ready = [!flow.sources.isEmpty && flow.file == nil,flow.plan?.archiveOnly==false && (!flow.conflicts.isEmpty || !flow.changes.isEmpty),flow.outstanding == 0 && !flow.changes.isEmpty,flow.approved,true][page]
        let label = ["浏览备份内容",flow.conflicts.isEmpty ? "查看还原计划" : "处理冲突","查看还原计划","确认还原","打开结果目录"][page]
        return HStack(spacing:20) {
            if page != 0 && page != 4 { Button { flow.back() } label: { Label("上一步",systemImage:"chevron.left") }.buttonStyle(.plain).foregroundStyle(accent) }
            if page == 0 && ready {Button("只读浏览，不比对本机") {flow.analyze(m,only:true)}.buttonStyle(SmallButton())}
            if page == 0 { Text(flow.file == nil ? "可随时退出，原备份不变" : "请先解锁并添加，或取消当前文件").foregroundStyle(muted) }
            if page == 1 || page == 2 {
                let total=flow.chosen.flatMap(\.versions).filter{$0.source>=0}.reduce(Int64(0)){$0+$1.bytes}
                Text("已选 \(flow.selected.count) 项  ·  \(ByteCountFormatter.string(fromByteCount:total,countStyle:.file))  ·  冲突 \(flow.conflicts.count) 项").lineLimit(1).foregroundStyle(muted).help("所选备份各版本合计，实际还原会去重")
            }
            Spacer()
            if page == 1 {Button("导出所选…"){flow.export(m,flow.chosen)}.buttonStyle(SmallButton()).disabled(flow.selected.isEmpty)}
            Button { flow.advance(m) } label: { HStack { Text(label).font(.headline);Image(systemName:ready ? "arrow.right" : "lock") } }.buttonStyle(ActionStyle()).disabled(!ready)
        }
    }
    var body:some View {
        VStack(spacing:0) {
            header
            VStack(alignment:.leading,spacing:0) {
                switch page { case 0:addSources;case 1:ShelfView(m:m,flow:flow);case 2:resolve;case 3:review;default:finish }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(.horizontal,26).padding(.vertical,17)
            Divider();footer.padding(.horizontal,26).padding(.vertical,15)
        }.enamel(.panel,24,4).chromePanel().disabled(m.job != nil)
        .sheet(item:$flow.detail) { r in ReaderPanel(m:m,flow:flow,row:r) }
    }
}
