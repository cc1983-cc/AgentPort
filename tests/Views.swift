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
        for path in [".dsh", ".codex", ".workbuddy", "WorkBuddy", support+"DoubaoWork"] {
            try fm.createDirectory(at:home.child(path),withIntermediateDirectories:true)
        }
        let app = NSApplication.shared
        app.applicationIconImage = NSImage(contentsOf:bundle.child("Contents/Resources/AgentPort.icns"))
        let model = Model()
        model.parent = URL(fileURLWithPath:"/Volumes/Backup")
        guard model.picked.count == 5, !model.ready else { throw Failure("fixture discovery mismatch") }
        let view = NSHostingView(rootView:Root(m:model))
        let rect = NSRect(x:0,y:0,width:850,height:600)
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
        let job = Job(); model.job = job
        let event = TransferUpdate(.pack,"WorkBuddy",Stats(files:356,bytes:27_000_000),Stats(files:520,bytes:34_307_755),0.59)
        try job.sink(model)(event)
        _ = try draw("progress-dark",.darkAqua)
        guard model.update?.percent == 59, model.status == "加密打包" else { throw Failure("progress update was not delivered") }
        print("PASS progress view received actual job callback")
        _ = try draw("progress-light",.aqua)
        model.job = nil; model.restore = true
        _ = try draw("restore-dark",.darkAqua)
        _ = try draw("restore-light",.aqua)
        print("PASS 6 offscreen views; no system appearance changes")
    }
}
