import AppKit

@main
struct BuildIcon {
    static func main() throws {
        let target = URL(fileURLWithPath: CommandLine.arguments[1])
        for base in [16,32,128,256,512] {
            for scale in [1,2] {
                let size = CGFloat(base * scale)
                let image = NSImage(size: NSSize(width: size, height: size))
                image.lockFocus()
                let box = NSRect(x: size*0.075, y: size*0.075, width: size*0.85, height: size*0.85)
                HQMark.draw(in: box)
                image.unlockFocus()
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                image.draw(in: NSRect(origin: .zero, size: image.size))
                NSGraphicsContext.restoreGraphicsState()
                let file = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
                try rep.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent(file))
            }
        }
    }
}
