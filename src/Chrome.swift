import SwiftUI
import AppKit

// Full-size content windows still have real titlebar controls. Reserve only the
// corner above the brand, measured from the window's top edge in logical points.
@MainActor func chromeRects(_ window:NSWindow) -> [NSRect] {
    let buttons:[NSWindow.ButtonType] = [.closeButton,.miniaturizeButton,.zoomButton]
    return buttons.compactMap { kind in
        guard let b=window.standardWindowButton(kind), !b.isHidden, b.window === window else {return nil}
        let box=b.convert(b.bounds,to:nil)
        guard !box.isEmpty else {return nil}
        return NSRect(x:box.minX,y:window.frame.height-box.maxY,width:box.width,height:box.height)
    }
}

private struct ChromeKey:EnvironmentKey { static let defaultValue:CGFloat=34 }
extension EnvironmentValues {
    var chromeInset:CGFloat {
        get {self[ChromeKey.self]}
        set {self[ChromeKey.self]=newValue}
    }
}
private final class Clearance:ObservableObject {
    @Published var inset=ChromeKey.defaultValue
}
private struct ChromeReader:NSViewRepresentable {
    let clearance:Clearance
    final class Probe:NSView {
        weak var clearance:Clearance?
        override func hitTest(_ point:NSPoint) -> NSView? {nil}
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else {return}
            for name in [NSWindow.didResizeNotification,NSWindow.didBecomeKeyNotification,NSWindow.didChangeBackingPropertiesNotification] {
                NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:name,object:window)
            }
            refresh()
        }
        @objc private func refresh() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window=self.window, let clearance=self.clearance,
                      let bottom=chromeRects(window).map(\.maxY).max(),bottom>0,bottom<window.frame.height/2 else {return}
                let value=max(30,ceil(bottom)+5)
                if clearance.inset != value {clearance.inset=value}
            }
        }
    }
    func makeNSView(context:Context) -> Probe {let p=Probe();p.clearance=clearance;return p}
    func updateNSView(_ view:Probe,context:Context) {view.clearance=clearance}
}
struct WindowClearance:ViewModifier {
    @StateObject private var clearance=Clearance()
    func body(content:Content) -> some View {
        content.environment(\.chromeInset,clearance.inset)
            .background(ChromeReader(clearance:clearance).allowsHitTesting(false))
    }
}

#if UI_TEST
final class ChromeLogoMarker:NSView {}
final class ChromePanelMarker:NSView {}
private struct LogoBounds:NSViewRepresentable {
    func makeNSView(context:Context) -> ChromeLogoMarker {ChromeLogoMarker()}
    func updateNSView(_ view:ChromeLogoMarker,context:Context) {}
}
private struct PanelBounds:NSViewRepresentable {
    func makeNSView(context:Context) -> ChromePanelMarker {ChromePanelMarker()}
    func updateNSView(_ view:ChromePanelMarker,context:Context) {}
}
#endif
extension View {
    func chromePanel() -> some View {
        #if UI_TEST
        return background(PanelBounds().allowsHitTesting(false))
        #else
        return self
        #endif
    }
    func chromeLogo() -> some View {
        #if UI_TEST
        return background(LogoBounds().allowsHitTesting(false))
        #else
        return self
        #endif
    }
}
