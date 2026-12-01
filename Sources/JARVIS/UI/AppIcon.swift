import AppKit
import ImageIO
import UniformTypeIdentifiers

/// JARVIS's app icon, drawn from scratch at build time: his core (a luminous ice-blue orb with a
/// white-hot heart) inside the thin dial, with the gold "now" mark, on a deep night-blue body.
/// Following Apple's guidance: a simple background, a few bold shapes, no text, no fine detail.
enum AppIcon {
    static func image(pixels n: Int) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(n) / 1024
        ctx.scaleBy(x: s, y: s)
        ctx.interpolationQuality = .high
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
        func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations)! }

        // the body: Apple's macOS grid (an 824-point squircle on a 1024 canvas), with a soft shadow
        let body = squircle(CGRect(x: 100, y: 100, width: 824, height: 824))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: CGColor(gray: 0, alpha: 0.45))
        ctx.addPath(body); ctx.setFillColor(rgb(0.02, 0.03, 0.06)); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        ctx.drawLinearGradient(gradient([rgb(0.07, 0.11, 0.20), rgb(0.015, 0.02, 0.045)], [0, 1]),
                               start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        let c = CGPoint(x: 512, y: 512)
        // the room's light around him
        ctx.drawRadialGradient(gradient([rgb(0.20, 0.55, 1.0, 0.45), rgb(0.20, 0.55, 1.0, 0)], [0, 1]),
                               startCenter: c, startRadius: 0, endCenter: c, endRadius: 420, options: [])
        ctx.restoreGState()
        ctx.addPath(body); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10)); ctx.setLineWidth(2); ctx.strokePath()

        // the dial: a fine ring with the gold "now" mark
        ctx.setStrokeColor(rgb(0.56, 0.93, 1.0, 0.35)); ctx.setLineWidth(10)
        ctx.strokeEllipse(in: CGRect(x: c.x - 300, y: c.y - 300, width: 600, height: 600))
        let a = CGFloat.pi / 3
        ctx.setStrokeColor(rgb(1.0, 0.77, 0.42)); ctx.setLineWidth(22); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: c.x + cos(a) * 262, y: c.y + sin(a) * 262))
        ctx.addLine(to: CGPoint(x: c.x + cos(a) * 340, y: c.y + sin(a) * 340))
        ctx.strokePath()

        // the core: halo, ice-blue body, white-hot heart
        ctx.drawRadialGradient(gradient([rgb(0.30, 0.78, 1.0, 0.65), rgb(0.30, 0.78, 1.0, 0)], [0, 1]),
                               startCenter: c, startRadius: 150, endCenter: c, endRadius: 280, options: [])
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: c.x - 205, y: c.y - 205, width: 410, height: 410)); ctx.clip()
        ctx.drawRadialGradient(gradient([rgb(0.95, 1.0, 1.0), rgb(0.80, 0.96, 1.0), rgb(0.30, 0.78, 1.0), rgb(0.12, 0.42, 0.95)], [0, 0.18, 0.55, 1]),
                               startCenter: CGPoint(x: c.x - 30, y: c.y + 40), startRadius: 0, endCenter: c, endRadius: 210, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// A continuous-corner rounded square (superellipse), the shape of a macOS icon.
    static func squircle(_ r: CGRect) -> CGPath {
        let path = CGMutablePath()
        let n = 4.4, steps = 360
        let a = r.width / 2, b = r.height / 2, cx = r.midX, cy = r.midY
        for i in 0...steps {
            let t = Double(i) / Double(steps) * 2 * .pi
            let ct = cos(t), st = sin(t)
            let x = cx + a * CGFloat(copysign(pow(abs(ct), 2 / n), ct))
            let y = cy + b * CGFloat(copysign(pow(abs(st), 2 / n), st))
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }

    static func writePNG(_ img: CGImage, to url: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, img, nil)
        return CGImageDestinationFinalize(d)
    }

    /// Writes a complete .iconset folder (for iconutil).
    static func writeIconset(to dir: URL) -> Bool {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var ok = true
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                guard let img = image(pixels: base * scale) else { ok = false; continue }
                ok = writePNG(img, to: dir.appendingPathComponent(name)) && ok
            }
        }
        return ok
    }
}
