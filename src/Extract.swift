import Foundation
import CryptoKit

// A user-directed, non-activating copy. Never read a local comparison variant,
// restore executable bits, or use a task id or a title as a path component.
struct LibraryExport {
    private static let invalid = Failure("导出来源或目标不安全。请另选一个普通文件夹，并重新解锁备份。")
    private static let changed = Failure("所选内容与解锁时不一致，已停止导出。请重新解锁并核对。")
    private static let outputError = Failure("无法保存导出内容。请检查文件名冲突、可用空间和文件夹权限。")
    private static let folderFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC
    private static let byteLimit = 1 << 20

    private static func valid(_ name:String) -> Bool {
        safeName(name) && !name.contains(":") && !name.contains("\\") && !name.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || (0x202a...0x202e).contains($0.value) || (0x2066...0x2069).contains($0.value)
        }
    }
    private static func privateName(_ name:String) -> Bool {
        let key = name.lowercased()
        return key == ".env" || key.hasPrefix(".env.") || key.hasPrefix(".credentials.") ||
            ["relay-device-credentials.json","auth.json","oauth_creds.json","keyblob","cookies","login data","login-device-nonce"].contains(key)
    }
    private static func verifyPath(_ path:URL, below root:URL) throws -> [String] {
        guard root.isFileURL, path.isFileURL, path.path.hasPrefix(root.path+"/") else {throw invalid}
        let components = String(path.path.dropFirst(root.path.count+1)).components(separatedBy:"/")
        guard !components.isEmpty, components.allSatisfy(valid) else {throw invalid}
        return components
    }
    private static func hex(_ hash:SHA256.Digest) -> String {
        hash.map {String(format:"%02x",$0)}.joined()
    }
    private static func makeFile(_ url:URL) throws -> FileHandle {
        let fd=open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW_ANY,0o600)
        guard fd>=0 else {throw outputError}
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    private static func directory(_ base:URL,_ names:[String], exclusive:Bool=false) throws -> URL {
        var dir=base
        for name in names {
            guard valid(name) else {throw invalid}
            let fd=open(dir.path,folderFlags)
            guard fd>=0 else {throw outputError}
            defer {close(fd)}
            if mkdirat(fd,name,0o700) != 0 {
                guard !exclusive,errno==EEXIST else {throw outputError}
                var s=stat()
                guard fstatat(fd,name,&s,AT_SYMLINK_NOFOLLOW)==0,s.st_mode & S_IFMT == S_IFDIR else {throw outputError}
            }
            dir=dir.child(name)
        }
        return dir
    }
    // Same ordered tree framing as the merge engine. The source and exported
    // copy are checked independently; directory links and hard links are refused.
    private static func walk(_ input:URL, to destination:URL?, tick:(Int) throws -> Void) throws -> (String,Int64) {
        var sha=SHA256(), size:Int64=0
        func visit(_ url:URL,_ out:URL?,_ depth:Int) throws {
            try tick(0)
            guard depth<256 else {throw invalid}
            var st=stat()
            let fd=open(url.path,O_RDONLY|O_NONBLOCK|O_NOFOLLOW_ANY|O_CLOEXEC)
            guard fd>=0 else {throw changed}
            let src=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer {try? src.close()}
            guard fstat(fd,&st)==0 else {throw changed}
            switch st.st_mode & S_IFMT {
            case S_IFDIR:
                if let out { _=try directory(out.deletingLastPathComponent(),[out.lastPathComponent],exclusive:true) }
                sha.update(data:Data("D".utf8))
                let copy=dup(fd);guard copy>=0 else {throw changed}
                guard let stream=fdopendir(copy) else {close(copy);throw changed}
                defer {closedir(stream)}
                var names=[String]()
                while true {
                    errno=0
                    guard let e=readdir(stream) else {if errno != 0 {throw changed};break}
                    let count=Int(e.pointee.d_namlen)
                    guard let name=withUnsafeBytes(of:&e.pointee.d_name,{String(bytes:$0.prefix(count),encoding:.utf8)}) else {throw changed}
                    if name=="." || name==".." {continue}
                    guard valid(name),!privateName(name) else {throw invalid}
                    names.append(name)
                }
                for name in names.sorted() {
                    sha.update(data:Data("\(name.utf8.count):\(name)".utf8))
                    try visit(url.child(name),out?.child(name),depth+1)
                }
                sha.update(data:Data(";".utf8))
            case S_IFREG:
                guard st.st_nlink==1,st.st_size>=0 else {throw invalid}
                let dst=try out.map(makeFile);defer {try? dst?.close()}
                sha.update(data:Data("F\(st.st_size):".utf8))
                var left=st.st_size
                while left>0 {
                    let length=Int(min(Int64(byteLimit),left))
                    try autoreleasepool {
                        guard let d=try src.read(upToCount:length),d.count==length else {throw changed}
                        sha.update(data:d);try dst?.write(contentsOf:d);try tick(d.count)
                    }
                    left-=Int64(length);size+=Int64(length)
                }
                try dst?.synchronize();try dst?.close()
            default: throw invalid
            }
            var now=stat()
            guard fstat(fd,&now)==0,now.st_size==st.st_size,now.st_mtimespec.tv_sec==st.st_mtimespec.tv_sec,
                  now.st_mtimespec.tv_nsec==st.st_mtimespec.tv_nsec else {throw changed}
        }
        try visit(input,destination,0)
        return (hex(sha.finalize()),size)
    }

    private static func taskJSON(_ item:MergeVariant, id:String) throws -> Data {
        guard let bytes=item.taskData,
              var task=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],task["tables"]==nil,
              let record=task["record"] as? [String:Any],record["id"] as? String == id else {throw invalid}
        let status=task["status"] as? String ?? ""
        task["status"]=["ended","inactive"].contains(status) ? status:"paused"
        task.removeValue(forKey:"pendingDelivery")
        let data=try JSONSerialization.data(withJSONObject:task,options:[.sortedKeys,.withoutEscapingSlashes])
        guard hex(SHA256.hash(data:data))==item.digest else {throw changed}
        return data
    }

    static func run(_ rows:[MergeRow], into folder:URL, sources:[MergeSource], progress:ProgressSink) throws -> URL {
        let work=rows.flatMap { row in row.versions.filter{$0.source>=0}.map { (row,$0) } }
        guard !work.isEmpty else {throw Failure("请选择要导出的备份内容。")}
        let home=fm.homeDirectoryForCurrentUser
        guard folder.isFileURL,!folder.pathComponents.contains(".."),
              !folder.pathComponents.contains(where:{$0.lowercased().hasSuffix(".app") || $0.hasPrefix(".AgentPort-")}),
              !sources.contains(where:{folder.within($0.dir) || folder.within($0.file)}),
              !catalog.keys.contains(where:{folder.within(home.child($0))}) else {throw invalid}
        let dir=open(folder.path,folderFlags);guard dir>=0 else {throw invalid};defer {close(dir)}
        let suffix=timestamp(), name="AgentPort 导出 "+suffix, staging=".AgentPort-export-"+UUID().uuidString
        let stage=try directory(folder,[staging],exclusive:true)
        var identity=stat()
        guard fstatat(dir,staging,&identity,AT_SYMLINK_NOFOLLOW)==0, identity.st_mode & S_IFMT == S_IFDIR else {throw outputError}
        func current() -> Bool {
            var pinned=stat(),parent=stat(),s=stat()
            let check=open(folder.path,folderFlags);guard check>=0 else {return false};defer {close(check)}
            return fstat(check,&parent)==0 && fstat(dir,&pinned)==0 && parent.st_dev==pinned.st_dev && parent.st_ino==pinned.st_ino &&
                fstatat(dir,staging,&s,AT_SYMLINK_NOFOLLOW)==0 && s.st_dev==identity.st_dev && s.st_ino==identity.st_ino
        }
        var published=false
        defer {if !published && current() {try? fm.removeItem(at:stage)}}
        var total=Stats(files:work.count), stats=Stats()
        for (_,item) in work {
            guard item.bytes>=0,item.bytes<=Int64.max-total.bytes else {throw invalid};total.bytes+=item.bytes
        }
        func tick(_ bytes:Int=0) throws {
            let (next,overflow)=stats.bytes.addingReportingOverflow(Int64(bytes))
            guard !overflow,next<=total.bytes else {throw changed};stats.bytes=next
            let units=Double(stats.bytes)+4096*Double(stats.files), all=Double(total.bytes)+4096*Double(total.files)
            try progress(TransferUpdate(.copy,"正在导出备份内容",stats,total,0.98*units/all))
        }
        for (row,item) in work {
            try tick()
            guard sources.indices.contains(item.source) else {throw invalid}
            let source=sources[item.source]
            guard let rootIndex=source.report.overview.ids.firstIndex(of:row.root) else {throw invalid}
            let original=try verifyPath(item.file,below:source.dir)
            let plugin = original[0].hasPrefix("lib-plugin-") && row.category=="插件"
            let buddy = original[0].hasPrefix("lib-buddy-") && UUID(uuidString:String(original[0].dropFirst(10))) != nil && row.root==".workbuddy" && row.category=="会话" && row.separate && original.count==2 && original[1].hasSuffix(".jsonl")
            let settings = original[0].hasPrefix("lib-settings-") && ["界面设置","快捷键","模型设置"].contains(row.category)
            guard original.first==String(rootIndex) || plugin || settings || buddy,!original.dropFirst().contains(where:privateName) else {throw invalid}
            let sourceDir=try directory(stage,[sourceName(item.source)])
            if let id=row.taskID {
                guard row.root==".dsh",Array(original.dropFirst())==["storages","schedule.json"] else {throw invalid}
                let json=try taskJSON(item,id:id)
                let tasks=try directory(sourceDir,["定时任务"])
                let key=valid(id) && !id.hasPrefix(".") && id.utf8.count<=100 ? id : "任务"
                let target=tasks.child(key+"-"+item.digest.prefix(12)+".json")
                let h=try makeFile(target);defer {try? h.close()}
                try h.write(contentsOf:json);try h.synchronize();try h.close()
                let fd=open(target.path,O_RDONLY|O_NOFOLLOW_ANY|O_CLOEXEC|O_NONBLOCK)
                guard fd>=0 else {throw changed}
                let read=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer {try? read.close()}
                guard try read.read(upToCount:json.count+1)==json else {throw changed}
                try tick(json.count)
            } else {
                guard item.taskData==nil, !(row.root==".dsh" && (original.count==1 || Array(original.dropFirst())==["storages","schedule.json"])) else {throw invalid}
                var names:[String]
                if plugin {
                    let root=".dsh/profiles/desktop/node_modules/"
                    guard row.key.hasPrefix(root),original.count>1 else {throw invalid}
                    names=["插件"]+row.key.dropFirst(root.count).components(separatedBy:"/")
                } else if settings {names=["软件设置",row.product,row.category+"-"+String(item.digest.prefix(12))+".json"]}
                else if buddy {names=["会话","WorkBuddy"]}
                else if row.root.hasPrefix("extra:") {names=["附加目录",String(row.root.dropFirst(6))]}
                else {
                    guard catalog[row.root] != nil else {throw invalid}
                    names=row.root.components(separatedBy:"/")
                    if names[0].hasPrefix(".") {names[0]="应用数据 - "+String(names[0].dropFirst())}
                }
                if !plugin && !settings {names.append(contentsOf:original.dropFirst())}
                guard let leaf=names.popLast(),valid(leaf),!privateName(leaf) else {throw invalid}
                let target=try directory(sourceDir,names).child(leaf)
                let hash=try walk(item.file,to:target,tick:tick)
                guard hash.0==item.digest,hash.1==item.bytes else {throw changed}
                let written=try walk(target,to:nil,tick:{_ in try tick()})
                guard hash==written else {throw changed}
            }
            stats.files+=1
        }
        try tick()
        guard current(),renameatx_np(dir,staging,dir,name,UInt32(RENAME_EXCL))==0 else {throw outputError}
        published=true
        try? progress(TransferUpdate(.done,"已导出所选内容",stats,total,1))
        return folder.child(name)
    }
}
