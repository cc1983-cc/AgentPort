import Foundation

// A snapshot exists only in memory for this restore. Never inspect credential
// bytes, follow a symlink, or transfer a login into newly supplied code.
private struct LocalMark:Equatable {
    let device:dev_t, inode:ino_t, mode:mode_t, modified:Int, nanos:Int, changed:Int, ticks:Int
    init(_ s:stat, isRoot:Bool=false) {
        device=s.st_dev;inode=s.st_ino;mode=s.st_mode
        modified=s.st_mtimespec.tv_sec;nanos=s.st_mtimespec.tv_nsec
        // Moving a root to its recovery slot changes its own ctime.
        changed=isRoot ? 0:s.st_ctimespec.tv_sec;ticks=isRoot ? 0:s.st_ctimespec.tv_nsec
    }
}
private let changedLocal=Failure("本机目录或授权状态已变化，已中止。请退出客户端并重新预览。")
private let unsafeLocal=Failure("DSH 授权位置或上层目录为链接、类型异常或无法检查。请先人工核对，或改用选择迁移。")
private struct LocalRoot:Equatable {
    let path:String
    let identity:LocalMark?
    var markers=[String:LocalMark]()
    var desktop:Bool { path.hasPrefix(support) }
    var label:String { path==".dsh" ? "DSH 主目录" : desktop ? "DSH 桌面数据" : "DSH 工作区" }

    static func supports(_ id:String) -> Bool {
        id==".dsh" || id=="Documents/deepseek-harness/default-workspace" ||
        (id.hasPrefix(support) && catalog[id]?.id=="dsh")
    }

    // Open only directories, one component at a time. fstatat on a terminal
    // marker does not open the marker, even when it is unreadable.
    init(base:URL, relative:String, id:String) throws {
        path=id
        let flags=O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW | O_RDONLY
        var fd=open(base.path,flags)
        guard fd>=0 else {throw unsafeLocal}
        defer {close(fd)}
        for part in relative.components(separatedBy:"/") {
            guard safeName(part) else {throw unsafeLocal}
            let child=openat(fd,part,flags)
            if child<0 && errno==ENOENT {identity=nil;return}
            guard child>=0 else {throw unsafeLocal}
            close(fd);fd=child
        }
        var st=stat()
        guard fstat(fd,&st)==0 else {throw unsafeLocal}
        identity=LocalMark(st,isRoot:true)
        let names=[".credentials.yaml",".credentials.json","relay-device-credentials.json",".env",".env.local",
                   "auth.json","oauth_creds.json","keyblob","login-device-nonce",
                   "Cookies","Cookies-journal","Login Data","Login Data-journal"]
        let folders = id==".dsh" ? ["","profiles/desktop","profiles/web","storages"] :
                      id.hasPrefix(support) ? ["","Default","Network","Default/Network"] : [""]
        for folder in folders {
            var parent=fd
            defer {if parent != fd {close(parent)}}
            var missing=false
            for part in folder.split(separator:"/") {
                let next=openat(parent,String(part),flags)
                if next<0 && errno==ENOENT {missing=true;break}
                guard next>=0 else {throw unsafeLocal}
                if parent != fd {close(parent)};parent=next
            }
            if missing {continue}
            for name in names {
                var entry=stat()
                if fstatat(parent,name,&entry,AT_SYMLINK_NOFOLLOW) != 0 {
                    if errno==ENOENT {continue};throw unsafeLocal
                }
                guard entry.st_mode & S_IFMT == S_IFREG else {throw unsafeLocal}
                markers[folder+"/"+name]=LocalMark(entry)
            }
        }
    }
}

struct LocalPolicy:Equatable {
    let lines:[String]
    let needsConsent:Bool
    private let roots:[Int:LocalRoot]
    private let homePath:String
    private let archive:URL
    private let report:Report

    fileprivate init(_ plan:RestorePlan) throws {
        homePath=plan.home.path;archive=plan.file;report=plan.report
        var entries=[Int:LocalRoot](),notes=[String](),consent=false
        for (i,id) in plan.report.overview.ids.enumerated() where LocalRoot.supports(id) {
            let current=try LocalRoot(base:plan.home,relative:id,id:id)
            entries[i]=current
            if !current.markers.isEmpty {
                notes.append("\(current.label)：发现 \(current.markers.count) 个本地授权或环境文件，不读取内容。")
                consent=true
            } else if current.desktop && current.identity != nil {
                notes.append("DSH 桌面数据：已有目录可能含本机授权，不能确认登录状态。")
                consent=true
            }
        }
        if consent {
            notes.append("旧目录仅留在未加密的还原前副本中。新环境不继承这些授权，需在可信客户端重新授权；若要保留现有环境，请改用选择迁移。")
        } else if !entries.isEmpty {
            notes.append("仅检查 DSH 常见授权位置，不验证登录或自定义路径。迁移后请在官方界面核对授权。")
        }
        roots=entries;lines=notes;needsConsent=consent
    }

    func checkBeforeSwap(_ i:Int,plan:RestorePlan) throws {
        guard let expected=roots[i] else {return}
        guard try LocalRoot(base:plan.home,relative:expected.path,id:expected.path)==expected else {throw changedLocal}
        let incoming=try LocalRoot(base:plan.work,relative:String(i),id:expected.path)
        guard incoming.identity != nil, incoming.markers.isEmpty else {
            throw Failure("迁入目录包含受保护的授权或环境文件，或暂存目录不完整。未启用迁入凭据，请重新备份或使用选择迁移。")
        }
    }
    func checkOriginal(_ i:Int,plan:RestorePlan,moved:Bool) throws {
        guard let expected=roots[i] else {return}
        guard moved == (expected.identity != nil) else {throw changedLocal}
        if moved, try LocalRoot(base:plan.recovery,relative:String(i),id:expected.path) != expected {throw changedLocal}
    }
}

extension RestorePlan {
    func policy() throws -> LocalPolicy { try LocalPolicy(self) }
    func validatedPolicy(_ reviewed:LocalPolicy?,keepLocal:Bool) throws -> LocalPolicy {
        guard !keepLocal else {throw Failure("不向迁入插件传递本机凭据。请使用选择迁移，或确认仅保留旧目录并重新授权。")}
        let current=try policy()
        if let reviewed {
            guard current==reviewed else {throw changedLocal}
        } else if current.needsConsent {
            throw Failure("请先核对本机授权，明确确认仅保留还原前副本并重新授权，或改用选择迁移。")
        }
        return current
    }
}
