import SwiftUI

/// The look of the HUD. Both themes are dark; each has its own core, colours and type.
struct Theme: Identifiable, Equatable {
    enum CoreStyle { case dotMatrix, stark }

    let id: String
    let name: String
    let background: Color
    let panel: Color
    let line: Color
    let primary: Color       // the core and key figures
    let accent: Color        // highlights
    let text: Color
    let dim: Color           // labels and secondary text
    let mono: Bool
    let core: CoreStyle

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: mono ? .monospaced : .rounded)
    }

    /// Labels: small capitals with wide spacing (Dot Matrix) or quiet small text (Stark).
    func label(_ s: String) -> String { mono ? s.uppercased() : s.uppercased() }

    static let dotMatrix = Theme(
        id: "dotmatrix", name: "Dot Matrix",
        background: Color(red: 0.027, green: 0.020, blue: 0.008),
        panel: Color(red: 0.059, green: 0.040, blue: 0.016),
        line: Color(red: 1.0, green: 0.69, blue: 0.0).opacity(0.22),
        primary: Color(red: 1.0, green: 0.69, blue: 0.0),
        accent: Color(red: 1.0, green: 0.82, blue: 0.48),
        text: Color(red: 1.0, green: 0.76, blue: 0.30),
        dim: Color(red: 0.62, green: 0.43, blue: 0.10),
        mono: true, core: .dotMatrix)

    static let stark = Theme(
        id: "stark", name: "Stark",
        background: Color(red: 0.039, green: 0.020, blue: 0.024),
        panel: Color(red: 0.080, green: 0.036, blue: 0.040),
        line: Color(red: 0.95, green: 0.76, blue: 0.31).opacity(0.22),
        primary: Color(red: 0.86, green: 0.16, blue: 0.18),
        accent: Color(red: 0.95, green: 0.76, blue: 0.31),
        text: Color(red: 0.96, green: 0.91, blue: 0.84),
        dim: Color(red: 0.62, green: 0.50, blue: 0.42),
        mono: false, core: .stark)

    static let all = [dotMatrix, stark]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? dotMatrix }
}

/// What the core shows.
enum CorePhase: Equatable {
    case idle, listening, thinking, speaking, off, problem
}

/// The reactive core: drawn every frame from the time, the phase and the live audio level.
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
            let t = date.timeIntervalSinceReferenceDate
            let (mic, out) = levels()
            let level = Double(phase == .speaking ? out : (phase == .listening ? mic : 0))
            switch theme.core {
            case .dotMatrix: drawDots(gc, size, t, level)
            case .stark: drawStark(gc, size, t, level)
            }
        }
    }

    // MARK: Dot Matrix — a disc of LEDs

    private func drawDots(_ gc: GraphicsContext, _ size: CGSize, _ t: Double, _ level: Double) {
        let r = min(size.width, size.height) / 2 * 0.94
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let n = 12
        let step = r / Double(n)
        let dot = step * 0.62
        for i in -n...n {
            for j in -n...n {
                let x = Double(i) * step, y = Double(j) * step
                let d = (x * x + y * y).squareRoot() / r
                guard d <= 1.0 else { continue }
                let angle = atan2(y, x)
                var b: Double
                switch phase {
                case .idle:
                    b = 0.16 + 0.12 * (0.5 + 0.5 * sin(t * 1.3 - d * 4))
                case .listening:
                    b = 0.18 + min(1, level * 2.2) * max(0, 1 - d * 0.9) + (d > 0.86 ? 0.35 + 0.2 * sin(t * 4) : 0)
                case .thinking:
                    var diff = (angle - t * 3.2).truncatingRemainder(dividingBy: 2 * .pi)
                    if diff < 0 { diff += 2 * .pi }
                    b = 0.14 + 0.8 * exp(-pow(min(diff, 2 * .pi - diff), 2) * 3) * (0.4 + 0.6 * d)
                case .speaking:
                    b = 0.16 + (0.35 + min(1, level * 1.8) * 0.65) * (0.5 + 0.5 * sin(d * 13 - t * 9)) * (1 - d * 0.4)
                case .off:
                    b = 0.07
                case .problem:
                    b = 0.10 + 0.25 * (0.5 + 0.5 * sin(t * 2)) * (d > 0.8 ? 1 : 0.3)
                }
                b = min(1, max(0.04, b))
                let p = CGPoint(x: c.x + x, y: c.y + y)
                if b > 0.55 {
                    let g = dot * 1.9
                    gc.fill(Path(ellipseIn: CGRect(x: p.x - g / 2, y: p.y - g / 2, width: g, height: g)), with: .color(theme.primary.opacity(b * 0.18)))
                }
                gc.fill(Path(ellipseIn: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)), with: .color(theme.primary.opacity(b)))
            }
        }
    }

    // MARK: Stark — rings in red and gold

    private func drawStark(_ gc: GraphicsContext, _ size: CGSize, _ t: Double, _ level: Double) {
        let r = min(size.width, size.height) / 2 * 0.94
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let red = theme.primary, gold = theme.accent
        let speed: Double = phase == .thinking ? 2.4 : (phase == .off ? 0 : 0.25)
        let lv = min(1, level * 1.8)
        let dimmed = phase == .off ? 0.35 : 1.0

        // outer segmented ring
        let segs = 24
        for k in 0..<segs {
            let a0 = Double(k) / Double(segs) * 2 * .pi + t * speed
            let a1 = a0 + 2 * .pi / Double(segs) * 0.72
            var p = Path()
            p.addArc(center: c, radius: r * 0.96, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            let lit = phase == .thinking ? (k % 3 == Int(t * 6) % 3 ? 1.0 : 0.35) : (k % 2 == 0 ? 0.9 : 0.45)
            gc.stroke(p, with: .color(red.opacity(lit * dimmed)), lineWidth: r * 0.045)
        }
        // gold measuring ring with ticks
        gc.stroke(Path(ellipseIn: CGRect(x: c.x - r * 0.82, y: c.y - r * 0.82, width: r * 1.64, height: r * 1.64)), with: .color(gold.opacity(0.55 * dimmed)), lineWidth: 1.2)
        for k in 0..<60 {
            let a = Double(k) / 60 * 2 * .pi - t * speed * 0.5
            let inner = r * (k % 5 == 0 ? 0.74 : 0.78)
            var p = Path()
            p.move(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
            p.addLine(to: CGPoint(x: c.x + cos(a) * r * 0.82, y: c.y + sin(a) * r * 0.82))
            gc.stroke(p, with: .color(gold.opacity((k % 5 == 0 ? 0.8 : 0.35) * dimmed)), lineWidth: k % 5 == 0 ? 1.6 : 0.8)
        }
        // speaking: ripples moving outward
        if phase == .speaking {
            for k in 0..<3 {
                let f = (t * 0.9 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                let rr = r * (0.3 + 0.4 * f)
                gc.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                          with: .color(gold.opacity((1 - f) * (0.25 + 0.6 * lv))), lineWidth: 2)
            }
        }
        // listening: a ring that follows the voice
        if phase == .listening {
            let rr = r * (0.5 + 0.18 * lv)
            gc.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)), with: .color(gold.opacity(0.85)), lineWidth: 2.5)
        }
        // the heart: a glowing disc and a gold triangle
        let pulse = phase == .idle ? 0.5 + 0.5 * sin(t * 1.4) : (phase == .problem ? 0.5 + 0.5 * sin(t * 3) : lv)
        let core = r * (0.30 + 0.05 * pulse)
        for k in stride(from: 4, through: 1, by: -1) {
            let g = core * (1 + Double(k) * 0.22)
            gc.fill(Path(ellipseIn: CGRect(x: c.x - g, y: c.y - g, width: g * 2, height: g * 2)), with: .color(red.opacity(0.07 * dimmed)))
        }
        gc.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2)), with: .color(red.opacity((0.55 + 0.35 * pulse) * dimmed)))
        var tri = Path()
        for k in 0..<3 {
            let a = Double(k) / 3 * 2 * .pi - .pi / 2
            let pt = CGPoint(x: c.x + cos(a) * core * 0.72, y: c.y + sin(a) * core * 0.72)
            if k == 0 { tri.move(to: pt) } else { tri.addLine(to: pt) }
        }
        tri.closeSubpath()
        gc.stroke(tri, with: .color(gold.opacity(0.9 * dimmed)), lineWidth: 2)
    }
}
