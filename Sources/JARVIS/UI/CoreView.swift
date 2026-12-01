import SwiftUI

/// JARVIS's core: a living, liquid orb, drawn every frame from the time, the state and the voice.
/// Around it, when there's room, three instruments with a purpose:
///   the voice ring   — hairlines that move with your voice (your colour) or his (his colour)
///   the work arc     — turns while he thinks
///   the dial         — a 12-hour clock centred on now, with today's meetings as arcs
struct CoreView: View {
    let theme: Theme
    let phase: CorePhase
    /// (microphone, voice) loudness 0…1, read each frame.
    let levels: () -> (Float, Float)
    var still: Date? = nil
    var meetings: [Meeting] = []
    /// The rings around the orb (off for small sizes).
    var instruments = true

    struct Meeting: Equatable { let start: Date; let end: Date }

    var body: some View {
        if let still {
            canvas(still)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in canvas(ctx.date) }
        }
    }

    private func canvas(_ date: Date) -> some View {
        Canvas { gc, size in
            let (mic, out) = levels()
            let level = Double(phase == .speaking ? out : (phase == .listening ? mic : 0))
            Orb(gc: gc, size: size, t: date.timeIntervalSinceReferenceDate, date: date, level: min(1, level * 1.8),
                phase: phase, theme: theme, instruments: instruments, meetings: meetings).draw()
        }
        .accessibilityLabel("JARVIS")
        .accessibilityValue(phaseName)
    }

    private var phaseName: String {
        switch phase {
        case .idle: return "waiting"
        case .listening: return "listening"
        case .thinking: return "thinking"
        case .speaking: return "speaking"
        case .off: return "not listening"
        case .problem: return "needs attention"
        }
    }
}

private struct Orb {
    let gc: GraphicsContext
    let size: CGSize
    let t: Double
    let date: Date
    let level: Double
    let phase: CorePhase
    let theme: Theme
    let instruments: Bool
    let meetings: [CoreView.Meeting]

    var c: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    var R: Double { Double(min(size.width, size.height)) / 2 }
    func pt(_ a: Double, _ r: Double) -> CGPoint { CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }
    func ring(_ r: Double) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2) }
    func line(_ a: CGPoint, _ b: CGPoint) -> Path { var p = Path(); p.move(to: a); p.addLine(to: b); return p }

    /// How alive he is right now (0 at rest … 1 speaking loudly).
    var energy: Double {
        switch phase {
        case .idle: return 0.25 + 0.08 * sin(t * 1.1)
        case .listening: return 0.45 + 0.55 * level
        case .thinking: return 0.6
        case .speaking: return 0.5 + 0.5 * level
        case .off: return 0.08
        case .problem: return 0.4 + 0.2 * sin(t * 3)
        }
    }

    func draw() {
        // without rings the orb is a little larger, but its glow must still fade out inside the frame
        // (anything drawn past the edge is cut off square)
        let r = R * (instruments ? 0.46 : 0.56)
        let (hot, body, halo) = theme.core(phase)
        var glow = gc
        glow.blendMode = .plusLighter

        // the halo
        let haloR = min(r * 2.0, R)
        glow.fill(Path(ellipseIn: ring(haloR)), with: .radialGradient(
            Gradient(colors: [halo.opacity(0.30 + 0.35 * energy), halo.opacity(0)]), center: c, startRadius: r * 0.4, endRadius: haloR))

        // the liquid body: an edge that breathes at rest and swells softly with the voice.
        // Mixed, drifting harmonics so it never settles into a regular shape.
        let speed = phase == .thinking ? 2.2 : (phase == .off ? 0.15 : 0.7)
        func radius(_ a: Double) -> Double {
            var w = 0.011 * sin(2 * a + t * speed) + 0.007 * sin(3 * a - t * speed * 1.3)
            w += level * (0.020 * sin(3 * a + t * 4.3) + 0.013 * sin(5 * a - t * 5.1) + 0.009 * sin(2 * a + t * 2.2))
            return r * (1 + w + 0.012 * sin(t * 1.2) + 0.035 * level)
        }
        var edge = Path()
        let n = 120
        for k in 0...n {
            let a = Double(k) / Double(n) * 2 * .pi
            let p = pt(a, radius(a))
            if k == 0 { edge.move(to: p) } else { edge.addLine(to: p) }
        }
        edge.closeSubpath()

        if theme.dots {
            // Dot Matrix: the orb as a grid of lights, brightest at its heart, a wave of light
            // passing through as he speaks
            let step = max(4.0, r / 8.5)
            let cols = Int((r * 1.2) / step) + 1
            for i in -cols...cols {
                for j in -cols...cols {
                    let x = Double(i) * step, y = Double(j) * step
                    let d = (x * x + y * y).squareRoot()
                    let a = atan2(y, x)
                    let edgeR = radius(a)
                    guard d <= edgeR - step * 0.3 else { continue }
                    let depth = 1 - d / edgeR                       // 1 at the heart, 0 at the rim
                    let wave = 0.5 + 0.5 * sin(d / step * 0.9 - t * (2 + 6 * level))
                    let swirl = 0.5 + 0.5 * sin(a * 2 + t * speed * 1.5)
                    var v = 0.18 + 0.62 * pow(depth, 0.8) + 0.12 * swirl * energy + 0.25 * wave * level
                    v = min(1, v)
                    let dr = step * (0.16 + 0.24 * v)
                    let p = CGPoint(x: c.x + x, y: c.y + y)
                    gc.fill(Path(ellipseIn: CGRect(x: p.x - dr, y: p.y - dr, width: dr * 2, height: dr * 2)),
                            with: .color((phase == .listening ? theme.you : hot).opacity(0.25 + 0.75 * v)))
                }
            }
        } else {
            gc.fill(edge, with: .radialGradient(Gradient(stops: [
                .init(color: hot, location: 0), .init(color: hot.opacity(0.9), location: 0.12),
                .init(color: body.opacity(0.95), location: 0.45), .init(color: body.opacity(0.55), location: 0.85),
                .init(color: body.opacity(0.35), location: 1)]), center: c, startRadius: 0, endRadius: r * 1.1))

            // light swirling inside
            var inside = glow
            inside.clip(to: edge)
            for k in 0..<3 {
                let a = t * speed * (k % 2 == 0 ? 1 : -1) * (0.8 + 0.3 * Double(k)) + Double(k) * 2.1
                let p = pt(a, r * 0.42)
                let br = r * (0.55 + 0.1 * sin(t + Double(k)))
                inside.fill(Path(ellipseIn: CGRect(x: p.x - br, y: p.y - br, width: br * 2, height: br * 2)), with: .radialGradient(
                    Gradient(colors: [hot.opacity(0.35 * energy + 0.1), hot.opacity(0)]), center: p, startRadius: 0, endRadius: br))
            }
            // a fresnel rim
            gc.stroke(edge, with: .linearGradient(Gradient(colors: [hot.opacity(0.75), body.opacity(0.25), hot.opacity(0.4)]),
                                                  startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)), lineWidth: 1.2)
        }

        // speaking: light rippling outwards
        if phase == .speaking {
            for k in 0..<3 {
                let f = (t * 0.7 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                glow.stroke(Path(ellipseIn: ring(min(R - 1, r * (1.05 + 0.35 * f)))), with: .color(theme.his.opacity((1 - f) * (0.15 + 0.4 * level))), lineWidth: 1.2)
            }
        }

        guard instruments else { return }

        // the voice ring
        let vr = r * 1.30
        let voiceColour: Color = phase == .listening ? theme.you : (phase == .speaking ? theme.his : Color.white)
        let active = phase == .listening || phase == .speaking
        for k in 0..<160 {
            let a = Double(k) / 160 * 2 * .pi - .pi / 2
            let band = (0.5 + 0.5 * sin(Double(k) * 0.9 + t * 6)) * (0.5 + 0.5 * sin(Double(k) * 0.23 - t * 2.7))
            let len = active ? 2 + level * band * r * 0.22 : 2 + 1.5 * band
            gc.stroke(line(pt(a, vr), pt(a, vr + len)), with: .color(voiceColour.opacity(active ? 0.35 + 0.55 * band : 0.14)), lineWidth: 1)
        }

        // the work arc, while he thinks
        if phase == .thinking {
            let a0 = t * 2.4
            var arc = Path()
            arc.addArc(center: c, radius: r * 1.17, startAngle: .radians(a0), endAngle: .radians(a0 + 1.4), clockwise: false)
            glow.stroke(arc, with: .color(theme.thinking.opacity(0.9)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }

        // the dial: twelve hours, now, and today's meetings
        let dr = r * 1.62
        gc.stroke(Path(ellipseIn: ring(dr)), with: .color(Color.white.opacity(0.08)), lineWidth: 1)
        for k in 0..<60 {
            let a = Double(k) / 60 * 2 * .pi - .pi / 2
            let hour = k % 5 == 0, quarter = k % 15 == 0
            let inner = dr - (quarter ? 9 : (hour ? 6 : 3))
            gc.stroke(line(pt(a, inner), pt(a, dr)), with: .color(Color.white.opacity(quarter ? 0.35 : (hour ? 0.22 : 0.08))), lineWidth: hour ? 1.2 : 0.8)
        }
        let cal = Calendar.current
        func angle(_ d: Date) -> Double {
            let h = Double(cal.component(.hour, from: d) % 12), m = Double(cal.component(.minute, from: d))
            return (h + m / 60) / 12 * 2 * .pi - .pi / 2
        }
        let horizon = date.addingTimeInterval(12 * 3600)
        for m in meetings where m.end > date && m.start < horizon {
            let a0 = angle(max(m.start, date)), a1 = angle(min(m.end, horizon))
            var arc = Path()
            arc.addArc(center: c, radius: dr + 5, startAngle: .radians(a0), endAngle: .radians(a1 > a0 ? a1 : a1 + 2 * .pi), clockwise: false)
            let now = m.start <= date
            gc.stroke(arc, with: .color((now ? theme.you : theme.his).opacity(now ? 0.95 : 0.6)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        let na = angle(date)
        gc.stroke(line(pt(na, dr - 14), pt(na, dr + 10)), with: .color(theme.you), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        gc.fill(Path(ellipseIn: CGRect(x: pt(na, dr + 10).x - 2.5, y: pt(na, dr + 10).y - 2.5, width: 5, height: 5)), with: .color(theme.you))
    }
}
