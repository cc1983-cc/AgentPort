import Foundation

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
        throw Failure("应用所在位置不可写或为系统临时位置。请把 AgentPort 移到可写的独立文件夹重新打开，或点「更改」选择其他位置。")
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
    let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.94"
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

func makeDelivery(_ sources:[Source],home:URL,parent:URL,app:URL,password:String,flavor:BackupFlavor = .full,reviewedInventory:DSHInventory?=nil,scope:BackupScope=BackupScope(),beforePublish:() throws -> Void = {},progress:ProgressSink) throws -> (URL,Report) {
    guard password.count >= 8 else { throw Failure("密码至少需要 8 个字符。") }
    try validateDestination(sources,parent:parent,app:app)
    let companion=try companionURL(for:app,in:parent)
    let scratch=parent.child(".AgentPort-kit-"+UUID().uuidString)
    try mkdirPrivate(scratch)
    defer { try? fm.removeItem(at:scratch) }
    let payload=scratch.child("payload")
    try mkdirPrivate(payload)
    let file=scratch.child("raw.aport")
    func packing(_ u:TransferUpdate) throws {
        let p=u.phase == .scan ? 1.20*u.fraction : 0.06 + (u.fraction-0.05)*0.70
        try progress(TransferUpdate(u.phase,u.label,u.stats,u.total,min(0.55,p)))
    }
    let report=try pack(sources,home:home,output:file,password:password,excludingApp:app,flavor:flavor,reviewedInventory:reviewedInventory,scope:scope,progress:packing)
    let written=Set(report.overview.ids)
    var dest=parent.child(backupName(sources.filter{written.contains($0.id)},at:report.overview.date,flavor:flavor,scope:report.overview.scope ?? BackupScope()))
    if try info(dest) != nil { dest=parent.child(dest.deletingPathExtension().lastPathComponent+"_"+String(UUID().uuidString.prefix(6))+".zip") }
    let entry=payload.child(dest.deletingPathExtension().lastPathComponent+".aport")
    try moveNew(file,entry)
    let zip=scratch.child("portable.zip")
    try zipPayload(payload,output:zip) { u in
        try progress(TransferUpdate(.copy,"封装加密数据 ZIP",u.stats,u.total,min(0.60,0.55+0.05*u.fraction)))
    }
    try fm.removeItem(at:entry)
    // Use the actual final ZIP, not the intermediate stream. Never stage
    // decrypted content on the removable drive or in an active client root.
    let check=try OpenedPack(zip,home:home) { u in
        try progress(TransferUpdate(.verify,"回读 ZIP · 校验 CRC",u.stats,u.total,min(0.65,0.60+0.05*u.fraction)))
    }
    do {
        defer {check.close()}
        try trialRead(check.file,home:home,password:password,expected:report) {u in
            try progress(TransferUpdate(.verify,"试还原 · "+u.label,u.stats,u.total,0.65+0.33*u.fraction/0.96))
        }
    }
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
        try progress(TransferUpdate(.verify,"清理本机暂存",report.stats,report.stats,0.96))
        return report
    }
    do {try fm.removeItem(at:folder)} catch {throw Failure("[T02] 未能清除试还原的明文暂存，请手动移除："+folder.path)}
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
