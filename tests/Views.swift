import AppKit
import SwiftUI
import ImageIO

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
        let (sample,_) = try makeDelivery(discover(source),home:source,parent:root,app:bundle,password:"fixture-only",progress:{ _ in })
        let app = NSApplication.shared
        app.applicationIconImage = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort.icns"))
        guard app.applicationIconImage?.isValid == true, AgentPortLogo.light?.isValid == true, AgentPortLogo.dark?.isValid == true,
              Bundle(url:bundle)?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == "1.7" else { throw Failure("missing icon, wordmark or version") }
        print("PASS release 1.7 icon and both wordmarks decode")
        let model = Model()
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
        guard window.titleVisibility == .hidden, window.tabbingMode == .disallowed, window.titlebarAppearsTransparent, window.standardWindowButton(.closeButton) != nil, window.frame.size==rect.size, view.safeAreaInsets.top==0 else { throw Failure("native window chrome") }
        print("PASS hidden title, tabs off, standard close button present")
        model.phase=0.87
        let dark = try draw("dark",.darkAqua)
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
        try panel(ScopeView(m:model),"scope",NSSize(width:610,height:480))
        try put(home,".dsh/profiles/desktop/package.json",Data("DO_NOT_COPY".utf8))
        try put(home,"Documents/deepseek-harness/default-workspace/requirements.txt",Data("DO_NOT_COPY".utf8))
        let checks=postflight(model.picked.map(\.id),home:home),prompt=diagnosticPrompt(checks)
        guard prompt.contains("第三方依赖"),prompt.contains("Python"),!prompt.contains("DO_NOT_COPY"),!prompt.contains(home.path) else { throw Failure("audit privacy") }
        try panel(AuditView(notes:checks),"audit",NSSize(width:610,height:485))
        print("PASS postflight only uses fixed labels and existence checks")
        model.advance(); model.advance()
        guard model.step == 1 && !model.ready else { throw Failure("skipped password") }
        _ = try draw("settings-dark",.darkAqua)
        model.pass = "fixture-only"; model.repeatPass = "fixture-only"; model.advance()
        guard model.step == 2 else { throw Failure("backup review missing") }
        _ = try draw("review-light",.aqua)
        print("PASS password gate and backup review")
        let job = Job(); model.job = job
        let event = TransferUpdate(.pack,"WorkBuddy",Stats(files:356,bytes:27_000_000),Stats(files:520,bytes:34_307_755),0.59)
        try job.sink(model)(event)
        _ = try draw("progress-dark",.darkAqua)
        guard model.update?.percent == 59, model.status == "加密打包" else { throw Failure("progress update was not delivered") }
        print("PASS progress view received actual job callback")
        _ = try draw("progress-light",.aqua)
        model.job = nil; model.reset(); model.restore = true
        _ = try draw("restore-dark",.darkAqua)
        _ = try draw("restore-light",.aqua)
        model.archive = sample; model.pass = "fixture-only"; model.advance()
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
        guard model.step == 2 && model.ready else { throw Failure("restore preview missing") }
        _ = try draw("targets-dark",.darkAqua)
        try install(home,"Codex","26.111","521")
        model.advance()
        guard model.step == 1 && !model.ready && model.message.contains("已变化") else { throw Failure("version change not caught") }
        model.message = ""; model.back()
        guard model.step == 0 && model.plan == nil && !model.acknowledged else { throw Failure("stale plan") }
        print("PASS verified archive, risk gate, recheck, restore targets, changed installation and back navigation")
        model.reset(); model.restore = false; model.step = 3
        model.resultURL = sample; model.result = "已完成备份和完整性校验\n520 个文件 · 34.3 MB · 按规则跳过 3 项\n\n只需复制这一个 ZIP。新 Mac 上用 AgentPort 1.7 直接还原；没有应用时，先双击 ZIP 取出随包应用。请单独保管密码。\n\n"+sample.lastPathComponent
        _ = try draw("complete-dark",.darkAqua)
        model.back()
        guard model.step == 0 && model.pass.isEmpty && model.resultURL == nil else { throw Failure("incomplete reset") }
        print("PASS completed workflow returns to first step")
        model.merging=true
        let flow=model.flow
        _ = try draw("merge-start-light",.aqua)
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
            try put(user,".codex/sessions/项目讨论.jsonl",Data(tag.utf8))
            try put(user,".workbuddy/items.db",Data(tag.utf8))
            let (url,_) = try makeDelivery(discover(user),home:user,parent:root,app:bundle,password:pass,progress:{_ in})
            flow.file=url;flow.password=pass;flow.add(model);try waitForJob()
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
        print("PASS 22 offscreen views; no system appearance changes")
        let target=root.child("migration.gif")
        guard let gif=CGImageDestinationCreateWithURL(target as CFURL,"com.compuserve.gif" as CFString,50,nil) else {throw Failure("GIF creation")}
        CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let frameRect=NSRect(x:0,y:0,width:236,height:122)
        let renderer=NSWindow(contentRect:frameRect,styleMask:.borderless,backing:.buffered,defer:false)
        renderer.appearance=NSAppearance(named:.darkAqua)
        func scene(_ t:Double) -> some View { Harbor(previewPhase:t).frame(width:236,height:122).background(adaptive(0x96E4D8,0x15464E)) }
        let host=NSHostingView(rootView:scene(0));renderer.contentView=host
        var frames=Set<Data>()
        for i in 0..<50 {
            host.rootView=scene(Double(i)/50);RunLoop.main.run(until:Date(timeIntervalSinceNow:0.045));host.layoutSubtreeIfNeeded()
            guard let rep=host.bitmapImageRepForCachingDisplay(in:frameRect) else {throw Failure("frame")}
            host.cacheDisplay(in:frameRect,to:rep)
            guard let img=rep.cgImage,let png=rep.representation(using:.png,properties:[:]) else {throw Failure("image")}
            frames.insert(png);CGImageDestinationAddImage(gif,img,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.08]] as CFDictionary)
        }
        guard frames.count>30, CGImageDestinationFinalize(gif) else {throw Failure("static animation")}
        print("PASS transfer animation: 50 samples,",frames.count,"different frames")
    }
}
