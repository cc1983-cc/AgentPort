import AppKit

// Offscreen AppKit frame tests only. No window is ordered onscreen and no
// desktop capture API is used. Geometry is checked against actual controls.
@MainActor func checkChrome(_ window:NSWindow, root:URL, label:String) throws {
    guard !window.isVisible, let host=window.contentView, let theme=host.superview else {throw Failure("invalid offscreen window")}
    theme.layoutSubtreeIfNeeded()
    let rects=chromeRects(window)
    func find(_ view:NSView, _ test:(NSView)->Bool) -> NSRect? {
        if test(view) && !view.isHidden && !view.bounds.isEmpty {
            let box=view.convert(view.bounds,to:nil)
            return NSRect(x:box.minX,y:window.frame.height-box.maxY,width:box.width,height:box.height)
        }
        for child in view.subviews { if let found=find(child,test) {return found} }
        return nil
    }
    guard rects.count>=2, let bottom=rects.map(\.maxY).max(),
          let logo=find(host,{$0 is ChromeLogoMarker}), let panel=find(host,{$0 is ChromePanelMarker}) else {
        throw Failure("\(label) missing chrome geometry: \(rects)")
    }
    print("CHROME",label,"buttons",rects,"panel",panel,"logo",logo)
    let right=rects.map(\.maxX).max() ?? 0
    let merge=label=="chrome-merge"
    guard logo.width>=210,logo.height>=41,panel.width>=210,panel.height>400,
          panel.minY-bottom>=4,merge ? logo.minX-right>=20 : logo.minY-bottom>=15,
          logo.maxY<panel.minY,rects.allSatisfy({ $0.minY>=0 && $0.minX>=0 && !$0.intersects(panel) && !$0.intersects(logo) }) else {
        throw Failure("\(label) controls overlap panel or brand")
    }
    func capture(_ v:NSView) throws -> NSBitmapImageRep {
        guard let image=v.bitmapImageRepForCachingDisplay(in:v.bounds) else {throw Failure("no offscreen backing")}
        v.cacheDisplay(in:v.bounds,to:image)
        return image
    }
    var image=try capture(theme)
    func controlVisible(_ rect:NSRect) -> Bool {
        let sx=CGFloat(image.pixelsWide)/window.frame.width, sy=CGFloat(image.pixelsHigh)/window.frame.height
        func color(_ x:CGFloat) -> NSColor? {
            image.colorAt(x:Int(x*sx),y:Int(rect.midY*sy))?.usingColorSpace(.sRGB)
        }
        guard let a=color(rect.midX),let b=color(max(0,rect.minX-1)) else {return false}
        return a.alphaComponent>0.7 && abs(a.redComponent-b.redComponent)+abs(a.greenComponent-b.greenComponent)+abs(a.blueComponent-b.blueComponent)>0.08
    }
    let native=rects.allSatisfy(controlVisible)
    if !native {
        // Some macOS releases do not draw toolbar layers for inactive windows.
        // In that case illustrate the measured button centres, not a guessed bar.
        image=try capture(host)
        guard let context=NSGraphicsContext(bitmapImageRep:image) else {throw Failure("no chrome graphics context")}
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
        let colors=[NSColor.systemRed,NSColor.systemYellow,NSColor.systemGreen]
        for (r,color) in zip(rects,colors) {
            let d=min(14,r.width,r.height)
            let circle=NSBezierPath(ovalIn:NSRect(x:r.midX-d/2,y:window.frame.height-r.midY-d/2,width:d,height:d))
            color.setFill();circle.fill();NSColor.black.withAlphaComponent(0.12).setStroke();circle.lineWidth=0.6;circle.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    guard !window.isVisible, let png=image.representation(using:.png,properties:[:]),png.count>10000 else {throw Failure("empty chrome render")}
    try png.write(to:root.appendingPathComponent(label+".png"))
    print("PASS",label,"brand width",logo.width,"pt, button clearance",merge ? logo.minX-right:logo.minY-bottom,"pt;",native ? "native AppKit frame" : "measured button illustration")
}

// Exercise a real AppKit resize, retaining the existing SwiftUI view tree. The
// source panel should stay bounded while the browsing panel gains usable space.
@MainActor func checkResponsive(_ window:NSWindow,root:URL,label:String) throws {
    let shelf=label=="wide-shelf", initial=window.frame
    guard !window.isVisible,let host=window.contentView,window.styleMask.contains(.resizable),
          window.minSize.width>=windowSize.width,window.minSize.height>=windowSize.height else {
        throw Failure("window cannot resize safely: visible=\(window.isVisible), resizable=\(window.styleMask.contains(.resizable)), minSize=\(window.minSize), frame=\(initial.size)")
    }
    func resize(_ frame:NSRect) {
        window.setFrame(frame,display:false)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
        host.superview?.layoutSubtreeIfNeeded()
        host.layoutSubtreeIfNeeded()
    }
    defer { resize(initial) }
    func measure(_ node:NSView,_ predicate:(NSView)->Bool)->NSRect? {
        if predicate(node),!node.isHidden,!node.bounds.isEmpty {return node.convert(node.bounds,to:nil)}
        for subview in node.subviews { if let result=measure(subview,predicate) {return result} }
        return nil
    }
    guard let before=measure(host,{$0 is ChromeWorkMarker}) else {throw Failure("missing work area before resize")}
    let large=NSSize(width:1360,height:840)
    resize(NSRect(origin:initial.origin,size:large))
    guard host.bounds.size==large,!window.isVisible,
          let panel=measure(host,{$0 is ChromeWorkMarker}),let logo=measure(host,{$0 is ChromeLogoMarker}),
          panel.width>before.width+150,panel.height>before.height+80,
          panel.minX>=0,panel.maxX<=large.width,panel.minY>=0,panel.maxY<=large.height,
          logo.width>=210,logo.width<=219, !logo.intersects(panel) else {throw Failure("\(label) wide window geometry")}
    if shelf {
        guard panel.width>=large.width-30,panel.height>=large.height-100 else {throw Failure("library did not expand")}
    } else {
        guard panel.width<=880,panel.height<=740,let deck=measure(host,{$0 is MotionView.CanvasView}),
              deck.size==NSSize(width:240,height:107),!deck.intersects(panel) else {throw Failure("home controls stretched")}
        guard shouldAnimateCanvas(fixed:nil,visible:true,hidden:false,miniaturized:false),
              !shouldAnimateCanvas(fixed:0.47,visible:true,hidden:false,miniaturized:false),
              !shouldAnimateCanvas(fixed:nil,visible:false,hidden:false,miniaturized:false),
              !shouldAnimateCanvas(fixed:nil,visible:true,hidden:true,miniaturized:false),
              !shouldAnimateCanvas(fixed:nil,visible:true,hidden:false,miniaturized:true) else {throw Failure("motion visibility policy")}
        print("PASS visible animation policy, Reduce Motion and occlusion")
    }
    guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw Failure("no backing for \(label)")}
    host.cacheDisplay(in:host.bounds,to:image)
    guard let png=image.representation(using:.png,properties:[:]),png.count>10000 else {throw Failure("\(label) empty wide image")}
    try png.write(to:root.appendingPathComponent(label+".png"))
    print("WIDE",label,"from",before,"to",panel)
    print("PASS",label,"responsive content and fixed logo proportions")
}
