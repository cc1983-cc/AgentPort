import AppKit
let folder = CommandLine.arguments[1]
func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> NSColor { NSColor(srgbRed:r/255,green:g/255,blue:b/255,alpha:1) }
for unit in [16,32,128,256,512] {
    for factor in [1,2] {
        let px = unit * factor
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        let base = NSBezierPath(roundedRect:NSRect(x:70,y:70,width:884,height:884),xRadius:202,yRadius:202)
        ctx.saveGraphicsState()
        ctx.cgContext.setShadow(offset:CGSize(width:0,height:-15),blur:32,color:color(15,39,89).withAlphaComponent(0.32).cgColor)
        color(24,78,195).setFill();base.fill();ctx.restoreGraphicsState()
        NSGradient(colors:[color(40,170,255),color(26,99,229),color(27,48,158)])!.draw(in:base,angle:-62)
        func poly(_ pts:[CGPoint], _ c:NSColor) {
            let path = NSBezierPath();path.move(to:pts[0]);for pt in pts.dropFirst(){path.line(to:pt)};path.close();c.setFill();path.fill()
        }
        poly([.init(x:212,y:660),.init(x:512,y:819),.init(x:812,y:660),.init(x:512,y:501)],.white)
        poly([.init(x:212,y:613),.init(x:491,y:464),.init(x:491,y:180),.init(x:212,y:331)],color(186,226,255))
        poly([.init(x:533,y:464),.init(x:812,y:613),.init(x:812,y:331),.init(x:533,y:180)],color(109,205,255))
        poly([.init(x:344,y:730),.init(x:634,y:566),.init(x:692,y:596),.init(x:399,y:759)],color(91,169,253))
        let arrow = NSBezierPath();arrow.lineWidth = 36;arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round
        arrow.move(to:.init(x:346,y:330));arrow.line(to:.init(x:346,y:480));arrow.move(to:.init(x:282,y:448));arrow.line(to:.init(x:346,y:480));arrow.line(to:.init(x:410,y:385));color(28,94,210).setStroke();arrow.stroke()
        ctx.flushGraphics();NSGraphicsContext.current = nil
        let name = "icon_\(unit)x\(unit)" + (factor == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:folder+"/"+name))
    }
}
