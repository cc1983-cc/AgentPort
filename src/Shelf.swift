import Foundation

// Built only after authenticated extraction. Never persist a plaintext search index.
struct Shelf {
    struct Card {
        let name:String, blurb:String, words:String?, unavailable:Bool
    }
    var cards=[String:Card]()
    var links=[String:Set<String>]()
    var missing=[String:Int]()
    var folders=[String:[String]]()
    var cachedBytes=0
    static let budget=48*1024*1024
    static let categories=["会话","定时任务","工作区","插件","配置","附件","技能","界面设置","模型设置","Agent 预设","MCP 服务","插件数据","附加目录","原始日志","数据库","仅另存"]
    static func browse(_ lab:MergeLab,only:Bool=false,cancelled:()->Bool,progress:ProgressSink) throws -> (MergePlan,Shelf,String) {
        var fraction=0.0
        func relay(_ u:TransferUpdate) throws {
            fraction=max(fraction,u.fraction)
            try progress(TransferUpdate(u.phase,u.label,u.stats,u.total,fraction))
        }
        do {
            let (plan,shelf)=try build(lab,only:only,progress:relay)
            return (plan,shelf,"")
        } catch {
            if cancelled() {throw error}
            let reason=error.localizedDescription
            if !only {
                let start=fraction
                do {
                    let (plan,shelf)=try build(lab,only:true){u in
                        try relay(TransferUpdate(u.phase,"只读浏览 · "+u.label,u.stats,u.total,start+(1-start)*u.fraction))
                    }
                    return (plan,shelf,"[L01] 备份已校验通过。本机比对未完成，已改为只读浏览，可独立导出。\n"+reason)
                } catch {if cancelled(){throw error}}
            }
            throw Failure("[L02] 备份已校验通过，但建立资料库索引失败。没有替换数据。\n"+reason)
        }
    }
    static func build(_ lab:MergeLab,only:Bool=false,progress:ProgressSink) throws -> (MergePlan,Shelf) {
        func portion(_ offset:Double,_ scale:Double,_ event:TransferUpdate) throws {
            try progress(TransferUpdate(.scan,event.label,event.stats,event.total,offset+scale*event.fraction))
        }
        // Generated fragments are not archive files. Refresh only our own known
        // subdirectories, never a path named by an archive entry.
        for source in lab.sources {
            for name in try fm.contentsOfDirectory(atPath:source.dir.path) where ["lib-plugin-","lib-settings-","lib-buddy-"].contains(where:{name.hasPrefix($0) && UUID(uuidString:String(name.dropFirst($0.count))) != nil}) {
                let dir=source.dir.child(name)
                guard dir.deletingLastPathComponent().path==source.dir.path,let st=try info(dir),st.st_mode & S_IFMT==S_IFDIR else {throw corrupt}
                try fm.removeItem(at:dir)
            }
        }
        var plan=try lab.analyze(archiveOnly:only,progress:{try portion(0,0.55,$0)})
        let plugins=try PluginShelf.rows(sources:lab.sources,home:only ? lab.dir:lab.home,progress:{try portion(0.55,0.08,$0)})
        let chats=try BuddyShelf.rows(sources:lab.sources,progress:{try portion(0.63,0.07,$0)})
        var rows=[MergeRow](),index=Shelf(),keys=Set(plan.rows.map(\.id))
        for chat in chats where chat.separate && chat.root==".workbuddy" && keys.insert(chat.id).inserted {plan.rows.append(chat)}
        for row in plugins where keys.insert(row.id).inserted {rows.append(row)}
        let count=plan.rows.count
        for (i,r) in plan.rows.enumerated() {
            func tick() throws {try progress(TransferUpdate(.scan,"整理会话与文件 · \(i+1) / \(count)",Stats(files:i),Stats(files:count),0.7+0.29*Double(i)/Double(max(1,count))))}
            try tick()
            var row=r
            if r.category=="配置", !r.separate || only {
                let slices=(try? PreferenceSlice.split(r,sources:lab.sources,tick:tick)) ?? []
                for slice in slices where keys.insert(slice.id).inserted {rows.append(slice)}
                if !slices.isEmpty {
                    // A whole-file replacement would undo the scoped preference patch.
                    row=MergeRow(key:r.key,root:r.root,category:"配置",name:r.name+" · 原文件",separate:true,versions:r.versions.filter{$0.source>=0})
                }
            }
            if r.category=="会话" {
                for j in r.versions.indices where r.versions[j].source>=0 {
                    let v=r.versions[j]
                    autoreleasepool {
                        guard let transcript=Transcript.read(v.file) else {return}
                        let n=transcript.messages.count
                        let name=transcript.title.isEmpty ? r.name:String(transcript.title.prefix(90))
                        let blurb=["\(n) 条消息",transcript.dates,transcript.warning].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ")
                        let text=transcript.messages.map(\.text).joined(separator:"\n")
                        let keep=index.cachedBytes+text.utf8.count<=budget
                        if keep {index.cachedBytes+=text.utf8.count}
                        index.cards[v.file.path]=Card(name:name,blurb:blurb,words:keep ? text:nil,unavailable:n==0)
                        let related=Set(transcript.attachments)
                        var missing=0
                        for digest in related {
                            let matches=["objects","file-objects"].map{".dsh/attachments/v1/"+$0+"/"+digest.prefix(2)+"/"+digest}.filter{keys.contains("path:"+$0)}
                            if matches.isEmpty {missing+=1}
                            row.versions[j].associatedKeys.append(contentsOf:matches)
                        }
                        if missing>0 {index.missing[r.id,default:0]+=missing}
                    }
                }
            }
            rows.append(row)
        }
        var sourceIDs=[String:Set<Int>]()
        for r in rows where r.category=="附件" || r.category=="插件" {sourceIDs[r.key]=Set(r.versions.map(\.source))}
        for r in rows {
            for v in r.versions where v.source>=0 {
                for key in v.associatedKeys {
                    if sourceIDs[key]?.contains(v.source)==true {index.links[r.id,default:[]].insert("path:"+key)}
                    else {index.missing[r.id,default:0]+=1}
                }
            }
            if r.category=="工作区" || r.category=="附加目录" {
                var folder=(r.key as NSString).deletingLastPathComponent
                while folder.count>=r.root.count && !folder.isEmpty {
                    index.folders[folder,default:[]].append(r.id)
                    folder=(folder as NSString).deletingLastPathComponent
                }
            }
        }
        let priorities=categories
        let ranks=Dictionary(uniqueKeysWithValues:priorities.enumerated().map{($1,$0)})
        plan.rows=rows.sorted{ (ranks[$0.category] ?? 99)<(ranks[$1.category] ?? 99) }
        try progress(TransferUpdate(.done,"已建立临时索引",Stats(files:count),nil,1))
        return (plan,index)
    }
    func related(to selection:Set<String>) -> Set<String> {
        var picked=selection,stack=Array(selection)
        while let id=stack.popLast() { for link in links[id] ?? [] where picked.insert(link).inserted {stack.append(link)} }
        return picked
    }
    func card(_ row:MergeRow) -> Card? {row.versions.lazy.compactMap{ cards[$0.file.path] }.first}
    func caption(_ r:MergeRow) -> String {card(r)?.name ?? r.name}
    func subtitle(_ row:MergeRow) -> String {
        if let c=card(row) {return c.blurb}
        if row.taskID != nil || row.category=="插件" {return row.versions.first(where:{$0.source>=0})?.detail ?? row.key}
        return row.key
    }
    func matches(_ r:MergeRow,_ query:String,includeOverflow:Bool=false) -> Bool {
        guard !query.isEmpty else {return true}
        func hit(_ text:String?) -> Bool {text?.localizedCaseInsensitiveContains(query)==true}
        if [r.name,r.key,r.product,r.category,r.taskID ?? ""].contains(where:hit) {return true}
        for v in r.versions where v.source>=0 {
            if hit(v.taskText) || hit(v.detail) || hit(v.guidance) {return true}
            guard let card=cards[v.file.path] else {continue}
            if hit(card.name) || hit(card.words) || hit(card.blurb) {return true}
            if includeOverflow && card.words==nil,let t=Transcript.read(v.file), t.messages.contains(where:{hit($0.text)}) {return true}
        }
        return false
    }
}
