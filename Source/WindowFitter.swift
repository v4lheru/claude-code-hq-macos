import AppKit
import ApplicationServices

struct DockArea: Equatable {
    let screen: CGRect
    let available: CGRect
    static let slimWidth: CGFloat = 204
    static func sidebar(_ visible: CGRect, width: CGFloat, left: Bool, slim: Bool = false) -> CGRect {
        let width = slim ? slimWidth : min(max(340, width), max(340, min(620, visible.width * 0.45)))
        return CGRect(x: left ? visible.minX : visible.maxX-width, y: visible.minY,
                      width: width, height: visible.height)
    }
    static func make(visible: CGRect, sidebar: CGRect, primaryTop: CGFloat, left: Bool) -> DockArea {
        // AppKit uses bottom-left and Accessibility uses top-left coordinates.
        let bounds = CGRect(x: visible.minX, y: primaryTop-visible.maxY,
                            width: visible.width, height: visible.height)
        let x = left ? sidebar.maxX : visible.minX
        let right = left ? visible.maxX : sidebar.minX
        return DockArea(screen: bounds, available: CGRect(x: x, y: bounds.minY,
                        width: max(0, right-x), height: bounds.height))
    }
    func fit(_ rect: CGRect, previousMaximized: CGRect? = nil) -> CGRect? {
        guard available.width >= 480, rect.width >= 260, rect.height >= 160,
              screen.contains(CGPoint(x: rect.midX,y: rect.midY)),
              rect.minX >= screen.minX-16, rect.maxX <= screen.maxX+16 else { return nil }
        // A maximized window may still have the old fitted frame after a restart.
        // Only reclaim the strip for a window that filled the old work area.
        if let previousMaximized, rect.isNear(previousMaximized), available.width > rect.width + 1 {
            return available
        }
        let w = min(rect.width, available.width)
        let x = min(max(available.minX, rect.minX), available.maxX - w)
        let target = CGRect(x:x, y:rect.minY, width:w, height:rect.height)
        return rect.isNear(target) ? nil : target
    }
}
extension CGRect {
    func isNear(_ other: CGRect) -> Bool {
        abs(minX-other.minX) < 2 && abs(minY-other.minY) < 2 &&
        abs(width-other.width) < 2 && abs(height-other.height) < 2
    }
}

// All Accessibility work runs off the main thread. Only normal, visible app windows
// are eligible. Do not read window contents, names or other apps' controls.
final class WindowFitter {
    private struct Saved {
        let window: AXUIElement
        let original: CGRect
        let fitted: CGRect
    }
    private var saved = [Saved]()
    private let queue = DispatchQueue(label: "dev.v4lheru.hq.layout", qos: .userInitiated)
    private let gate = DispatchSemaphore(value: 1)
    private var lastArea: DockArea?
    private var pendingFullPass = false
    private var pendingReport: ((String) -> Void)?
    enum Outcome { case fits, moved, stuck }

    /// What the Fit Apps button says after a pass, so a click that has nothing to move still gets an answer.
    static func summary(moved: Int, stuck: Int) -> String {
        if moved > 0 { return "Fitted \(moved) window\(moved == 1 ? "" : "s")" }
        if stuck > 0 { return "\(stuck) window\(stuck == 1 ? "" : "s") won’t fit" }
        return "Already fitted"
    }

    /// `report` is called once on the main queue, after the next full pass.
    func update(_ area: DockArea, includeAll: Bool = false, previousMaximized: CGRect? = nil, report: ((String) -> Void)? = nil) {
        if let report { pendingReport = report }
        // Don't drop an explicit Fit Apps click if the background pass is busy.
        pendingFullPass = pendingFullPass || includeAll
        guard gate.wait(timeout: .now()) == .success else { return }
        let initial = pendingFullPass || lastArea != area
        pendingFullPass = false
        let answer = initial ? pendingReport : nil
        if initial { pendingReport = nil }
        lastArea = area
        // Every second only the app in use is checked; asking macOS about all of them is for full passes.
        let apps = initial ? NSWorkspace.shared.runningApplications : [NSWorkspace.shared.frontmostApplication].compactMap { $0 }
        let pids = apps.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != SidebarLayer.settingsID && !$0.isHidden && !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }.map(\.processIdentifier)
        queue.async { [self] in
            defer { gate.signal() }
            var moved = 0, stuck = 0
            for pid in pids {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.12)
                let windows = (read(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
                for window in windows.prefix(40) {
                    switch apply(window, area: area, previousMaximized: initial ? previousMaximized : nil) {
                    case .moved: moved += 1
                    case .stuck: stuck += 1
                    case .fits: break
                    }
                }
            }
            if let answer {
                let text = WindowFitter.summary(moved: moved, stuck: stuck)
                DispatchQueue.main.async { answer(text) }
            }
        }
    }
    func restore(wait: Bool = false) {
        lastArea = nil
        pendingFullPass = false
        let work = { [self] in
            for entry in saved {
                guard let now = frame(entry.window), now.isNear(entry.fitted),
                      !flag(entry.window, "AXFullScreen") else { continue }
                writeFrame(entry.window, now: now, target: entry.original)
            }
            saved.removeAll()
        }
        if wait { queue.sync(execute: work) } else { queue.async { work() } }
    }
    private func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private func flag(_ element: AXUIElement, _ key: String) -> Bool { (read(element, key) as? Bool) == true }
    private func frame(_ element: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = read(element, kAXPositionAttribute), let b = read(element, kAXSizeAttribute),
              CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
              AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin:p, size:s)
    }
    private func writable(_ window: AXUIElement, _ key: String) -> Bool {
        var allowed: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(window, key as CFString, &allowed) == .success && allowed.boolValue
    }
    private func writeFrame(_ w: AXUIElement, now: CGRect, target: CGRect) {
        var s = target.size, p = target.origin
        if now.size != s, let value = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(w,kAXSizeAttribute as CFString,value)
        }
        if now.origin != p, let value = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(w,kAXPositionAttribute as CFString,value)
        }
    }
    private func apply(_ w: AXUIElement, area: DockArea, previousMaximized: CGRect?) -> Outcome {
        AXUIElementSetMessagingTimeout(w, 0.12)
        guard (read(w,kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
              !flag(w,kAXMinimizedAttribute), !flag(w,"AXFullScreen"),
              let now = frame(w), let target = area.fit(now, previousMaximized: previousMaximized) else { return .fits }
        guard writable(w,kAXSizeAttribute), writable(w,kAXPositionAttribute) else { return .stuck }
        let index = saved.firstIndex { CFEqual($0.window,w) }
        if let index, saved[index].fitted.isNear(now) { return .stuck }
        writeFrame(w,now:now,target:target)
        guard let after = frame(w), !after.isNear(now) else { return .stuck }
        if let index { saved.remove(at: index) }
        saved.append(Saved(window:w,original:now,fitted:after))
        return .moved
    }
}

// Ordinary windows are level 0. Keep HQ one level above those and below
// floating panels, modal dialogs, status items, menus and native popovers.
enum SidebarLayer {
    static let pinned = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
    static let settingsID = "com.apple.systempreferences"

    static func isMenuPanel(_ rect: CGRect, beside sidebar: CGRect, accessory: Bool) -> Bool {
        accessory && rect.intersects(sidebar) && rect.width >= 45 && rect.width <= 850 &&
        rect.height >= 32 && rect.height < sidebar.height &&
        abs(rect.minY-sidebar.minY) <= 64
    }

    // Some menu utilities use a normal-level, nonactivating borderless panel.
    // Only use public window geometry, owner PID and level, never window titles.
    static func coveringWindow(for window: NSWindow) -> Int? {
        guard let primary = NSScreen.screens.first else {return nil}
        let rect = window.frame
        let sidebar = CGRect(x:rect.minX,y:primary.frame.maxY-rect.maxY,width:rect.width,height:rect.height)
        let foreground = NSWorkspace.shared.frontmostApplication
        let own = ProcessInfo.processInfo.processIdentifier
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {return nil}
        for info in windows {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == NSWindow.Level.normal.rawValue,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? [String:CGFloat],
                  let x=bounds["X"], let y=bounds["Y"], let w=bounds["Width"], let h=bounds["Height"],
                  (info[kCGWindowAlpha as String] as? Double ?? 1)>0 else {continue}
            let candidate=CGRect(x:x,y:y,width:w,height:h)
            guard candidate.intersects(sidebar) else {continue}
            if pid == foreground?.processIdentifier && foreground?.bundleIdentifier == settingsID {return number}
            guard isMenuPanel(candidate,beside:sidebar,accessory:true),
                  let owner=NSRunningApplication(processIdentifier:pid), owner.activationPolicy != .regular else {continue}
            return number
        }
        return nil
    }
}
