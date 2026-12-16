import AppKit

enum HQMark {
    static func title(waiting: Int, online: Bool) -> String {
        if !online { return " HQ !" }
        return waiting > 0 ? " HQ · \(waiting)" : " HQ"
    }

    static func image(size: CGFloat, alert: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(in: rect, alert: alert)
            return true
        }
        // A template would erase the contrast between the white tiles and their background.
        image.isTemplate = false
        image.accessibilityDescription = "Claude Code HQ"
        return image
    }

    static func draw(in box: CGRect, alert: Bool = false) {
        let unit = box.width / 18
        let frame = NSBezierPath(roundedRect: box, xRadius: 4.6 * unit, yRadius: 4.6 * unit)
        let top = NSColor(srgbRed: 1, green: alert ? 0.42 : 0.61, blue: 0.32, alpha: 1)
        let bottom = NSColor(srgbRed: alert ? 0.85 : 0.95, green: alert ? 0.10 : 0.29, blue: 0.20, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: frame, angle: -65)
        NSColor.white.setFill()
        func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let rect = CGRect(x: box.minX + x*unit, y: box.minY + y*unit, width: w*unit, height: h*unit)
            NSBezierPath(roundedRect: rect, xRadius: 1.25*unit, yRadius: 1.25*unit).fill()
        }
        tile(3, 3, 5, 12)
        tile(10, 10, 5, 5)
        tile(10, 3, 5, 5)
    }
}
