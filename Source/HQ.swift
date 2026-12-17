import AppKit
import SwiftUI
import Foundation

struct ToolStep: Codable, Equatable { let label: String; let time: Double }

struct Session: Codable, Identifiable, Equatable {
    let id, title, folder, host: String
    var state: String
    let summary: String
    let time: Double
    let bars: [Int]
    var recent: [ToolStep] = []
    var desktopID: String? = nil
    var integratedTerminal: Bool? = nil
    var editorFolder: String? = nil
    var appName: String { host == "Desktop" ? "Claude" : "VS Code" }
    var sourceLabel: String { integratedTerminal == true ? "VS Code · Terminal" : host }
    var usage: Usage? = nil
    var reminder: String? = nil
    var reminderTime: Double? = nil
    var attentionKey: String { id + "/" + String(reminderTime ?? 0) }
    var destination: URL? {
        if host == "Desktop", let native = desktopID, native.hasPrefix("local_"),
           UUID(uuidString: String(native.dropFirst(6))) != nil, native.count == 42 {
            return URL(string: "claude://claude.ai/epitaxy/" + native)
        }
        if host == "VS Code", integratedTerminal != true, UUID(uuidString: id) != nil {
            return URL(string: "vscode://anthropic.claude-code/open?session=" + id)
        }
        // Claude in VS Code's terminal: bring forward the window that has its folder open.
        if let editorFolder { return URL(fileURLWithPath: editorFolder, isDirectory: true) }
        return nil
    }
}
struct Question: Codable, Equatable {
    struct Option: Codable, Equatable {
        let label, description: String
    }
    let header, question: String
    let multiSelect, caution: Bool
    let command: String?
    let options: [Option]
}
struct Answer: Codable, Equatable {
    var selected: [Int] = []
    var other: String? = nil
    func valid(for q: Question) -> Bool {
        let count = selected.count + (other == nil ? 0 : 1)
        guard count > 0, q.multiSelect || count == 1,
              Set(selected).count == selected.count, selected.allSatisfy(q.options.indices.contains) else { return false }
        if let text = other {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= 2000
        }
        return true
    }
}
struct Request: Codable, Identifiable, Equatable {
    let id, session, folder, tool, detail: String
    var questions: [Question] = []
    var handoff = false
}
struct Snapshot: Codable, Equatable {
    var rows: [Session] = []
    var prompts: [Request] = []
    var online = false
    var installed = false
    var indexing:Bool? = nil
    var meterEnabled:Bool? = nil
    var limits:[String:PlanWindow]? = nil
    var limitsBySource:[String:[String:PlanWindow]]? = nil
    var visible: [Session] { rows.filter { s in !prompts.contains { $0.session == s.id } } }
    var attentionKeys: Set<String> { Set(visible.filter { $0.state == "attention" }.map(\.attentionKey)) }
    var count: Int { prompts.count + visible.filter { $0.state == "attention" }.count }
}
struct Decision: Encodable { let id, action: String; var answers: [Answer]? = nil }

let coral = Color(red: 1, green: 0.48, blue: 0.35)
let mint = Color(red: 0.29, green: 0.84, blue: 0.68)
let lilac = Color(red: 0.69, green: 0.61, blue: 1)
let canvas = Color(red: 0.075, green: 0.08, blue: 0.105)
let surface = Color(red: 0.119, green: 0.127, blue: 0.162)
let stroke = Color.white.opacity(0.105)
let muted = Color(red: 0.68, green: 0.70, blue: 0.77)

func age(_ t: Double) -> String {
    guard t.isFinite, t > 0, t < 1e11 else { return "—" }
    let sec = max(0, Int(Date().timeIntervalSince1970 - t))
    return sec < 5 ? "now" : sec < 60 ? "\(sec)s" : sec < 3600 ? "\(sec/60)m" : sec < 86400 ? "\(sec/3600)h" : "\(sec/86400)d"
}

/// Splits the helper's output into lines, looking at each byte once however large the update is.
struct LineBuffer {
    /// bridge.py's SAME: nothing changed since the last update.
    static let same = Data(#"{"same":true}"#.utf8)
    private var rest = Data()
    mutating func add(_ chunk: Data) -> [Data] {
        var lines = [Data]()
        chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while start < bytes.count, let hit = memchr(base + start, 10, bytes.count - start) {
                let end = UnsafeRawPointer(hit) - base
                rest.append(contentsOf: bytes[start..<end])
                lines.append(rest)
                rest = Data()
                start = end + 1
            }
            rest.append(contentsOf: bytes[start...])
        }
        return lines
    }
}

final class HQPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    @Published var data = Snapshot()
    @Published var pinned = true
    @Published var slimSidebar = UserDefaults.standard.bool(forKey: "slimSidebar")
    var isSlim: Bool { pinned && slimSidebar }
    @Published var answerDrafts = [String: [Int: Answer]]()
    @Published var keepRunning = false
    @Published var showIdle = true
    @Published var filter = "all"
    @Published var expanded = Set<String>()
    @Published var reviewed: [String: Double] = [:]
    @Published var arrivals: [String: Date] = [:]

    func category(_ row: Session) -> String {
        row.state == "review" && reviewed[row.id] == row.time ? "idle" : row.state
    }
    func mark(_ row: Session) {
        if reviewed[row.id] == row.time { reviewed.removeValue(forKey: row.id) }
        else { reviewed[row.id] = row.time }
        expanded.remove(row.id)
        if filter != "all" && !data.visible.contains(where: { category($0) == filter }) { filter = "all" }
    }
    func changeFilter(_ value: String) {
        filter = value == filter ? "all" : value
        if filter == "idle" || filter == "all" { showIdle = true }
    }
    @Published var status = "Connecting…"
    @Published var sent = Set<String>()
    @Published var feedback = ""
    @Published var quiet = UserDefaults.standard.bool(forKey: "quiet")
    var window: NSPanel!
    var item: NSStatusItem!
    var process: Process?
    var input: FileHandle?
    var wallFrame: NSRect?
    @Published var sidebarWidth = UserDefaults.standard.double(forKey: "sidebarWidth") > 0 ? UserDefaults.standard.double(forKey: "sidebarWidth") : 408
    @Published var fitEnabled = UserDefaults.standard.object(forKey: "fitEnabled") as? Bool ?? true
    @Published var trusted = AXIsProcessTrusted()
    @Published private(set) var requestedAccess = false
    var fitButtonHelp: String {
        if !trusted { return "Allow Claude Code HQ in Accessibility. If already enabled, choose … → Repair Fit apps." }
        return fitEnabled ? "Refit all visible windows beside this sidebar" : "Enable automatic fitting and refit visible windows"
    }
    let fitter = WindowFitter()
    var lastUpdate = Date()
    var stopping = false
    var statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let panel = HQPanel(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 755),
                            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        window = panel
        panel.delegate = self
        panel.title = "Claude Code HQ"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = NSColor(canvas)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: Dashboard(model: self).preferredColorScheme(.dark).ignoresSafeArea())
        // The window owns its size, even when switching between the wall and a narrow sidebar.
        host.sizingOptions = []
        panel.contentView = host
        panel.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .systemFont(ofSize: 12, weight: .bold)
        item.button?.imageScaling = .scaleNone
        updateBadge()
        item.button?.target = self
        item.button?.action = #selector(toggleMenu)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        for (name, action) in [("Session wall", #selector(expand)), ("Pin to side", #selector(fold)),
                               ("Hide HQ", #selector(hide)), ("Quit Claude Code HQ", #selector(quit))] {
            let entry = NSMenuItem(title: name, action: action, keyEquivalent: "")
            entry.target = self
            statusMenu.addItem(entry)
        }
        applyFrame(animated: false)
        panel.orderFrontRegardless()
        syncFitting(includeAll:true)
        let tools=Process()
        tools.executableURL=URL(fileURLWithPath:"/usr/bin/xcode-select")
        tools.arguments=["-p"]
        tools.standardOutput=FileHandle.nullDevice
        tools.standardError=FileHandle.nullDevice
        let toolsAvailable: Bool
        do {try tools.run();tools.waitUntilExit();toolsAvailable=tools.terminationStatus==0}
        catch {toolsAvailable=false}
        if toolsAvailable && FileManager.default.isExecutableFile(atPath:"/usr/bin/python3") {
            startBridge()
            configureLogin()
            FreezeWatch(frozen: FreezeWatch.restart).start()
            // An explicit local upgrade can request one fresh prompt after clearing a stale grant.
            // Normal launches and permission polling never open System Settings.
            if UserDefaults.standard.bool(forKey: "requestFitOnNextLaunch") {
                UserDefaults.standard.removeObject(forKey: "requestFitOnNextLaunch")
                if fitEnabled && !AXIsProcessTrusted() {
                    DispatchQueue.main.async { [weak self] in self?.setFitting(true) }
                }
            }
        } else {
            status="Apple Command Line Tools required"
            let alert=NSAlert()
            alert.messageText="Install Apple Command Line Tools"
            alert.informativeText="HQ uses the Python included with Apple’s free developer tools. Install them, then reopen HQ."
            alert.addButton(withTitle:"Install…")
            alert.addButton(withTitle:"Later")
            if alert.runModal() == .alertFirstButtonReturn {
                let installer=Process()
                installer.executableURL=tools.executableURL
                installer.arguments=["--install"]
                try? installer.run()
            }
            NSApp.terminate(nil)
            return
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshLayer),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Menu-bar panels open on a click, so look right after one; the slow timer catches the rest.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            for delay in [0.15, 0.5] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.refreshLayer() } }
        }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.refreshLayer() }.tolerance = 0.3
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.syncFitting() }.tolerance = 0.2
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self = self, !self.stopping else { return }
            if Date().timeIntervalSince(self.lastUpdate) > 10 {
                self.status = "Reconnecting · HUD fallback"
                self.answerDrafts.removeAll()
                self.data = Snapshot()
                self.updateBadge()
                self.process?.terminate()
                self.lastUpdate = Date()
            }
        }
    }

    func configure(_ action:String) {
        guard let path = Bundle.main.path(forResource:"configure",ofType:"py") else {return}
        let alert=NSAlert()
        let meter=action.hasPrefix("meter")
        let enabling=action=="enable" || action=="meter-on"
        alert.messageText = meter ? (enabling ? "Connect plan limits?" : "Disconnect plan limits?") : (enabling ? "Connect Claude approvals?" : "Disconnect Claude approvals?")
        alert.informativeText = meter ? (enabling ? "HQ will forward usage percentages and reset times from Claude Code’s status line locally. Compatible existing output is preserved. Desktop can omit limits." : "Restore the previous status line.") : (enabling ? "Send local permission requests to HQ with HUD fallback. Your other Claude settings stay in place." : "Return requests to your previous HUD or Claude.")
        alert.addButton(withTitle:enabling ? "Connect":"Disconnect")
        alert.addButton(withTitle:"Cancel")
        alert.window.level = .modalPanel
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        let p=Process(), out=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-I","-B",path,action]
        p.standardOutput=out
        p.standardError=FileHandle.nullDevice
        do {
            try p.run()
            let data=out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let result=NSAlert()
            result.messageText=p.terminationStatus==0 ? "HQ settings updated" : "Couldn’t update Claude settings"
            result.informativeText=String(data:data,encoding:.utf8) ?? "Check your local Claude configuration and Command Line Tools."
            result.window.level = .modalPanel
            result.runModal()
        } catch { feedback="Install Apple Command Line Tools first" }
    }
    func startBridge() {
        guard !stopping, let script = Bundle.main.path(forResource: "bridge", ofType: "py") else { return }
        let p = Process(), output = Pipe(), commands = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", "-B", "-u", script]
        p.standardInput = commands
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { status = "Python unavailable · HUD fallback"; return }
        process = p
        input = commands.fileHandleForWriting
        lastUpdate = Date()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = LineBuffer()
            while true {
                // This block never returns, so without its own pool every chunk ever read stays in memory.
                let chunk = autoreleasepool { reader.availableData }
                if chunk.isEmpty { break }
                for line in buffer.add(chunk) {
                    if line == LineBuffer.same {
                        DispatchQueue.main.async { [weak self] in self?.lastUpdate = Date() }
                        continue
                    }
                    if let state = try? JSONDecoder().decode(Snapshot.self, from: line) {
                        DispatchQueue.main.async { [weak self] in self?.receive(state) }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.stopping else { return }
                self.process = nil
                self.input = nil
                self.answerDrafts.removeAll()
                self.data = Snapshot()
                self.status = "Reconnecting · HUD fallback"
                self.updateBadge()
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.startBridge() }
            }
        }
    }
    private var dismissed = [String:Double]()
    func dismissReminder(_ row:Session) {
        guard row.state=="attention", row.reminder != nil, let stamp=row.reminderTime,
              data.visible.contains(where: { $0.id==row.id && $0.reminderTime==stamp }) else {return}
        dismissed[row.id]=stamp
        data=applyingDismissals(data)
        if item != nil {updateBadge()}
    }
    func applyingDismissals(_ incoming:Snapshot) -> Snapshot {
        var snapshot=incoming
        dismissed=dismissed.filter { key,time in snapshot.rows.contains { $0.id==key && $0.reminderTime==time } }
        for i in snapshot.rows.indices {
            let row=snapshot.rows[i]
            if let stamp=row.reminderTime, row.reminder != nil, dismissed[row.id]==stamp {
                snapshot.rows[i].state="idle"
                snapshot.rows[i].reminder=nil
            }
        }
        return snapshot
    }
    func receive(_ incoming: Snapshot) {
        let state = applyingDismissals(incoming)
        let newIDs = Set(state.prompts.map(\.id)).subtracting(data.prompts.map(\.id))
        let attention = !state.attentionKeys.isSubset(of:data.attentionKeys) || !newIDs.isEmpty
        lastUpdate = Date()
        if state != data {
            let keys = Set(state.prompts.map(\.id))
            arrivals = arrivals.filter { keys.contains($0.key) }
            answerDrafts = answerDrafts.filter { keys.contains($0.key) }
            for id in newIDs { arrivals[id] = Date() }
            expanded.formIntersection(state.rows.map(\.id))
            data = state
            if filter != "all" && !state.visible.contains(where: { category($0) == filter }) { filter = "all" }
        }
        sent.formIntersection(state.prompts.map(\.id))
        status = state.installed ? "Local · HQ + HUD" : "Local · Observer only"
        updateBadge()
        if attention && !quiet { NSSound(named: "Pop")?.play() }
    }
    func updateBadge() {
        let n = data.count
        guard let button = item.button else { return }
        let label = HQMark.title(waiting: n, online: data.online)
        if button.title != label || button.image == nil {
            button.image = HQMark.image(size: 18, alert: data.online && n > 0)
            button.title = label
        }
        let status = data.online ? "\(n) waiting · \(data.rows.count) local sessions" : "Reconnecting"
        button.setAccessibilityLabel("Claude Code HQ · " + status)
        button.toolTip = "Claude Code HQ · " + status + "\nClick to toggle the widget · Right-click for options"
    }
    func decide(_ request: Request, _ action: String, answers: [Answer]? = nil) {
        guard let input = input, data.prompts.contains(request), !sent.contains(request.id) else { return }
        do {
            sent.insert(request.id)
            var bytes = try JSONEncoder().encode(Decision(id: request.id, action: action, answers: answers))
            bytes.append(10)
            try input.write(contentsOf: bytes)
            feedback = action == "hud" ? "Sent to HUD" : action == "discard" ? "Discarded here · Claude still has it" : "Response sent · Check session for result"
        } catch { feedback = "Connection lost · Check Claude" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.feedback = "" }
    }
    private var coveringWindow: Int?
    @objc func refreshLayer() {
        guard !stopping, pinned, window.isVisible, !window.isMiniaturized else {return}
        updateLayer(below:SidebarLayer.coveringWindow(for:window))
    }
    func updateLayer(below number:Int?) {
        let target:NSWindow.Level = pinned && number == nil ? SidebarLayer.pinned : .normal
        if window.level != target {window.level=target}
        if let number, pinned, coveringWindow != number {
            window.order(.below, relativeTo:number)
        }
        coveringWindow = pinned ? number:nil
    }
    private var fittingArea: DockArea?
    @objc func screenChanged() {
        if pinned { applyFrame(animated: false) }
    }
    @objc func spaceChanged() { syncFitting(includeAll: true) }
    func applyFrame(animated: Bool) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let rect = screen.visibleFrame
        window.styleMask = pinned ? [.borderless] : [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView]
        window.isMovable = !pinned
        window.isMovableByWindowBackground = !pinned
        window.hasShadow = !pinned
        updateLayer(below:nil)
        window.collectionBehavior = pinned ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary] : [.moveToActiveSpace]
        window.minSize = pinned ? NSSize(width: isSlim ? DockArea.slimWidth : 320, height: 300) : NSSize(width: 680, height: 420)
        window.maxSize = NSSize(width: 10000, height: 10000)
        let w = min(rect.width, 1080), h = min(rect.height, 760)
        var target = NSRect(x: rect.midX-w/2, y: rect.midY-h/2, width: w, height: h)
        if pinned { target = DockArea.sidebar(rect, width: sidebarWidth, left: false, slim: isSlim) }
        else if let old = wallFrame, rect.contains(old) { target = old }
        window.setFrame(target, display: true, animate: !pinned && animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        syncFitting()
    }
    func toggleSlim() {
        slimSidebar.toggle()
        UserDefaults.standard.set(slimSidebar, forKey: "slimSidebar")
        applyFrame(animated: false)
    }
    func resizeSidebar(_ width: Double) {
        slimSidebar = false
        UserDefaults.standard.set(false, forKey: "slimSidebar")
        sidebarWidth = width
        UserDefaults.standard.set(width, forKey: "sidebarWidth")
        applyFrame(animated: false)
    }
    /// The Fit Apps button: the same pass as before, and it says what happened even when nothing had to move.
    func fitNow() {
        fitReport = { [weak self] text in
            self?.feedback = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.feedback == text { self?.feedback = "" }
            }
        }
        setFitting(true)
        fitReport = nil
    }
    private var fitReport: ((String) -> Void)?
    func setFitting(_ enabled: Bool) {
        fitEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "fitEnabled")
        if !enabled { requestedAccess = false }
        if enabled && !AXIsProcessTrusted() {
            if requestedAccess {
                openAccessibility()
            } else {
                // The native prompt has its own Open System Settings button.
                // Opening Settings at the same time can obscure that prompt.
                requestedAccess = true
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
        }
        syncFitting(includeAll: true)
    }

    private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func repairFitting() {
        guard !AXIsProcessTrusted(), Bundle.main.bundleIdentifier == "dev.v4lheru.claudecodehq" else {
            syncFitting(includeAll: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Refresh HQ’s Accessibility permission?"
        alert.informativeText = "If HQ looks enabled but still can’t fit windows, remove its old permission and request access for this copy. Turn on Claude Code HQ when macOS asks. Other apps won’t change."
        alert.addButton(withTitle: "Refresh permission")
        alert.addButton(withTitle: "Cancel")
        alert.window.level = .modalPanel
        guard alert.runModal() == .alertFirstButtonReturn, !AXIsProcessTrusted() else { return }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", "dev.v4lheru.claudecodehq"]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        reset.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                guard let self, !self.stopping else { return }
                if task.terminationStatus == 0 {
                    self.requestedAccess = false
                    self.setFitting(true)
                } else { self.explainManualRepair() }
            }
        }
        do { try reset.run() } catch { explainManualRepair() }
    }

    private func explainManualRepair() {
        let alert = NSAlert()
        alert.messageText = "Refresh HQ in Accessibility"
        alert.informativeText = "Select Claude Code HQ in Accessibility and press the minus button. Add the copy in Applications with the plus button, then turn it on."
        alert.addButton(withTitle: "Open Accessibility")
        alert.addButton(withTitle: "Cancel")
        alert.window.level = .modalPanel
        if alert.runModal() == .alertFirstButtonReturn { openAccessibility() }
    }
    func syncFitting(includeAll: Bool = false) {
        guard !stopping else { return }
        if pinned, window.isVisible, let screen = window.screen {
            let dock = DockArea.sidebar(screen.visibleFrame, width: sidebarWidth, left: false, slim: isSlim)
            if !window.frame.isNear(dock) { window.setFrame(dock, display: true) }
        }
        let access = AXIsProcessTrusted()
        let justGranted = access && !trusted
        if access != trusted { trusted = access }
        if access && requestedAccess { requestedAccess = false }
        if UserDefaults.standard.object(forKey: "accessibilityGranted") as? Bool != access {
            UserDefaults.standard.set(access, forKey: "accessibilityGranted")
        }
        var area: DockArea?
        if pinned && fitEnabled && trusted && window.isVisible && !window.isMiniaturized,
           let screen = window.screen, let primary = NSScreen.screens.first {
            area = DockArea.make(visible: screen.visibleFrame, sidebar: window.frame,
                                 primaryTop: primary.frame.maxY, left: false)
        }
        if fittingArea != nil && area != fittingArea { fitter.restore() }
        fittingArea = area
        if let area {
            let regular = DockArea.sidebar(area.screen, width: sidebarWidth, left: false)
            let previous = isSlim ? area.screen.divided(atDistance: regular.width, from: .maxXEdge).remainder : nil
            fitter.update(area, includeAll: includeAll || justGranted, previousMaximized: previous, report: fitReport)
        }
    }
    @objc func fold() {
        if !pinned { wallFrame = window.frame }
        pinned = true
        filter = "all"
        UserDefaults.standard.set(true, forKey: "pinned")
        applyFrame(animated: window.isVisible)
        show()
    }
    @objc func expand() {
        pinned = false
        filter = "all"
        UserDefaults.standard.set(false, forKey: "pinned")
        applyFrame(animated: window.isVisible)
        show()
    }
    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        syncFitting(includeAll: true)
    }
    @objc func hide() { window.orderOut(nil); syncFitting() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func toggleMenu() {
        if NSApp.currentEvent?.type == .rightMouseUp, let b = item.button {
            statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.minY), in: b)
        } else if !window.isVisible || window.isMiniaturized { fold() }
        else if pinned { hide() } else { fold() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if !flag {show()}; return true }
    func applicationWillTerminate(_ notification: Notification) {
        stopping = true
        fitter.restore(wait: true)
        try? input?.close()
    }
    func openHost(_ row: Session) {
        guard data.rows.contains(where: { $0.id == row.id && $0.destination == row.destination }),
              let link = row.destination else {
            feedback = "Session link unavailable"
            return
        }
        let id = row.host == "Desktop" ? "com.anthropic.claudefordesktop" : "com.microsoft.VSCode"
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.open([link], withApplicationAt: url, configuration: .init()) { [weak self] _, err in
                if err != nil { DispatchQueue.main.async { self?.feedback = "Could not open the session link" } }
            }
        } else {
            feedback = "App unavailable"
        }
    }
}


#if !PREVIEW
@main
struct HQMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Controller()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
