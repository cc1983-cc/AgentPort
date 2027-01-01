import SwiftUI
import AppKit

private final class Reading:ObservableObject {
    @Published var source:Int?
    @Published var text:Transcript?
    @Published var loaded=false
    @Published var query=""
    @Published var copied:Int?
    private var token=UUID()
    func load(_ v:MergeVariant) {
        text=nil;loaded=false;copied=nil;let mark=UUID();token=mark
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let value=Transcript.read(v.file)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.token==mark else{return}
                self.text=value;self.loaded=true
            }
        }
    }
    func copy(_ content:String,_ i:Int) {
        let board=NSPasteboard.general;board.clearContents();if board.setString(content,forType:.string) {copied=i}
    }
}
struct ReaderPanel:View {
    @ObservedObject var m:Model
    @ObservedObject var flow:MergeFlow
    let row:MergeRow
    @StateObject private var state=Reading()
    private var variant:MergeVariant {row.versions.first{$0.source==state.source} ?? row.versions.first{$0.source>=0} ?? row.versions[0]}
    private var meta:some View {
        let v=variant
        return VStack(alignment:.leading,spacing:9){
            HStack{
                Text(verbatim:flow.shelf.cards[v.file.path]?.name ?? row.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                Spacer()
                Picker("来源",selection:Binding(get:{v.source},set:{state.source=$0})){
                    ForEach(row.versions,id:\.source){item in Text(flow.name(item.source)).tag(item.source)}
                }.labelsHidden().frame(width:224)
            }
            Text(verbatim:row.product+"  ·  "+v.detail+"  ·  "+row.key).foregroundStyle(muted).font(.caption).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            if flow.sources.indices.contains(v.source) {
                let source=flow.sources[v.source]
                Text(verbatim:source.file.lastPathComponent+"  ·  "+source.report.overview.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(accent).lineLimit(1).truncationMode(.middle)
            }
        }
    }
    private func line(_ item:Transcript.Line,_ index:Int) -> some View {
        let user=item.role=="user"
        return VStack(alignment:.leading,spacing:8){
            HStack{Text(user ? "我":"助手").font(.headline).foregroundStyle(user ? accent:ink);Text(item.time).font(.caption).foregroundStyle(muted);Spacer()
                Button(state.copied==index ? "已复制":user ? "复制提示词":"复制答复"){ state.copy(item.text,index) }.buttonStyle(.plain).foregroundStyle(accent).font(.caption)}
            Text(verbatim:item.text).textSelection(.enabled).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).enamel(user ? .picked:.card,13,1)
    }
    @ViewBuilder private var reader:some View {
        if let text=state.text {
            HStack {
                Text("\(text.messages.count) 条消息 · \(text.attachments.count) 个附件引用").foregroundStyle(muted)
                Spacer();TextField("查找这段对话",text:$state.query).textFieldStyle(.roundedBorder).frame(width:225)
            }
            if let warning=text.warning { Text(verbatim:warning).foregroundStyle(caution).font(.caption) }
            let ids=text.messages.indices.filter{state.query.isEmpty || text.messages[$0].text.localizedCaseInsensitiveContains(state.query)}
            ScrollView{LazyVStack(alignment:.leading,spacing:10){
                if ids.isEmpty {Text(text.messages.isEmpty ? "没有可显示的用户或助手消息，仍可导出原件。":"没有匹配的消息").foregroundStyle(muted)}
                ForEach(ids,id:\.self){i in line(text.messages[i],i)}
            }.cellPadding()}.id(state.query)
        } else {Text(state.loaded ? "暂不支持这种会话格式，请导出原件查看。":"正在读取聊天记录…").foregroundStyle(muted)}
    }
    @ViewBuilder private var content:some View {
        let v=variant
        if v.source<0 && row.category != "会话" && row.taskID==nil {
            Text("本机版本仅供比对："+v.detail+"。不会把本机文件导出为备份。")
        } else if row.category=="会话" {
            if row.root==".workbuddy",let guide=v.guidance {Text(verbatim:guide).font(.caption).foregroundStyle(accent).fixedSize(horizontal:false,vertical:true)}
            reader.onAppear{state.load(v)}
        } else if let prompt=v.taskText {
            ScrollView{VStack(alignment:.leading,spacing:14){
                HStack{Label("任务提示词",systemImage:"clock").font(.headline);Spacer();Button(state.copied==0 ? "已复制":"复制提示词"){state.copy(prompt,0)}.buttonStyle(SmallButton())}
                Text(verbatim:prompt).textSelection(.enabled).lineSpacing(4).frame(maxWidth:.infinity,alignment:.leading)
                Text("仅导出这条任务。按项还原的新任务不自动启用，结束的任务保持结束。").foregroundStyle(muted)
            }.padding(10)}
        } else if row.category=="插件" {
            ScrollView{Text(verbatim:v.guidance ?? "未能读取说明").textSelection(.enabled).lineSpacing(5).frame(maxWidth:.infinity,alignment:.leading).padding(10)}
        } else if ["工作区","附加目录","附件","界面设置","模型设置","技能","Agent 预设"].contains(row.category) {
            if let guide=v.guidance {Text(verbatim:guide).font(.caption).foregroundStyle(accent)}
            DocumentPreview(file:v.file)
        } else {VStack(alignment:.leading,spacing:12){Text("这类文件可能包含敏感配置或共享数据库，不直接显示正文。").foregroundStyle(muted);Text(verbatim:row.key).textSelection(.enabled);Text("内容指纹  "+String(v.digest.prefix(24))).font(.system(size:12,design:.monospaced)).foregroundStyle(accent)}}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            meta;Divider()
            VStack(alignment:.leading,spacing:9){content}.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).id(variant.source)
            if let missing=flow.shelf.missing[row.id] {Text("\(missing) 个引用未在对应备份中找到，请核对原机。").foregroundStyle(caution).font(.caption)}
            Divider();HStack{
                if flow.page==1 {
                    let checked=flow.selected.contains(row.id)
                    Button(checked ? "取消勾选":"勾选此项"){flow.update([row.id],include:!checked)}.buttonStyle(SmallButton())
                    if variant.source>=0 {Button("导出此版本…"){var copy=row;copy.versions=[variant];flow.detail=nil;DispatchQueue.main.asyncAfter(deadline:.now()+0.28){flow.export(m,[copy])}}.buttonStyle(SmallButton())}
                }
                Spacer();Text("仅本机查看 · 导出副本未加密").font(.caption).foregroundStyle(muted);Button("完成"){flow.detail=nil}.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:716,height:532).foregroundStyle(ink).background(surface).onChange(of:variant.source){ _ in state.copied=nil }
    }
}
