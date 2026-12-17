import SwiftUI
import AppKit

// Popovers don't change the window's fitted footprint. Let short cards size
// naturally, and keep long commands or agent lists scrollable on small displays.
struct SlimInspector<Content: View>: View {
    let title: String
    let limit: CGFloat
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var measured: CGFloat = 260

    init(_ title: String, model: Controller, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.limit = min(650, max(160, (model.window?.screen?.visibleFrame.height ?? 800) - 104))
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(muted)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(muted)
                }.buttonStyle(.plain).accessibilityLabel("Close details").keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 14).frame(height: 36)
            ScrollView {
                content().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.bottom, 10)
                    .background(GeometryReader { size in
                        Color.clear.onAppear { measured = size.size.height }
                            .onChange(of: size.size.height) { _, value in measured = value }
                    })
            }.frame(height: min(ceil(measured), limit))
        }.frame(width: 404).foregroundStyle(.white).background(canvas).preferredColorScheme(.dark)
    }
}

struct SlimUsage: View {
    @ObservedObject var model: Controller
    @State private var open = false

    var body: some View {
        let usage = model.data.rows.compactMap(\.usage)
        let total = usage.map(\.all).reduce(Totals(), +)
        let active = usage.map(\.active).reduce(0,+)
        Button { open.toggle() } label: {
            HStack(spacing: 3) {
                metric("Today", usage.isEmpty ? "—" : compact(total.today), amber)
                metric("Out/min", usage.isEmpty ? "—" : compact(total.recent / 5), mint)
                metric("Agents", usage.isEmpty ? "—" : String(active), lilac)
                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).foregroundStyle(muted)
            }.padding(.horizontal,10).padding(.vertical,8).contentShape(Rectangle())
        }.buttonStyle(.plain).background(Color(rgb: 0x202134)).overlay(alignment: .bottom) { Divider() }
        .help("Today’s output, recent output rate and active agents. Click for account limits and estimates.")
        .popover(isPresented: $open, arrowEdge: .leading) {
            SlimInspector("Usage & limits", model: model) { UsageBar(model: model, showDetails: true) }
        }
    }

    func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading,spacing: 2) {
            Text(label).font(.system(size:10,weight:.medium)).foregroundStyle(color)
            Text(value).font(.system(size:13,weight:.bold,design:.rounded)).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct SlimSession: View {
    @ObservedObject var model: Controller
    let row: Session
    let tint: Color
    @State private var open = false
    @State private var tab = 0
    @State private var hover = false
    var theme: Identity { Identity(row) }
    var accent: Color { row.state == "attention" ? rose : theme.color }
    var reviewed: Bool { model.reviewed[row.id] == row.time }

    func inspect(_ page: Int) {
        tab = page
        open = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { inspect(0) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: theme.symbol).font(.system(size:12,weight:.semibold)).foregroundStyle(theme.color)
                            .frame(width: 21,height: 21).background(theme.color.opacity(0.15), in: RoundedRectangle(cornerRadius:6))
                        Text(verbatim: row.title).font(.system(size:12.5, weight:.semibold))
                            .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,minHeight:21,alignment:.leading)
                    }
                    if !row.summary.isEmpty {
                        Text(verbatim: row.summary).font(.system(size:11.5))
                            .lineLimit(row.state == "idle" ? 1 : 2).foregroundStyle(Color(rgb:0xc6c9d8))
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(row.title + "\n" + row.summary)
            HStack(spacing: 6) {
                Button { inspect(2) } label: {
                    HStack(spacing:4) {
                        HostLabel(host: row.sourceLabel, iconOnly:true)
                        TimelineView(.periodic(from:.now,by:10)) { _ in
                            Text(age(row.time)).monospacedDigit().foregroundStyle(muted).lineLimit(1)
                        }
                        if row.state == "running" && !row.bars.isEmpty {
                            Activity(bars:row.bars,tint:accent,running:true).frame(maxWidth:52).frame(height:12)
                        }
                    }.contentShape(Rectangle())
                }.help(row.sourceLabel + " · Show recent activity")
                Spacer(minLength: 0)
                if let usage = row.usage {
                    if !usage.alert.isEmpty {
                        Button { inspect(0) } label: { Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(amber) }
                            .help(usage.alert)
                    }
                    if !usage.agents.isEmpty {
                        Button { inspect(1) } label: {
                            HStack(spacing:3) {
                                Image(systemName:"person.2.fill")
                                Text(String(usage.agents.count)).monospacedDigit()
                            }.foregroundStyle(lilac).padding(.horizontal,5).frame(height:18)
                             .background(lilac.opacity(0.13),in:Capsule())
                        }.help("\(usage.active) active · \(usage.agents.count) agents")
                    }
                }
                if row.state == "review" {
                    Button { model.mark(row) } label: {
                        Image(systemName: reviewed ? "arrow.uturn.backward.circle" : "checkmark.circle")
                            .font(.system(size:14)).foregroundStyle(reviewed ? muted : mint).frame(width:18,height:20)
                    }.help(reviewed ? "Return to review" : "Mark reviewed")
                }
                if row.destination != nil {
                    Button { model.openHost(row) } label: {
                        if row.state == "attention" {
                            HStack(spacing:3) {
                                Text("Open")
                                Image(systemName:"arrow.up.right")
                            }.foregroundStyle(accent).font(.system(size:11,weight:.bold)).frame(minHeight:20)
                        } else {
                            Image(systemName: "arrow.up.right").font(.system(size:12, weight:.bold))
                                .foregroundStyle(accent).frame(width:18,height:20)
                        }
                    }.help("Open \(row.title) in \(row.appName)")
                }
            }.buttonStyle(.plain).font(.system(size:10.5,weight:.medium)).frame(minHeight:18)
        }
        .padding(9)
        .background(SlimSurface(tint: accent, highlighted: hover || open || row.state == "attention"))
        .overlay { if row.state == "attention" { AttentionPulse() } }
        .onHover { hover = $0 }
        .popover(isPresented: $open, arrowEdge: .leading) {
            SlimInspector("Session details", model: model) {
                if let current = model.data.visible.first(where: { $0.id == row.id }) {
                    SessionCard(model: model, row: current, tint: tint, inspectionTab: tab)
                }
            }
        }
    }
}

struct AttentionPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    static func strength(_ t: TimeInterval) -> Double {
        0.5 + 0.5 * cos(t * 2 * .pi / 1.8)
    }
    var body: some View {
        Group {
            if reduce { border }
            else {
                TimelineView(.animation(minimumInterval: 1.0/12.0)) { frame in
                    #if PREVIEW
                    border // Capture the peak of the pulse in still images.
                    #else
                    // Only the fade changes: redrawing the glow itself for each frame cost 3% of a core.
                    border.opacity(0.2 + 0.8 * Self.strength(frame.date.timeIntervalSinceReferenceDate))
                    #endif
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    var border: some View {
        let red = Color(rgb:0xff4e65)
        return RoundedRectangle(cornerRadius:11,style:.continuous)
            .strokeBorder(red,lineWidth:2.25)
            .shadow(color:red.opacity(0.68),radius:4)
            .padding(12).drawingGroup().padding(-12) // room for the glow
    }
}

struct SlimSurface: View {
    let tint: Color
    let highlighted: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        shape.fill(LinearGradient(colors:[tint.opacity(highlighted ? 0.21 : 0.12), surface, panelInk],
                                  startPoint:.topLeading,endPoint:.bottomTrailing))
            .background(shape.fill(panelInk))
            .overlay(shape.stroke(tint.opacity(highlighted ? 0.68 : 0.3),lineWidth:1))
    }
}

struct SlimRequest: View {
    @ObservedObject var model: Controller
    let request: Request
    @State private var open = false
    var body: some View {
        let row = model.data.rows.first { $0.id == request.session }
        let question = request.questions.first
        let tint = question == nil ? rose : amber
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: question == nil ? "shield.lefthalf.filled" : "bubble.left.fill")
                    Text(request.handoff ? "HUD" : question == nil ? request.tool : "Question").lineLimit(1)
                    Spacer(minLength: 0)
                    if let time = model.arrivals[request.id] {
                        TimelineView(.periodic(from:.now,by:5)) { _ in
                            Text(age(time.timeIntervalSince1970)).foregroundStyle(muted).monospacedDigit()
                        }
                    }
                }.foregroundStyle(tint).font(.system(size:11,weight:.semibold))
                Text(verbatim:row?.title ?? request.folder).font(.system(size:12.5,weight:.semibold)).lineLimit(2)
                if !request.handoff {
                    Text(verbatim:question?.question ?? request.detail).font(.system(size:11.5,design:question == nil ? .monospaced : .default))
                        .lineLimit(2).foregroundStyle(.white.opacity(0.83))
                }
                HStack {
                    Image(systemName:"chevron.left").font(.system(size:9,weight:.bold))
                    Text(request.handoff ? "Review in HUD" : question == nil ? "Review request" : "Answer")
                }.font(.system(size:11.5, weight:.semibold)).frame(maxWidth:.infinity,minHeight:25)
                 .foregroundStyle(canvas).background(tint,in:RoundedRectangle(cornerRadius:7))
            }.multilineTextAlignment(.leading).padding(9).contentShape(Rectangle())
        }.buttonStyle(.plain).background(SlimSurface(tint:tint,highlighted:true))
        .overlay { if !model.sent.contains(request.id) { AttentionPulse() } }
        .disabled(model.sent.contains(request.id))
        .popover(isPresented:$open, arrowEdge:.leading) {
            SlimInspector("Needs you", model:model) {
                if model.data.prompts.contains(request) {
                    RequestCard(model:model,request:request).id(request.id)
                }
            }
        }
    }
}

struct FitAppsButton: View {
    @ObservedObject var model: Controller
    var body: some View {
        Button(action: model.fitNow) {
            HStack(spacing: 4) {
                Image(systemName:model.trusted ? "rectangle.split.2x1" : "lock.open")
                    .font(.system(size:10,weight:.semibold))
                Text("Fit Apps").font(.system(size:11.5,weight:.semibold))
            }.fixedSize().padding(.horizontal,7).frame(height:25)
             .foregroundStyle(mint).background(mint.opacity(0.12),in:RoundedRectangle(cornerRadius:7))
             .overlay(RoundedRectangle(cornerRadius:7).stroke(mint.opacity(0.3)))
        }.buttonStyle(.borderless).help(model.fitButtonHelp).accessibilityLabel("Fit Apps")
    }
}

struct SlimFooter: View {
    @ObservedObject var model: Controller
    let idle: Int
    var body: some View {
        VStack(spacing: 6) {
            if !model.feedback.isEmpty {
                Text(model.feedback).font(.caption).foregroundStyle(mint).lineLimit(2)
            }
            HStack(spacing:4) {
                Button { model.showIdle.toggle() } label: {
                    HStack(spacing:4) {
                        Image(systemName:model.showIdle ? "chevron.up" : "moon")
                        Text("Idle · \(idle)")
                    }
                }.help(model.showIdle ? "Hide idle sessions" : "Show idle sessions")
                Spacer(minLength:2)
                FitAppsButton(model:model)
                Spacer(minLength:2)
                Button(action:model.hide) { Image(systemName:"eye.slash").frame(width:21,height:25) }
                    .help("Hide HQ").accessibilityLabel("Hide HQ")
            }.lineLimit(1).minimumScaleFactor(0.85).font(.system(size:11.5,weight:.medium))
             .foregroundStyle(muted).buttonStyle(.plain)
        }.padding(.horizontal,9).padding(.vertical,7).background(Color(rgb:0x171822))
         .overlay(alignment:.top) { Divider() }
    }
}
