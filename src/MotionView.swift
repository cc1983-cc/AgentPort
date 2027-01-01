import SwiftUI
import AppKit
import CoreVideo
import QuartzCore

struct MotionView: NSViewRepresentable {
    let mode: MigrationMode
    let previewPhase: Double?

    let automatic:Bool
    init(mode: MigrationMode, previewPhase: Double? = nil, automatic:Bool=false) {
        self.mode = mode; self.previewPhase = previewPhase;self.automatic=automatic
    }
    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView(frame: .zero)
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: CanvasView, context: Context) {
        view.configure(mode, automatic:automatic,dark: context.environment.colorScheme == .dark,
                       fixed: previewPhase ?? (context.environment.accessibilityReduceMotion ? 0.47 : nil))
    }
    static func dismantleNSView(_ view: CanvasView, coordinator: ()) { view.detach() }

    final class CanvasView: NSView {
        private var mode: MigrationMode?
        private var automatic=false
        private var reel=Reel()
        private var dark = false
        private var fixed: Double?
        private var endClock: (() -> Void)?
        private var origin = 0.0, elapsed = 0.0
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(_ newMode: MigrationMode, automatic:Bool,dark: Bool, fixed: Double?) {
            guard mode != newMode || self.automatic != automatic || self.dark != dark || self.fixed != fixed else { return }
            if mode != newMode || self.automatic != automatic { origin = CACurrentMediaTime(); elapsed = 0;reel=Reel() }
            self.automatic=automatic
            mode = newMode; self.dark = dark; self.fixed = fixed
            reconcile(); needsDisplay = true
        }
        override func draw(_ dirtyRect: NSRect) {
            guard let mode, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let time = endClock == nil ? elapsed : CACurrentMediaTime() - origin
            let phase = fixed ?? (time / 4).truncatingRemainder(dividingBy: 1)
            ctx.saveGState(); defer { ctx.restoreGState() }
            if automatic {
                reel.advance(to:time)
                paintReel(ctx,size:bounds.size,mode:reel.current,previous:reel.previous,phase:phase,dark:dark)
            } else { paintMigration(ctx, size: bounds.size, mode: mode, phase: phase, dark: dark) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); detach()
            guard let window else { return }
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                center.addObserver(self, selector: #selector(changed(_:)), name: name, object: window)
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                center.addObserver(self, selector: #selector(changed(_:)), name: name, object: NSApp)
            }
            reconcile()
        }
        override func viewDidHide() { super.viewDidHide(); stop() }
        override func viewDidUnhide() { super.viewDidUnhide(); reconcile() }
        @objc private func changed(_ note: Notification) {
            if note.name == NSWindow.didChangeScreenNotification { stop() }
            reconcile()
        }
        func detach() { NotificationCenter.default.removeObserver(self); stop() }
        private func stop() {
            guard let endClock else { return }
            elapsed = CACurrentMediaTime() - origin
            self.endClock = nil; endClock()
        }
        private func reconcile() {
            guard mode != nil, fixed == nil, let window, window.isKeyWindow, NSApp.isActive,
                  !isHiddenOrHasHiddenAncestor, !window.isMiniaturized, window.occlusionState.contains(.visible)
            else { stop(); return }
            guard endClock == nil else { return }
            origin = CACurrentMediaTime() - elapsed
            if #available(macOS 14, *) {
                let link = displayLink(target: self, selector: #selector(tick(_:)))
                let fps = Float(max(60, window.screen?.maximumFramesPerSecond ?? 60))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: fps, preferred: fps)
                link.add(to: .main, forMode: .common)
                endClock = { link.invalidate() }
            } else {
                // Core Video callbacks are off-main. A dispatch source coalesces any
                // pending ticks; late frames sample real time rather than catch up.
                let screen = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                var ref: CVDisplayLink?
                guard CVDisplayLinkCreateWithCGDisplay(screen?.uint32Value ?? CGMainDisplayID(), &ref) == kCVReturnSuccess,
                      let link = ref else { return }
                let pulse = DispatchSource.makeUserDataAddSource(queue: .main)
                pulse.setEventHandler { [weak self] in self?.needsDisplay = true }
                pulse.activate()
                guard CVDisplayLinkSetOutputHandler(link, { _,_,_,_,_ in pulse.add(data: 1); return kCVReturnSuccess }) == kCVReturnSuccess,
                      CVDisplayLinkStart(link) == kCVReturnSuccess else { pulse.cancel(); return }
                endClock = { CVDisplayLinkStop(link); pulse.cancel() }
            }
        }
        @objc private func tick(_ sender: AnyObject) { needsDisplay = true }
    }
}
