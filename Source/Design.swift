import SwiftUI
import AppKit

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
let rose = Color(rgb: 0xff818e)
let amber = Color(rgb: 0xffbf69)
let sky = Color(rgb: 0x75baff)
let teal = Color(rgb: 0x5ddcca)
let pink = Color(rgb: 0xf38fc4)
let panelInk = Color(rgb: 0x191b25)

struct Identity {
    let color: Color
    let symbol: String
    init(_ row: Session) {
        let name = row.title.lowercased()
        let palette: [(String, Color, String)] = [
            ("slice", teal, "square.stack.3d.up.fill"), ("qa", lilac, "flask.fill"),
            ("test", lilac, "checkmark.seal.fill"), ("index", amber, "square.3.layers.3d"),
            ("sync", sky, "arrow.triangle.2.circlepath"), ("review", pink, "checklist"),
            ("knowledge", sky, "books.vertical.fill"), ("cost", mint, "chart.xyaxis.line"),
            ("plugin", sky, "puzzlepiece.extension.fill"), ("monitor", teal, "waveform.path.ecg"),
            ("strategy", amber, "lightbulb.fill"), ("product", coral, "shippingbox.fill"),
            ("design", pink, "paintpalette.fill"), ("pipeline", lilac, "point.3.connected.trianglepath.dotted")
        ]
        let hash = row.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 65521 }
        let chosen = palette.first(where: { name.contains($0.0) }) ?? palette[hash % palette.count]
        color = chosen.1
        symbol = chosen.2
    }
}

struct ProjectGlyph: View {
    let identity: Identity
    var compact = false
    var body: some View {
        Image(systemName: identity.symbol)
            .font(.system(size: compact ? 13 : 16, weight: .medium))
            .foregroundStyle(identity.color)
            .frame(width: compact ? 27 : 35, height: compact ? 27 : 35)
            .background(LinearGradient(colors: [identity.color.opacity(0.27), identity.color.opacity(0.09)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: compact ? 8 : 10))
            .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10).stroke(identity.color.opacity(0.25)))
    }
}

struct AppMark: View {
    var body: some View {
        Image(nsImage: HQMark.image(size: 28))
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            .shadow(color: coral.opacity(0.18), radius: 7, y: 2)
    }
}

struct Dusk: View {
    // A continuous, resolution-independent skyline. The seed keeps it still across refreshes.
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            guard w > 1, h > 1 else { return }
            var seed: UInt64 = 41
            func random() -> CGFloat {
                seed = (seed &* 16807) % 2147483647
                return CGFloat(seed) / 2147483647
            }
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w*x, y: h*y) }
            func disk(_ p: CGPoint, _ r: CGFloat, _ color: Color) {
                c.fill(Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)), with: .color(color))
            }
            let full = Path(CGRect(origin: .zero, size: size))
            let colors = [0x232049, 0x554f9b, 0xad75b0, 0xfe9b86, 0xffcb97].map { Color(rgb: $0) }
            c.fill(full, with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: pt(0,0.85)))
            let sun = pt(0.765,0.455)
            c.fill(full, with: .radialGradient(Gradient(colors: [Color(rgb: 0xffde99).opacity(0.88), coral.opacity(0)]), center: sun, startRadius: 0, endRadius: h*1.1))
            for _ in 0..<Int(w*0.19) {
                let y = random()*0.50
                disk(pt(random(), y), random()*0.8+0.15, .white.opacity((1-y*1.95)*random()*0.9))
            }
            disk(sun,h*0.135,Color(rgb: 0xffedc5))
            for _ in 0..<34 {
                let x = random()*w, y = (0.31+random()*0.31)*h
                let line = CGRect(x: x, y: y, width: random()*w*0.096, height: 0.4+random()*0.8)
                c.fill(Path(ellipseIn: line), with: .color(.white.opacity(0.13)))
            }
            func ridge(_ heights: [CGFloat], _ color: UInt32, _ rough: CGFloat, _ trees: CGFloat = 0) {
                var path = Path()
                path.move(to: pt(0,1))
                for x in stride(from: CGFloat.zero, through: w+2, by: 1.5) {
                    let pos = min(x/w,0.99999)*CGFloat(heights.count-1)
                    let i = Int(pos), fract = pos-CGFloat(i)
                    let y = h*(heights[i]*(1-fract)+heights[i+1]*fract)
                        + rough*(sin(x*0.08)+0.50*sin(x*0.222)+random()-0.5)
                    path.addLine(to: CGPoint(x: x, y: y-trees*random()))
                }
                path.addLine(to: pt(1,1)); path.closeSubpath()
                c.fill(path, with: .color(Color(rgb: color)))
            }
            ridge([0.8,0.6,0.54,0.42,0.53,0.32,0.57,0.53,0.39,0.61,0.54,0.69,0.56,0.37,0.52,0.25,0.48],0x915f94,h*0.026)
            ridge([0.5,0.6,0.56,0.25,0.5,0.42,0.66,0.51,0.39,0.50,0.61,0.76,0.64,0.60,0.39,0.61,0.50],0x604987,h*0.022)
            ridge([0.61,0.78,0.63,0.72,0.51,0.72,0.51,0.78,0.53,0.72,0.86,0.72,0.76,0.64,0.58,0.42,0.4],0x383566,h*0.018,h*0.04)
            let water = Path(CGRect(x: 0, y: h*0.79, width: w, height: h*0.22))
            c.fill(water, with: .linearGradient(Gradient(colors: [Color(rgb: 0xe69495),Color(rgb: 0x494679)]), startPoint: pt(0,0.79), endPoint: pt(0,1)))
            for _ in 0..<130 {
                let y = random()*0.21+0.79
                let x = 0.765+(random()-0.5)*0.22
                c.fill(Path(CGRect(origin: pt(x,y), size: CGSize(width: 1+random()*13,height: 0.8))), with: .color(.white.opacity(random()*0.4)))
            }
            ridge([0.48,0.42,0.45,0.50,0.54,0.64,0.71,0.67,0.62,0.77,0.88,0.96,1.06,0.91,0.82,0.60,0.43],0x20203f,h*0.01,h*0.055)
            for _ in 0..<110 {
                let right = random() > 0.45
                let x = right ? 0.87+0.14*random() : 0.36+0.27*random()
                let length = (right ? (x-0.84)*4 : (0.69-x)*1.45) * (random()*0.85+0.27)
                var pine = Path()
                let center = pt(x,1.05)
                pine.move(to: center)
                for side in [-1.0,1.0] {
                    for i in 0...7 {
                        let k = CGFloat(side < 0 ? 7-i : i)/7
                        let dx = CGFloat(side)*length*h*0.15*k
                        let y = center.y-h*length*(1-k)
                        pine.addLine(to: CGPoint(x:center.x+dx*(side < 0 ? 1:0.5),y:y))
                        pine.addLine(to: CGPoint(x:center.x+dx*(side < 0 ? 0.5:1),y:y+h*0.04*length))
                    }
                }
                pine.closeSubpath()
                c.fill(pine, with: .color(Color(rgb: 0x121529)))
            }
            for i in 0..<4 {
                let p = pt(0.64 + 0.019*CGFloat(i),0.26+random()*0.12)
                var bird = Path()
                bird.move(to: CGPoint(x:p.x-4,y:p.y-1))
                bird.addQuadCurve(to: CGPoint(x:p.x,y:p.y+1), control: CGPoint(x:p.x-1,y:p.y-1))
                bird.addQuadCurve(to: CGPoint(x:p.x+4,y:p.y-1), control: CGPoint(x:p.x+1,y:p.y-1))
                c.stroke(bird, with: .color(Color(rgb: 0x412a58)), lineWidth: 1)
            }
            let shade = Gradient(stops: [.init(color: Color(rgb: 0x181a30), location: 0),
                                         .init(color: Color(rgb: 0x1d1d39).opacity(0.91), location: 0.25),
                                         .init(color: Color(rgb: 0x242144).opacity(0), location: 0.71)])
            c.fill(full, with: .linearGradient(shade,startPoint: .zero,endPoint: pt(1,0)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ChipStyle: ButtonStyle {
    var tint: Color = .white
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11).padding(.vertical, 7)
            .foregroundStyle(selected ? canvas : tint)
            .background(selected ? tint : tint.opacity(configuration.isPressed ? 0.22 : 0.095), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(selected ? 0 : 0.22)))
            .opacity(configuration.isPressed ? 0.78 : 1).contentShape(Rectangle())
    }
}

struct HostLabel: View {
    var host: String
    var count: Int? = nil
    var iconOnly = false
    var body: some View {
        HStack(spacing: 5) {
            if host == "Desktop" {
                Canvas { c, size in
                    let center = CGPoint(x:size.width/2, y:size.height/2)
                    for i in 0..<14 {
                        let a = Double(i) * Double.pi / 7.0
                        let r = i % 3 == 0 ? 6.8 : 5.9
                        var p = Path()
                        p.move(to: center)
                        p.addLine(to: CGPoint(x:center.x+cos(a)*r, y:center.y+sin(a)*r))
                        c.stroke(p, with:.color(coral), style:StrokeStyle(lineWidth:1.8,lineCap:.round))
                    }
                }.frame(width: 15,height: 15)
            } else {
                Image(systemName: host.hasPrefix("VS Code") ? "chevron.left.forwardslash.chevron.right" : "terminal").foregroundStyle(sky)
            }
            if !iconOnly { Text(host).foregroundStyle(muted) }
            if let n = count { Text(String(n)).bold() }
        }.font(.system(size: 11.5, weight: .medium))
    }
}
