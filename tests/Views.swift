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
            for path in [".dsh", ".codex", ".workbuddy", "WorkBuddy", support+"DoubaoWork"] {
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
        let sample = root.child("AgentPort-Demo.aport")
        _ = try pack(discover(source),home:source,output:sample,password:"fixture-only",progress:{ _ in })
        let app = NSApplication.shared
        app.applicationIconImage = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort.icns"))
        let model = Model()
        model.parent = URL(fileURLWithPath:"/Volumes/Backup")
        guard model.picked.count == 5, model.ready else { throw Failure("fixture discovery mismatch") }
        let view = NSHostingView(rootView:Root(m:model))
        let rect = NSRect(x:0,y:0,width:890,height:610)
        let window = NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = view
        func draw(_ name: String, _ mode: NSAppearance.Name) throws -> Double {
            window.appearance = NSAppearance(named:mode)
            RunLoop.main.run(until: Date(timeIntervalSinceNow:0.24))
            view.layoutSubtreeIfNeeded()
            guard !window.isVisible, view.bounds.size == rect.size, let image = view.bitmapImageRepForCachingDisplay(in:rect) else { throw Failure("invalid layout") }
            view.cacheDisplay(in:rect,to:image)
            guard let png = image.representation(using:.png,properties:[:]), png.count > 10000 else { throw Failure("empty render") }
            try png.write(to:root.child(name+".png"))
            let value = image.colorAt(x:image.pixelsWide/2,y:image.pixelsHigh/2)?.usingColorSpace(.sRGB)?.greenComponent ?? -1
            print("RENDER",name,image.pixelsWide,image.pixelsHigh, value)
            return value
        }
        let light = try draw("light",.aqua)
        let dark = try draw("dark",.darkAqua)
        guard light > 0.75, dark >= 0, dark < 0.45 else { throw Failure("appearance did not follow host") }
        print("PASS same SwiftUI view responds to light and dark host appearance")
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
        model.resultURL = root; model.result = "已完成备份和完整性校验\n520 个文件 · 34.3 MB · 跳过 3 项\n\n请将整个文件夹拷到新 Mac，打开其中的 AgentPort。请单独保管密码。\n\n/Volumes/Backup/AgentPort-Demo"
        _ = try draw("complete-dark",.darkAqua)
        model.back()
        guard model.step == 0 && model.pass.isEmpty && model.resultURL == nil else { throw Failure("incomplete reset") }
        print("PASS completed workflow returns to first step")
        print("PASS 12 offscreen views; no system appearance changes")
    }
}
