import Foundation
import CoreGraphics

enum MigrationMode:Int, CaseIterable {
    case direct, backup, restore, selective, merge
    var title:String { ["双机迁移","加密备份","备份还原","选择迁移","多源合并"][rawValue] }
    var caption:String { ["将应用数据迁往新设备","压缩并加密所选数据","将备份导入目标设备","只带走勾选的内容","多个来源汇入一台 Mac"][rawValue] }
}

// Shuffle a complete set at a time. The first item in a new set may not
// match the last item of the previous one. Drawing twice never advances time.
struct Reel {
    private var bag=[MigrationMode]()
    private var index = -1
    private(set) var current:MigrationMode = .direct
    private(set) var previous:MigrationMode?
    mutating func advance(to seconds:Double) {
        let target=Int(max(0,seconds)/4)
        while index<target {
            if bag.isEmpty {
                bag=MigrationMode.allCases.shuffled()
                if index>=0 && bag.last==current {bag.swapAt(0,bag.count-1)}
            }
            if index>=0 {previous=current}
            current=bag.removeLast();index+=1
        }
    }
}

func paintReel(_ ctx:CGContext,size:CGSize,mode:MigrationMode,previous:MigrationMode?,phase:Double,dark:Bool) {
    guard let previous,phase<0.075 else {
        paintMigration(ctx,size:size,mode:mode,phase:phase,dark:dark);return
    }
    let p=phase/0.075,fade=p*p*(3-2*p)
    func layer(_ m:MigrationMode,_ t:Double,_ opacity:Double) {
        ctx.saveGState();ctx.setAlpha(opacity);ctx.beginTransparencyLayer(auxiliaryInfo:nil)
        paintMigration(ctx,size:size,mode:m,phase:t,dark:dark)
        ctx.endTransparencyLayer();ctx.restoreGState()
    }
    layer(previous,0.99999,1-fade);layer(mode,phase,fade)
}

// Device-independent 236 x 105 artwork. The app and the movie use this same
// absolute-time path evaluator; there are no sprite frames or fixed time steps.
func paintMigration(_ ctx:CGContext, size:CGSize, mode:MigrationMode, phase:Double, dark:Bool) {
    let s=min(size.width/236,size.height/105)
    guard s>0 else {return}
    ctx.saveGState();defer{ctx.restoreGState()}
    ctx.translateBy(x:(size.width-236*s)*0.5,y:(size.height-105*s)*0.5);ctx.scaleBy(x:s,y:s)
    ctx.setLineCap(.round);ctx.setLineJoin(.round)
    let t=phase-floor(phase), pi=Double.pi
    let teal=dark ? 0x70F5DE : 0x007C7B, white=0xFFFFFF, navy=0x172540
    let space=CGColorSpaceCreateDeviceRGB()
    func color(_ n:Int,_ a:Double=1) -> CGColor {
        CGColor(red:Double(n>>16)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255,alpha:a)
    }
    func point(_ x:Double,_ y:Double)->CGPoint { CGPoint(x:x,y:y) }
    func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double,_ top:Int,_ bottom:Int?=nil,_ edge:Int?=nil) {
        let b=CGRect(x:x,y:y,width:w,height:h), path=CGPath(roundedRect:b,cornerWidth:r,cornerHeight:r,transform:nil)
        if let c=bottom,let g=CGGradient(colorsSpace:space,colors:[color(top),color(c)] as CFArray,locations:nil) {
            ctx.saveGState();ctx.addPath(path);ctx.clip();ctx.drawLinearGradient(g,start:point(x,y),end:point(x,y+h),options:[]);ctx.restoreGState()
        } else {ctx.setFillColor(color(top));ctx.addPath(path);ctx.fillPath()}
        if let edge {ctx.setStrokeColor(color(edge,0.85));ctx.setLineWidth(0.7);ctx.addPath(path);ctx.strokePath()}
    }
    func dot(_ x:Double,_ y:Double,_ r:Double,_ n:Int,_ a:Double=1) {
        ctx.setFillColor(color(n,a));ctx.fillEllipse(in:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
    }
    func stroke(_ pts:[CGPoint],_ n:Int,_ w:Double,_ a:Double=1) {
        ctx.setLineWidth(w);ctx.setStrokeColor(color(n,a));ctx.beginPath();ctx.addLines(between:pts);ctx.strokePath()
    }
    func at(_ p:CGPoint,_ scale:Double=1,_ alpha:Double=1,draw:()->Void) {
        guard scale>0 && alpha>0 else {return}
        ctx.saveGState();ctx.translateBy(x:p.x,y:p.y);ctx.scaleBy(x:scale,y:scale);ctx.setAlpha(alpha);draw();ctx.restoreGState()
    }
    func ease(_ start:Double,_ duration:Double) -> Double {
        let v=max(0,min(1,(t-start)/duration));return v*v*(3-2*v)
    }
    let arrive=ease(0.72,0.09)*(1-ease(0.91,0.09)),pulse=0.5-0.5*cos(t*pi*2)
    func tick(_ p:CGPoint,_ sc:Double=1) {
        at(p,sc) {
            dot(0,0,10,navy,0.18);dot(0,-1,9.7,white);dot(0,-1,8.3,0x009E85)
            stroke([point(-4,-1),point(-1,2),point(4.5,-4)],white,2.1)
        }
    }
    func folder(_ p:CGPoint,_ sc:Double,_ kind:Int=0,_ alpha:Double=1) {
        let palette=[(0xFFF2A4,0xFFAC30,0xAB5725),(0xD9CAFF,0x9982FF,0x5134B8),(0x92FFF4,0x1FD3C0,0x006875)][kind]
        at(p,sc,alpha) {
            rect(-15,-11.8,13.5,9,3,palette.1,palette.2)
            rect(-15,-9,30,21,3.3,palette.1,palette.2,palette.2)
            rect(-12,-7.1,24,12,2,white,0xB9D1EC)
            rect(-15,-4.5,30,15.2,3.4,palette.0,palette.1,palette.0)
            stroke([point(-10,0),point(-4.5,0)],white,1.6,0.9)
        }
    }
    func monitor(_ x:Double,_ y:Double,_ sc:Double,_ target:Bool,_ kind:Int=0) {
        at(point(x,y),sc) {
            ctx.setFillColor(color(navy,0.16));ctx.fillEllipse(in:CGRect(x:-33,y:29,width:66,height:7))
            rect(-7,18,14,14,2,0x647D98,0xEAF2FC);rect(-15,30,30,3.4,1.7,white,0x8799B7)
            rect(-32,-21,64,46,7,0x91AAC3,0x526480);rect(-32,-23,64,46,7,0xFCFFFF,0xBACCE1,white)
            rect(-29.4,-20.4,58.8,37.5,4.8,navy)
            rect(-27.8,-18.8,55.6,34.3,3.5,target ? 0x31D5C9:0x9987F4,target ? 0x006073:0x37317F)
            dot(0,20,1.4,target ? 0x009595:0x6652B0)
            if target {
                ctx.saveGState();ctx.setLineDash(phase:-t*12,lengths:[3.5,2.5]);ctx.setLineWidth(1.4);ctx.setStrokeColor(color(white,0.74*(1-arrive)))
                ctx.addPath(CGPath(roundedRect:CGRect(x:-12,y:-10,width:24,height:17),cornerWidth:3,cornerHeight:3,transform:nil));ctx.strokePath();ctx.restoreGState()
                folder(point(0,-2),0.74*arrive,kind);tick(point(25,-19),arrive)
            } else {folder(point(0,-2),0.74,kind)}
        }
    }
    func vault(_ x:Double,_ y:Double,_ source:Bool) {
        at(point(x,y)) {
            ctx.setFillColor(color(navy,0.17));ctx.fillEllipse(in:CGRect(x:-31,y:26,width:62,height:8))
            rect(-25,-22,50,51,7,0x7394B2,0x405275);rect(-25,-25,50,51,7,0xF6FEFF,0xABC6DE,white)
            rect(-21,-21,42,37,5,0x413677,0x7767D6,0xDCD6F5)
            let lift = source ? ease(0.01,0.13)*(1-ease(0.77,0.2)) : 1-arrive
            ctx.setLineWidth(3.8);ctx.setStrokeColor(color(white));ctx.beginPath()
            ctx.move(to:point(-6,-4));ctx.addLine(to:point(-6,-8-lift*4));ctx.addCurve(to:point(6,-8-lift*4),control1:point(-6,-16-lift*4),control2:point(6,-16-lift*4));ctx.addLine(to:point(6,-4-lift*4));ctx.strokePath()
            rect(-11,-4.5,22,16,4,0xFFED93,0xFFAA32,0xFFF0BE);dot(0,2.5,2.3,navy);stroke([point(0,3),point(0,6)],navy,2.2)
            rect(-16,19,19,3,1.5,0x5A7292);dot(15,20.5,1.9,0x009877)
            if !source {tick(point(22,-21),arrive)}
        }
    }
    typealias Route=(Double)->CGPoint
    func track(_ route:Route,_ tint:Int) {
        ctx.saveGState();ctx.setLineDash(phase:-t*36,lengths:[2,4]);stroke((0...40).map { route(Double($0)/40) },tint,1.7,0.66);ctx.restoreGState()
    }
    func fly(_ route:Route,_ progress:Double,_ kind:Int,_ scale:Double=1) {
        let a=min(1,progress*8,(1-progress)*8)
        guard a>0 else {return}
        for i in 1...5 {
            let p=route(max(0,progress-Double(i)*0.038))
            dot(p.x,p.y,(3.1-Double(i)*0.42)*scale,kind==1 ? 0xBEA4FF:teal,a*0.65)
        }
        let p=route(progress)
        folder(p,scale*(0.55+0.4*sin(pi*progress)),kind,a)
    }
    func arrow(_ x:Double,_ y:Double) {
        for i in 0...2 {
            let u=x+Double(i-1)*10
            stroke([point(u-2.5,y-5),point(u+2.5,y),point(u-2.5,y+5)],teal,2.9,0.57+0.37*cos(4*pi*t-Double(i)*1.5))
        }
    }
    // A very soft destination beacon and moving highlights remain phase-continuous.
    dot(193,55,35+pulse*4,teal,0.065+arrive*0.06)
    for (i,p) in [point(16,20),point(210,18),point(154,89),point(77,79)].enumerated() {
        let a=0.51+0.47*sin(2*pi*t+Double(i)*1.8),r=1.3+1.6*a
        stroke([point(p.x-r,p.y),point(p.x+r,p.y)],teal,1.3,a);stroke([point(p.x,p.y-r),point(p.x,p.y+r)],teal,1.3,a)
    }
    switch mode {
    case .direct,.backup,.restore:
        let path:Route = { u in point(43+150*u,54-132*u*(1-u)) }
        track(path,teal);arrow(118,64)
        if mode == .restore {vault(43,56,true)} else {monitor(43,56,1,false)}
        if mode == .backup {vault(193,56,false)} else {monitor(193,56,1,true)}
        fly(path,ease(0.075,0.7),0)
    case .selective:
        let path:Route = {u in point(38+155*u,53-100*u*(1-u))}
        track(path,teal)
        for i in 0..<3 {
            let y=20+Double(i)*32
            at(point(43,y)) {
                rect(-31,-13,62,26,7,dark ? 0x395264:0xFFFFFF,dark ? 0x233647:0xDBF3F3,dark ? 0x5D7F95:0x85C8C8)
                folder(point(-11,0),0.71,i==1 ? 0:1,i==1 ? 1:0.55)
                dot(16,0,7.3,teal,0.26)
                if i==1 { tick(point(16,1),0.8*(ease(0.015,0.1)*(1-ease(0.86,0.14)))) }
            }
        }
        monitor(193,56,1,true);arrow(117,64);fly(path,ease(0.15,0.63),0)
    case .merge:
        let branch:(Double)->Route = {sign in {u in point(35+78*u,52+sign*25*(1-u*u*(3-2*u)))} }
        let output:Route={u in point(113+80*u,52+2*u)}
        track(branch(-1),dark ? 0xFFCB66:0xB96700);track(branch(1),dark ? 0xC2B1FF:0x7254BC);track(output,teal)
        monitor(35,29,0.71,false);monitor(35,79,0.71,false,1);monitor(193,56,1,true,2)
        let fuse=ease(0.36,0.1)*(1-ease(0.53,0.13))
        dot(113,52,17+fuse*7,teal,0.14+fuse*0.18);dot(113,52,14.5,white);dot(113,52,13,0x008D89)
        stroke([point(107,47),point(113,52),point(119,52)],white,2.3);stroke([point(107,57),point(113,52)],white,2.3)
        fly(branch(-1),ease(0.02,0.42),0,0.75);fly(branch(1),ease(0.05,0.39),1,0.75)
        folder(point(113,52),0.8*fuse,2);fly(output,ease(0.5,0.29),2,0.87)
    }
}
