import SwiftUI
import AppKit
import CoreVideo
import QuartzCore

// A sheet owns key focus, not the visible portion of its parent window. Keep
// the renderer independent of focus, the job overlay and enabled/disabled state.
func shouldAnimateCanvas(fixed:Double?,visible:Bool,hidden:Bool,miniaturized:Bool) -> Bool {
    fixed == nil && visible && !hidden && !miniaturized
}

// macOS 13: only queue one repaint, even if the main thread is busy laying out
// a large library. DispatchQueue.main alone can stall in a nested modal loop.
private final class FramePulse: @unchecked Sendable {
    private let lock=NSLock()
    private var queued=false
    private let draw: @MainActor @Sendable () -> Void
    init(draw:@escaping @MainActor @Sendable () -> Void) { self.draw=draw }
    func signal() {
        lock.lock()
        guard !queued else { lock.unlock(); return }
        queued=true; lock.unlock()
        RunLoop.main.perform(inModes:[.default,.eventTracking,.modalPanel]) { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.queued=false; self.lock.unlock()
            MainActor.assumeIsolated { self.draw() }
        }
    }
}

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
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                center.addObserver(self, selector: #selector(changed(_:)), name: name, object: window)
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
            guard mode != nil, let window,
                  shouldAnimateCanvas(fixed:fixed,visible:window.occlusionState.contains(.visible),
                                      hidden:isHiddenOrHasHiddenAncestor,miniaturized:window.isMiniaturized)
            else { stop(); return }
            guard endClock == nil else { return }
            origin = CACurrentMediaTime() - elapsed
            if #available(macOS 14, *) {
                let link = displayLink(target: self, selector: #selector(tick(_:)))
                let fps = Float(max(60, window.screen?.maximumFramesPerSecond ?? 60))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: fps, preferred: fps)
                for mode in [RunLoop.Mode.default,.eventTracking,.modalPanel] {
                    link.add(to: .main, forMode: mode)
                }
                endClock = { link.invalidate() }
            } else {
                // Late frames sample real time rather than trying to catch up.
                let screen = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                var ref: CVDisplayLink?
                guard CVDisplayLinkCreateWithCGDisplay(screen?.uint32Value ?? CGMainDisplayID(), &ref) == kCVReturnSuccess,
                      let link = ref else { return }
                let pulse = FramePulse { [weak self] in self?.needsDisplay = true }
                guard CVDisplayLinkSetOutputHandler(link, { _,_,_,_,_ in pulse.signal(); return kCVReturnSuccess }) == kCVReturnSuccess,
                      CVDisplayLinkStart(link) == kCVReturnSuccess else { return }
                endClock = { CVDisplayLinkStop(link) }
            }
        }
        @objc private func tick(_ sender: AnyObject) { needsDisplay = true }
    }
}
