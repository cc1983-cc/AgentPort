import Foundation

// Narrow, post-restore DSH repair. Nothing here loads plugins, resolves secrets,
// follows links or tries to interpret YAML tags. The UI confirms before apply().
struct PathRepair {
    private static let workspace="Documents/deepseek-harness/default-workspace"
    private static let profile=".dsh/profiles/desktop"
    private static let patch="cordis.patch.yml"
    private static let invalid=Failure("路径修复：无法安全访问配置或目录，请手动检查权限及链接。")
    private static let changed=Failure("配置或工作区已变化，请退出 DSH 后重新检查。")
    private static let limited=Failure("只支持简单的工作区配置。此补丁含复杂或不明确的 YAML，请手动核对。")
    private struct Identity:Equatable {
        let device:dev_t, inode:ino_t
        init(_ s:stat) { device=s.st_dev;inode=s.st_ino }
    }
    private struct Snapshot:Equatable {
        let profileID:Identity, fileID:Identity, data:Data, output:Data, directories:[String:Identity]
    }
    private let home:URL, origin:String, ids:[String], snapshot:Snapshot?
    let lines:[String], count:Int

    // Require every component to be a directory, including the selected home.
    // Pin the destination parent by fd so rename cannot follow a replaced path.
    private static func directory(_ url:URL) throws -> Int32 {
        let fd=open(url.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW_ANY|O_CLOEXEC)
        guard fd>=0 else { throw invalid }
        return fd
    }
    private static func attributes(_ fd:Int32) throws -> stat {
        var s=stat();guard fstat(fd,&s)==0 else {throw invalid};return s
    }
    private static func readPatch(_ parent:Int32) throws -> (Identity,Data)? {
        let fd=openat(parent,patch,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
        if fd<0 && errno==ENOENT {return nil}
        guard fd>=0 else {throw invalid};defer {close(fd)}
        let st=try attributes(fd)
        guard st.st_mode & S_IFMT == S_IFREG, st.st_uid==geteuid(),st.st_nlink==1,st.st_size<=1_048_576 else {throw invalid}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:false)
        let bytes=try file.read(upToCount:Int(st.st_size)+1) ?? Data()
        guard bytes.count==st.st_size else {throw changed}
        return (Identity(st),bytes)
    }
    private static func component(_ s:String) -> Bool {
        !s.isEmpty && s.utf8.count<=255 && !s.hasPrefix(".") && !s.hasPrefix(" ") && !s.hasSuffix(" ") &&
        s.unicodeScalars.allSatisfy {CharacterSet.alphanumerics.contains($0) || "-._ ".unicodeScalars.contains($0)}
    }
    private static func target(_ value:String, home:URL, origin:String) -> (String,Identity)? {
        let base=origin+"/"+workspace
        guard value==base || value.hasPrefix(base+"/") else {return nil}
        let relative=String(value.dropFirst(origin.count+1))
        let names=relative.components(separatedBy:"/")
        guard names.count<=15,names.allSatisfy(component),relative.utf8.count<900 else {return nil}
        let dest=home.child(relative)
        guard let fd=try? directory(dest) else {return nil};defer {close(fd)}
        guard let s=try? attributes(fd) else {return nil}
        return (dest.path,Identity(s))
    }

    static func plan(home:URL, origin:String, ids:[String]) throws -> PathRepair {
        func skip(_ line:String) -> PathRepair {
            PathRepair(home:home,origin:origin,ids:ids,snapshot:nil,lines:[line],count:0)
        }
        guard ids.contains(".dsh"),ids.contains(workspace) else {
            return skip("未同时还原 DSH 和默认工作区，不改动本机配置。")
        }
        guard home.isFileURL,home.path != origin else {return skip("主目录未变，无需映射工作区路径。")}
        guard origin.range(of:#"^/Users/[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}\z"#,options:.regularExpression) != nil,
              origin.lowercased() != "/users/shared",home.path.hasPrefix("/"),home.path.utf8.count<512,
              home.path.dropFirst().components(separatedBy:"/").allSatisfy(component) else {
            return skip("主目录不是可确认的标准路径，请手动核对。")
        }
        let dir:Int32
        do {dir=try directory(home.child(profile))}
        catch {return skip("未找到可安全检查的 DSH 桌面配置目录，请核对安装位置和访问权限。")}
        defer {close(dir)}
        guard let (fileID,data)=try readPatch(dir) else {return skip("未检测到 DSH 桌面配置补丁。")}
        guard let text=String(data:data,encoding:.utf8),Data(text.utf8)==data else {return skip("配置不是标准 UTF-8 文本，请手动检查。")}
        guard text.contains(origin+"/"+workspace) else {return skip("桌面补丁中未发现原默认工作区路径；其他配置仍需自行核对。")}
        let newline=text.contains("\r\n") ? "\r\n":"\n"
        var rows=text.components(separatedBy:newline)
        guard rows.count<=32_768 else {throw limited}
        // Reject the entire document on multiline/flow scalars, directives, tags,
        // duplicate keys, tabs and ambiguous indentation. No YAML reserialization.
        let pattern=try NSRegularExpression(pattern:#"^( *+)(- )?([A-Za-z][A-Za-z0-9_-]{0,95}):(?: ++('([^']*+)'|\"([^\"\\]*+)\"|[A-Za-z0-9_./-][\p{L}\p{N}_./-]*+(?: ++[\p{L}\p{N}_./-]++)*+))?(?: ++#[^\r\n]*+| *+)\z"#)
        let allowedKeys:Set<String>=["cwd","path","workingDirectory","workspace","workspacePath","rootDir"]
        let containers:Set<String>=["workspace","workspaces","project","projects","config","paths","defaults"]
        let allowedIDs:Set<String>=["workspace","workspaces","working-directory-context"]
        var stack=[String](),keys=[Set<String>()],list:Bool?,scope=true
        var edits=[String](),targets=[String:Identity](),ignored=false
        for index in rows.indices {
            let row=rows[index]
            guard row.utf8.count<=8192,row.unicodeScalars.allSatisfy({!CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)}) else {throw limited}
            let stripped=row.drop(while:{$0==" "})
            if stripped.isEmpty || stripped.first=="#" {continue}
            guard let m=pattern.firstMatch(in:row,range:NSRange(row.startIndex...,in:row)) else {throw limited}
            func group(_ i:Int) -> String? {Range(m.range(at:i),in:row).map{String(row[$0])}}
            let lead=m.range(at:1).length,bullet=group(2) != nil,key=group(3)!
            let scalar=group(5) ?? group(6) ?? group(4)
            if list==nil {list=bullet}
            if bullet {
                guard list==true,lead==0,key=="id",let id=scalar else {throw limited}
                stack=[];keys=[Set<String>()];scope=allowedIDs.contains(id)
            }
            let indent=bullet ? 0:lead-(list==true ? 2:0)
            guard indent>=0,indent%2==0,indent<=32,indent/2<=stack.count else {throw limited}
            let depth=indent/2
            stack=Array(stack.prefix(depth));keys=Array(keys.prefix(depth+1))
            guard keys[depth].insert(key).inserted else {throw limited}
            if ["script","command","args","exec"].contains(key) {throw limited}
            if depth==0 && !bullet && ["id","name","insert"].contains(key) {
                // Never treat a credential service, script or generic plugin row
                // as a flat workspace config, even if its name follows config.
                if !(list==true && key=="name" && !scope) {throw limited}
            }
            guard let value=scalar else {stack.append(key);keys.append([]);continue}
            if !value.hasPrefix(origin+"/"+workspace) {continue}
            guard scope,stack.allSatisfy(containers.contains),list != true || stack.first=="config",allowedKeys.contains(key),
                  let (dest,identity)=target(value,home:home,origin:origin) else {ignored=true;continue}
            guard edits.count<128 else {throw limited}
            let capture=group(5) != nil ? 5 : group(6) != nil ? 6:4
            guard let range=Range(m.range(at:capture),in:row) else {throw limited}
            rows[index].replaceSubrange(range,with:dest);targets[dest]=identity
            let suffix=dest==home.child(workspace).path ? "":"/…"
            edits.append("第 \(index+1) 行 · \(key)：旧设备默认工作区\(suffix) → 本机默认工作区\(suffix)")
        }
        guard !edits.isEmpty else {return skip("没有可安全自动映射的路径。请检查补丁字段及本机工作区是否存在。")}
        let state=Snapshot(profileID:Identity(try attributes(dir)),fileID:fileID,data:data,output:Data(rows.joined(separator:newline).utf8),directories:targets)
        let count=edits.count
        if ignored {edits.append("部分路径不在支持范围或目标不存在，已跳过；请自行核对。")}
        return PathRepair(home:home,origin:origin,ids:ids,snapshot:state,lines:edits,count:count)
    }

    // A same-volume exchange makes the old file itself the private backup. If
    // exchange is unsupported, never fall back to an in-place rewrite.
    func apply() throws -> URL {
        guard let snapshot,count>0,try Self.plan(home:home,origin:origin,ids:ids).snapshot==snapshot else {throw Self.changed}
        let root=try Self.directory(home);defer {close(root)}
        let dir=try Self.directory(home.child(Self.profile));defer {close(dir)}
        guard Identity(try Self.attributes(dir))==snapshot.profileID else {throw Self.changed}
        let name="AgentPort 修复前副本 "+UUID().uuidString
        guard mkdirat(root,name,0o700)==0 else {throw Self.invalid}
        var keep=false
        defer {if !keep {_=unlinkat(root,name,AT_REMOVEDIR)}}
        let store=openat(root,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard store>=0 else {throw Self.invalid};defer {close(store)}
        let replacement=openat(store,Self.patch,O_CREAT|O_EXCL|O_NOFOLLOW|O_WRONLY|O_CLOEXEC,0o600)
        guard replacement>=0 else {throw Self.invalid}
        defer {if !keep {_=unlinkat(store,Self.patch,0)}}
        let handle=FileHandle(fileDescriptor:replacement,closeOnDealloc:true)
        try handle.write(contentsOf:snapshot.output);try handle.synchronize();try handle.close()
        guard try Self.plan(home:home,origin:origin,ids:ids).snapshot==snapshot,
              try Self.readPatch(store)?.1==snapshot.output else {throw Self.changed}
        func swap() -> Bool {renameatx_np(store,Self.patch,dir,Self.patch,UInt32(RENAME_SWAP))==0}
        guard swap() else {throw Failure("系统无法安全地原子交换文件，原配置未替换。")}
        keep=true
        if let old=try? Self.readPatch(store),old.0==snapshot.fileID,old.1==snapshot.data,
           (try? Self.readPatch(dir))?.1==snapshot.output {
            return home.child(name).child(Self.patch)
        }
        if (try? Self.readPatch(dir))?.1==snapshot.output && swap() {keep=false;throw Self.changed}
        throw Failure("原文件在交换时发生变化，请勿启动 DSH。请检查主目录下的修复前副本和当前配置。")
    }
}
