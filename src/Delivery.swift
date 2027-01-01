import Foundation
import CryptoKit

func backupName(_ sources:[Source], at date:Date = Date(), flavor:BackupFlavor = .full,scope:BackupScope=BackupScope()) -> String {
    let f=DateFormatter(); f.locale=Locale(identifier:"en_US_POSIX"); f.dateFormat="yyyy-MM-dd_HH-mm-ss"
    let ids=Set(sources.map(\.group))
    var names=products.filter { ids.contains($0.id) }.map { $0.id == "dsh" ? "DSH" : $0.name.replacingOccurrences(of:" ",with:"") }
    if sources.contains(where:\.workspace) { names.append("含工作区") }
    if sources.contains(where:{$0.id.hasPrefix("extra:")}) { names.append("附加目录") }
    if flavor == .light || scope.customized {names.insert("自定义",at:0)}
    return "AgentPort_备份_"+f.string(from:date)+"_"+names.joined(separator:"+")+".zip"
}
func validateDestination(_ sources:[Source], parent:URL, app:URL) throws {
    try checkSources(sources,output:parent)
    let resolved=parent.resolvingSymlinksInPath()
    guard !resolved.within(app.resolvingSymlinksInPath()), !resolved.pathComponents.contains("AppTranslocation"),
          let st=try info(resolved), st.st_mode & S_IFMT == S_IFDIR, fm.isWritableFile(atPath:resolved.path) else {
        throw Failure("目标目录不可写或是系统临时位置。无需移动应用，请点「更改」选择可写目录，并核对可移动宗卷访问权限。")
    }
}
// Reuse an exact copy, not just an application with the same name/version.
// Walk only expected contents and reject links, extra files and special items.
private func sameBundle(_ app:URL, _ candidate:URL) throws -> Bool {
    func equal(_ source:URL,_ target:URL) throws -> Bool {
        guard let a=try info(source),let b=try info(target), a.st_mode & S_IFMT == b.st_mode & S_IFMT else { return false }
        switch a.st_mode & S_IFMT {
        case S_IFDIR:
            let names=try fm.contentsOfDirectory(atPath:source.path).sorted()
            guard try fm.contentsOfDirectory(atPath:target.path).sorted() == names else { return false }
            for n in names where try !equal(source.child(n),target.child(n)) { return false }
            return true
        case S_IFREG:
            return a.st_size == b.st_size && fm.contentsEqual(atPath:source.path,andPath:target.path)
        default: return false
        }
    }
    return try equal(app,candidate) && fm.isExecutableFile(atPath:candidate.child("Contents/MacOS/AgentPort").path)
}

func companionURL(for app:URL, in parent:URL) throws -> URL {
    let origin = app.deletingLastPathComponent().resolvingSymlinksInPath()
    if let a=try info(origin),let b=try info(parent.resolvingSymlinksInPath()),a.st_dev == b.st_dev,a.st_ino == b.st_ino { return app }
    var vacant:URL?
    let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.95b"
    let alternate="AgentPort \(version).app"
    for name in ["AgentPort.app",alternate] {
        let dest=parent.child(name)
        if let st=try info(dest) {
            if st.st_mode & S_IFMT == S_IFDIR, (try? sameBundle(app,dest)) == true { return dest }
        } else if vacant == nil { vacant=dest }
    }
    guard let vacant else { throw Failure("目标目录的 AgentPort.app 和 \(alternate) 均被占用。为避免覆盖已有应用，请另选文件夹。") }
    return vacant
}

// Retain the identity of the chosen directory. Never recreate a missing mount
// point, and never follow a replacement path after an unplug/reconnect.
private struct OutputVolume {
    let external:Bool, parent:URL, identity:stat
    init(_ folder:URL,home:URL) throws {
        parent=folder.resolvingSymlinksInPath()
        guard let target=try info(parent),let local=try info(home) else {throw Failure("目标盘已断开。")}
        identity=target
        var other=target.st_dev != local.st_dev || parent.path.hasPrefix("/Volumes/")
        #if TEST_FIXTURES
        if parent.lastPathComponent.hasPrefix("MockDrive-") {other=true}
        #endif
        external=other
    }
    func check() throws {
        guard let st=try info(parent),st.st_dev==identity.st_dev,st.st_ino==identity.st_ino else {throw Failure("[D01] 目标盘已断开或目录已更换。")}
    }
    func publish(_ zip:URL,to dest:URL,progress:ProgressSink,confirm:()throws->Void) throws {
        try check()
        let dir=open(parent.path,O_DIRECTORY|O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
        guard dir>=0 else {throw Failure("[D02] 无法访问目标文件夹。")}
        defer {close(dir)}
        var st=stat()
        guard fstat(dir,&st)==0,st.st_dev==identity.st_dev,st.st_ino==identity.st_ino,let size=try info(zip)?.st_size else {throw Failure("[D01] 目标目录已变化。")}
        if let free=try? fm.attributesOfFileSystem(forPath:parent.path)[.systemFreeSize] as? NSNumber,free.int64Value<size {throw Failure("[D03] 目标盘空间不足，至少需要 \(size) 字节。")}
        let final=dest.lastPathComponent, tmp=".ap-"+UUID().uuidString+".partial"
        let total=Stats(bytes:size)
        func failure(_ code:Int32) -> Failure {
            Failure(code==EFBIG ? "[D04] 单个文件超过目标盘限制。FAT32 不支持 4 GiB 或更大的文件，请改用 exFAT 或 APFS 盘。":"[D05] 目标盘写入或发布失败："+String(cString:strerror(code)))
        }
        // Test the destination's rename support before copying gigabytes. A
        // driver without this flag should not force two full writes at 99%.
        func needsDirectCreation() throws ->Bool {
            #if TEST_FIXTURES
            if parent.lastPathComponent=="MockDrive-noRename" {return true}
            #endif
            let probe=tmp+".probe",moved=probe+"-2"
            let fd=openat(dir,probe,O_CREAT|O_EXCL|O_NOFOLLOW|O_WRONLY,0o600)
            guard fd>=0 else {throw failure(errno)}
            close(fd)
            if renameatx_np(dir,probe,dir,moved,UInt32(RENAME_EXCL))==0 {
                guard unlinkat(dir,moved,0)==0 else {throw failure(errno)}
                return false
            }
            let code=errno
            guard unlinkat(dir,probe,0)==0 else {throw failure(errno)}
            if code==ENOTSUP || code==EOPNOTSUPP || code==EINVAL || code==ENOSYS {return true}
            throw failure(code)
        }
        // Read back the exact byte stream that passed local trial extraction.
        // Use exclusive creation even on filesystems without RENAME_EXCL.
        func transfer(_ name:String,direct:Bool) throws {
            let fd=openat(dir,name,O_CREAT|O_EXCL|O_NOFOLLOW|O_RDWR|O_CLOEXEC,0o600)
            guard fd>=0 else {throw failure(errno)}
            let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            let mismatch=Failure("[D06] 目标盘副本与本机校验包内容不同。")
            let replaced=Failure("[D07] 目标文件已被移走或替换，无法确认文件身份。")
            let resized=Failure("[D08] 目标文件大小与本机校验包不符。")
            let unreadable=Failure("[D09] 无法重新打开或完整回读目标文件，请检查连接和访问权限。")
            var saved=false,path=name,live=fd,reader:FileHandle?,pin:Int32 = -1
            func same(_ a:stat,_ b:stat)->Bool {
                a.st_mode & S_IFMT == S_IFREG && b.st_mode & S_IFMT == S_IFREG &&
                a.st_dev==identity.st_dev && a.st_dev==b.st_dev && a.st_ino==b.st_ino
            }
            // ExFAT assigns a different file ID on first allocation. Always compare
            // the current descriptor to the current directory entry, even on cancel.
            func current() throws -> stat {
                var opened=stat(),entry=stat()
                guard fstat(live,&opened)==0, fstatat(dir,path,&entry,AT_SYMLINK_NOFOLLOW)==0,
                      same(opened,entry) else {throw replaced}
                return opened
            }
            defer {
                if !saved,(try? current()) != nil {_=unlinkat(dir,path,0)}
                if pin>=0 {close(pin)}
                try? reader?.close();try? handle.close()
            }
            _=try current()
            let input=try FileHandle(forReadingFrom:zip);defer{try? input.close()}
            var original=SHA256(),copy=SHA256(),written=stat()
            for verify in [false,true] {
                if verify {
                    try handle.synchronize();try check()
                    written=try current()
                    guard written.st_size==size else {throw resized}
                    // Pin the written object across closing the writer, preventing
                    // its inode from being recycled before the independent open.
                    pin=fcntl(fd,F_DUPFD_CLOEXEC,0)
                    guard pin>=0 else {throw unreadable}
                    live=pin
                    try handle.close()
                    _=try current()
                    let fresh=openat(dir,path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
                    guard fresh>=0 else {throw unreadable}
                    reader=FileHandle(fileDescriptor:fresh,closeOnDealloc:true)
                    var statNow=stat()
                    guard fstat(fresh,&statNow)==0,same(written,statNow) else {throw replaced}
                    live=fresh
                    close(pin);pin = -1
                    guard try current().st_size==size else {throw resized}
                    try input.seek(toOffset:0)
                }
                var done:Int64=0
                repeat {
                    let ratio=Double(done)/Double(max(1,size))
                    let fraction=verify ? min(0.99,0.91+0.08*ratio):min(0.91,0.79+0.12*ratio)
                    try progress(TransferUpdate(verify ? .verify:.copy,verify ? "回读目标盘 ZIP":"写入目标盘 ZIP",Stats(bytes:done),total,fraction))
                    if done==size {break}
                    let length=Int(min(size-done,2<<20))
                    try autoreleasepool {
                        let data=try readExactly(input,length,or:mismatch)
                        if verify {
                            guard let reader else {throw unreadable}
                            let bytes:Data
                            do {bytes=try readExactly(reader,length,or:unreadable)} catch {
                                guard try current().st_size==size else {throw resized}
                                throw unreadable
                            }
                            guard bytes==data else {throw mismatch}
                            copy.update(data:bytes)
                        } else {original.update(data:data);try handle.write(contentsOf:data)}
                    }
                    done+=Int64(length)
                } while true
            }
            guard original.finalize()==copy.finalize() else {throw mismatch}
            try confirm();try check()
            let verified=try current()
            guard same(written,verified) else {throw replaced}
            guard verified.st_size==size else {throw resized}
            guard verified.st_mtimespec.tv_sec==written.st_mtimespec.tv_sec,
                  verified.st_mtimespec.tv_nsec==written.st_mtimespec.tv_nsec else {throw Failure("[D10] 回读期间目标文件被修改，请停止其他写入后重试。")}
            if !direct {
                guard renameatx_np(dir,name,dir,final,UInt32(RENAME_EXCL))==0 else {throw failure(errno)}
                path=final
            }
            try check()
            guard try current().st_size==size else {throw resized}
            saved=true
        }
        let direct=try needsDirectCreation()
        try transfer(direct ? final:tmp,direct:direct)
    }
}

func makeDelivery(_ sources:[Source],home:URL,parent:URL,app:URL,password:String,flavor:BackupFlavor = .full,reviewedInventory:DSHInventory?=nil,scope:BackupScope=BackupScope(),notice:(String)->Void={_ in},beforePublish:() throws -> Void = {},progress:ProgressSink) throws -> (URL,Report) {
    guard password.count >= 8 else { throw Failure("密码至少需要 8 个字符。") }
    try validateDestination(sources,parent:parent,app:app)
    let volume=try OutputVolume(parent,home:home)
    let scale=volume.external ? 0.80:1.0
    if volume.external {try progress(TransferUpdate(.scan,"本机暂存 · 目标盘",Stats(),nil,0))}
    let appFolder=app.deletingLastPathComponent().resolvingSymlinksInPath()
    let travelling=appFolder.path.hasPrefix("/Volumes/") || (try? info(appFolder))?.st_dev != volume.identity.st_dev
    let companion=volume.external || travelling ? nil:try companionURL(for:app,in:parent)
    let scratch=home.child(".AgentPort-kit-"+UUID().uuidString)
    try mkdirPrivate(scratch)
    var retain=false
    defer { if !retain {try? fm.removeItem(at:scratch)} }
    let payload=scratch.child("payload")
    try mkdirPrivate(payload)
    let file=scratch.child("raw.aport")
    func packing(_ u:TransferUpdate) throws {
        let p=u.phase == .scan ? 1.20*u.fraction : 0.06 + (u.fraction-0.05)*0.70
        try progress(TransferUpdate(u.phase,u.label,u.stats,u.total,min(0.55,p)*scale))
    }
    let report=try pack(sources,home:home,output:file,password:password,excludingApp:app,flavor:flavor,reviewedInventory:reviewedInventory,scope:scope,progress:packing)
    let written=Set(report.overview.ids)
    var dest=parent.child(backupName(sources.filter{written.contains($0.id)},at:report.overview.date,flavor:flavor,scope:report.overview.scope ?? BackupScope()))
    if (try? info(dest)) != nil { dest=parent.child(dest.deletingPathExtension().lastPathComponent+"_"+String(UUID().uuidString.prefix(6))+".zip") }
    let entry=payload.child(dest.deletingPathExtension().lastPathComponent+".aport")
    try moveNew(file,entry)
    let zip=scratch.child("portable.zip")
    try zipPayload(payload,output:zip) { u in
        try progress(TransferUpdate(.copy,"封装加密数据 ZIP",u.stats,u.total,min(0.60,0.55+0.05*u.fraction)*scale))
    }
    try fm.removeItem(at:entry)
    // Use the actual final ZIP, not the intermediate stream. Never stage
    // decrypted content on the removable drive or in an active client root.
    let check=try OpenedPack(zip,home:home) { u in
        try progress(TransferUpdate(.verify,"回读 ZIP · 校验 CRC",u.stats,u.total,min(0.65,0.60+0.05*u.fraction)*scale))
    }
    do {
        defer {check.close()}
        try trialRead(check.file,home:home,password:password,expected:report) {u in
            let f=u.label=="清理本机暂存" ? min(0.98,0.92+0.06*u.fraction):min(0.92,0.65+0.27*u.fraction/0.96)
            try progress(TransferUpdate(.verify,"试还原 · "+u.label,u.stats,u.total,f*scale))
        }
    }
    if volume.external || travelling {
        var interrupted=false
        try beforePublish()
        do {
            if volume.external {
                try volume.publish(zip,to:dest,progress:{u in
                    do {try progress(u)} catch {interrupted=true;throw error}
                },confirm:{do {try beforePublish()} catch {interrupted=true;throw error}})
            } else {try volume.check();try moveNew(zip,dest)}
        } catch {
            if interrupted {throw error}
            try progress(TransferUpdate(.copy,"保留本机校验包",report.stats,report.stats,0.995))
            try beforePublish()
            let reason=error.localizedDescription
            let folder=home.child("AgentPort 本机备份 "+timestamp())
            let local=folder.child(dest.lastPathComponent)
            do {try mkdirPrivate(folder);try moveNew(zip,local);dest=local}
            catch {retain=true;dest=zip}
            notice("未能确认写入目标盘。已保留本机加密备份，请从以下位置复制，勿误认为移动硬盘已有可用副本。\n"+dest.path+"\n"+reason)
            try? progress(TransferUpdate(.done,"仅保存在本机",report.stats,report.stats,1))
            return (dest,report)
        }
        // A companion is optional. Failure must not invalidate a verified ZIP.
        do {
            try volume.check()
            let candidate=try companionURL(for:app,in:parent)
            if candidate != app,try info(candidate)==nil {
                let temp=parent.child(".AgentPort-copy-"+UUID().uuidString)
                try mkdirPrivate(temp);defer {try? fm.removeItem(at:temp)}
                let staged=temp.child("AgentPort.app")
                try fm.copyItem(at:app,to:staged)
                guard try sameBundle(app,staged) else {throw Failure("应用副本校验失败。")}
                try volume.check();try moveNew(staged,candidate)
            }
        } catch {notice("目标盘 ZIP 已回读通过，但未能确认同行应用。请另行携带 AgentPort。\n"+error.localizedDescription)}
        try? progress(TransferUpdate(.done,"目标盘副本已核对",report.stats,report.stats,1))
        return (dest,report)
    }
    guard let companion else {throw Failure("同行应用位置不可用。")}
    let publishApp=try info(companion) == nil
    let staged=scratch.child("AgentPort.app")
    if publishApp {
        try progress(TransferUpdate(.copy,"复制同行应用",report.stats,report.stats,0.992))
        try fm.copyItem(at:app,to:staged)
        guard try sameBundle(app,staged) else { throw Failure("无法验证同行应用，请检查磁盘格式、权限及剩余空间。") }
    }
    try progress(TransferUpdate(.copy,"保存备份",report.stats,report.stats,0.999))
    try beforePublish()
    if publishApp { try moveNew(staged,companion) }
    else if companion != app && (try? sameBundle(app,companion)) != true {
        throw Failure("目标中的同行应用已发生变化，请重新备份。")
    }
    try moveNew(zip,dest)
    try? progress(TransferUpdate(.done,"迁移包已保存",report.stats,report.stats,1))
    return (dest,report)
}

// Exercise the same two levels of private staging as the library. No destination
// is ever replaced. Cleanup errors prevent publication and tell the owner where.
func trialRead(_ file:URL,home:URL,password:String,expected:Report?,progress:ProgressSink) throws {
    let folder=home.child(".ap-t-"+UUID().uuidString.prefix(8))
    try mkdirPrivate(folder)
    let stage=folder.child("0000")
    let outcome=Result { () throws -> Report in
        try mkdirPrivate(stage)
        let report=try readPack(file,password:password,expected:expected,staging:stage,progress:progress)
        return report
    }
    if case .success(let report)=outcome {
        let total=Stats(files:report.stats.files)
        var stop:Error?
        func update(_ count:Int) {
            guard stop==nil else {return}
            do {try progress(TransferUpdate(.verify,"清理本机暂存",Stats(files:count),total,Double(count)/Double(max(1,total.files))))}
            catch {stop=error}
        }
        update(0)
        do {try clearTrial(folder,total:total,onCount:update)}
        catch {do {try fm.removeItem(at:folder)} catch {throw Failure("[T02] 未能清除试还原的明文暂存，请手动移除："+folder.path)}}
        if let stop {throw stop}
    } else {
        do {try fm.removeItem(at:folder)} catch {throw Failure("[T02] 未能清除试还原的明文暂存，请手动移除："+folder.path)}
    }
    _=try outcome.get()
}

// Keep the original file as the plan's protected path. Reopen and authenticate on
// commit so replacing the ZIP after preview cannot silently change the plan.
func readDelivery(_ file:URL,home:URL,password:String,expected:Report?=nil,staging:URL?=nil,progress:ProgressSink) throws -> Report {
    guard file.pathExtension.lowercased()=="zip" else { return try readPack(file,password:password,expected:expected,staging:staging,progress:progress) }
    let opened=try OpenedPack(file,home:home) { u in
        try progress(TransferUpdate(.extract,"读取便携 ZIP",u.stats,u.total,u.fraction * 0.20))
    }
    defer { opened.close() }
    return try readPack(opened.file,password:password,expected:expected,staging:staging) { u in
        let scale = staging == nil ? 0.80 : 0.76/0.96
        try progress(TransferUpdate(u.phase,u.label,u.stats,u.total,min(staging == nil ? 1 : 0.96,0.20+scale*u.fraction)))
    }
}
