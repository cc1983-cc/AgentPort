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

// Decorative loop, independent of actual backup progress. A fixed phase renders
// the same scene without a timeline for Reduce Motion and offscreen previews.
struct Harbor: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.controlActiveState) private var activity
    private let previewPhase: Double?

    init(previewPhase: Double? = nil) { self.previewPhase = previewPhase }

    var body: some View {
        Group {
            if let phase = previewPhase { artwork(min(1, max(0, phase))) }
            else if reduced || activity == .inactive { artwork(0.44) }
            else {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { time in
                    artwork(time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private func artwork(_ phase: Double) -> some View {
        let night = scheme == .dark
        return Canvas { ctx, size in
            let scale = min(size.width / 236, size.height / 122)
            ctx.translateBy(x: (size.width - 236 * scale) / 2, y: (size.height - 122 * scale) / 2)
            ctx.scaleBy(x: scale, y: scale)
            let teal = solid(night ? 0x87FFF0 : 0x00777C)
            let navy = solid(0x242643)
            let gold = solid(0xFFBA4A)
            let metal = solid(0x95ABBF)
            let chrome = solid(0xF6FFFD)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x:x, y:y) }
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat,
                     _ top: Color, _ bottom: Color, _ rim: Color = .clear) {
                let path = Path(roundedRect:CGRect(x:x,y:y,width:w,height:h), cornerRadius:r)
                ctx.fill(path, with:.linearGradient(Gradient(colors:[top,bottom]), startPoint:point(x,y), endPoint:point(x,y+h)))
                if rim != .clear { ctx.stroke(path, with:.color(rim), lineWidth:1) }
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:2*r,height:2*r)), with:.color(color))
            }
            func line(_ points: [CGPoint], _ color: Color, _ width: CGFloat) {
                var p = Path(); p.addLines(points)
                ctx.stroke(p, with:.color(color), style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
            }
            func folder(_ center: CGPoint, _ zoom: CGFloat, _ opacity: Double) {
                let saved = ctx; defer { ctx = saved }
                ctx.opacity = opacity
                ctx.translateBy(x:center.x, y:center.y)
                ctx.scaleBy(x:zoom, y:zoom)
                box(-15,-7,30,20,4,navy.opacity(0.3),navy.opacity(0.22))
                box(-15,-12,13,9,3,gold,solid(0xF58B31))
                box(-15,-9,30,20,3,gold,solid(0xAF551D),solid(0xB86126))
                box(-12,-7,24,14,2,chrome,metal)
                box(-15,-4,30,14,3,solid(0xFFE899),gold,solid(0xFFF2BC))
                line([point(-10,0),point(-4,0)],.white.opacity(0.85),1.6)
            }
            // The packet and its wake follow exactly the same quadratic as the track.
            func route(_ t: CGFloat) -> CGPoint { point(45 + 146*t, 65 - 156*t*(1-t)) }
            var track = Path(); track.move(to:route(0)); track.addQuadCurve(to:route(1),control:point(118,-13))
            ctx.stroke(track, with:.color(teal.opacity(0.65)), style:StrokeStyle(lineWidth:2,lineCap:.round,dash:[2,5]))
            let travel = min(1, max(0, (phase - 0.10) / 0.68))
            let received = min(1, max(0, (phase - 0.73) / 0.05), max(0, (1-phase) / 0.07))
            for i in 0...2 {
                let x = CGFloat(103 + i*12)
                let pulse = max(0, 1 - abs(3*travel - Double(i) - 0.5))
                line([point(x,63),point(x+6,69),point(x,75)],teal.opacity(0.44 + 0.56*pulse),3.5)
            }
            for destination in [false,true] {
                let x: CGFloat = destination ? 191 : 45
                let signal = destination ? received : max(0,1 - abs(phase - 0.12) / 0.12)
                let glow = destination ? teal : gold
                dot(x,68,35 + 8*signal,glow.opacity(0.16*signal))
                ctx.fill(Path(ellipseIn:CGRect(x:x-31,y:96,width:62,height:8)),with:.color(navy.opacity(0.16)))
                box(x-7,84,14,15,2,navy,metal)
                box(x-14,96,28,4,2,chrome,metal)
                box(x-30,47,60,43,6,metal,navy)
                box(x-30,45,60,43,6,chrome,metal,chrome.opacity(0.8))
                box(x-27.5,48,55,34,4,navy,navy)
                let top = solid(destination ? 0x46DBC9 : 0x8E89D6)
                let base = solid(destination ? 0x006778 : 0x35336B)
                box(x-26,49.5,52,31,3,top,base)
                dot(x,85,1.3,glow)
                if destination {
                    let ring = Path(roundedRect:CGRect(x:x-11,y:57,width:22,height:16),cornerRadius:3)
                    ctx.stroke(ring,with:.color(.white.opacity(0.74*(1-received))),style:StrokeStyle(lineWidth:1.4,dash:[3,2]))
                    folder(route(1),0.65,received)
                    if received > 0 {
                        dot(x+22,51,10,chrome.opacity(received))
                        dot(x+22,51,8.5,solid(0x028879).opacity(received))
                        line([point(x+18,51),point(x+21,54),point(x+26,48)],.white.opacity(received),2.3)
                    }
                } else { folder(route(0),0.65,1) }
            }
            if travel > 0 && travel < 1 {
                let fade = min(1,travel*10,(1-travel)*10)
                for i in 1...3 {
                    let p = route(max(0,travel - 0.08 - 0.043*Double(i)))
                    dot(p.x,p.y,4.2 - Double(i)*0.8,chrome.opacity(0.85*fade))
                }
                folder(route(travel),0.65 + 0.35*sin(.pi*travel),fade)
            }
        }
    }
}
