// Renders AFMacFan's app icon and writes AppIcon.icns.  Usage: swift make-icon.swift <out.icns>
import AppKit

func render(size px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // Squircle base (macOS icon grid: 824pt body inside 1024 canvas).
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill(); shape.fill()
    ctx.restoreGState()

    ctx.saveGState()
    shape.addClip()
    NSGradient(colors: [NSColor(red: 0.13, green: 0.17, blue: 0.29, alpha: 1),
                        NSColor(red: 0.03, green: 0.05, blue: 0.11, alpha: 1)])!.draw(in: body, angle: -90)
    // Heat glow behind the fan.
    NSGradient(colors: [NSColor(red: 1.0, green: 0.42, blue: 0.16, alpha: 0.55),
                        NSColor(red: 1.0, green: 0.30, blue: 0.10, alpha: 0)])!
        .draw(fromCenter: CGPoint(x: 512, y: 500), radius: 0, toCenter: CGPoint(x: 512, y: 500), radius: 330, options: [])
    ctx.restoreGState()

    // Temperature gauge arc: 270° sweep, cool cyan → hot red.
    let c = CGPoint(x: 512, y: 512), r: CGFloat = 318, w: CGFloat = 42
    ctx.setLineCap(.round)
    ctx.setLineWidth(w)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.addArc(center: c, radius: r, startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
    ctx.strokePath()
    let stops: [(CGFloat, NSColor)] = [(0, NSColor(red: 0.20, green: 0.85, blue: 1.0, alpha: 1)),
                                       (0.5, NSColor(red: 1.0, green: 0.80, blue: 0.20, alpha: 1)),
                                       (1, NSColor(red: 1.0, green: 0.25, blue: 0.22, alpha: 1))]
    let fill: CGFloat = 0.78, segments = 120
    let start = CGFloat.pi * 1.25, sweep = CGFloat.pi * 1.5 * fill
    for i in 0..<segments {
        let t0 = CGFloat(i) / CGFloat(segments), t1 = CGFloat(i + 1) / CGFloat(segments)
        // interpolate colour along the arc
        let k = stops.lastIndex { $0.0 <= t0 } ?? 0, n = min(k + 1, stops.count - 1)
        let span = max(0.0001, stops[n].0 - stops[k].0), f = (t0 - stops[k].0) / span
        let col = stops[k].1.blended(withFraction: min(1, f), of: stops[n].1)!
        ctx.setStrokeColor(col.cgColor)
        ctx.setLineCap(i == 0 || i == segments - 1 ? .round : .butt)
        ctx.addArc(center: c, radius: r, startAngle: start - sweep * t0, endAngle: start - sweep * t1 - 0.004, clockwise: true)
        ctx.strokePath()
    }

    // Fan glyph.
    let cfg = NSImage.SymbolConfiguration(pointSize: 360, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let fan = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let sz = fan.size, scale = 430 / max(sz.width, sz.height)
        let rect = CGRect(x: 512 - sz.width * scale / 2, y: 512 - sz.height * scale / 2,
                          width: sz.width * scale, height: sz.height * scale)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        fan.draw(in: rect)
        ctx.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AFMacFan-\(getpid()).iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! render(size: base * scale).representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}
try! render(size: 1024).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: out).deletingPathExtension().appendingPathExtension("png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "wrote \(out)" : "iconutil failed")
