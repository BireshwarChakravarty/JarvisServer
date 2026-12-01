import AppKit
import ImageIO
import UniformTypeIdentifiers

/// JARVIS's app icon, drawn from scratch at build time: his mark (a bold ring, a glowing centre and
/// one red signal) on a graphite body with a faint dot-matrix grain. Following Apple's guidance: a
/// simple background, a few bold overlapping shapes, no text and no thin lines.
enum AppIcon {
    static func image(pixels n: Int) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(n) / 1024
        ctx.scaleBy(x: s, y: s)
        ctx.interpolationQuality = .high

        // the body: Apple's macOS grid (an 824-point squircle centred on a 1024 canvas), with a soft shadow
        let body = squircle(CGRect(x: 100, y: 100, width: 824, height: 824))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: CGColor(gray: 0, alpha: 0.45))
        ctx.addPath(body); ctx.setFillColor(CGColor(gray: 0.06, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        let graphite = CGGradient(colorsSpace: cs, colors: [CGColor(srgbRed: 0.17, green: 0.17, blue: 0.19, alpha: 1),
                                                            CGColor(srgbRed: 0.035, green: 0.035, blue: 0.04, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(graphite, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        // dot-matrix grain
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.055))
        var y: CGFloat = 117
        while y < 924 { var x: CGFloat = 117; while x < 924 { ctx.fillEllipse(in: CGRect(x: x - 3.2, y: y - 3.2, width: 6.4, height: 6.4)); x += 34 }; y += 34 }
        // a gentle light from above
        let sheen = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 0.10), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
        ctx.restoreGState()
        ctx.addPath(body); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10)); ctx.setLineWidth(2); ctx.strokePath()

        let c = CGPoint(x: 512, y: 512)
        // the centre: a white-hot glow and a solid heart
        let glow = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 0.55), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: c, startRadius: 40, endCenter: c, endRadius: 190, options: [])
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: c.x - 58, y: c.y - 58, width: 116, height: 116))
        // an inner ring of LEDs, brightest towards the signal, as in the Dot Matrix core
        for k in 0..<28 {
            let t = Double(k) / 28 * 2 * .pi
            let near = 0.5 + 0.5 * cos(t - .pi / 4)
            let p = CGPoint(x: c.x + CGFloat(cos(t)) * 150, y: c.y + CGFloat(sin(t)) * 150)
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.18 + 0.72 * pow(near, 2.2)))
            ctx.fillEllipse(in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
        }

        // the ring: brushed silver, bright at the top
        let ring = CGPath(ellipseIn: CGRect(x: c.x - 240, y: c.y - 240, width: 480, height: 480), transform: nil).copy(strokingWithWidth: 62, lineCap: .round, lineJoin: .round, miterLimit: 10)
        ctx.saveGState()
        ctx.addPath(ring); ctx.clip()
        let silver = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 0.78, alpha: 1), CGColor(gray: 0.93, alpha: 1)] as CFArray,
                                locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(silver, start: CGPoint(x: 512, y: 760), end: CGPoint(x: 512, y: 264), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()

        // the one red signal, riding the ring
        let a = CGFloat.pi / 4
        let p = CGPoint(x: c.x + cos(a) * 240, y: c.y + sin(a) * 240)
        let redGlow = CGGradient(colorsSpace: cs, colors: [CGColor(srgbRed: 0.95, green: 0.12, blue: 0.15, alpha: 0.6),
                                                           CGColor(srgbRed: 0.95, green: 0.12, blue: 0.15, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(redGlow, startCenter: p, startRadius: 30, endCenter: p, endRadius: 110, options: [])
        ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: p.x - 62, y: p.y - 62, width: 124, height: 124))      // a dark collar where it sits on the ring
        ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.11, blue: 0.14, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: p.x - 48, y: p.y - 48, width: 96, height: 96))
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
