import AppKit
import SwiftUI


// Offscreen component test; never order a window on screen or change the OS theme.
@main struct ViewTests {
    @MainActor static func main() {
        setbuf(stdout,nil)
        do { try render() } catch { print("FAILED", error); exit(1) }
    }
    @MainActor static func render() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        guard home.within(root), bundle.within(root) else { throw Failure("UI test requires isolated fixtures") }
        let source = root.child("Original")
        for user in [source,home] {
            for path in [".dsh", ".codex", ".workbuddy", "WorkBuddy", "Documents/deepseek-harness/default-workspace", support+"DoubaoWork"] {
                try fm.createDirectory(at:user.child(path),withIntermediateDirectories:true)
                try Data("sample".utf8).write(to:user.child(path+"/fixture"))
            }
        }
        func install(_ user:URL, _ name:String, _ version:String, _ build:String) throws {
            let dir = user.child("Applications/"+name+".app/Contents")
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let plist = ["CFBundleShortVersionString":version,"CFBundleVersion":build]
            try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0).write(to:dir.child("Info.plist"))
        }
        for user in [source,home] {
            try install(user,"DeepSeek Harness",user == source ? "0.4.0-rc.1" : "0.4.0-rc.2","102")
            try install(user,"WorkBuddy","2.4.7",user == source ? "217" : "230")
            try install(user,"Codex","26.110","517")
        }
        try install(source,"DoubaoWork","1.6.0","79")
        let profile=".dsh/profiles/desktop/"
        func setup(_ user:URL,revision:String) throws {
            try put(user,profile+"package.json",Data(#"{"dependencies":{"@demo/notes":"^1.0.0","example-calendar":"2.1.4","example-search":"~3.0.0"}}"#.utf8))
            for (name,v) in [("@demo/notes",revision),("example-calendar","2.1.4")] {
                try put(user,profile+"node_modules/"+name+"/package.json",try JSONSerialization.data(withJSONObject:["name":name,"version":v]))
            }
            try put(user,profile+"cordis.patch.yml",Data("workspacePath: /Users/SampleMac/Documents/deepseek-harness/default-workspace\n".utf8))
            var tasks=[String:Any]()
            for id in ["one","two"] {
                tasks[id]=["record":["id":id,"title":id=="one" ? "整理项目周报":"汇总本月读书笔记","prompt":"Sample","kind":"at","scheduledAt":"2099-01-01T01:00:00Z"],"status":"paused"] as [String:Any]
            }
            let schedule:[String:Any]=["unit":["name":"schedule","version":3] as [String:Any],"tables":["tasks":tasks],"global":NSNull()]
            try put(user,".dsh/storages/schedule.json",try JSONSerialization.data(withJSONObject:schedule))
            let chat = [
                #"{"type":"session/title","data":{"title":"周末出行 · 湖边骑行计划"}}"#,
                #"{"type":"user/message","data":{"role":"user","source":{"kind":"user"},"content":[{"type":"text","text":"帮我把周末的湖边骑行安排成半日路线，上午十点出发。"}]}}"#,
                #"{"type":"assistant/message","data":{"message":{"role":"assistant","content":[{"type":"text","text":"10:00 从西门租车出发，沿北岸骑行 6 公里。11:00 到芦苇湾看水鸟，11:40 沿湖返回。"}]}}}"#,
                #"{"type":"user/message","data":{"role":"user","content":[{"type":"text","text":"如果下雨呢？"}]}}"#,
                #"{"type":"assistant/message","data":{"message":{"role":"assistant","content":[{"type":"text","text":"把集合地点换成湖边图书馆，在室内看摄影展，下午再决定是否骑车。"}]}}}"#
            ].joined(separator:"\n")
            try put(user,".dsh/sessions/AA/AB/session.jsonl",Data(chat.utf8))
            try put(user,".dsh/attachments/fixture",Data())
            try put(user,"Documents/deepseek-harness/default-workspace/deliverables/Example.txt",Data())
        }
        try setup(source,revision:"1.2.3")
        let buddy=[#"{"type":"ai-title","title":"周报 · 项目进展"}"#,#"{"type":"message","role":"user","timestamp":1798171200000,"content":[{"type":"input_text","text":"<user_query>帮我整理本周的试用反馈。</user_query>"}]}"#,#"{"type":"message","role":"assistant","timestamp":1798171205000,"content":[{"type":"output_text","text":"本周访谈了 10 位用户，大家最希望优先改进搜索和导出功能。"}]}"#].joined(separator:"\n")
        try put(source,".workbuddy/projects/demo/01234567-89ab-cdef-0123-456789abcdef.jsonl",Data(buddy.utf8))
        let (sample,_) = try makeDelivery(discover(source),home:source,parent:root,app:bundle,password:"fixture-only",flavor:.environment,progress:{ _ in })
        let app = NSApplication.shared
        app.applicationIconImage = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort.icns"))
        guard app.applicationIconImage?.isValid == true, AgentPortLogo.light?.isValid == true, AgentPortLogo.dark?.isValid == true,
              Bundle(url:bundle)?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == "1.95b" else { throw Failure("missing icon, wordmark or version") }
        print("PASS release 1.95b icon and both wordmarks decode")
        let model = Model()
        func waitForList(_ m:Model) throws {
            let until=Date(timeIntervalSinceNow:5)
            while m.listing && Date()<until { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03)) }
            guard !m.listing,m.libraryError.isEmpty else {throw Failure("library: "+m.libraryError)}
        }
        try waitForList(model)
        guard model.backups.isEmpty && !model.restore else {throw Failure("startup without backups")}
        print("PASS empty library starts on backup page")
        guard model.parent.path == bundle.deletingLastPathComponent().path, model.picked.count == 6, model.ready,model.groups.map(\.id)==["dsh","buddy","doubao","codex"] else { throw Failure("fixture discovery mismatch") }
        for g in model.groups where ["dsh","buddy"].contains(g.id) && fm.fileExists(atPath:home.child("Applications/"+g.name+".app/Contents/Resources/icon.icns").path) {
            guard g.icon?.isValid == true else {throw Failure("official icon decode")}; print("PASS icon from local app resources",g.name)
        }
        model.selected=["dsh"]; guard model.picked.count==2 && model.picked.allSatisfy({$0.group=="dsh"}) else {throw Failure("grouping")}
        model.omitWorkspaces=["Documents/deepseek-harness/default-workspace"]; guard model.picked.map(\.id)==[".dsh"] else {throw Failure("omit workspace")}
        model.detect();print("PASS same-folder default and application-only selection with optional workspace")
        let window=mainWindow(model)
        guard let view=window.contentView as? PortHost else {throw Failure("missing host")}
        let rect = NSRect(origin:.zero,size:windowSize)
        func draw(_ name: String, _ mode: NSAppearance.Name) throws -> Double {
            window.appearance = NSAppearance(named:mode)
            RunLoop.main.run(until: Date(timeIntervalSinceNow:0.24))
            view.layoutSubtreeIfNeeded()
            guard !window.isVisible, view.bounds.size == rect.size, let image = view.bitmapImageRepForCachingDisplay(in:rect) else { throw Failure("invalid layout \(view.bounds) expected \(rect), safe \(view.safeAreaInsets) visible \(window.isVisible)") }
            view.cacheDisplay(in:rect,to:image)
            guard let png = image.representation(using:.png,properties:[:]), png.count > 10000 else { throw Failure("empty render") }
            try png.write(to:root.child(name+".png"))
            let value = image.colorAt(x:image.pixelsWide/2,y:image.pixelsHigh/2)?.usingColorSpace(.sRGB)?.greenComponent ?? -1
            print("RENDER",name,image.pixelsWide,image.pixelsHigh, value)
            return value
        }
        let light = try draw("light",.aqua)
        try checkChrome(window,root:root,label:"chrome-main")
        try checkResponsive(window,root:root,label:"wide-home")
        guard window.titleVisibility == .hidden, window.tabbingMode == .disallowed, window.titlebarAppearsTransparent, window.standardWindowButton(.closeButton) != nil, window.frame.size==rect.size, view.safeAreaInsets.top==0 else { throw Failure("native window chrome") }
        print("PASS hidden title, tabs off, standard close button present")
        model.phase=0.28;model.previewMode = .merge
        let dark = try draw("dark",.darkAqua)
        try checkChrome(window,root:root,label:"chrome-dark")
        guard model.previewMode == .merge,model.selected.count==4,!model.merging else {throw Failure("preview changed workflow")}
        model.previewMode = .restore
        var reel=Reel(),previous:MigrationMode?,orders=Set<[Int]>()
        for batch in 0..<100 {
            var cycle=[Int]()
            for i in 0..<5 {
                let start=Double(batch*5+i)*4
                reel.advance(to:start)
                guard reel.current != previous,reel.previous==previous else { throw Failure("consecutive animation duplicate") }
                previous=reel.current;cycle.append(reel.current.rawValue)
                reel.advance(to:start+3.9999)
                guard reel.current==previous else {throw Failure("early animation switch")}
            }
            guard Set(cycle).count==5 else {throw Failure("missing animation")};orders.insert(cycle)
        }
        guard orders.count>1 else {throw Failure("fixed sequence")}
        print("PASS 100 shuffled rounds, 500 clips, all five per round, no adjacent repeats, four seconds each; orders",orders.count)
        guard light > 0.75, dark >= 0, dark < 0.45 else { throw Failure("appearance did not follow host") }
        print("PASS same SwiftUI view responds to light and dark host appearance")
        let groups=model.groups
        for path in [".claude",".cursor",".gemini",support+"Doubao"] { try fm.createDirectory(at:home.child(path),withIntermediateDirectories:true) }
        model.detect(); guard model.groups.count==8 else {throw Failure("max apps")}
        _=try draw("all-apps",.aqua)
        model.groups=groups;model.selected=Set(groups.map(\.id));model.phase=0.44
        func panel<V:View>(_ body:V, _ name:String, _ size:NSSize) throws {
            let v=NSHostingView(rootView:body), r=NSRect(origin:.zero,size:size)
            let w=NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
            w.contentView=v;w.appearance=NSAppearance(named:.aqua);RunLoop.main.run(until: Date(timeIntervalSinceNow:0.2));v.layoutSubtreeIfNeeded()
            guard let img=v.bitmapImageRepForCachingDisplay(in:r) else { throw Failure("panel snapshot") }
            v.cacheDisplay(in:r,to:img);try img.representation(using:.png,properties:[:])!.write(to:root.child(name+".png"));print("RENDER",name,img.pixelsWide,img.pixelsHigh)
        }
        try panel(ScopeView(m:model),"scope",NSSize(width:684,height:528))
        try put(home,".dsh/profiles/desktop/package.json",Data("DO_NOT_COPY".utf8))
        try put(home,"Documents/deepseek-harness/default-workspace/requirements.txt",Data("DO_NOT_COPY".utf8))
        let checks=postflight(model.picked.map(\.id),home:home),prompt=diagnosticPrompt(checks)
        guard prompt.contains("第三方依赖"),prompt.contains("Python"),!prompt.contains("DO_NOT_COPY"),!prompt.contains(home.path) else { throw Failure("audit privacy") }
        try panel(AuditView(notes:checks),"audit",NSSize(width:610,height:485))
        print("PASS postflight only uses fixed labels and existence checks")
        try setup(home,revision:"1.2.5")
        try panel(ScopeView(m:model),"scope-full",NSSize(width:684,height:528))
        try put(home,".dsh/.credentials.yaml",Data("SYNTHETIC".utf8))
        model.selected=["buddy"]
        guard model.flavor == .full else {throw Failure("invalid client flavor")}
        model.selected=Set(groups.map(\.id))
        model.scanSource(review:false);try waitForJob()
        guard model.step==0,model.showEnvironment,model.inventory?.packages.count==3,model.pass.isEmpty else {throw Failure("preflight")}
        model.showEnvironment=false
        print("PASS credential-free DSH preview without a backup password or client execution")
        model.advance(); model.advance()
        guard model.step == 1 && !model.ready else { throw Failure("skipped password") }
        _ = try draw("settings-dark",.darkAqua)
        model.scope.set("dsh",.runtime,enabled:false); _=try draw("custom",.aqua);model.scope=BackupScope()
        model.pass = "fixture-only"; model.repeatPass = "fixture-only"; model.advance()
        try waitForJob()
        guard model.step == 2,model.inventory?.packages.count==3 else { throw Failure("backup review missing") }
        _ = try draw("review-light",.aqua)
        let sheet=NSSize(width:660,height:526)
        try panel(EnvironmentSheet(m:model),"environment",sheet)
        model.environmentPage=1;try panel(EnvironmentSheet(m:model),"authorization",sheet);model.environmentPage=0
        print("PASS password gate and backup review")
        let job = Job(); model.job = job
        let clockNow=ProcessInfo.processInfo.systemUptime
        let total=Stats(files:112000,bytes:7_250_000_000)
        for i in 0..<21 {
            let t=clockNow-5.25+Double(i)*0.25
            job.clock.observe(TransferUpdate(.pack,"WorkBuddy",Stats(files:2800*i,bytes:180_000_000*Int64(i)),total,0.06+0.0122*Double(i)),at:t)
            _=job.clock.display(at:t)
        }
        let event = TransferUpdate(.pack,"WorkBuddy",Stats(files:58800,bytes:3_780_000_000),total,0.3162)
        try job.sink(model)(event)
        _ = try draw("progress-dark",.darkAqua)
        guard model.update?.percent == 31, model.status == "加密打包",job.clock.display(at:ProcessInfo.processInfo.systemUptime).eta.contains("预计剩余") else { throw Failure("progress update was not delivered") }
        print("PASS progress view received actual job callback")
        _ = try draw("progress-light",.aqua)
        // Verify actual track pixels in the real host, not just a constant in a modifier.
        func railOrigin(_ name:String) throws -> NSPoint {
            guard let img=NSBitmapImageRep(data:try Data(contentsOf:root.child(name+".png"))) else {throw Failure("no rail bitmap")}
            let scale=CGFloat(img.pixelsWide)/rect.width
            let center=img.pixelsHigh/2
            for y in (center-Int(24*scale))...(center+Int(24*scale)) {
                var start:Int?,count=0
                for x in Int(235*scale)..<Int(405*scale) {
                    if let c=img.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),c.greenComponent-c.redComponent>0.21,c.blueComponent-c.redComponent>0.17,c.greenComponent>0.55 {
                        if start==nil {start=x};count+=1
                        if count>Int(40*scale) {return NSPoint(x:start!,y:y)}
                    } else {count=0;start=nil}
                }
            }
            throw Failure("teal rail not visible: \(name) \(img.colorAt(x:Int(280*scale),y:Int(308*scale))?.description ?? "unknown")")
        }
        let rail=try railOrigin("progress-light")
        var invalidations=0
        let watcher=model.objectWillChange.sink {invalidations+=1}
        let feed=job.sink(model)
        for i in 0..<120000 {try feed(TransferUpdate(.pack,"批次",Stats(files:i),total,0.32))}
        try feed(TransferUpdate(.verify,String(repeating:"超长文件名与路径",count:20),Stats(files:1280040,bytes:13_794_534_955),Stats(files:5300040,bytes:271_045_556_323),0.65))
        _=try draw("progress-long",.aqua)
        guard job.event?.phase == .verify,invalidations==0 else {throw Failure("job invalidated root during burst: \(invalidations)")}
        watcher.cancel()
        print("PASS 120000 file notifications plus a phase change: zero root invalidations")
        let after=try railOrigin("progress-long")
        guard rail==after else {throw Failure("rail moved \(rail) -> \(after)")}
        print("PASS pixel-level rail origin unchanged across phase, large counts, long labels and estimate change",rail,after)
        model.job = nil; model.openLibrary(); try waitForList(model)
        _=try draw("library-empty",.aqua)
        let local=bundle.deletingLastPathComponent()
        let first=local.child(sample.lastPathComponent)
        try fm.copyItem(at:sample,to:first)
        let single=Model();try waitForList(single)
        guard single.restore,single.backups.count==1,single.archive?.path==first.path,!single.ready else {throw Failure("single startup")}
        print("PASS one backup discovered and selected at launch without unlocking")
        let other=try makeDelivery(discover(source).filter{$0.group=="buddy"},home:source,parent:local,app:bundle,password:"fixture-other",progress:{_ in}).0
        let renamed=local.child("办公室 Mac.zip");try moveNew(other,renamed)
        let legacy=local.child("AgentPort_备份_2025-12-31_09-15-00_DSH+含工作区.zip")
        let old=root.child("LegacyKit");try mkdirPrivate(old);try mkdirPrivate(old.child("AgentPort.app"))
        _=try pack(discover(source).filter{$0.group=="dsh"},home:source,output:old.child("AgentPort-20251231-091500-ABCDE.aport"),password:"fixture-old",progress:{_ in})
        try zipKit(old,output:legacy,progress:{_ in})
        try put(local,"普通文档.zip",Data("not a backup".utf8));try put(local,".hidden.zip",Data("not a backup".utf8))
        try fm.createSymbolicLink(at:local.child("alias.zip"),withDestinationURL:sample)
        let launched=Model();try waitForList(launched)
        guard launched.restore,launched.backups.count==3, launched.archive==launched.backups.first?.file,
              launched.backups.last?.format=="旧版 ZIP",launched.backups.last?.timestamp.contains("2025-12-31")==true,
              launched.backups.first(where:{$0.file.path==renamed.path})?.title=="WorkBuddy · 含工作区" else {throw Failure("multi startup: \(launched.backups)")}
        print("PASS multiple backups sorted on launch, 1.7, renamed 1.95b, no ordinary ZIP, hidden file or symlink")
        model.openLibrary(prefer:first);try waitForList(model)
        guard model.archive?.path==first.path else {throw Failure("reveal saved backup")}
        _ = try draw("restore-dark",.darkAqua)
        _ = try draw("restore-light",.aqua)
        try checkChrome(window,root:root,label:"chrome-library")
        model.pass="clear-me";model.choose(renamed);guard model.pass.isEmpty && !model.ready else {throw Failure("password carried across")}
        model.useForMerge(renamed);guard model.merging,model.flow.file==renamed,model.flow.password.isEmpty else {throw Failure("merge entry")}
        model.flow.reset();model.merging=false
        print("PASS selection clears password and sends only selected file to merge")
        let second=root.child("OtherFolder");try mkdirPrivate(second)
        try fm.copyItem(at:old.child("AgentPort-20251231-091500-ABCDE.aport"),to:second.child("旧项目.aport"))
        try put(second,"AgentPort_备份_2024-01-01_12-00-00_DSH.zip",Data("incomplete".utf8))
        model.reloadLibrary(second);try waitForList(model)
        guard model.backups.count==2,model.backups.contains(where:{!$0.validHeader}),model.archive?.lastPathComponent=="旧项目.aport" else {throw Failure("raw detection and invalid ZIP")}
        model.reloadLibrary();model.reloadLibrary(local,prefer:first);try waitForList(model)
        guard model.archive?.path==first.path,model.backups.count==3 else {throw Failure("stale list")}
        print("PASS folder change, raw APORT, damaged named backup, stale scan ignored")
        model.pass = "fixture-only";model.verifyOnly();try waitForJob()
        guard model.checkedArchive==first, model.flow.lab==nil,model.plan==nil else {throw Failure("standalone verification")}
        _=try draw("verified",.aqua)
        model.pass="wrong";guard model.checkedArchive==nil else {throw Failure("stale verification")}
        print("PASS verify without library, and clear result if password changes")
        model.pass = "fixture-only";model.advance();try waitForJob()
        let library=model.flow
        guard model.merging,model.pass.isEmpty,model.step==0,model.plan==nil,library.page==1,library.selected.isEmpty,let chat=library.rows.first(where:{$0.category=="会话" && $0.root==".dsh"}),library.shelf.caption(chat).contains("湖边"),chat.same else {throw Failure("single-click shelf, identical session")}
        print("PASS default action browses authenticated content without a replacement plan, including identical sessions")
        _=try draw("shelf",.aqua)
        try checkResponsive(window,root:root,label:"wide-shelf")
        library.category="会话";library.product="WorkBuddy"
        guard let row=library.visible.first,row.separate,library.shelf.matches(row,"访谈了 10 位") else {throw Failure("buddy session")}
        _=try draw("workbuddy",.darkAqua)
        try panel(ReaderPanel(m:model,flow:library,row:row),"buddy-chat",NSSize(width:716,height:532))
        let export=try LibraryExport.run([row],into:root,sources:library.sources,progress:{_ in})
        guard try fm.contentsOfDirectory(atPath:export.child("来源 1/会话/WorkBuddy").path).count==1 else {throw Failure("buddy export")}
        library.product="全部工具";library.category="全部"
        print("PASS WorkBuddy project logs become searchable and exportable conversation copies")
        try panel(ReaderPanel(m:model,flow:library,row:chat),"chat",NSSize(width:716,height:532))
        try panel(AccessChecklist(m:model),"access",NSSize(width:605,height:464))
        library.find("芦苇湾")
        let until=Date(timeIntervalSinceNow:5);while library.searching && Date()<until {RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))}
        guard library.visible.map(\.id)==[chat.id] else {throw Failure("body search")}
        _=try draw("body-search",.darkAqua)
        library.find("");library.category="插件";guard library.visible.count==3,let plug=library.visible.first else {throw Failure("plugin catalog")}
        _=try draw("plugins",.darkAqua);try panel(ReaderPanel(m:model,flow:library,row:plug),"plugin",NSSize(width:716,height:532))
        let temporary=library.lab!.dir
        library.reset();model.merging=false
        let cleanupLimit=Date(timeIntervalSinceNow:8)
        while try info(temporary) != nil && Date()<cleanupLimit {RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))}
        guard try info(temporary)==nil,library.shelf.cards.isEmpty,library.sources.isEmpty else {throw Failure("close did not clear shelf")}
        print("PASS background chat body query, per-plugin inspection and private workspace teardown")
        model.pass = "fixture-only"; model.advancedReplacement()
        let deadline = Date(timeIntervalSinceNow:12)
        while model.job != nil && Date() < deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)) }
        guard model.step == 1 && !model.ready && model.comparison.map(\.status) == [.changed,.build,.unknown,.same] else { throw Failure("version preview missing: "+model.message) }
        model.advance()
        guard model.step == 1 else { throw Failure("skipped version check") }
        _ = try draw("versions-dark",.darkAqua)
        _ = try draw("versions-light",.aqua)
        model.acknowledged = true; model.recheck()
        guard !model.ready else { throw Failure("stale risk consent") }
        model.acknowledged = true; model.advance()
        guard model.step == 2,!model.ready,model.policy?.needsConsent==true,model.inventory?.packages.count==3 else { throw Failure("restore consent missing") }
        model.advance();guard model.job==nil,model.step==2 else {throw Failure("authorization bypass")}
        _ = try draw("targets-dark",.darkAqua)
        model.consent=true;guard model.ready else {throw Failure("approval gate")}
        print("PASS separate authorization consent gate blocks replacement even after version approval")
        try install(home,"Codex","26.111","521")
        model.advance()
        guard model.step == 1 && !model.ready && model.message.contains("已变化") else { throw Failure("version change not caught") }
        model.message = ""; model.back()
        guard model.step == 0 && model.plan == nil && !model.acknowledged else { throw Failure("stale plan") }
        print("PASS verified archive, risk gate, recheck, restore targets, changed installation and back navigation")
        let ids=discover(source).map(\.id),reference=try DSHInventory.scan(home:source,ids:ids)
        let meta=Overview(ids:ids,date:Date(),origin:"/Users/SampleMac",flavor:.environment,inventory:reference)
        model.restored=meta; model.inventory=reference; model.health=HealthReport.inspect(meta,home:home)
        model.step=3;model.resultURL=home;model.result="已还原模拟文件。授权尚未验证，请检查以下环境差异。"
        guard model.health?.repair?.count==1,model.health?.differences.contains(where:{$0.contains("版本变化")})==true else {throw Failure("health plan")}
        _=try draw("postflight",.aqua)
        model.environmentPage=0;try panel(EnvironmentSheet(m:model),"differences",sheet)
        model.environmentPage=2;try panel(EnvironmentSheet(m:model),"repair",sheet)
        model.refreshHealth();try waitForJob();model.showEnvironment=false
        guard model.health?.repair?.count==1,model.repairReceipt==nil,model.environmentPage==2 else {throw Failure("recheck mutated patch")}
        print("PASS version drift, one previewable repair, recheck without applying or running a client")
        model.reset(); model.restore = false; model.step = 3
        model.inventory=reference;model.resultURL = sample; model.result = "已从最终 ZIP 试还原并校验通过\n520 个文件 · 34.3 MB · 按规则跳过 3 项\n\n请携带 AgentPort 1.95b 和所需 ZIP，密码分开保管。授权与系统工具需单独核对。\n\n"+sample.lastPathComponent
        _ = try draw("complete-dark",.darkAqua)
        model.back()
        guard model.step == 0 && model.pass.isEmpty && model.resultURL == nil else { throw Failure("incomplete reset") }
        print("PASS completed workflow returns to first step")
        model.merging=true
        let flow=model.flow
        _ = try draw("merge-start-light",.aqua)
        try checkChrome(window,root:root,label:"chrome-merge")
        try panel(MergeLibrary(m:model),"library-merge",NSSize(width:610,height:455))
        func waitForJob() throws {
            let end = Date(timeIntervalSinceNow:15)
            while model.job != nil && Date() < end { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04)) }
            guard model.job == nil && model.message.isEmpty else { throw Failure("merge job: "+model.message) }
        }
        func put(_ user:URL,_ key:String,_ data:Data) throws {
            let f=user.child(key); try fm.createDirectory(at:f.deletingLastPathComponent(),withIntermediateDirectories:true); try data.write(to:f)
        }
        for tag in ["公司 Mac","家中 Mac"] {
            let user=root.child(tag), pass="fixture-"+tag
            try install(user,"DeepSeek Harness","0.4.0-rc.2","102")
            try install(user,"Codex","26.111","521")
            typealias Obj = [String:Any]
            var tasks = [String:Obj]()
            for (key,title) in [("daily","整理项目日报"),("weekly","每周待办汇总"),("unique-"+tag,tag == "公司 Mac" ? "检查发布进度" : "汇总个人笔记")] {
                let record:Obj = ["id":key,"title":title,"prompt":key == "weekly" ? title : title+tag,"kind":"at","scheduledAt":"2099-01-01T01:00:00.000Z"]
                tasks[key]=["record":record,"status":"active","target":["kind":"new","create":["destination":["kind":"default"]]] as Obj]
            }
            let o:Obj = ["unit":["name":"schedule","version":3] as Obj,"tables":["tasks":tasks],"global":NSNull()]
            try put(user,".dsh/storages/schedule.json",JSONSerialization.data(withJSONObject:o))
            try put(user,"Documents/Codex/项目计划.md",Data(tag.utf8))
            try put(user,".codex/config.toml",Data(tag.utf8))
            let response:Obj=["type":"response_item","payload":["type":"message","role":"user","content":[["type":"input_text","text":"第三季度发布计划 · "+tag]]] as Obj]
            try put(user,".codex/sessions/项目讨论.jsonl",JSONSerialization.data(withJSONObject:response))
            try put(user,".workbuddy/items.db",Data(tag.utf8))
            let (url,_) = try makeDelivery(discover(user),home:user,parent:root,app:bundle,password:pass,progress:{_ in})
            model.reloadLibrary(root);try waitForList(model)
            guard let item=model.backups.first(where:{$0.file.path==url.path}) else {throw Failure("ZIP not listed for merge")}
            model.useForMerge(item.file);flow.password=pass;flow.add(model);try waitForJob()
        }
        guard flow.sources.count == 2 && flow.password.isEmpty else { throw Failure("source unlock") }
        _ = try draw("merge-sources-dark",.darkAqua)
        flow.advance(model);try waitForJob()
        guard flow.page == 1 && flow.selected.isEmpty else { throw Failure("unexpected default selections") }
        flow.recommend(); flow.category="定时任务";flow.search="日报"
        guard flow.visible.count == 1 && flow.chosen.count == 6 && flow.conflicts.count == 3 else { throw Failure("search/recommend") }
        flow.category="全部";flow.search=""
        _ = try draw("merge-select-dark",.darkAqua)
        _ = try draw("merge-select-light",.aqua)
        flow.advance(model);flow.advance(model)
        guard flow.page == 2 && flow.outstanding == 3 else { throw Failure("conflicts skipped") }
        for r in flow.conflicts where r.category != "会话" { flow.choices[r.id] = r.taskID == nil ? .only(1) : .both }
        _ = try draw("merge-conflicts-dark",.darkAqua)
        _ = try draw("merge-conflicts-light",.aqua)
        flow.advance(model);guard flow.page == 2 else { throw Failure("partial decisions bypassed") }
        for r in flow.conflicts where flow.choices[r.id] == nil { flow.choices[r.id] = .both }
        flow.advance(model);flow.advance(model)
        guard flow.page == 3 && !flow.approved && model.job == nil else { throw Failure("approval bypassed") }
        _ = try draw("merge-review-dark",.darkAqua)
        flow.back();guard flow.page == 2 && flow.outstanding == 0 else { throw Failure("lost decisions") }
        flow.reset();model.merging=false
        print("PASS two passwords, smart selection, search, required conflict decisions, preview, approval and back navigation")
        print("PASS offscreen views; no system appearance changes")
        let bitmap=CGContext(data:nil,width:472,height:210,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bounds=CGRect(x:0,y:0,width:472,height:210)
        bitmap.translateBy(x:0,y:210);bitmap.scaleBy(x:1,y:-1)
        var times=[Double]()
        for mode in MigrationMode.allCases {
            var unique=Set<Data>()
            for i in 0..<240 {
                bitmap.clear(bounds)
                let start=ProcessInfo.processInfo.systemUptime
                paintMigration(bitmap,size:bounds.size,mode:mode,phase:Double(i)/240,dark:true)
                bitmap.flush()
                times.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                unique.insert(Data(bytes:bitmap.data!,count:bitmap.bytesPerRow*bitmap.height))
            }
            guard unique.count>=230 else {throw Failure("not enough animation samples")}
            print("PASS animation",mode.title,unique.count,"distinct samples of 240")
        }
        times.sort();print("BENCH 472x210 offscreen 1200 frames median_ms",times[600],"p95_ms",times[1140],"max_ms",times.last!)
    }
}
