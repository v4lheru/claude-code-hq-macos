import AppKit
import Combine
import SwiftUI

enum Layout {
    static let edgeMargin: CGFloat = 14
    static let topMargin: CGFloat = 10
    static let stackGap: CGFloat = 10
    static let slideDistance: CGFloat = 36
    static let slideIn: TimeInterval = 0.5
    static let fadeOut: TimeInterval = 0.16
    static let tick: TimeInterval = 0.5
}

/// A panel that can take key input after a click without activating this app,
/// so the editor keeps keyboard focus until the user chooses to interact.
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class HostingView: NSHostingView<AnyView> {
    var onPointer: ((CGPoint?) -> Void)?
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointer?(convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointer?(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointer?(nil)
    }
}

/// One vertical slot per live panel. A slot is an flock on a file under run/:
/// the kernel drops the lock when its process dies, so a crashed panel never
/// leaves a slot taken.
final class SlotManager {
    static let maxSlots = 6
    private let directory: String
    private var descriptor: Int32 = -1
    private(set) var index: Int?

    init(directory: String) {
        self.directory = directory
        try? FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
    }

    private func path(_ slot: Int) -> String { "\(directory)/slot-\(slot).lock" }

    func claim(height: CGFloat) {
        for _ in 0..<2 where index == nil {
            for slot in 0..<SlotManager.maxSlots {
                let fd = open(path(slot), O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
                guard fd >= 0 else { continue }
                if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                    descriptor = fd
                    index = slot
                    update(height: height)
                    return
                }
                close(fd)
            }
            usleep(20_000)
        }
    }

    func update(height: CGFloat) {
        guard descriptor >= 0 else { return }
        let text = "\(getpid()) \(Int(height.rounded()))\n"
        ftruncate(descriptor, 0)
        _ = text.withCString { pwrite(descriptor, $0, strlen($0), 0) }
    }

    /// Height taken by live panels in the slots above this one.
    func offsetAbove() -> CGFloat {
        let limit = index ?? SlotManager.maxSlots
        var total: CGFloat = 0
        for slot in 0..<limit {
            let fd = open(path(slot), O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            if flock(fd, LOCK_SH | LOCK_NB) == 0 {
                flock(fd, LOCK_UN)
                continue
            }
            var buffer = [CChar](repeating: 0, count: 64)
            guard pread(fd, &buffer, 63, 0) > 0 else { continue }
            let fields = String(cString: buffer).split(whereSeparator: { $0 == " " || $0 == "\n" })
            if fields.count >= 2, let height = Double(fields[1]), height > 0, height < 4000 {
                total += CGFloat(height) + Layout.stackGap
            }
        }
        return total
    }

    func release() {
        guard descriptor >= 0 else { return }
        ftruncate(descriptor, 0)
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
        index = nil
    }
}

final class PanelController {
    private let model: HUDModel
    private let panel: HUDPanel
    private let host: HostingView
    private let slots: SlotManager
    private let parentPid = getppid()
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var keyMonitor: Any?
    private var currentOffset: CGFloat = 0
    private var closing = false

    init(model: HUDModel, appearance: NSAppearance?, runDirectory: String) {
        self.model = model
        slots = SlotManager(directory: runDirectory)
        host = HostingView(rootView: AnyView(HUDView(model: model)))
        panel = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.panelWidth, height: 200),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configurePanel(appearance: appearance)
    }

    private func configurePanel(appearance: NSAppearance?) {
        panel.appearance = appearance
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = PanelController.roundedMask(radius: Metrics.panelRadius)
        panel.contentView = effect
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        host.onPointer = { [weak model] point in model?.pointer = point }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private func targetFrame() -> NSRect {
        let size = NSSize(width: Metrics.panelWidth, height: ceil(host.fittingSize.height))
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.maxX - size.width - Layout.edgeMargin
        let top = visible.maxY - Layout.topMargin - currentOffset
        let y = max(visible.minY + Layout.edgeMargin, top - size.height)
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    func show(playSound: Bool) {
        host.layoutSubtreeIfNeeded()
        slots.claim(height: ceil(host.fittingSize.height))
        currentOffset = slots.offsetAbove()
        let target = targetFrame()
        panel.setFrame(target.offsetBy(dx: Layout.slideDistance, dy: 0), display: false)
        panel.alphaValue = 0
        // Never makeKey and never activate: the editor keeps the keyboard.
        panel.orderFrontRegardless()
        panel.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Layout.slideIn
            // Overshoots a little past the resting frame, then settles: a spring.
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.28, 0.36, 1.0)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        if playSound { NSSound(named: "Tink")?.play() }
        observe()
    }

    private func observe() {
        model.$step.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.panel.makeFirstResponder(nil)
                self?.relayout()
            }
        }.store(in: &cancellables)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let consumed = self.model.handleKey(
                code: event.keyCode,
                characters: event.charactersIgnoringModifiers ?? "",
                command: event.modifierFlags.contains(.command),
                editingText: self.panel.firstResponder is NSTextView)
            return consumed ? nil : event
        }

        timer = Timer.scheduledTimer(withTimeInterval: Layout.tick, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func relayout() {
        guard !closing else { return }
        host.layoutSubtreeIfNeeded()
        let target = targetFrame()
        slots.update(height: target.height)
        guard target != panel.frame else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    private func tick() {
        // The hook that launched this panel is gone: the editor answered first.
        if getppid() != parentPid {
            close(code: 0)
            return
        }
        let offset = slots.offsetAbove()
        if offset != currentOffset {
            currentOffset = offset
            relayout()
        }
    }

    var statusLine: String {
        let frame = panel.frame
        return "shown visible=\(panel.isVisible) key=\(panel.isKeyWindow) appActive=\(NSApp.isActive)"
            + " slot=\(slots.index.map(String.init) ?? "none")"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }

    /// Fades the panel out, frees its slot and exits the process.
    func close(code: Int32) {
        guard !closing else { return }
        closing = true
        timer?.invalidate()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        slots.release()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Layout.fadeOut
            panel.animator().alphaValue = 0
        }, completionHandler: { exit(code) })
        DispatchQueue.main.asyncAfter(deadline: .now() + Layout.fadeOut + 0.3) { exit(code) }
    }
}

// MARK: - Snapshot

/// A stand-in for the desktop behind the panel: an offscreen render cannot
/// capture the live behind-window blur, so the snapshot draws the same view
/// tree over a wallpaper-like gradient with a tinted fill for the material.
struct SnapshotBackdrop<Content: View>: View {
    let dark: Bool
    @ViewBuilder let content: Content

    private var wallpaper: [Color] {
        dark
            ? [Color(red: 0.10, green: 0.11, blue: 0.24), Color(red: 0.07, green: 0.22, blue: 0.27)]
            : [Color(red: 0.72, green: 0.82, blue: 0.96), Color(red: 0.98, green: 0.86, blue: 0.80)]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
        content
            .background(shape.fill(dark ? Color(white: 0.15).opacity(0.90) : Color.white.opacity(0.84)))
            .clipShape(shape)
            .shadow(color: .black.opacity(dark ? 0.45 : 0.22), radius: 22, x: 0, y: 12)
            .padding(36)
            .background(
                ZStack {
                    LinearGradient(colors: wallpaper, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(Palette.accent.opacity(dark ? 0.28 : 0.30))
                        .frame(width: 260, height: 260).blur(radius: 70).offset(x: 130, y: -90)
                    Circle().fill(Color.blue.opacity(dark ? 0.30 : 0.22))
                        .frame(width: 240, height: 240).blur(radius: 80).offset(x: -140, y: 120)
                })
    }
}

enum Snapshot {
    static let scale: CGFloat = 2

    static func render(model: HUDModel, dark: Bool, to path: String) -> Bool {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        let root = SnapshotBackdrop(dark: dark) { HUDView(model: model, snapshot: true) }
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return false }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        return FileManager.default.createFile(atPath: path, contents: png)
    }
}
