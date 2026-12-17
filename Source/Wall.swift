import SwiftUI
import AppKit

struct Dashboard: View {
    @ObservedObject var model: Controller
    @Environment(\.accessibilityReduceMotion) var reduce
    var small: Bool { model.pinned }
    var slim: Bool { model.isSlim }
    var rows: [Session] { model.data.visible.sorted { $0.time > $1.time } }
    func members(_ key: String) -> [Session] { rows.filter { model.category($0) == key } }
    var body: some View {
        VStack(spacing: 0) {
            titlebar
            if !small { banner }
            if !model.data.rows.isEmpty {
                if slim { SlimUsage(model:model) } else { UsageBar(model:model) }
            }
            if model.data.online && !model.data.installed {
                Button { model.configure("enable") } label: {
                    Label(slim ? "Connect approvals" : "Connect Claude approvals…",systemImage:"bolt.shield.fill")
                }.buttonStyle(ChipStyle(tint:amber)).padding(.top,8)
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: slim ? 11 : small ? 14 : 20) {
                        if model.data.count > 0 {
                            VStack(alignment: .leading, spacing: 10) {
                                heading("Needs you", model.data.count, rose, "Waiting for input")
                                CardGrid(columns: small ? .fixed(1) : .atLeast(model.data.count == 1 ? 545 : 390), columnGap: 14, rowGap: 10) {
                                    ForEach(model.data.prompts) { p in
                                        if slim { SlimRequest(model: model, request: p).id(p.id) }
                                        else { RequestCard(model: model, request: p).id(p.id) }
                                    }
                                    ForEach(members("attention")) { row in
                                        tile(row, rose)
                                    }
                                }
                            }.id("attention")
                        }
                        group("Running", "running", mint, "Observed tool calls · last 5 min")
                        group(slim ? "Review" : "Ready for review", "review", lilac, "Completed in the last hour")
                        group("Status unavailable", "unknown", amber, "")
                        if model.showIdle || model.filter == "idle" { group("Idle", "idle", sky, "Last assistant update") }
                        if model.data.count == 0 && rows.isEmpty {
                            blank(model.data.online ? "No active local sessions" : model.status,
                                  model.data.online ? "Open a local Claude Code session in Desktop or VS Code." : "Waiting for the local session feed.")
                        } else if model.data.count == 0 && members("idle").count == rows.count && !model.showIdle && model.filter != "idle" {
                            blank("All quiet", "No session is waiting for you.")
                        }
                    }
                    .padding(slim ? 8 : small ? 12 : 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.data.prompts.map(\.id)) { old, new in
                    if !Set(new).isSubset(of: old) && Set(old).isDisjoint(with: new) {
                        reader.scrollTo("attention", anchor: .top)
                    }
                }
                .onChange(of: model.data.attentionKeys) { old, new in
                    if !new.isSubset(of:old) && model.data.prompts.isEmpty {
                        reader.scrollTo("attention", anchor:.top)
                    }
                }
                .onChange(of: model.filter) { _, value in
                    let anchor = model.data.count > 0 ? "attention" : value
                    reader.scrollTo(anchor, anchor: .top)
                }
            }
            if slim { SlimFooter(model: model, idle: members("idle").count) } else { footer }
        }
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(rgb: 0x19192a),canvas,Color(rgb: 0x111219)], startPoint: .topLeading,endPoint: .bottomTrailing))
    }
    var titlebar: some View {
        HStack(spacing: slim ? 6 : small ? 8 : 12) {
            AppMark()
            Text(small ? "HQ" : "Claude Code HQ").font(.system(size: 15, weight: .bold))
            if small && !slim {
                Image(systemName: "lock.fill").font(.system(size: 11)).help("Locked to the right edge")
            }
            Spacer(minLength: 2)
            if !small {
                ForEach(["VS Code", "Desktop", "Terminal"], id: \.self) { host in
                    let count = model.data.rows.filter { $0.host == host }.count
                    if count > 0 { HostLabel(host: host, count: count) }
                }
            }
            if small {
                Button(action: model.toggleSlim) {
                    HStack(spacing: 4) {
                        Image(systemName: slim ? "chevron.left.2" : "chevron.right.2")
                        Text(slim ? "Widen" : "Slim")
                    }.font(.system(size: 11.5, weight: .semibold))
                     .padding(.horizontal, 9).frame(height: 28)
                     .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                     .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25)))
                }.buttonStyle(.plain).keyboardShortcut("s", modifiers: [.command,.shift])
                 .help(slim ? "Restore your regular sidebar width" : "Fold to 204 points")
            }
            if !slim {
                Button(action: small ? model.expand : model.fold) {
                    Label(small ? "Expand" : "Fold to side", systemImage: small ? "arrow.up.left.and.arrow.down.right" : "sidebar.right")
                }.buttonStyle(ChipStyle(selected: true)).keyboardShortcut("e", modifiers: .command)
            }
            Menu {
                if small {
                    if slim { Button("Expand to session wall", action: model.expand).keyboardShortcut("e", modifiers: .command) }
                    Menu("Sidebar width") {
                        Button { if !slim { model.toggleSlim() } } label: {
                            if slim { Label("Slim · 204 pt", systemImage: "checkmark") } else { Text("Slim · 204 pt") }
                        }
                        Divider()
                        ForEach([360,408,480,560], id: \.self) { w in
                            Button { model.resizeSidebar(Double(w)) } label: {
                                if !slim && Int(model.sidebarWidth) == w { Label("\(w) pt", systemImage: "checkmark") }
                                else { Text("\(w) pt") }
                            }
                        }
                    }
                    if model.trusted {
                        Toggle("Fit other apps beside HQ", isOn: Binding(get: { model.fitEnabled }, set: model.setFitting))
                    } else {
                        Button("Allow window fitting…") { model.setFitting(true) }
                        Button("Repair Fit apps…", action: model.repairFitting)
                    }
                    Divider()
                }
                Button("Hide to menu bar", action: model.hide)
                Button(model.quiet ? "Enable request sound" : "Mute request sound") {
                    model.quiet.toggle()
                    UserDefaults.standard.set(model.quiet, forKey: "quiet")
                }
                if !model.expanded.isEmpty { Button("Collapse all cards") { model.expanded.removeAll() } }
                Divider()
                Button(model.data.installed ? "Disconnect Claude approvals…" : "Connect Claude approvals…"){ model.configure(model.data.installed ? "restore":"enable") }
                Button(model.data.meterEnabled == true ? "Disconnect usage limits…" : "Connect usage limits…"){ model.configure(model.data.meterEnabled == true ? "meter-off":"meter-on") }
                Text(model.status)
                Toggle("Start at login and keep running", isOn: Binding(get: { model.keepRunning }, set: model.changeLogin))
                Button(model.keepRunning ? "Restart Claude Code HQ" : "Quit Claude Code HQ", action: model.quit)
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.leading, slim ? 9 : small ? 12 : 82).padding(.trailing, slim ? 8 : small ? 12 : 16).frame(height: slim ? 58 : small ? 75 : 55)
        .background {
            if small { Dusk().overlay(Color.black.opacity(0.15)) }
            else { Color(rgb: 0x1a1b26) }
        }.overlay(alignment: .bottom) { Divider() }
    }
    var banner: some View {
        HStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Session wall").font(.system(size: 27, weight: .bold)).tracking(-0.8)
                    HStack(spacing: 5) {
                        Circle().fill(model.data.online ? mint : amber).frame(width: 6, height: 6)
                        Text(model.data.online ? "Live" : "Offline").font(.system(size: 11, weight: .semibold))
                    }.padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.28), in: Capsule())
                }
                HStack(spacing: 7) {
                    filterButton("all", "All", model.data.rows.count, .white)
                    if !members("running").isEmpty { filterButton("running", "Running", members("running").count, mint) }
                    if !members("review").isEmpty { filterButton("review", "Review", members("review").count, lilac) }
                    if !members("idle").isEmpty { filterButton("idle", "Idle", members("idle").count, sky) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 23).frame(height: 117).background(Dusk())
        .overlay(alignment:.bottom) { Divider() }
    }
    func filterButton(_ key: String,_ name: String,_ n: Int,_ tint: Color) -> some View {
        Button {
            withAnimation(reduce ? nil : .easeInOut(duration: 0.2)) { model.changeFilter(key) }
        } label: {
            HStack(spacing: 5) {
                Text(name)
                Text(String(n)).monospacedDigit().opacity(0.84)
            }
        }.buttonStyle(ChipStyle(tint: tint, selected: model.filter == key))
    }
    var footer: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(reduce ? nil : .easeInOut(duration: 0.2)) {
                    if model.filter != "all" { model.filter = "all"; model.showIdle = true }
                    else { model.showIdle.toggle() }
                }
            } label: {
                let show = model.showIdle && model.filter == "all"
                Label((show ? "Hide idle" : "Show idle") + " · \(members("idle").count)", systemImage: show ? "chevron.up" : "moon")
            }.buttonStyle(.plain)
            Spacer(minLength: 2)
            if small {
                FitAppsButton(model:model)
                Spacer(minLength: 2)
                if !model.feedback.isEmpty { Text(model.feedback).foregroundStyle(mint).lineLimit(2) }
                else { Button("Hide HQ", action: model.hide).buttonStyle(.plain) }
            } else if !model.feedback.isEmpty {
                Text(model.feedback).foregroundStyle(mint).lineLimit(2)
            } else {
                Circle().fill(model.data.online ? mint : amber).frame(width: 6, height: 6)
                Text(model.status)
                Text("·")
                Text("\(model.data.rows.count) sessions on this Mac")
            }
        }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(muted).padding(.horizontal, 16)
            .frame(height: 38).background(Color(rgb: 0x171822)).overlay(alignment: .top) { Divider() }
    }
    func heading(_ title: String, _ count: Int, _ color: Color, _ hint: String) -> some View {
        HStack(spacing: 9) {
            Circle().fill(color).frame(width: 8,height: 8).shadow(color: color.opacity(0.6), radius: 5)
            Text(title).font(.system(size: small ? 13 : 15, weight: .semibold))
            Text(String(count)).font(.system(size: 11, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(color).background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
            Spacer()
            if !small { Text(hint).foregroundStyle(muted).font(.caption) }
        }
    }
    @ViewBuilder func group(_ title: String,_ key: String,_ color: Color,_ hint: String) -> some View {
        let items = members(key)
        if !items.isEmpty && (model.filter == "all" || model.filter == key) {
            VStack(alignment: .leading, spacing: small ? 7 : 11) {
                heading(title, items.count, color, hint)
                CardGrid(columns: columns(items.count), columnGap: 13, rowGap: small ? 7 : 13) {
                    ForEach(items) { row in tile(row, color) }
                }
            }.id(key)
        }
    }
    @ViewBuilder func tile(_ row: Session, _ color: Color) -> some View {
        if slim { SlimSession(model: model, row: row, tint: color) }
        else { SessionCard(model: model, row: row, tint: color) }
    }
    func columns(_ count: Int) -> CardGrid.Columns {
        small || count <= 2 ? .fixed(small ? 1 : count) : .atLeast(291)
    }
    func blank(_ title: String, _ explain: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(coral)
            Text(title).font(.title2.bold())
            Text(explain).foregroundStyle(muted)
        }.frame(maxWidth: .infinity).padding(.vertical, 45)
    }
}

struct SessionCard: View {
    @ObservedObject var model: Controller
    let row: Session
    let tint: Color
    var inspectionTab: Int? = nil
    @State private var inspectionOpen = true
    @State private var hover = false
    #if PREVIEW
    @State private var tab = Render.agentPreview ? 1:0
    #else
    @State private var tab = 0
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduce
    var small: Bool { model.pinned }
    var expanded: Bool { inspectionTab == nil ? model.expanded.contains(row.id) : inspectionOpen }
    var theme: Identity { Identity(row) }
    var seen: Bool { model.reviewed[row.id] == row.time }
    var running: Bool { row.state == "running" }
    func toggle() {
        withAnimation(reduce ? nil : .easeInOut(duration: 0.19)) {
            if inspectionTab != nil { inspectionOpen.toggle() }
            else if expanded { model.expanded.remove(row.id) } else { model.expanded.insert(row.id) }
        }
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: small ? 12 : 15, style: .continuous)
        VStack(alignment: .leading, spacing: small ? 8 : 11) {
            if let reminder=row.reminder {
                HStack(spacing:6) {
                    Label(reminder=="Run in Claude" ? "Manual command" : "Input requested", systemImage:reminder=="Run in Claude" ? "terminal.fill" : "hand.raised.fill")
                        .foregroundStyle(rose).font(.system(size:12,weight:.semibold))
                    Spacer()
                    Button("Dismiss") { model.dismissReminder(row) }.buttonStyle(.plain)
                        .font(.caption).foregroundStyle(muted)
                        .help("Hide this reminder in HQ only. Nothing is sent to Claude.")
                }
            }
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: small ? 7 : 10) {
                    HStack(alignment: .center, spacing: 9) {
                        ProjectGlyph(identity: theme, compact: small)
                        Text(verbatim: row.title).font(.system(size: small ? 13 : 14.5, weight: .semibold))
                            .lineLimit(expanded ? nil : 2).fixedSize(horizontal:false, vertical:true)
                            .frame(maxWidth:.infinity, alignment: .leading)
                        TimelineView(.periodic(from: .now, by: 10)) { _ in
                            Text(age(row.time)).foregroundStyle(muted).font(.system(size: 11.5).monospacedDigit())
                        }
                        Image(systemName: "chevron.down").font(.system(size: 10,weight: .bold))
                            .rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(hover || expanded ? theme.color : muted)
                    }.frame(minHeight: small ? 27 : 36, alignment: .leading)
                    if expanded {
                        Text(verbatim: row.summary).font(.system(size: 13)).lineSpacing(2).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false,vertical: true)
                    } else {
                        Text(verbatim: row.summary).font(.system(size: small ? 12 : 13)).lineSpacing(2)
                            .foregroundStyle(Color(rgb: 0xc3c6d5)).lineLimit(small ? 2 : 3, reservesSpace: !small)
                            .fixedSize(horizontal: false, vertical: true).help(row.summary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(expanded ? "Collapse session" : "Show recent steps and full summary")
            if let u=row.usage {
                UsageLine(u:u) { target in
                    if inspectionTab != nil { inspectionOpen = !expanded || tab != target; tab = target }
                    else if expanded && tab==target {model.expanded.remove(row.id)}
                    else {tab=target;model.expanded.insert(row.id)}
                }
                if expanded {
                    Picker("Session details",selection:$tab) {
                        Text("Usage").tag(0)
                        if !u.agents.isEmpty {Text("Agents · "+String(u.agents.count)).tag(1)}
                        Text("Activity").tag(2)
                    }.pickerStyle(.segmented).labelsHidden()
                    if tab==1 && !u.agents.isEmpty {AgentList(u:u)}
                    else if tab==2 {
                        history
                        ForEach(u.top,id:\.name){ tool in
                            HStack {Text(verbatim:tool.name).lineLimit(1);Spacer();Text(tool.count.formatted()).monospacedDigit()}.font(.caption).foregroundStyle(muted)
                        }
                    } else {UsageDetail(u:u)}
                }
            } else if expanded { history }

            HStack(spacing: 8) {
                HostLabel(host: row.sourceLabel)
                if row.reminder != nil {
                    Spacer(minLength: 0)
                } else if !row.bars.isEmpty {
                    Spacer(minLength: 0)
                    Activity(bars: row.bars, tint: theme.color, running: running)
                        .frame(maxWidth: 196).frame(height: small ? 15 : 20)
                } else {
                    Text(verbatim: row.folder).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(muted)
                    Spacer(minLength: 0)
                }
                if row.state == "review" {
                    Button {
                        withAnimation(reduce ? nil : .easeInOut(duration: 0.2)) { model.mark(row) }
                    } label: {
                        Image(systemName: seen ? "arrow.uturn.backward.circle" : "checkmark.circle")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(seen ? muted : mint)
                    }.buttonStyle(.plain).help(seen ? "Return to review" : "Mark reviewed and move to idle")
                    .accessibilityLabel(seen ? "Return to review" : "Mark reviewed")
                }
                if row.reminder != nil && row.destination != nil {
                    Button { model.openHost(row) } label: {
                        Label("Open in "+row.appName, systemImage:"arrow.up.right")
                    }.buttonStyle(ChipStyle(tint:rose, selected:true))
                     .help("Open the request in "+row.title)
                } else if row.destination != nil {
                    Button { model.openHost(row) } label: {
                        if row.state == "attention" { Text("Open session ↗").font(.caption.bold()) }
                        else { Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)) }
                    }.buttonStyle(.plain).foregroundStyle(theme.color)
                        .help("Open \(row.title) in \(row.appName)").accessibilityLabel("Open \(row.title) in \(row.appName)")
                }
            }
        }
        .padding(small ? 11 : 15)
        .onAppear { if let inspectionTab { tab = inspectionTab } }
        .background {
            shape.fill(LinearGradient(colors: [theme.color.opacity(hover ? 0.23 : 0.14), surface, panelInk], startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(shape.fill(panelInk))
        }
        .overlay(shape.stroke((row.state == "attention" ? rose : theme.color).opacity(hover || expanded || row.state == "attention" ? 0.66 : 0.24), lineWidth: 1))
        .shadow(color: theme.color.opacity(hover ? 0.12 : 0), radius: 9,y: 2)
        .offset(y: hover && !reduce ? -1 : 0)
        .onHover { inCard in withAnimation(reduce ? nil : .easeOut(duration: 0.14)) { hover = inCard } }
    }
    var history: some View {
        VStack(alignment:.leading,spacing: 8) {
            Divider()
            Label(row.folder, systemImage: "folder").font(.system(size: 11.5,weight:.medium))
            ForEach(row.recent.indices,id:\.self) { idx in
                let item = row.recent[idx]
                HStack(spacing: 7) {
                    Circle().fill(theme.color).frame(width: 5,height: 5)
                    Text(verbatim: item.label).lineLimit(2)
                    Spacer()
                    Text(age(item.time)).monospacedDigit()
                }.font(.system(size: 11.5))
            }
            if !row.bars.isEmpty {
                Text(running ? "Activity · last 5 min" : "Activity · last hour").font(.caption)
            }
            Divider()
        }.foregroundStyle(muted)
    }
}

struct Activity: View {
    let bars: [Int]
    let tint: Color
    let running: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: running ? 10 : 60)) { ctx in
            let now = Int(ctx.date.timeIntervalSince1970)
            let seconds = running ? 300 : 3600
            let groups = 30
            let step = seconds/groups
            let bins = (0..<groups).map { i -> Int in
                let start = now - seconds + i*step
                return bars.filter { $0 > start && $0 <= start+step }.count
            }
            let peak = max(bins.max() ?? 0,1)
            Canvas { c, size in
                let slot = size.width/CGFloat(groups)
                for (i,n) in bins.enumerated() {
                    let power = sqrt(CGFloat(n)/CGFloat(peak))
                    let h = 2 + (size.height-2)*power
                    let box = CGRect(x: CGFloat(i)*slot, y: size.height-h, width: max(1, min(5,slot-1.5)), height: h)
                    c.fill(Path(roundedRect: box, cornerRadius: 1.5),with: .color(tint.opacity(n == 0 ? 0.24 : 0.55+0.45*power)))
                }
            }.help("\(bins.reduce(0,+)) observed tool calls · \(running ? "last 5 minutes" : "last hour")")
        }
    }
}

struct QuestionForm: View {
    let q: Question
    @Binding var answer: Answer

    func choose(_ i: Int) {
        if q.multiSelect {
            if answer.selected.contains(i) { answer.selected.removeAll { $0 == i } }
            else { answer.selected = (answer.selected + [i]).sorted() }
        } else { answer = Answer(selected: [i]) }
    }
    func symbol(_ selected: Bool) -> String {
        if q.multiSelect { return selected ? "checkmark.square.fill" : "square" }
        return selected ? "largecircle.fill.circle" : "circle"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !q.header.isEmpty || q.multiSelect {
                HStack {
                    Text(verbatim: q.header).fontWeight(.semibold)
                    if q.multiSelect { Spacer(); Text("Select all that apply") }
                }.font(.caption).foregroundStyle(amber)
            }
            Text(verbatim: q.question).font(.system(size: 13.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if q.caution {
                Label("Check this action before sending", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.bold()).foregroundStyle(amber)
            }
            if let command = q.command, !command.isEmpty {
                Text(verbatim: command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 6))
            }
            ForEach(q.options.indices, id: \.self) { i in
                let option = q.options[i]
                let on = answer.selected.contains(i)
                Button { choose(i) } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: symbol(on)).foregroundStyle(on ? amber : muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: option.label).font(.system(size: 12.5, weight: .semibold))
                            if !option.description.isEmpty {
                                Text(verbatim: option.description).font(.system(size: 12)).foregroundStyle(muted)
                            }
                        }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.padding(10).contentShape(Rectangle())
                        .background(on ? amber.opacity(0.13) : canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? amber : stroke))
                }.buttonStyle(.plain).accessibilityValue(on ? "Selected" : "Unselected")
            }
            Button {
                if !q.multiSelect { answer.selected = [] }
                answer.other = answer.other == nil ? "" : nil
            } label: {
                Label("Other…", systemImage: symbol(answer.other != nil))
            }.buttonStyle(.plain).foregroundStyle(answer.other == nil ? muted : amber).font(.system(size: 12, weight: .medium))
            if let text = answer.other {
                TextField("Your answer", text: Binding(get: { answer.other ?? "" }, set: { answer.other = $0 }), axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.roundedBorder)
                if text.unicodeScalars.count > 2000 { Text("Limit your answer to 2,000 characters.").foregroundStyle(rose).font(.caption) }
            }
        }
    }
}

struct RequestCard: View {
    @ObservedObject var model: Controller
    let request: Request
    @State private var lit = false
    private var draft: [Int:Answer] { model.answerDrafts[request.id] ?? [:] }
    @State private var confirming = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var answers: [Answer] { request.questions.indices.map { draft[$0] ?? Answer() } }
    var ready: Bool { zip(answers,request.questions).allSatisfy { $0.valid(for: $1) } }
    var caution: Bool { request.questions.contains { $0.caution } }
    var permission: Bool { request.questions.isEmpty }
    var tint: Color { permission ? rose : amber }
    var body: some View {
        let row = model.data.rows.first { $0.id == request.session }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(permission ? (request.handoff ? "Review in HUD" : "Permission · " + request.tool) : "Question",
                      systemImage: permission ? "shield.lefthalf.filled" : "bubble.left.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                Spacer()
                if let arrived = model.arrivals[request.id] {
                    TimelineView(.periodic(from: .now, by: 5)) { _ in
                        Label(age(arrived.timeIntervalSince1970), systemImage: "clock").font(.caption.monospacedDigit()).foregroundStyle(muted)
                    }
                }
            }
            HStack(spacing: 9) {
                if let row { ProjectGlyph(identity: Identity(row), compact: true) }
                Text(verbatim: row?.title ?? request.folder).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal:false, vertical:true)
                Spacer(minLength: 0)
                if let row, row.destination != nil {
                    Button { model.openHost(row) } label: { Image(systemName:"arrow.up.right") }
                        .buttonStyle(.plain).foregroundStyle(tint).help("Open \(row.title) in \(row.appName)")
                }
            }
            HStack {
                Text(verbatim: request.folder + "  ·  " + request.session.prefix(8)).font(.caption.monospaced()).foregroundStyle(muted)
                if let row { Spacer(); HostLabel(host: row.sourceLabel) }
            }
            if permission {
                Text(verbatim: request.detail).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(canvas, in: RoundedRectangle(cornerRadius: 8))
            } else {
                ForEach(request.questions.indices, id: \.self) { i in
                    Divider()
                    QuestionForm(q: request.questions[i], answer: Binding(get: { draft[i] ?? Answer() },
                                  set: { model.answerDrafts[request.id, default: [:]][i] = $0; confirming = false }))
                }
                if confirming {
                    VStack(alignment:.leading, spacing:5) {
                        Text("You’re about to send").font(.caption.bold()).foregroundStyle(amber)
                        ForEach(request.questions.indices, id: \.self) { i in
                            let answer = answers[i]
                            let labels = answer.selected.map { request.questions[i].options[$0].label }
                            Text(verbatim: (labels + [answer.other].compactMap { $0 }).joined(separator: ", "))
                                .fixedSize(horizontal:false, vertical:true).font(.callout)
                        }
                    }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(canvas,in:RoundedRectangle(cornerRadius:8))
                }
            }
            actions
        }
        .disabled(model.sent.contains(request.id))
        .padding(14).background(LinearGradient(colors: [tint.opacity(0.16), surface], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(lit ? 0.96 : 0.48), lineWidth: lit ? 2 : 1))
        .onAppear {
            if !reduce { withAnimation(.easeInOut(duration: 0.65).repeatCount(4, autoreverses: true)) { lit = true } }
        }
    }
    var discard: some View {
        Button("Discard") { model.decide(request, "discard") }.buttonStyle(.plain).foregroundStyle(muted).font(.caption)
            .help("Take this off HQ only. Nothing is sent to Claude.")
    }
    var actions: some View {
        HStack(spacing: 8) {
            if request.handoff {
                Button("Use HUD") { model.decide(request, "hud") }.buttonStyle(ChipStyle(selected:true))
                discard
            } else {
                Button("Use HUD") { model.decide(request, "hud") }.buttonStyle(.plain).foregroundStyle(muted).font(.caption)
                discard
                Spacer(minLength: 0)
                if permission {
                    Button("Deny") { model.decide(request, "deny") }.buttonStyle(ChipStyle(tint: rose))
                    Button { model.decide(request, "allow") } label: { Label("Allow once", systemImage: "checkmark") }.buttonStyle(ChipStyle(selected:true))
                } else {
                    Button(confirming ? "Confirm & send" : caution ? "Review answer" : "Send answer") {
                        guard ready else { return }
                        if caution && !confirming { confirming = true }
                        else { model.decide(request, "answered", answers: answers) }
                    }.buttonStyle(ChipStyle(tint: amber, selected: true)).disabled(!ready).opacity(ready ? 1 : 0.5)
                }
            }
        }
    }
}
