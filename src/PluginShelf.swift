import Foundation

// Desktop profile dependencies are package declarations, not a list of running
// plugins. Build independent, non-installing exports below the unlocked source.
struct PluginShelf {
    private static let prefix=".dsh/profiles/desktop/node_modules/"
    private typealias JSON=[String:Any]
    private struct Package {
        let directory:URL, version:String?, manifest:JSON
    }
    private static func packageName(_ name:String) -> Bool {
        name.utf8.count<=214 && name.range(of:#"\A(?:@[a-zA-Z0-9][a-zA-Z0-9._-]*/)?[a-zA-Z0-9][a-zA-Z0-9._-]*\z"#,options:.regularExpression) != nil
    }
    private static func version(_ raw:Any?,range:Bool=false) -> String? {
        guard let value=raw as? String,value.utf8.count<=64 else {return nil}
        if range && ["*","latest","next","alpha","beta"].contains(value) {return value}
        let test=(range ? #"\A[~^=<>]{0,2}"# : #"\A"#) + #"v?\d{1,10}(?:\.\d{1,10}){2}(?:-(?:rc|alpha|beta|next|dev|pre|canary)(?:[.-]?\d{1,12}){0,2})?\z"#
        return value.range(of:test,options:.regularExpression)==nil ? nil:value
    }
    private static func json(_ directory:URL) -> JSON? {
        let url=directory.child("package.json")
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW_ANY|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else {return nil}
        defer {close(fd)}
        var s=stat()
        guard fstat(fd,&s)==0,s.st_mode & S_IFMT == S_IFREG,s.st_size>0,s.st_size<=1_048_576,s.st_nlink==1,
              let data=try? FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:Int(s.st_size)+1),data.count==s.st_size else {return nil}
        return (try? JSONSerialization.jsonObject(with:data)) as? JSON
    }
    private static func directory(_ url:URL) -> Bool {
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW_ANY|O_DIRECTORY|O_CLOEXEC)
        if fd<0 {return false};close(fd);return true
    }
    // Only the final package directory can be a relative link. Resolve lexical
    // components under THIS node_modules, then reopen with O_NOFOLLOW_ANY. Never
    // dereference a package's internal links or an arbitrary registry location.
    private static func package(_ name:String,at parent:URL,modules:URL) -> Package? {
        guard packageName(name),parent.within(modules) else {return nil}
        let link=parent.child(name)
        guard directory(link.deletingLastPathComponent()),let st=try? info(link) else {return nil}
        var result=link
        if st.st_mode & S_IFMT == S_IFLNK {
            guard let target=try? fm.destinationOfSymbolicLink(atPath:link.path),!target.hasPrefix("/"),target.utf8.count<=1024 else {return nil}
            var components=Array(link.deletingLastPathComponent().pathComponents.dropFirst(modules.pathComponents.count))
            for item in target.components(separatedBy:"/") {
                if item=="." {continue}
                if item==".." {guard components.popLast() != nil else {return nil}}
                else {guard safeName(item) else {return nil};components.append(item)}
            }
            let suffix=name.components(separatedBy:"/")
            guard components.count==3+suffix.count,components[0]==".pnpm",components[2]=="node_modules",
                  components[1].hasPrefix(name.replacingOccurrences(of:"/",with:"+")+"@"),Array(components.dropFirst(3))==suffix else {return nil}
            result=modules.child(components.joined(separator:"/"))
        } else if st.st_mode & S_IFMT != S_IFDIR {return nil}
        guard let manifest=json(result),manifest["name"] as? String==name else {return nil}
        return Package(directory:result,version:version(manifest["version"]),manifest:manifest)
    }
    private static func declarations(_ o:JSON,field:String) -> [String:String] {
        guard let deps=o[field] as? JSON else {return [:]}
        var result=[String:String]()
        for (name,raw) in deps where packageName(name) && raw is String {result[name]=version(raw,range:true) ?? "未核实"}
        return result
    }
    private static func comparison(_ old:String?,_ local:String?) -> String {
        guard let local else {return "本机版本未核实；请先在 DSH 中确认是否已安装。"}
        guard let old else {return "本机 \(local) · 备份版本未核实，建议保留本机。"}
        if old==local {return "本机 \(local) · 版本相同，无需自动重装。"}
        func parts(_ value:String) -> [Int]? {
            let tuple=value.split(separator:".").compactMap {Int($0)}
            return tuple.count==3 ? tuple:nil
        }
        if let a=parts(old),let b=parts(local),a.lexicographicallyPrecedes(b) {return "本机 \(local) 更新，建议保留本机，避免降级。"}
        return "本机 \(local) · 版本不同，建议保留本机并核对兼容性。"
    }
    private static let blocked:Set<String>=["node_modules","auth.json","oauth_creds.json","relay-device-credentials.json","cookies","cookies-journal","login data","login data-journal","keyblob","login-device-nonce","credentials.json","credentials.yaml","secrets.json","pnpm-lock.yaml","package-lock.json","yarn.lock"]
    private static func eligible(_ name:String) -> Bool {
        safeName(name) && !name.hasPrefix(".") && !name.contains(":") && !name.contains("\\") && !blocked.contains(name.lowercased()) && !["app","key","pem","p12","pfx","aport"].contains((name as NSString).pathExtension.lowercased()) && !name.unicodeScalars.contains {CharacterSet.controlCharacters.contains($0) || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)}
    }
    // A custom backup can include packages but omit the shared settings manifest.
    // In that case offer only top-level packages with their own matching manifest.
    private static func topLevel(_ modules:URL) throws -> [String:String] {
        guard directory(modules) else {return [:]}
        var result=[String:String]()
        for part in try fm.contentsOfDirectory(atPath:modules.path).sorted() where eligible(part) {
            let candidates:[String]
            if part.hasPrefix("@"),directory(modules.child(part)) {
                candidates=try fm.contentsOfDirectory(atPath:modules.child(part).path).sorted().map {part+"/"+$0}
            } else {candidates=[part]}
            for name in candidates where package(name,at:modules,modules:modules) != nil {
                result[name]="未核实"
                if result.count>512 {return result}
            }
        }
        return result
    }
    // Copy bytes only. Do not preserve executable bits, ACLs or attributes. The
    // original manifest may include scripts, credentials and private URLs.
    private static func copyFiles(_ from:URL,_ to:URL,_ tick:() throws -> Void) throws -> Int {
        var skipped=0
        func walk(_ dir:URL,_ target:URL,_ level:Int) throws {
            guard level<64,directory(dir) else {throw Failure("插件暂存目录不可用，请重新解锁备份。")}
            try mkdirPrivate(target)
            for name in try fm.contentsOfDirectory(atPath:dir.path).sorted() {
                try tick()
                let src=dir.child(name),out=target.child(name)
                guard eligible(name),let s=try info(src) else {skipped+=1;continue}
                if name.lowercased()=="package.json" {if level != 0 {skipped+=1};continue}
                if s.st_mode & S_IFMT == S_IFDIR {
                    if try info(src.child("package.json")) != nil {skipped+=1;continue}
                    try walk(src,out,level+1);continue
                }
                guard s.st_mode & S_IFMT == S_IFREG,s.st_nlink==1 else {skipped+=1;continue}
                let fd=open(src.path,O_RDONLY|O_NOFOLLOW_ANY|O_NONBLOCK|O_CLOEXEC)
                guard fd>=0 else {throw Failure("读取插件暂存文件失败。")};defer {close(fd)}
                var st=stat()
                guard fstat(fd,&st)==0,st.st_dev==s.st_dev,st.st_ino==s.st_ino,st.st_mode & S_IFMT == S_IFREG,st.st_nlink==1 else {throw Failure("插件暂存文件有变化。")}
                let reader=FileHandle(fileDescriptor:fd,closeOnDealloc:false),writer=try createFile(out)
                defer {try? writer.close()}
                var remaining=s.st_size
                while remaining>0 {
                    try tick()
                    guard let bytes=try reader.read(upToCount:Int(min(remaining,1<<20))),!bytes.isEmpty else {throw Failure("插件暂存文件不完整。")}
                    try writer.write(contentsOf:bytes);remaining-=Int64(bytes.count)
                }
                try writer.close()
            }
        }
        try walk(from,to,0);return skipped
    }
    private static func save(_ bytes:Data,_ url:URL) throws {
        let f=try createFile(url);defer {try? f.close()};try f.write(contentsOf:bytes);try f.close()
    }
    private static func dependency(_ name:String,owner:Package,modules:URL) -> Package? {
        let own=owner.directory.child("node_modules")
        let sibling=owner.directory.deletingLastPathComponent()
        let store=sibling.lastPathComponent.hasPrefix("@") ? sibling.deletingLastPathComponent() : sibling
        for parent in [own,store,modules] where parent.within(modules) {
            if let result=package(name,at:parent,modules:modules) {return result}
            if directory(parent.child(name).deletingLastPathComponent()),(try? info(parent.child(name))) != nil {return nil}
        }
        return nil
    }
    static func rows(sources:[MergeSource],home:URL,progress:ProgressSink) throws -> [MergeRow] {
        var result=[String:MergeRow](),created=[URL](),finished=false
        defer {if !finished {for dir in created where dir.lastPathComponent.hasPrefix("lib-plugin-") {try? fm.removeItem(at:dir)}}}
        let local=home.child(prefix)
        for (index,source) in sources.enumerated() {
            guard let position=source.report.overview.ids.firstIndex(of:".dsh") else {continue}
            let desktop=source.dir.child("\(position)/profiles/desktop"),modules=desktop.child("node_modules")
            let manifest=json(desktop), direct:[String:String]
            if let manifest {
                direct=declarations(manifest,field:"dependencies").merging(declarations(manifest,field:"optionalDependencies")){a,_ in a}
            } else {direct=try topLevel(modules)}
            guard !direct.isEmpty else {continue}
            let names=direct.keys.sorted().prefix(512)
            let folder=source.dir.child("lib-plugin-"+UUID().uuidString)
            guard directory(source.dir) else {throw Failure("插件暂存位置不可用。")}
            try mkdirPrivate(folder);created.append(folder)
            for (offset,name) in names.enumerated() {
                let key=prefix+name
                let fraction=(Double(index)+Double(offset)/Double(names.count))/Double(sources.count)
                func tick() throws {try progress(TransferUpdate(.scan,"整理 DSH 插件 · \(offset+1)/\(names.count)",Stats(files:offset),nil,fraction))}
                try tick()
                let packageDir=folder.child(String(offset));try mkdirPrivate(packageDir)
                let saved=package(name,at:modules,modules:modules),present=package(name,at:local,modules:local)
                let status=comparison(saved?.version,present?.version)
                let summary=(saved==nil ? "仅说明":"仅提取")+" · 备份 "+(saved?.version ?? "未核实")+" · 本机 "+(present?.version ?? "未核实")
                var lines=["DSH 桌面依赖 · \(name)","声明 \(direct[name] ?? "未核实") · 备份 \(saved?.version ?? "未核实")",status]
                if manifest==nil {lines.append("未读到桌面共享清单，只识别到顶层包，无法确认是否为插件。")}
                if direct.count>512 {lines.append("桌面依赖超过 512 项，仅列出前 512 项。")}
                var associated=[String]()
                if let saved {
                    let files=packageDir.child("插件文件")
                    let skipped=try copyFiles(saved.directory,files,tick)
                    var clean:JSON=["name":name]
                    if let v=saved.version {clean["version"]=v}
                    lines.append("仅供留档：清单只保留包名、兼容的版本格式及依赖，不保留安装脚本。跳过链接、隐藏项、嵌套包等 \(skipped) 项。")
                    let optional=declarations(saved.manifest,field:"optionalDependencies")
                    for (field,label) in [("dependencies","必要组件"),("optionalDependencies","可选组件"),("peerDependencies","共享组件")] {
                        let deps=declarations(saved.manifest,field:field)
                        guard !deps.isEmpty else {continue}
                        var records=[String](),filtered=[String:String]()
                        for dep in deps.keys.sorted().prefix(128) {
                            if field=="dependencies" && optional[dep] != nil {continue}
                            let req=deps[dep]!
                            if req != "未核实" {filtered[dep]=req}
                            let found=dependency(dep,owner:saved,modules:modules)
                            var detail="\(dep)（\(req) → \(found?.version ?? "未核实")）"
                            if field=="dependencies",name != dep,names.contains(dep),let found,package(dep,at:modules,modules:modules)?.directory.path==found.directory.path {
                                associated.append(prefix+dep);detail+=" · 已关联留档"
                            }
                            records.append(detail)
                        }
                        if deps.count>128 {records.append("其余组件未列出")}
                        if !filtered.isEmpty {clean[field]=filtered}
                        if !records.isEmpty {lines.append(label+"（声明 → 备份）："+records.joined(separator:"、"))}
                    }
                    try save(JSONSerialization.data(withJSONObject:clean,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]),files.child("package.json"))
                } else {lines.append("仅有声明，未找到可安全提取的同名插件文件；本项只含重装说明。")}
                lines += ["1. 文件存在不代表已启用。先在 DSH 的「插件」页核对来源、名称和版本；内置包由客户端提供。","2. 保留已有可用版本。确需重装时，在插件页从可信来源安装兼容的组合包，并由原包管理器重新解析运行组件。不要直接运行导出文件。","3. 核对个人设置，重新授权并手动验证。不会移入共享配置、本机密钥或更改插件开关。"]
                let guidance=lines.joined(separator:"\n")
                try save(Data(guidance.utf8),packageDir.child("重装说明.txt"))
                let entry=try variant(index,packageDir,tick)
                var v=MergeVariant(source:index,file:entry.file,digest:entry.digest,bytes:entry.bytes,detail:summary)
                v.associatedKeys=associated;v.guidance=guidance
                var row=result[key] ?? MergeRow(key:key,root:".dsh",category:"插件",name:name,separate:true)
                row.versions.append(v);result[key]=row
            }
        }
        finished=true
        return result.values.sorted {$0.name<$1.name}
    }
}
