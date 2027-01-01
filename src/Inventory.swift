import Foundation

// Only fixed metadata locations are opened. No scripts, session bodies, auth
// stores, environment values, provider configurations or user patch contents.
struct DSHInventory: Codable, Equatable {
    struct Package: Codable, Equatable {
        let name:String, declared:String?, installed:String?
    }
    static let workspaceID="Documents/deepseek-harness/default-workspace"
    private static let toolNames=["node","npm","pnpm","python3","git","uv","brew"]
    private static let maxPackages=512, maxCount=250_000
    let profile:Bool, workspace:Bool
    let system:String, cpu:String, tools:[String]
    let manifest:Bool, patch:Bool, modules:Bool, partial:Bool
    let packages:[Package]
    let sessions:Int?, tasks:Int?, attachments:Int?, deliverables:Int?
    private var relevant:Bool {profile || workspace}

    private static func matches(_ text:String,_ pattern:String,_ limit:Int) -> Bool {
        text.utf8.count<=limit && text.range(of:"\\A(?:"+pattern+")\\z",options:.regularExpression) != nil
    }
    private static func validName(_ value:String) -> Bool {
        matches(value,"(?:@[a-zA-Z0-9][a-zA-Z0-9._-]*/)?[a-zA-Z0-9][a-zA-Z0-9._-]*",214)
    }
    // Deliberately only keep ordinary numeric npm ranges and release tags.
    // Never record registry URLs, local paths, aliases or arbitrary tag strings.
    private static func version(_ value:String?, installed:Bool) -> String? {
        guard let v=value,!v.isEmpty,v.utf8.count<=64 else {return nil}
        let release=#"[vV]?[0-9]{1,10}(?:\.[0-9]{1,10}){2}(?:-(?:rc|alpha|beta|next|dev|pre|canary)(?:[.-]?[0-9]{1,12}){0,2})?"#
        if matches(v,release,64) {return v}
        guard !installed else {return nil}
        if ["latest","next","beta","alpha","canary","*"].contains(v) {return v}
        let token="(?:[~^=]|[<>]=?)?(?:"+release+#"|[vV]?[0-9]{1,10}(?:\.(?:[0-9]{1,10}|[xX*])){0,2})"#
        let terms=v.components(separatedBy:" ")
        guard terms.count<=9 else {return nil}
        var needVersion=true
        for term in terms {
            if term=="||" || term=="-" {
                guard !needVersion else {return nil};needVersion=true
            } else {
                guard matches(term,token,64) else {return nil};needVersion=false
            }
        }
        return needVersion ? nil:v
    }
    func validate(ids:[String]) throws {
        try validate()
        guard profile==ids.contains(".dsh"), workspace==ids.contains(Self.workspaceID) else {throw corrupt}
    }
    func validate() throws {
        guard Self.matches(system,"[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}",11),["arm64","x86_64","unknown"].contains(cpu),
              tools.count<=Self.toolNames.count, tools==Self.toolNames.filter({tools.contains($0)}),
              packages.count<=Self.maxPackages,manifest || packages.isEmpty,modules || packages.allSatisfy({$0.installed==nil}),
              profile || (!manifest && !patch && !modules && !partial && sessions==nil && tasks==nil && attachments==nil),
              workspace || deliverables==nil, relevant || tools.isEmpty,
              [sessions,tasks,attachments,deliverables].compactMap({$0}).allSatisfy({(0...Self.maxCount).contains($0)}) else {throw corrupt}
        var names=Set<String>()
        for p in packages {
            guard Self.validName(p.name),names.insert(p.name).inserted,
                  Self.version(p.declared,installed:false)==p.declared, Self.version(p.installed,installed:true)==p.installed else {throw corrupt}
        }
    }
    private static var architecture:String {
        var supported:Int32=0, length=MemoryLayout<Int32>.size
        if sysctlbyname("hw.optional.arm64",&supported,&length,nil,0)==0 && supported==1 {return "arm64"}
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
    private static func installedTools(_ home:URL) -> [String] {
        #if UI_TEST || TEST_FIXTURES
        let base=home.child("MockSystem")
        #else
        let base=URL(fileURLWithPath:"/")
        #endif
        return toolNames.filter { name in
            ["usr/bin","usr/local","opt/homebrew"].contains { root in
                guard let prefix=InventoryDir(base).child(root) else {return false}
                let path=root=="usr/bin" ? [name]:["bin",name]
                return prefix.executable(path)
            }
        }
    }
    static func scan(home:URL,ids:[String]) throws -> DSHInventory {
        let profile=ids.contains(".dsh"),workspace=ids.contains(workspaceID)
        let v=ProcessInfo.processInfo.operatingSystemVersion
        let base=InventoryDir(home)
        let dsh=profile ? base.child(".dsh") : nil
        let desktop=dsh?.child("profiles/desktop"), modules=desktop?.child("node_modules")
        let manifest=desktop?.json("package.json")
        var declared=[String:String](), partial=false
        if let manifest {
            for key in ["optionalDependencies","dependencies"] where manifest[key] != nil {
                guard let deps=manifest[key] as? [String:Any] else {partial=true;continue}
                for (name,raw) in deps {
                    guard validName(name), let text=raw as? String else {partial=true;continue}
                    declared[name]=text
                }
            }
        }
        if declared.count>maxPackages {partial=true}
        let packages=declared.keys.sorted().prefix(maxPackages).map { name -> Package in
            let spec=version(declared[name],installed:false)
            let local=modules?.package(name)?.json("package.json")
            let actual=local?["name"] as? String == name ? version(local?["version"] as? String,installed:true) : nil
            return Package(name:name,declared:spec,installed:actual)
        }
        var tasks:Int?
        if let json=dsh?.child("storages")?.json("schedule.json",limit:8*1024*1024),
           let unit=json["unit"] as? [String:Any], unit["name"] as? String == "schedule",unit["version"] as? Int == 3,
           let tables=json["tables"] as? [String:Any],let rows=tables["tasks"] as? [String:Any],rows.count<=maxCount {tasks=rows.count}
        let result=DSHInventory(profile:profile,workspace:workspace,system:"\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",cpu:architecture,
            tools:profile || workspace ? installedTools(home) : [],manifest:manifest != nil,patch:desktop?.regular("cordis.patch.yml")==true,modules:modules != nil,partial:partial,
            packages:packages,sessions:dsh?.child("sessions")?.count(limit:maxCount,sessionTree:true),tasks:tasks,
            attachments:dsh?.child("attachments")?.count(limit:maxCount),deliverables:workspace ? base.child(workspaceID+"/deliverables")?.count(limit:maxCount):nil)
        try result.validate(ids:ids);return result
    }
    private func countLine(_ name:String,_ count:Int?) -> String {name+"："+(count.map(String.init) ?? "未核实")}
    private var hostLine:String {"macOS \(system) · \(cpu)"}
    private var counts:[(String,Int?)] {
        var rows=[(String,Int?)]()
        if profile {rows += [("JSONL 会话目录",sessions),("定时任务（JSON v3）",tasks),("附件目录文件",attachments)]}
        if workspace {rows.append(("默认工作区 deliverables 文件",deliverables))}
        return rows
    }
    private var coverage:[String] {
        var list=[String]()
        if !profile {list.append("未选 DSH 主目录，不检查插件、会话或任务。")}
        if !workspace {list.append("未选 DSH 默认工作区，不检查交付物。")}
        if partial {list.append("部分依赖名称、格式不支持或超过 512 项；清单不完整。")}
        if counts.contains(where:{$0.1==nil}) {list.append("未核实：目录未找到、不可读、格式不支持或超过统计限额，不代表数据丢失。")}
        return list
    }
    var lines:[String] {
        guard relevant else {return ["未选 DSH 默认主目录或工作区，不适用 DSH 环境检查。"]}
        var rows=["设备 · "+hostLine]
        rows += counts.map {countLine($0.0,$0.1)}
        if profile {
            rows.append("桌面清单："+(manifest ? "已读取":"未核实"))
            rows.append("用户配置补丁："+(patch ? "已找到":"未检测到"))
            rows.append("本地依赖目录："+(modules ? "已找到":"未检测到"))
        }
        rows+=coverage
        rows.append("标准位置可执行文件（未运行） · "+(tools.isEmpty ? "未检测到":tools.joined(separator:"、")))
        if profile {
            if manifest {rows.append("桌面直接依赖 \(packages.count) 项 · 其中 \(packages.filter{$0.installed != nil}.count) 项可读取本地版本")}
            rows.append("只检查声明的直接依赖，不等于已启用插件；内置包可来自客户端。未验证加载、授权及传递依赖。")
            for p in packages {rows.append("\(p.name) · 声明 \(p.declared ?? "未记录") · 本地 \(p.installed ?? "未核实")")}
        }
        return rows
    }
    func compare(to local:DSHInventory) -> [String] {
        guard relevant else {return lines}
        var rows=["设备 · \(hostLine) → \(local.hostLine)"]
        if cpu != local.cpu { rows.append("CPU 架构变化，请核对原生依赖及插件二进制。") }
        if system != local.system {rows.append("系统版本变化，请核对兼容性与权限。")}
        let missing=tools.filter { !local.tools.contains($0) }
        rows.append(missing.isEmpty ? "未发现原机工具在本机标准位置缺项；未运行或验证版本。":"本机标准位置未检测到原机工具："+missing.joined(separator:"、"))
        for (name,prior) in counts {
            let now=local.counts.first(where:{$0.0==name})?.1
            let status=prior==nil || now==nil ? "未核实" : (prior==now ? "数量相同":"数量变化")
            rows.append("\(name) · \(prior.map(String.init) ?? "—") → \(now.map(String.init) ?? "—") · \(status)")
        }
        rows+=coverage
        if profile {
            if local.partial {rows.append("本机依赖清单不完整。")}
            for (label,then,now) in [("桌面清单",manifest,local.manifest),("用户配置补丁",patch,local.patch),("本地依赖目录",modules,local.modules)] {
                rows.append(label+" · "+(then ? "已找到":"未核实")+" → "+(now ? "已找到":"未核实"))
            }
            var existing=[String:Package]()
            for p in local.packages {existing[p.name]=p}
            for p in packages {
                guard let n=existing.removeValue(forKey:p.name) else {rows.append(p.name+" · 本机清单未检测到声明");continue}
                var status=p.installed==nil || n.installed==nil ? "未核实" : (p.installed==n.installed ? "版本相同":"版本变化")
                if p.declared != n.declared {status+="，声明变化"}
                rows.append("\(p.name) · \(p.installed ?? "—") → \(n.installed ?? "—") · \(status)")
            }
            for name in existing.keys.sorted() {rows.append(name+" · 仅在本机清单中检测到")}
        }
        rows.append("仅比较默认位置与声明的直接依赖；不代表插件可运行、已获授权或文件内容一致。")
        return rows
    }
}

// Each component is opened below an already-pinned parent. Only package and
// tool lookups can resolve links; every link is relative to its own directory,
// each '..' pops one pinned level, and crossing the anchor is impossible.
private final class InventoryDir {
    private let fd:Int32
    private static let dirFlags=O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW
    init(_ base:URL) {fd=open(base.path,Self.dirFlags)}
    private init(fd:Int32) {self.fd=fd}
    deinit {if fd>=0 {_=close(fd)}}
    private func directory(_ name:String) -> InventoryDir? {
        guard fd>=0,safeName(name) else {return nil}
        let sub=openat(fd,name,Self.dirFlags)
        return sub<0 ? nil:InventoryDir(fd:sub)
    }
    func child(_ path:String) -> InventoryDir? {
        var dir=self
        for name in path.components(separatedBy:"/") {
            guard let next=dir.directory(name) else {return nil};dir=next
        }
        return dir
    }
    private func attrs(_ name:String) -> stat? {
        var s=stat()
        guard fd>=0,safeName(name),fstatat(fd,name,&s,AT_SYMLINK_NOFOLLOW)==0 else {return nil}
        return s
    }
    func regular(_ name:String) -> Bool {
        guard let s=attrs(name) else {return false};return s.st_mode & S_IFMT == S_IFREG
    }
    private func resolve(_ components:[String], tool:Bool) -> InventoryDir? {
        var stack=[self],remaining=components,links=0
        while !remaining.isEmpty {
            let name=remaining.removeFirst()
            if name=="." {continue}
            if name==".." {guard stack.count>1 else {return nil};stack.removeLast();continue}
            guard stack.count<48,let parent=stack.last,let s=parent.attrs(name) else {return nil}
            switch s.st_mode & S_IFMT {
            case S_IFDIR:
                guard let next=parent.directory(name) else {return nil};stack.append(next)
            case S_IFLNK:
                links+=1;guard links<=16 else {return nil}
                var bytes=[UInt8](repeating:0,count:4096)
                let n=bytes.withUnsafeMutableBytes {readlinkat(parent.fd,name,$0.baseAddress!.assumingMemoryBound(to:CChar.self),$0.count)}
                guard n>0,n<bytes.count,let link=String(bytes:bytes.prefix(n),encoding:.utf8),!link.hasPrefix("/") else {return nil}
                remaining=link.components(separatedBy:"/")+remaining
                guard remaining.count<=80 else {return nil}
            case S_IFREG:
                return tool && remaining.isEmpty && s.st_mode & 0o111 != 0 ? parent:nil
            default:return nil
            }
        }
        return tool ? nil : stack.last
    }
    func package(_ name:String) -> InventoryDir? {resolve(name.components(separatedBy:"/"),tool:false)}
    func executable(_ parts:[String]) -> Bool {resolve(parts,tool:true) != nil}
    func json(_ name:String,limit:Int=1024*1024) -> [String:Any]? {
        guard regular(name) else {return nil}
        let file=openat(fd,name,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        guard file>=0 else {return nil}
        let handle=FileHandle(fileDescriptor:file,closeOnDealloc:true)
        defer {try? handle.close()}
        var s=stat()
        guard fstat(file,&s)==0,s.st_mode & S_IFMT == S_IFREG,s.st_size>0,s.st_size<=limit,
              let data=try? handle.read(upToCount:Int(s.st_size)+1),data.count==s.st_size else {return nil}
        return (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
    }
    func count(limit:Int,sessionTree:Bool=false) -> Int? {
        var visited=0,total=0
        func walk(_ dir:InventoryDir,_ depth:Int) -> Bool {
            guard depth<=48 else {return false}
            let copy=dup(dir.fd);guard copy>=0 else {return false}
            guard let stream=fdopendir(copy) else {_=close(copy);return false}
            defer {closedir(stream)}
            var hasSession=false
            while true {
                errno=0
                guard let entry=readdir(stream) else {return errno==0}
                guard let name=withUnsafeBytes(of:&entry.pointee.d_name,{String(bytes:$0.prefix(Int(entry.pointee.d_namlen)),encoding:.utf8)}) else {return false}
                if name=="." || name==".." || name==".DS_Store" {continue}
                visited+=1
                guard visited<=limit,let s=dir.attrs(name) else {return false}
                if s.st_mode & S_IFMT == S_IFDIR && (!sessionTree || depth<2) {
                    guard let sub=dir.directory(name),walk(sub,depth+1) else {return false}
                } else if s.st_mode & S_IFMT == S_IFREG {
                    if !sessionTree {total+=1}
                    else if depth==2 && !hasSession && name.range(of:#"^session(?:\.v[0-9]+)?\.jsonl(?:\.zstd)?$"#,options:.regularExpression) != nil {
                        hasSession=true;total+=1
                    }
                }
            }
        }
        return walk(self,0) ? total:nil
    }
}
