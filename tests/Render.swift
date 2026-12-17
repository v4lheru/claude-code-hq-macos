import AppKit
import SwiftUI

@main
struct Render {
    static var agentPreview=false
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        // Render only synthetic data. Never start the live bridge or import a session.
        let model = Controller()
        model.quiet = false
        model.sidebarWidth = 408
        model.fitEnabled=true
        model.trusted=false
        precondition(model.fitButtonHelp.contains("Accessibility"))
        model.trusted=true
        precondition(model.fitButtonHelp.contains("Refit"))
        model.fitEnabled=false
        precondition(model.fitButtonHelp.contains("Enable automatic"))
        precondition(AttentionPulse.strength(0) > 0.99 && AttentionPulse.strength(0.9) < 0.01)
        precondition(AttentionPulse.strength(1.8) > 0.99)
        model.fitEnabled=true

        let now = Date().timeIntervalSince1970
        func row(_ name: String, _ host: String, _ state: String, _ text: String, _ n: Int) -> Session {
            let steps = [ToolStep(label: "Edit · palette.ts", time: now-62), ToolStep(label: "Read · theme.css", time: now-132)]
            func stats(_ k: Int) -> Totals {
                Totals(input:97*k, writes:8035*k, reads:34752*k, output:1243*k, requests:5*k,
                       cost:Double(k)*0.11, today:1243*k, recent:93*k, errors:0, calls:6*k)
            }
            let names = ["Palette designer", "Contrast checker", "Icon illustrator", "Copy editor"]
            let actions = ["Edit · palette.ts", "Test · contrast", "Write · moon.svg", "Edit · guide.md"]
            var agents = [Worker]()
            if n == 3 {
                for (i, role) in names.enumerated() {
                    agents.append(Worker(id:"agent-\(i)", name:role, role:role, model:"Sonnet",
                        state:i<2 ? "active" : "done", start:now-Double(800+i*210),
                        last:now-Double(i*57+2), stats:stats(i+1),
                        tools:[ToolStep(label: actions[i], time:now-Double(i*57+2))]))
                }
            }
            let usage = Usage(main:stats(n), children:agents.map(\.stats).reduce(Totals(),+),
                agents:agents, model:n.isMultiple(of:2) ? "Opus" : "Sonnet", effort:"high",
                context:n*12621, capacity:200000, start:now-Double(n*610), last:now-20,
                warning:"", partial:false, top:[.init(name:"Read",count:3*n)])
            return Session(id: "de00000\(n)", title: name, folder: String(name.split(separator:" ")[0]).lowercased(),
                           host:host, state:state, summary:text, time:now-Double(n*24),
                           bars: (1...40).map { Int(now) - (($0*$0*n*31) % (state == "running" ? 300 : 3400)) }, recent:steps, usage:usage)
        }
        let rows = [
            row("Pebble · Color tests", "VS Code", "attention", "Waiting for input", 1),
            row("Nova · Theme preview", "Desktop", "attention", "Waiting for input", 2),
            row("Lumen · Design system", "VS Code", "running", "Checking contrast across 12 color pairs in the night theme.", 3),
            row("Drift · Tide monitor", "Desktop", "running", "Plotting hourly tide levels for the next seven days.", 4),
            row("Kite · Offline sync", "VS Code", "running", "Replaying 28 edits from two devices after reconnecting.", 5),
            row("Fern · Import tests", "Desktop", "review", "All 36 tests passed, including empty rows and duplicate headers.", 6),
            row("Atlas · Search index", "Desktop", "review", "Indexed 420 trails. A sample query now takes 18 ms.", 7),
            row("Pico · Field guide", "Desktop", "idle", "Saved the illustrated guide to the spring collection.", 8)]
        var reminder=row("Nova · Theme preview","Desktop","attention","Please confirm the preview before I publish it.",2)
        reminder.desktopID="local_11111111-1111-1111-1111-111111111111"
        reminder.reminder="Run in Claude"
        reminder.reminderTime=now-4320
        model.trusted = false
        let question = Question(header: "Theme", question: "Publish the dusk theme to the gallery?", multiSelect: false,
            caution: true, command: nil, options: [
                .init(label: "Preview first", description: "Build a local preview for a final check."),
                .init(label: "Publish now", description: "Make the new theme visible to everyone.")])
        let prompts = [
            Request(id:"demo1",session:"de000001",folder:"pebble",tool:"Bash",detail:"npm run test:colors"),
            Request(id:"demo2",session:"de000002",folder:"nova",tool:"AskUserQuestion",detail:"",questions:[question])]
        model.status = "Local · HQ + HUD"
        model.arrivals = ["demo1":Date().addingTimeInterval(-480),"demo2":Date().addingTimeInterval(-240)]
        for (kind, width, height) in [("wall",1080,748),("widget",354,790),("requests",1080,820),("detail",408,1040),("agents",408,720),("sidebar",408,980),("narrow",360,880),("reminder",360,650),("slim",204,986),("slim-requests",204,986),("slim-short",204,650)] {
            model.slimSidebar = width == 204
            model.trusted = kind != "slim-short"
            model.pinned = width < 500
            model.showIdle = !["wall", "requests"].contains(kind)
            let pending = ["requests","sidebar","narrow","slim-requests","slim-short"].contains(kind)
            model.data = Snapshot(rows: pending ? rows : Array(rows.dropFirst(2)), prompts: pending ? prompts : [], online:true,installed:true)
            if kind=="reminder" {model.data.rows.insert(reminder,at:0)}
            agentPreview=kind=="agents"
            model.expanded = ["detail","agents"].contains(kind) ? ["de000003"] : []
            let size = NSSize(width: width,height: height)
            let rect = NSRect(origin:.zero,size:size)
            let content = Dashboard(model:model).preferredColorScheme(.dark).frame(width:size.width,height:size.height)
            let view = NSHostingView(rootView:content)
            let window = NSWindow(contentRect: rect, styleMask:[.borderless], backing:.buffered, defer:false)
            window.contentView = view
            window.appearance = NSAppearance(named:.darkAqua)
            view.frame = rect
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in:rect) else { fatalError("Cannot render") }
            view.cacheDisplay(in:rect,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/\(kind).png"))
            window.contentView = nil
        }
        model.trusted = true
        let questionID = prompts[1].id
        model.answerDrafts[questionID] = [0:Answer(selected:[0])]
        // Same prompt and draft remain when the full card is opened in either width.
        model.slimSidebar = false
        precondition(RequestCard(model:model,request:prompts[1]).ready)
        model.slimSidebar = true
        let questionCard = RequestCard(model:model,request:prompts[1])
        precondition(questionCard.ready && questionCard.caution)
        precondition(!RequestCard(model:model,request:prompts[0]).caution)
        let sample = HStack(alignment: .top, spacing: 8) {
            SlimInspector("Needs you", model: model) { questionCard }
                .clipShape(RoundedRectangle(cornerRadius: 14)).padding(.top, 88)
            Dashboard(model:model).frame(width:204)
        }.frame(width:616,height:752).background(Color(rgb:0x101017)).preferredColorScheme(.dark)
        let sampleRect=NSRect(x:0,y:0,width:616,height:752)
        let sampleView=NSHostingView(rootView: sample)
        let sampleWindow=NSWindow(contentRect:sampleRect,styleMask:[.borderless],backing:.buffered,defer:false)
        sampleWindow.contentView=sampleView
        sampleView.frame=sampleRect
        sampleWindow.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        sampleView.layoutSubtreeIfNeeded()
        guard let sampleRep=sampleView.bitmapImageRepForCachingDisplay(in:sampleRect) else { fatalError("Cannot render question") }
        sampleView.cacheDisplay(in:sampleRect,to:sampleRep)
        try sampleRep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/slim-answer.png"))
        sampleWindow.contentView=nil
        model.slimSidebar=false
        let original=Snapshot(rows:[reminder],online:true,installed:true)
        model.data=original
        precondition(model.data.count==1)
        model.dismissReminder(reminder)
        precondition(model.data.count==0 && model.applyingDismissals(original).count==0)
        var fresh=reminder
        fresh.reminderTime=now
        precondition(model.applyingDismissals(Snapshot(rows:[fresh])).count==1)
        let prompt=Request(id:"unique",session:reminder.id,folder:"test",tool:"Bash",detail:"sample")
        precondition(Snapshot(rows:[reminder],prompts:[prompt]).count==1)
        model.mark(rows[5])
        precondition(model.category(rows[5]) == "idle")
        model.mark(rows[5])
        precondition(model.category(rows[5]) == "review")
        model.changeFilter("running")
        precondition(model.filter == "running")
        model.changeFilter("running")
        precondition(model.filter == "all")
        precondition(!Answer().valid(for:question))
        precondition(!Answer(selected:[0,1]).valid(for:question))
        precondition(Answer(selected:[0]).valid(for:question))
        precondition(Answer(other:"Friday").valid(for:question))
        var example = rows[1]
        precondition(example.destination == nil)
        example.desktopID = "local_11111111-1111-1111-1111-111111111111"
        let link = example.destination
        precondition(link?.absoluteString == "claude://claude.ai/epitaxy/" + example.desktopID!)
        example.desktopID = "local_22222222-2222-2222-2222-222222222222"
        precondition(example.destination != nil && example.destination != link)
        example.desktopID = "local_../../wrong"
        precondition(example.destination == nil)
        let fakeHome=URL(fileURLWithPath:"/Users/example")
        let manager=LoginAgent(home:fakeHome,app:fakeHome.appendingPathComponent("Applications/Claude Code HQ.app"))
        precondition(manager.installed && manager.plist["RunAtLoad"] as? Bool == true)
        precondition(manager.plist["ProgramArguments"] as? [String] == ["/usr/bin/open","-g","-W",manager.app.path])
        precondition(!LoginAgent(home:fakeHome,app:fakeHome.appendingPathComponent("Downloads/Claude Code HQ.app")).installed)
        let visible = CGRect(x:0,y:88,width:1710,height:985)
        let sidebar = DockArea.sidebar(visible, width:408,left:false)
        precondition(sidebar == CGRect(x:1302,y:88,width:408,height:985))
        let area = DockArea.make(visible:visible,sidebar:sidebar,primaryTop:1107,left:false)
        let maximized = CGRect(x:0,y:34,width:1710,height:985)
        let fitted = CGRect(x:0,y:34,width:1302,height:985)
        precondition(area.fit(maximized) == fitted && area.fit(fitted) == nil)
        precondition(area.fit(maximized.offsetBy(dx:1710,dy:0)) == nil)
        precondition(area.fit(CGRect(x:1030,y:100,width:620,height:700))?.origin.x == 682)
        precondition(WindowFitter.summary(moved:0,stuck:0) == "Already fitted")
        precondition(WindowFitter.summary(moved:1,stuck:2) == "Fitted 1 window")
        precondition(WindowFitter.summary(moved:0,stuck:2) == "2 windows won’t fit")
        // A Fit Apps click always gets an answer. No room beside this sidebar, so no real window can move.
        var fitAnswer: String?
        let narrow = DockArea(screen:visible,available:CGRect(x:0,y:34,width:10,height:10))
        WindowFitter().update(narrow,includeAll:true) { fitAnswer = $0 }
        for _ in 0..<100 where fitAnswer == nil { RunLoop.main.run(until:Date().addingTimeInterval(0.1)) }
        precondition(fitAnswer == "Already fitted")
        // Updates arrive in pieces: lines split across reads, several per read, nothing lost.
        var buffer = LineBuffer()
        precondition(buffer.add(Data("{\"a\"".utf8)).isEmpty)
        precondition(buffer.add(Data(":1}\n{\"same\":true}\n\nta".utf8)) == [Data("{\"a\":1}".utf8), LineBuffer.same, Data()])
        precondition(buffer.add(Data("il\n".utf8)) == [Data("tail".utf8)])
        // Equal columns: one in the sidebar, as many as fit on the wall.
        precondition(CardGrid(columns:.fixed(1),columnGap:13,rowGap:7).count(in:384) == 1)
        precondition(CardGrid(columns:.atLeast(291),columnGap:13,rowGap:13).count(in:1040) == 3)
        precondition(CardGrid(columns:.atLeast(545),columnGap:14,rowGap:10).count(in:300) == 1)
        // A responsive window is left alone; a blocked one is reported once.
        let freezes = DispatchQueue(label:"freezes")
        var frozen = 0
        FreezeWatch(limit:0.5,every:0.1) { freezes.sync { frozen += 1 } }.start()
        RunLoop.main.run(until:Date().addingTimeInterval(1.5))
        precondition(freezes.sync { frozen } == 0)
        Thread.sleep(forTimeInterval:2.5)
        precondition(freezes.sync { frozen } == 1)
        let monitor = visible.offsetBy(dx:-1710,dy:400)
        let other = DockArea.make(visible:monitor,sidebar:DockArea.sidebar(monitor,width:480,left:false),primaryTop:1107,left:false)
        precondition(other.fit(maximized.offsetBy(dx:-1710,dy:-400))?.maxX == -480)
        let panel = HQPanel(contentRect:visible,styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        model.window = panel
        model.fitEnabled = false
        model.pinned = true
        model.applyFrame(animated:false)
        precondition(!panel.isMovable && !panel.isMovableByWindowBackground && !panel.styleMask.contains(.resizable))
        precondition(panel.level.rawValue > NSWindow.Level.normal.rawValue && panel.canBecomeKey)
        for level in [NSWindow.Level.floating,.modalPanel,.mainMenu,.statusBar,.popUpMenu] {
            precondition(panel.level.rawValue < level.rawValue)
        }
        let menu=CGRect(x:1390,y:38,width:312,height:390)
        precondition(SidebarLayer.isMenuPanel(menu,beside:sidebar,accessory:true))
        precondition(!SidebarLayer.isMenuPanel(menu,beside:sidebar,accessory:false))
        precondition(!SidebarLayer.isMenuPanel(menu.offsetBy(dx:-801,dy:0),beside:sidebar,accessory:true))
        precondition(!SidebarLayer.isMenuPanel(maximized,beside:sidebar,accessory:true))
        let sheet=NSPanel(contentRect:menu,styleMask:[.borderless],backing:.buffered,defer:false)
        sheet.level = .normal
        model.updateLayer(below:sheet.windowNumber)
        precondition(panel.level == .normal)
        model.updateLayer(below:nil)
        precondition(panel.level == SidebarLayer.pinned)
        var vs=Session(id:"11111111-1111-1111-1111-111111111111",title:"VS fixture",folder:"test",host:"VS Code",state:"running",summary:"",time:now,bars:[])
        precondition(vs.destination?.absoluteString == "vscode://anthropic.claude-code/open?session="+vs.id)
        vs.integratedTerminal=true
        precondition(vs.destination==nil && vs.sourceLabel=="VS Code · Terminal")
        vs.editorFolder="/tmp/hq-editor-fixture"
        precondition(vs.destination?.path==vs.editorFolder)
        precondition(panel.frame.isNear(DockArea.sidebar(panel.screen!.visibleFrame,width:model.sidebarWidth,left:false)))
        model.slimSidebar=true
        model.applyFrame(animated:false)
        precondition(panel.frame.width==204 && panel.frame.maxX==panel.screen!.visibleFrame.maxX)
        precondition(!panel.isMovable && !panel.styleMask.contains(.resizable))
        let thin = DockArea.sidebar(visible,width:408,left:false,slim:true)
        precondition(thin == CGRect(x:1506,y:88,width:204,height:985))
        let slimFit = DockArea.make(visible: visible,sidebar:thin,primaryTop:1107,left:false)
        precondition(slimFit.fit(maximized)?.width == 1506)
        precondition(slimFit.fit(fitted, previousMaximized:area.available) == slimFit.available)
        precondition(slimFit.fit(CGRect(x:0,y:34,width:1302,height:640), previousMaximized:area.available) == nil)
        precondition(area.fit(slimFit.available) == fitted)
        model.slimSidebar=false
        model.applyFrame(animated:false)
        precondition(panel.frame.width == model.sidebarWidth)
        model.pinned = false
        model.applyFrame(animated:false)
        precondition(panel.isMovable && panel.styleMask.contains(.resizable) && panel.level == .normal)
        print("Rendered twelve fixtures. Checked Slim, drafts, answer validation, exact links, review, filters, locked panel, maximized windows and second display.")
    }
}
