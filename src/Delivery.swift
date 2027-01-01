import Foundation

func backupName(_ sources:[Source], at date:Date = Date()) -> String {
    let f=DateFormatter(); f.locale=Locale(identifier:"en_US_POSIX"); f.dateFormat="yyyy-MM-dd_HH-mm-ss"
    let ids=Set(sources.map(\.group))
    var names=products.filter { ids.contains($0.id) }.map { $0.id == "dsh" ? "DSH" : $0.name.replacingOccurrences(of:" ",with:"") }
    if sources.contains(where:\.workspace) { names.append("含工作区") }
    if sources.contains(where:{$0.id.hasPrefix("extra:")}) { names.append("附加目录") }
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
func makeDelivery(_ sources:[Source],home:URL,parent:URL,app:URL,password:String,beforePublish:() throws -> Void = {},progress:ProgressSink) throws -> (URL,Report) {
    try validateDestination(sources,parent:parent,app:app)
    let scratch=parent.child(".AgentPort-kit-"+UUID().uuidString)
    try mkdirPrivate(scratch)
    defer { try? fm.removeItem(at:scratch) }
    let (kit,report)=try makeKit(sources,home:home,parent:scratch,app:app,password:password) { u in
        if u.phase != .done { try progress(TransferUpdate(u.phase,u.label,u.stats,u.total,u.fraction * 0.89)) }
    }
    let zip=scratch.child("portable.zip")
    try zipKit(kit,output:zip) { u in
        try progress(TransferUpdate(.copy,"封装便携 ZIP",report.stats,report.stats,0.89+0.06*u.fraction))
    }
    guard kit.within(scratch), kit.pathComponents.count == scratch.pathComponents.count+1 else { throw corrupt }
    try fm.removeItem(at:kit)
    let check=try OpenedPack(zip,home:scratch) { u in
        try progress(TransferUpdate(.verify,"回读 ZIP",report.stats,report.stats,0.95+0.049*u.fraction))
    }
    check.close()
    try beforePublish()
    var dest=parent.child(backupName(sources,at:report.overview.date))
    if try info(dest) != nil { dest=parent.child(dest.deletingPathExtension().lastPathComponent+"_"+String(UUID().uuidString.prefix(6))+".zip") }
    try moveNew(zip,dest)
    try? progress(TransferUpdate(.done,"迁移包已保存",report.stats,report.stats,1))
    return (dest,report)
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
