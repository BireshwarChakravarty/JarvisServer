import SwiftUI

/// The reactive core: drawn every frame from the time, the phase and the live audio level.
/// Each theme has its own, built from scratch.
struct CoreView: View {
    let theme: Theme
    let phase: CorePhase
    /// (microphone, voice) loudness 0…1, read each frame without republishing the view.
    let levels: () -> (Float, Float)
    var still: Date? = nil              // a fixed moment, for snapshots

    var body: some View {
        if let still {
            canvas(at: still)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in canvas(at: ctx.date) }
        }
    }

    private func canvas(at date: Date) -> some View {
        Canvas { gc, size in
            let (mic, out) = levels()
            let raw = Double(phase == .speaking ? out : (phase == .listening ? mic : 0))
            let k = CoreKit(gc: gc, size: size, t: date.timeIntervalSinceReferenceDate, date: date,
                            level: min(1, max(0, raw * 1.6)), phase: phase, theme: theme)
            switch theme.style {
            case .dotMatrix: k.dotMatrix()
            case .stark: k.stark()
            case .glass: k.glass()
            case .hologram: k.hologram()
            case .chronograph: k.chronograph()
            }
        }
    }
}

/// Drawing helpers shared by the cores.
private struct CoreKit {
    let gc: GraphicsContext
    let size: CGSize
    let t: Double
    let date: Date
    let level: Double
    let phase: CorePhase
    let theme: Theme

    var c: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    var R: Double { Double(min(size.width, size.height)) / 2 }
    var on: Double { phase == .off ? 0.35 : 1 }

    func pt(_ a: Double, _ r: Double) -> CGPoint { CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }
    func ring(_ r: Double) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2) }
    func disc(_ p: CGPoint, _ d: Double) -> Path { Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)) }
    func arc(_ r: Double, _ a0: Double, _ a1: Double) -> Path {
        var p = Path(); p.addArc(center: c, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false); return p
    }
    func line(_ a: CGPoint, _ b: CGPoint) -> Path { var p = Path(); p.move(to: a); p.addLine(to: b); return p }
    /// A smooth pseudo-spectrum value 0…1 for band k.
    func band(_ k: Double, speed: Double = 1) -> Double {
        let a = 0.5 + 0.5 * sin(k * 1.7 + t * 5.1 * speed)
        let b = 0.5 + 0.5 * sin(k * 0.37 - t * 3.3 * speed)
        return a * b
    }

    // MARK: Dot Matrix — an LED disc: ripple, VU, comet, equaliser

    func dotMatrix() {
        let r = R * 0.98
        let n = 12
        let step = r / Double(n)
        let dot = step * 0.58
        let unlit = Color(white: 1, opacity: 0.085)
        let white = theme.primary, red = theme.accent
        // the speaking equaliser: one height per column, mirrored about the middle row
        var heights: [Int: Double] = [:]
        if phase == .speaking {
            for i in -n...n { heights[i] = (0.12 + 0.88 * level) * (0.25 + 0.75 * band(Double(i) * 0.9, speed: 1.4)) }
        }
        for i in -n...n {
            for j in -n...n {
                let x = Double(i) * step, y = Double(j) * step
                let d = (x * x + y * y).squareRoot() / r
                guard d <= 0.97 else { continue }
                var b = 0.0
                var isRed = false
                switch phase {
                case .idle:
                    let w = 0.5 + 0.5 * sin(t * 1.1 - d * 8)
                    b = pow(w, 8) * 0.5 * (1 - d * 0.45)
                    if i == 0 && j == 0 { b = 0.9 }
                case .listening:
                    let reach = 0.22 + level * 0.8
                    if d < reach { b = 0.3 + 0.7 * (1 - d / reach) }
                    if d > 0.88 { b = max(b, 0.35 + 0.25 * sin(t * 4 + atan2(y, x) * 2)) }
                case .thinking:
                    if d > 0.42 {
                        var behind = (t * 3.2 - atan2(y, x)).truncatingRemainder(dividingBy: 2 * .pi)
                        if behind < 0 { behind += 2 * .pi }
                        b = exp(-behind * 1.5) * (0.35 + 0.65 * d)
                        isRed = behind < 0.16 && d > 0.7
                    }
                case .speaking:
                    let h = heights[i] ?? 0
                    let row = abs(Double(j)) / Double(n)
                    if row <= h { b = 1 - row * 0.35; isRed = h - row < 1.0 / Double(n) && h > 0.3 }
                case .off:
                    b = 0
                case .problem:
                    isRed = d > 0.84 && sin(t * 4) > -0.2
                    b = isRed ? 1 : 0
                }
                let p = CGPoint(x: c.x + x, y: c.y + y)
                if isRed {
                    gc.fill(disc(p, dot * 1.05), with: .color(red))
                } else if b > 0.03 {
                    gc.fill(disc(p, dot), with: .color(white.opacity(0.10 + 0.90 * min(1, b))))
                } else {
                    gc.fill(disc(p, dot * 0.9), with: .color(unlit))
                }
            }
        }
        // the single red signal: one LED travelling the rim while he waits or listens
        if phase == .idle || phase == .listening {
            let a = t * 0.7
            let gx = (cos(a) * r * 0.9 / step).rounded() * step, gy = (sin(a) * r * 0.9 / step).rounded() * step
            gc.fill(disc(CGPoint(x: c.x + gx, y: c.y + gy), dot * 1.05), with: .color(red))
        }
    }

    // MARK: Stark — a refined arc reactor: hairline gold, ten coils, a white-hot heart

    func stark() {
        let r = R * 0.97
        let red = theme.primary, gold = theme.accent
        let spin = phase == .thinking ? 1.1 : (phase == .off ? 0 : 0.06)

        // bezel: a hairline and 120 fine graduations
        gc.stroke(Path(ellipseIn: ring(r)), with: .color(gold.opacity(0.45 * on)), lineWidth: 0.7)
        for k in 0..<120 {
            let a = Double(k) / 120 * 2 * .pi + t * spin * 0.4
            let major = k % 10 == 0
            gc.stroke(line(pt(a, r * (major ? 0.90 : 0.935)), pt(a, r * 0.97)),
                      with: .color(gold.opacity((major ? 0.85 : 0.28) * on)), lineWidth: major ? 1.2 : 0.6)
        }
        // two counter-rotating arcs, each ending in a bead
        for k in 0..<2 {
            let a0 = -t * spin * 1.8 + Double(k) * .pi
            gc.stroke(arc(r * 0.855, a0, a0 + 1.2), with: .color(gold.opacity(0.75 * on)), lineWidth: 1.1)
            gc.fill(disc(pt(a0 + 1.2, r * 0.855), 3.2), with: .color(gold.opacity(on)))
        }
        // the spectrum: 96 hairline bars from red to gold
        for k in 0..<96 {
            let a = Double(k) / 96 * 2 * .pi - .pi / 2
            let n = band(Double(k))
            let reach: Double
            switch phase {
            case .speaking, .listening: reach = 0.012 + level * 0.17 * n
            case .thinking: reach = 0.012 + 0.07 * pow(0.5 + 0.5 * sin(Double(k) / 4 - t * 8), 3)
            default: reach = 0.008 + 0.012 * n
            }
            gc.stroke(line(pt(a, r * 0.64), pt(a, r * (0.64 + reach))),
                      with: .color((n > 0.5 ? gold : red).opacity((0.5 + 0.5 * n) * on)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        gc.stroke(Path(ellipseIn: ring(r * 0.615)), with: .color(gold.opacity(0.35 * on)), lineWidth: 0.6)

        // ten coils around the core, deep red with gold edges
        let coilSpin = t * (phase == .thinking ? 0.7 : 0.04) * (phase == .off ? 0 : 1)
        let glow = phase == .problem ? 0.5 + 0.5 * sin(t * 4) : max(level, phase == .idle ? 0.25 + 0.15 * sin(t * 1.3) : 0.3)
        for k in 0..<10 {
            let a = Double(k) / 10 * 2 * .pi + coilSpin
            var coil = Path()
            coil.addArc(center: c, radius: r * 0.53, startAngle: .radians(a - 0.24), endAngle: .radians(a + 0.24), clockwise: false)
            coil.addArc(center: c, radius: r * 0.37, startAngle: .radians(a + 0.20), endAngle: .radians(a - 0.20), clockwise: true)
            coil.closeSubpath()
            gc.fill(coil, with: .linearGradient(Gradient(colors: [red.opacity((0.35 + 0.45 * glow) * on), Color(red: 0.25, green: 0.02, blue: 0.04).opacity(on)]),
                                                startPoint: pt(a, r * 0.53), endPoint: pt(a, r * 0.37)))
            gc.stroke(coil, with: .color(gold.opacity(0.55 * on)), lineWidth: 0.7)
        }
        gc.stroke(Path(ellipseIn: ring(r * 0.335)), with: .color(gold.opacity(0.6 * on)), lineWidth: 0.8)

        // speaking: heat rippling outwards
        if phase == .speaking {
            for k in 0..<3 {
                let f = (t * 0.7 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                gc.stroke(Path(ellipseIn: ring(r * (0.24 + 0.36 * f))), with: .color(Color.white.opacity((1 - f) * (0.12 + 0.35 * level))), lineWidth: 1)
            }
        }
        // the heart: a soft bloom and a white-hot centre
        var bloom = gc
        bloom.blendMode = .plusLighter
        let pulse = phase == .off ? 0 : (phase == .idle ? 0.5 + 0.5 * sin(t * 1.3) : max(level, 0.35))
        bloom.fill(Path(ellipseIn: ring(r * 0.5)), with: .radialGradient(
            Gradient(colors: [red.opacity((0.35 + 0.25 * pulse) * on), red.opacity(0)]), center: c, startRadius: 0, endRadius: r * 0.5))
        let h = r * (0.19 + 0.03 * pulse)
        bloom.fill(Path(ellipseIn: ring(h)), with: .radialGradient(
            Gradient(stops: [.init(color: .white.opacity(on), location: 0), .init(color: Color(red: 1, green: 0.86, blue: 0.82).opacity(0.9 * on), location: 0.35),
                             .init(color: red.opacity(0.8 * on), location: 0.75), .init(color: red.opacity(0), location: 1)]),
            center: c, startRadius: 0, endRadius: h))
        gc.stroke(Path(ellipseIn: ring(r * 0.215)), with: .color(Color.white.opacity(0.35 * on)), lineWidth: 0.7)
    }

    // MARK: Glass — an aurora sealed in a glass sphere

    func glass() {
        let r = R * 0.9
        let speed = phase == .thinking ? 1.4 : (phase == .off ? 0 : 0.3)
        let swell = 1 + level * 0.3
        let hues: [Color] = [Color(red: 0.36, green: 0.43, blue: 1.0), Color(red: 0.70, green: 0.38, blue: 1.0),
                             Color(red: 0.22, green: 0.84, blue: 1.0), Color(red: 1.0, green: 0.42, blue: 0.68)]
        let sphere = Path(ellipseIn: ring(r))
        // a deep inner shadow so the colours sit inside something
        gc.fill(sphere, with: .radialGradient(Gradient(colors: [Color(white: 0.10, opacity: 0.6), Color(white: 0, opacity: 0.85)]),
                                              center: c, startRadius: 0, endRadius: r))
        var aurora = gc
        aurora.clip(to: sphere)
        aurora.blendMode = .plusLighter
        for (i, hue) in hues.enumerated() {
            let dir = i % 2 == 0 ? 1.0 : -1.0
            let a = t * speed * dir * (1 + 0.25 * Double(i)) + Double(i) * .pi / 2
            let centre = CGPoint(x: c.x + cos(a) * r * 0.28 * swell, y: c.y + sin(a) * r * 0.28 * swell)
            let br = r * (0.62 + 0.06 * sin(t * 0.8 + Double(i))) * (0.92 + 0.18 * level)
            let s = phase == .off ? 0.25 : 0.75
            aurora.fill(Path(ellipseIn: CGRect(x: centre.x - br, y: centre.y - br, width: br * 2, height: br * 2)),
                        with: .radialGradient(Gradient(stops: [.init(color: hue.opacity(s), location: 0), .init(color: hue.opacity(s * 0.35), location: 0.5),
                                                              .init(color: hue.opacity(0), location: 1)]), center: centre, startRadius: 0, endRadius: br))
        }
        // the glass: a rim, a soft specular highlight and a bright lower edge
        gc.stroke(sphere, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.06), Color.white.opacity(0.30)]),
                                                startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)),
                  lineWidth: 1.2 + level * 1.5)
        let hi = CGRect(x: c.x - r * 0.62, y: c.y - r * 0.86, width: r * 1.0, height: r * 0.62)
        gc.fill(Path(ellipseIn: hi), with: .linearGradient(Gradient(colors: [Color.white.opacity(0.30), Color.white.opacity(0)]),
                                                           startPoint: CGPoint(x: hi.midX, y: hi.minY), endPoint: CGPoint(x: hi.midX, y: hi.maxY)))
        // thinking: light running round the rim; speaking: rings breathing out
        if phase == .thinking {
            let a0 = t * 2.6
            gc.stroke(arc(r, a0, a0 + 0.9), with: .color(Color.white.opacity(0.9)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        if phase == .speaking || phase == .listening {
            for k in 0..<2 {
                let f = (t * 0.55 + Double(k) / 2).truncatingRemainder(dividingBy: 1)
                gc.stroke(Path(ellipseIn: ring(r * (1.0 + 0.1 * f))), with: .color(Color.white.opacity((1 - f) * 0.35 * level)), lineWidth: 1)
            }
        }
    }

    // MARK: Hologram — a wireframe globe, a sweep and telemetry

    func hologram() {
        let r = R * 0.96
        let cyan = theme.primary, amber = theme.accent
        let spin = phase == .thinking ? 0.9 : (phase == .off ? 0 : 0.15)

        // a sweep, like a scope
        if phase != .off {
            let sweep = t * (phase == .thinking ? 2.4 : 0.7)
            gc.fill(Path(ellipseIn: ring(r * 0.98)), with: .conicGradient(
                Gradient(stops: [.init(color: cyan.opacity(0), location: 0), .init(color: cyan.opacity(0), location: 0.80), .init(color: cyan.opacity(0.22), location: 1)]),
                center: c, angle: .radians(sweep)))
        }
        // outer frame: hairline, four brackets, graduations
        gc.stroke(Path(ellipseIn: ring(r)), with: .color(cyan.opacity(0.35 * on)), lineWidth: 0.6)
        for k in 0..<4 {
            let a0 = Double(k) * .pi / 2 + .pi / 4 - 0.28 + t * spin * 0.3
            gc.stroke(arc(r * 0.95, a0, a0 + 0.56), with: .color(cyan.opacity(0.9 * on)), style: StrokeStyle(lineWidth: 2, lineCap: .butt))
        }
        for k in 0..<72 {
            let a = Double(k) / 72 * 2 * .pi
            gc.stroke(line(pt(a, r * (k % 6 == 0 ? 0.84 : 0.865)), pt(a, r * 0.885)), with: .color(cyan.opacity((k % 6 == 0 ? 0.7 : 0.3) * on)), lineWidth: 0.7)
        }
        var dashes = Path(); dashes.addArc(center: c, radius: r * 0.79, startAngle: .radians(-t * spin), endAngle: .radians(-t * spin + 2 * .pi), clockwise: false)
        gc.stroke(dashes, with: .color(cyan.opacity(0.45 * on)), style: StrokeStyle(lineWidth: 1, dash: [7, 5]))

        // the voice: a waveform ring
        var wave = Path()
        let amp = 0.015 + level * 0.09
        for k in 0...180 {
            let a = Double(k) / 180 * 2 * .pi
            let rr = r * (0.68 + amp * sin(a * 9 + t * 6) * (0.5 + 0.5 * sin(a * 3 - t * 2)))
            let p = pt(a, rr)
            if k == 0 { wave.move(to: p) } else { wave.addLine(to: p) }
        }
        gc.stroke(wave, with: .color(cyan.opacity(0.85 * on)), lineWidth: 1.1)

        // the globe: meridians turning, parallels fixed
        let g = r * 0.52
        gc.stroke(Path(ellipseIn: ring(g)), with: .color(cyan.opacity(0.7 * on)), lineWidth: 1)
        for k in 0..<8 {
            let phi = t * 0.35 * (phase == .off ? 0 : 1) * (phase == .thinking ? 3 : 1) + Double(k) * .pi / 8
            let w = g * abs(cos(phi))
            gc.stroke(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - g, width: w * 2, height: g * 2)), with: .color(cyan.opacity(0.22 * on)), lineWidth: 0.6)
        }
        for lat in [-60.0, -30, 0, 30, 60] {
            let y = g * sin(lat * .pi / 180), hw = g * cos(lat * .pi / 180)
            gc.stroke(Path(ellipseIn: CGRect(x: c.x - hw, y: c.y - y - hw * 0.16, width: hw * 2, height: hw * 0.32)), with: .color(cyan.opacity(0.18 * on)), lineWidth: 0.6)
        }
        // an amber target riding the globe
        let ta = t * 0.5
        let tp = CGPoint(x: c.x + g * 0.62 * cos(ta), y: c.y + g * 0.35 * sin(ta * 1.3))
        gc.stroke(Path(ellipseIn: CGRect(x: tp.x - 6, y: tp.y - 6, width: 12, height: 12)), with: .color(amber.opacity(on)), lineWidth: 1)
        gc.fill(disc(tp, 2.6), with: .color(amber.opacity(on)))
        gc.stroke(line(CGPoint(x: c.x - 5, y: c.y), CGPoint(x: c.x + 5, y: c.y)), with: .color(cyan.opacity(0.8 * on)), lineWidth: 0.8)
        gc.stroke(line(CGPoint(x: c.x, y: c.y - 5), CGPoint(x: c.x, y: c.y + 5)), with: .color(cyan.opacity(0.8 * on)), lineWidth: 0.8)

        // telemetry in the corners
        let az = (t * 12).truncatingRemainder(dividingBy: 360)
        let mono = Font.system(size: max(7, R * 0.045), weight: .regular, design: .monospaced)
        gc.draw(Text(String(format: "AZ %05.1f", az)).font(mono).foregroundColor(cyan.opacity(0.75 * on)),
                at: CGPoint(x: c.x - r * 0.98, y: c.y - r * 0.98), anchor: .topLeading)
        gc.draw(Text(String(format: "LV %.2f", level)).font(mono).foregroundColor(cyan.opacity(0.75 * on)),
                at: CGPoint(x: c.x + r * 0.98, y: c.y + r * 0.98), anchor: .bottomTrailing)
        let tag: String
        switch phase {
        case .idle: tag = "STBY"
        case .listening: tag = "RCV"
        case .thinking: tag = "PROC"
        case .speaking: tag = "TX"
        case .off: tag = "OFF"
        case .problem: tag = "FAULT"
        }
        gc.draw(Text("◆ " + tag).font(mono).foregroundColor((phase == .problem ? amber : cyan).opacity(0.85)),
                at: CGPoint(x: c.x + r * 0.98, y: c.y - r * 0.98), anchor: .topTrailing)
    }

    // MARK: Chronograph — a watch dial that tells the time and listens

    func chronograph() {
        let r = R * 0.97
        let gold = theme.primary, red = theme.accent
        // lacquer dial with a sunburst sheen
        gc.fill(Path(ellipseIn: ring(r)), with: .radialGradient(Gradient(colors: [Color(white: 0.105), Color(white: 0.035)]), center: CGPoint(x: c.x, y: c.y - r * 0.3), startRadius: 0, endRadius: r * 1.2))
        gc.stroke(Path(ellipseIn: ring(r)), with: .linearGradient(Gradient(colors: [gold.opacity(0.9), gold.opacity(0.25), gold.opacity(0.7)]),
                                                                  startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)), lineWidth: 1.4)

        // guilloché: a rosette of fine circles in the centre field
        var field = gc
        field.clip(to: Path(ellipseIn: ring(r * 0.6)))
        let rot = t * (phase == .thinking ? 0.5 : 0.02) * (phase == .off ? 0 : 1)
        for k in 0..<44 {
            let a = Double(k) / 44 * 2 * .pi + rot
            let cc = CGPoint(x: c.x + cos(a) * r * 0.16, y: c.y + sin(a) * r * 0.16)
            field.stroke(Path(ellipseIn: CGRect(x: cc.x - r * 0.3, y: cc.y - r * 0.3, width: r * 0.6, height: r * 0.6)), with: .color(gold.opacity(0.085)), lineWidth: 0.5)
        }
        gc.stroke(Path(ellipseIn: ring(r * 0.6)), with: .color(gold.opacity(0.35)), lineWidth: 0.6)

        // the minute track; while he talks or listens it lights with the voice
        gc.stroke(Path(ellipseIn: ring(r * 0.93)), with: .color(gold.opacity(0.4)), lineWidth: 0.5)
        gc.stroke(Path(ellipseIn: ring(r * 0.87)), with: .color(gold.opacity(0.4)), lineWidth: 0.5)
        for k in 0..<60 {
            let a = Double(k) / 60 * 2 * .pi - .pi / 2
            var o = 0.55
            if phase == .speaking || phase == .listening { o = 0.25 + 0.75 * min(1, level * 1.3 * band(Double(k) * 0.6)) }
            gc.stroke(line(pt(a, r * 0.875), pt(a, r * 0.925)), with: .color(gold.opacity(o)), lineWidth: k % 5 == 0 ? 1.2 : 0.6)
        }
        // applied indices: polished bars with a bright bevel
        for k in 0..<12 where k != 6 {
            let a = Double(k) / 12 * 2 * .pi - .pi / 2
            let w = (k % 3 == 0) ? r * 0.034 : r * 0.024
            let offsets: [Double] = k == 0 ? [-0.035, 0.035] : [0]
            for o in offsets {
                let aa = a + o
                var bar = Path()
                let p1 = pt(aa, r * 0.70), p2 = pt(aa, r * 0.83)
                let nx = -sin(aa) * w / 2, ny = cos(aa) * w / 2
                bar.move(to: CGPoint(x: p1.x + nx, y: p1.y + ny)); bar.addLine(to: CGPoint(x: p2.x + nx, y: p2.y + ny))
                bar.addLine(to: CGPoint(x: p2.x - nx, y: p2.y - ny)); bar.addLine(to: CGPoint(x: p1.x - nx, y: p1.y - ny)); bar.closeSubpath()
                gc.fill(bar, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.95), gold, gold.opacity(0.55)]),
                                                   startPoint: CGPoint(x: p1.x + nx, y: p1.y + ny), endPoint: CGPoint(x: p1.x - nx, y: p1.y - ny)))
            }
        }
        // name plate
        let serif = Font.system(size: max(7, R * 0.06), weight: .regular, design: .serif)
        gc.draw(Text("J A R V I S").font(serif).foregroundColor(gold.opacity(0.9)), at: CGPoint(x: c.x, y: c.y - r * 0.33))
        gc.draw(Text("MARK  IV").font(.system(size: max(5, R * 0.032), weight: .medium, design: .default)).foregroundColor(gold.opacity(0.55)),
                at: CGPoint(x: c.x, y: c.y - r * 0.25))

        // the sub-dial at six: a power-reserve gauge for the voice
        let sc = CGPoint(x: c.x, y: c.y + r * 0.42), sr = r * 0.17
        gc.fill(Path(ellipseIn: CGRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)), with: .color(Color(white: 0.02, opacity: 0.8)))
        gc.stroke(Path(ellipseIn: CGRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)), with: .color(gold.opacity(0.5)), lineWidth: 0.6)
        for k in 0...10 {
            let a = .pi * 0.75 + Double(k) / 10 * .pi * 1.5
            let p1 = CGPoint(x: sc.x + cos(a) * sr * 0.78, y: sc.y + sin(a) * sr * 0.78), p2 = CGPoint(x: sc.x + cos(a) * sr * 0.92, y: sc.y + sin(a) * sr * 0.92)
            gc.stroke(line(p1, p2), with: .color(gold.opacity(k % 5 == 0 ? 0.9 : 0.45)), lineWidth: k % 5 == 0 ? 1 : 0.5)
        }
        let gauge: Double = phase == .thinking ? 0.5 + 0.45 * sin(t * 5) : (phase == .off ? 0 : level)
        let ga = .pi * 0.75 + gauge * .pi * 1.5
        gc.stroke(line(sc, CGPoint(x: sc.x + cos(ga) * sr * 0.85, y: sc.y + sin(ga) * sr * 0.85)), with: .color(red), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        gc.fill(disc(sc, 3), with: .color(gold))

        // hands: the real time
        let cal = Calendar.current
        let hh = Double(cal.component(.hour, from: date) % 12), mm = Double(cal.component(.minute, from: date))
        let ss = Double(cal.component(.second, from: date)) + date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        func hand(_ a: Double, _ len: Double, _ w: Double) {
            let tip = pt(a, len), tail = pt(a + .pi, r * 0.08)
            let nx = -sin(a) * w / 2, ny = cos(a) * w / 2
            var p = Path()
            p.move(to: CGPoint(x: tail.x + nx, y: tail.y + ny)); p.addLine(to: tip); p.addLine(to: CGPoint(x: tail.x - nx, y: tail.y - ny)); p.closeSubpath()
            gc.fill(p, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.95), gold]), startPoint: CGPoint(x: c.x + nx, y: c.y + ny), endPoint: CGPoint(x: c.x - nx, y: c.y - ny)))
            gc.stroke(line(pt(a, r * 0.06), pt(a, len * 0.8)), with: .color(Color(white: 0.06, opacity: 0.6)), lineWidth: 0.6)
        }
        hand(-.pi / 2 + (hh + mm / 60) / 12 * 2 * .pi, r * 0.46, r * 0.055)
        hand(-.pi / 2 + (mm + ss / 60) / 60 * 2 * .pi, r * 0.72, r * 0.04)
        // the red chronograph hand: seconds, or racing while he thinks
        let sa = phase == .thinking ? t * 4 : -.pi / 2 + ss / 60 * 2 * .pi
        gc.stroke(line(pt(sa + .pi, r * 0.18), pt(sa, r * 0.88)), with: .color(red), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        gc.fill(disc(pt(sa + .pi, r * 0.14), 5), with: .color(red))
        gc.fill(disc(c, 7), with: .color(gold))
        gc.fill(disc(c, 3), with: .color(red))
    }
}
