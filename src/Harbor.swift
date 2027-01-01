import SwiftUI

// A single overhead light defines the edge on each material. The side wall is
// drawn behind the face, so the label stays sharp and the hit area never moves.
let windowSize = CGSize(width:938,height:632)
let accent = adaptive(0x006E70,0x5BE4D9)
let ink = adaptive(0x24223F,0xF3F8FA)
let muted = adaptive(0x526173,0xB3C4CE)
let stroke = adaptive(0xC1D9D9,0x435560)
let surface = adaptive(0xFAFDFC,0x222630)
let canvas = adaptive(0xE7F5F3,0x1C242D)
let pale = adaptive(0xD9F7F3,0x1D4248)
let caution = adaptive(0x984213,0xFFBC7C)
let success = adaptive(0x067459,0x68E7B5)
private let shade = adaptive(0x174E5D,0x000008)
private let cream = adaptive(0xFFF1DA,0x493428)
private func solid(_ c:Int) -> Color { adaptive(c,c) }

enum Finish { case panel, rail, card, picked, field, note, alert, teal, sun, coral, violet, blue }
private struct Enamel: View {
    @Environment(\.colorScheme) private var scheme
    let finish:Finish
    let radius:CGFloat
    let height:CGFloat
    var colors:[Color] {
        switch finish {
        case .panel: return [adaptive(0xFFFFFF,0x2B303B),surface,adaptive(0xF1F8F8,0x20252F)]
        case .rail: return [adaptive(0xF4FFFB,0x253B44),adaptive(0xCEF4EB,0x18333B),adaptive(0x8EDED5,0x105358)]
        case .card: return [adaptive(0xFFFFFF,0x383F4D),adaptive(0xF6FBFB,0x303643),adaptive(0xEDF5F5,0x2A303D)]
        case .picked: return [adaptive(0xF4FFFE,0x285059),adaptive(0xE3FAF7,0x20444B),adaptive(0xD7F6F1,0x1B393F)]
        case .field: return [adaptive(0xDBE9EB,0x10151E),adaptive(0xF0F6F7,0x19212A),adaptive(0xF8FDFC,0x1D2730)]
        case .note: return [pale,adaptive(0xEEF9F7,0x24373F)]
        case .alert: return [cream,adaptive(0xFFF8EB,0x372D2C)]
        case .teal: return [solid(0x3BE2CD),solid(0x17C9BC),solid(0x03AFA9)]
        case .sun: return [solid(0xFFEBA4),solid(0xFFCA68),solid(0xFFAA43)]
        case .coral: return [solid(0xFFB49C),solid(0xFF8878),solid(0xFB6A65)]
        case .violet: return [solid(0x8079B4),solid(0x544E83),solid(0x36335F)]
        case .blue: return [solid(0x67CFDE),solid(0x24AEC4),solid(0x218AA5)]
        }
    }
    private var wall:Color {
        switch finish {
        case .teal: return solid(0x007574)
        case .sun: return solid(0xD67A28)
        case .coral: return solid(0xBB4647)
        case .blue: return solid(0x14627D)
        case .violet: return solid(0x292449)
        case .picked,.rail: return adaptive(0x84CBC3,0x0E242E)
        case .alert: return adaptive(0xEEC596,0x241E1D)
        default: return adaptive(0xB6CFD0,0x111622)
        }
    }
    var body:some View {
        // Avoid continuous-corner overshoot on the smaller, nearly round badges.
        let shape = RoundedRectangle(cornerRadius:radius,style:radius < 17 ? .circular : .continuous)
        let inset = finish == .field
        let colorful = [.teal,.sun,.coral,.violet,.blue].contains(finish)
        let bright = scheme == .light || colorful
        let lip = finish == .picked ? adaptive(0x61CABE,0x318881) : (colorful ? wall.opacity(0.48) : stroke.opacity(0.72))
        ZStack {
            if height > 0 {
                shape.fill(LinearGradient(colors:[wall,wall.opacity(0.92),wall],startPoint:.leading,endPoint:.trailing))
                    .offset(y:height).shadow(color:shade.opacity(scheme == .light ? 0.17 : 0.38),radius:height * 1.25,x:0,y:height*0.85)
            }
            shape.fill(LinearGradient(colors:colors,startPoint:.top,endPoint:.bottom))
            shape.strokeBorder(lip,lineWidth:0.9)
            shape.inset(by:1).strokeBorder(LinearGradient(colors:inset ? [.black.opacity(0.17),.clear,.white.opacity(0.20)] : [.white.opacity(bright ? 0.89 : 0.18),.white.opacity(bright ? 0.28 : 0.04),.clear],startPoint:.top,endPoint:.bottom),lineWidth:colorful ? 1.5 : 1.1)
            if colorful {
                shape.inset(by:2).fill(LinearGradient(colors:[.white.opacity(0.27),.clear,.clear],startPoint:.topLeading,endPoint:.bottomTrailing))
            }
        }.allowsHitTesting(false)
    }
}
extension View {
    func enamel(_ finish:Finish, _ radius:CGFloat=14, _ depth:CGFloat=2) -> some View {
        background(Enamel(finish:finish,radius:radius,height:depth))
    }
    func cellPadding() -> some View { padding(.horizontal,5).padding(.top,2).padding(.bottom,8) }
    func versionTag() -> some View {
        font(.system(size:11,weight:.bold,design:.rounded)).foregroundColor(solid(0x513016)).padding(.horizontal,9).padding(.vertical,3).enamel(.sun,14,1.6)
    }
}
struct ActionStyle:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration c:Configuration) -> some View {
        let pressed = c.isPressed && enabled
        return c.label.font(.system(size:14,weight:.bold)).padding(.horizontal,22).frame(height:42)
            .foregroundColor(enabled ? solid(0x102D38) : muted)
            .enamel(enabled ? .teal : .field,17,enabled ? (pressed ? 1 : 4) : 0)
            .offset(y:pressed ? 3:0).animation(reduced ? nil : .easeOut(duration:0.09),value:pressed)
    }
}
struct SmallButton:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c:Configuration) -> some View {
        c.label.font(.system(size:12,weight:.semibold)).foregroundColor(enabled ? accent : muted)
            .padding(.horizontal,11).frame(height:28).enamel(c.isPressed ? .field : .card,11,c.isPressed ? 0:2).offset(y:c.isPressed ? 2:0)
    }
}
struct Token:View {
    let number:Int, active:Bool, done:Bool
    var size:CGFloat = 32
    var body:some View {
        ZStack {
            if done { Image(systemName:"checkmark").font(.system(size:size*0.42,weight:.heavy)) }
            else { Text("\(number)").font(.system(size:size*0.47,weight:.bold,design:.rounded)) }
        }.foregroundColor(active || done ? solid(0x29233C) : muted).frame(width:size,height:size)
            .enamel(done ? .teal : active ? .sun : .card,size/2,active ? 3 : 1.5)
    }
}
struct Tile:View {
    let icon:String
    var style:Finish = .teal
    var size:CGFloat = 35
    var body:some View {
        Image(systemName:icon).font(.system(size:size*0.49,weight:.semibold))
            .foregroundColor(style == .violet || style == .blue ? .white : solid(0x242441))
            .shadow(color:.white.opacity(0.25),radius:0.4,y:0.8)
            .frame(width:size,height:size).enamel(style,size*0.36,2.5)
    }
    static func color(_ key:String) -> Finish {
        switch key {
        case "buddy","定时任务": return .sun
        case "codex","配置": return .violet
        case "doubao","doubaoDesktop","仅另存": return .coral
        case "projects","工作区": return .blue
        default: return .teal
        }
    }
}
struct Tick:View {
    let selected:Bool
    var body:some View {
        Image(systemName:"checkmark").font(.system(size:12,weight:.heavy)).foregroundColor(selected ? solid(0x123C45) : .clear)
            .frame(width:22,height:22).enamel(selected ? .teal : .field,11,selected ? 2:0).accessibilityHidden(true)
    }
}
struct PortBackground:View {
    var body:some View {
        LinearGradient(colors:[adaptive(0x93DED5,0x174348),adaptive(0xCDEEE7,0x182A34),adaptive(0x9CCFCE,0x1B192B)],startPoint:.topLeading,endPoint:.bottomTrailing)
            .overlay(RadialGradient(colors:[.white.opacity(0.12),.clear],center:.topLeading,startRadius:0,endRadius:380)).ignoresSafeArea()
    }
}

// A small layered paper seascape for the navigation rail. No bitmap padding or
// cropped text: drawing uses a fixed illustration space and scales with the rail.
struct Harbor:View {
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        Canvas { ctx, size in
            let night = scheme == .dark
            ctx.scaleBy(x:size.width/236,y:size.height/122)
            func point(_ x:CGFloat,_ y:CGFloat)->CGPoint { CGPoint(x:x,y:y) }
            func disc(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:Color) {
                ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(color))
            }
            disc(57,76,48,solid(0xFFDD88).opacity(night ? 0.055 : 0.17))
            disc(57,76,37,solid(0xFFE2A2).opacity(night ? 0.12:0.36))
            let sun=Path(ellipseIn:CGRect(x:30,y:49,width:54,height:54))
            ctx.fill(sun,with:.linearGradient(Gradient(colors:[solid(0xFFEBA4),solid(0xFFAC55),solid(0xFF7770)]),startPoint:point(57,49),endPoint:point(57,99)))
            ctx.stroke(sun,with:.color(.white.opacity(0.65)),lineWidth:1.5)
            func wave(_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ end:CGFloat,_ top:Int,_ base:Int) {
                var p=Path();p.move(to:point(-4,y));p.addCurve(to:point(240,end),control1:point(75,a),control2:point(149,b))
                ctx.stroke(p,with:.color(.white.opacity(0.7)),lineWidth:2.5)
                p.addLine(to:point(240,126));p.addLine(to:point(-4,126));p.closeSubpath()
                ctx.fill(p,with:.linearGradient(Gradient(colors:[solid(top),solid(base)]),startPoint:point(90,min(y,end)),endPoint:point(115,124)))
            }
            wave(80,44,116,52,night ? 0x238E89:0x5DE3D0,0x09838C)
            wave(61,109,55,90,night ? 0x21777F:0x26C3B7,0x087583)
            wave(98,61,123,74,night ? 0x135361:0x009DA3,night ? 0x163848:0x006875)
            var trail=Path();trail.move(to:point(9,43));trail.addCurve(to:point(101,38),control1:point(44,2),control2:point(80,19));trail.addCurve(to:point(88,44),control1:point(124,58),control2:point(79,63));trail.addQuadCurve(to:point(162,31),control:point(91,23))
            ctx.stroke(trail,with:.color(night ? .white.opacity(0.76) : solid(0x00878A)),style:StrokeStyle(lineWidth:1.65,lineCap:.round,dash:[3,5]))
            func plane(_ pts:[CGPoint],_ fill:Int) {
                var p=Path();p.addLines(pts);p.closeSubpath();ctx.fill(p,with:.color(solid(fill)))
            }
            let tip=point(211,8)
            plane([point(168,26),tip,point(182,35)],0xFFFDF2)
            plane([point(182,35),tip,point(181,47)],0xF0A14E)
            plane([point(181,47),point(193,39),tip],0xAD553D)
            plane([point(185,34),tip,point(201,51)],0xFFD673)
            for (x,y,r) in [(27.0,14.0,4.0),(126,12,3),(148,58,5),(220,39,3),(75,104,3),(171,95,4)] {
                var p=Path();p.move(to:point(x,y-r));p.addQuadCurve(to:point(x+r,y),control:point(x,y));p.addQuadCurve(to:point(x,y+r),control:point(x,y));p.addQuadCurve(to:point(x-r,y),control:point(x,y));p.addQuadCurve(to:point(x,y-r),control:point(x,y));ctx.fill(p,with:.color(.white))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
