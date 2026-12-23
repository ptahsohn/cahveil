// Renders the DMG window background (1x and 2x): white, a soft blue glow where the
// CahVeil icon sits, and the install hints. Run: swift scripts/make-dmg-background.swift
import AppKit

let size = CGSize(width: 640, height: 400)
let iconCentre = CGPoint(x: 320, y: 262) // AppKit coordinates (bottom-left origin)

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()

    // Soft glow: a few overlapping radial gradients in CahVeil's blues.
    let blobs: [(CGFloat, CGFloat, NSColor)] = [
        (-38, 22, NSColor(red: 0.20, green: 0.85, blue: 1.00, alpha: 0.40)),  // cyan
        (40, 18, NSColor(red: 0.25, green: 0.45, blue: 1.00, alpha: 0.38)),   // blue
        (30, -36, NSColor(red: 0.55, green: 0.40, blue: 1.00, alpha: 0.26)),  // violet
        (-30, -30, NSColor(red: 0.30, green: 0.75, blue: 0.95, alpha: 0.28)), // teal
    ]
    for (dx, dy, color) in blobs {
        let c = CGPoint(x: iconCentre.x + dx, y: iconCentre.y + dy)
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: 135, options: [])
    }
    // Wash the glow back to white at the edges so it reads as light, not a blob.
    let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.cgColor] as CFArray, locations: [0.45, 1])!
    ctx.drawRadialGradient(fade, startCenter: iconCentre, startRadius: 0, endCenter: iconCentre, endRadius: 160, options: [.drawsAfterEndLocation])

    func text(_ s: String, y: CGFloat, size fontSize: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: weight),
                                                    .foregroundColor: color, .paragraphStyle: style]
        NSAttributedString(string: s, attributes: attrs).draw(in: CGRect(x: 20, y: y, width: 600, height: fontSize * 1.6))
    }
    text("Double-click CahVeil to open", y: 116, size: 22, weight: .semibold, color: NSColor(white: 0.12, alpha: 1))
    text("Installs itself to Applications", y: 92, size: 14, weight: .regular, color: NSColor(white: 0.40, alpha: 1))
    text("Blocked the first time? System Settings › Privacy & Security › Open Anyway", y: 52, size: 11.5, weight: .regular,
         color: NSColor(red: 0.20, green: 0.45, blue: 0.85, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/dmg")
try! render(scale: 1).write(to: out.appendingPathComponent("background.png"))
try! render(scale: 2).write(to: out.appendingPathComponent("background@2x.png"))
print("Wrote \(out.path)/background.png and background@2x.png")
