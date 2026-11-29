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

    /// Red LEDs, white type, black glass.
    static let dotMatrix = Theme(
        id: "dotmatrix", name: "Dot Matrix",
        background: Color(red: 0.012, green: 0.012, blue: 0.012),
        panel: Color(red: 0.045, green: 0.040, blue: 0.040),
        line: Color(red: 1.0, green: 0.17, blue: 0.17).opacity(0.30),
        primary: Color(red: 1.0, green: 0.17, blue: 0.17),
        accent: Color.white,
        text: Color(white: 0.95),
        dim: Color(white: 0.52),
        mono: true, core: .dotMatrix)

    /// Suit red and gold, a white-hot reactor, bracketed panels.
    static let stark = Theme(
        id: "stark", name: "Stark",
        background: Color(red: 0.027, green: 0.008, blue: 0.012),
        panel: Color(red: 0.072, green: 0.026, blue: 0.030),
        line: Color(red: 0.96, green: 0.77, blue: 0.32).opacity(0.24),
        primary: Color(red: 0.89, green: 0.15, blue: 0.18),
        accent: Color(red: 0.96, green: 0.77, blue: 0.32),
        text: Color(red: 0.97, green: 0.92, blue: 0.87),
        dim: Color(red: 0.62, green: 0.50, blue: 0.44),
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
                guard d <= 0.96 else { continue }      // a clean round edge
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
                    let g = dot * 2.0
                    gc.fill(Path(ellipseIn: CGRect(x: p.x - g / 2, y: p.y - g / 2, width: g, height: g)), with: .color(theme.primary.opacity(b * 0.22)))
                }
                // the brightest LEDs burn white-hot
                let colour = b > 0.82 ? theme.accent.opacity(min(1, b)) : theme.primary.opacity(b)
                gc.fill(Path(ellipseIn: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)), with: .color(colour))
            }
        }
    }

    // MARK: Stark — a reactor turbine in red, gold and white heat

    private func drawStark(_ gc: GraphicsContext, _ size: CGSize, _ t: Double, _ level: Double) {
        let r = min(size.width, size.height) / 2 * 0.96
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let red = theme.primary, gold = theme.accent, hot = Color.white
        let on = phase == .off ? 0.35 : 1.0
        let lv = min(1, level * 1.8)
        let spin: Double = phase == .thinking ? 1.5 : (phase == .off ? 0 : 0.16)
        func pt(_ a: Double, _ rad: Double) -> CGPoint { CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad) }
        func ring(_ rad: Double) -> CGRect { CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2) }

        // 1. a faint gold hexagon lattice, rippling slowly
        let hx = r * 0.075
        for q in -8...8 {
            for k in -8...8 {
                let x = hx * 1.732 * (Double(q) + Double(k) / 2), y = hx * 1.5 * Double(k)
                let d = (x * x + y * y).squareRoot()
                guard d > r * 0.24, d < r * 0.63 else { continue }
                var hex = Path()
                for i in 0..<6 {
                    let a = Double(i) / 6 * 2 * .pi + .pi / 6
                    let p = CGPoint(x: c.x + x + cos(a) * hx * 0.92, y: c.y + y + sin(a) * hx * 0.92)
                    if i == 0 { hex.move(to: p) } else { hex.addLine(to: p) }
                }
                hex.closeSubpath()
                let shimmer = 0.05 + 0.09 * (0.5 + 0.5 * sin(t * 1.6 - d / r * 7))
                gc.stroke(hex, with: .color(gold.opacity(shimmer * on)), lineWidth: 0.8)
            }
        }

        // 2. a ring of spectrum bars that move with the voice
        let bars = 72
        for k in 0..<bars {
            let a = Double(k) / Double(bars) * 2 * .pi - .pi / 2
            let n = (0.5 + 0.5 * sin(Double(k) * 1.7 + t * 5)) * (0.5 + 0.5 * sin(Double(k) * 0.37 - t * 3.1))
            let reach: Double
            switch phase {
            case .speaking, .listening: reach = 0.02 + lv * 0.21 * n + 0.015
            case .thinking: reach = 0.02 + 0.08 * (0.5 + 0.5 * sin(Double(k) / 3 - t * 9))
            default: reach = 0.015 + 0.025 * n
            }
            var bar = Path()
            bar.move(to: pt(a, r * 0.70))
            bar.addLine(to: pt(a, r * (0.70 + reach)))
            let warm = n > 0.55 ? gold : red
            gc.stroke(bar, with: .color(warm.opacity((0.45 + 0.5 * n) * on)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }

        // 3. counter-rotating gold arcs with fine ticks
        for k in 0..<3 {
            let a0 = t * spin + Double(k) * 2 * .pi / 3
            var arc = Path()
            arc.addArc(center: c, radius: r * 0.965, startAngle: .radians(a0), endAngle: .radians(a0 + 1.75), clockwise: false)
            gc.stroke(arc, with: .color(gold.opacity(0.85 * on)), lineWidth: 1.6)
        }
        for k in 0..<60 where k % 2 == 0 {
            let a = Double(k) / 60 * 2 * .pi + t * spin
            var tick = Path()
            tick.move(to: pt(a, r * (k % 10 == 0 ? 0.90 : 0.93)))
            tick.addLine(to: pt(a, r * 0.965))
            gc.stroke(tick, with: .color(gold.opacity((k % 10 == 0 ? 0.8 : 0.35) * on)), lineWidth: k % 10 == 0 ? 1.6 : 0.8)
        }
        for k in 0..<4 {
            let a0 = -t * spin * 1.7 + Double(k) * .pi / 2
            var arc = Path()
            arc.addArc(center: c, radius: r * 0.655, startAngle: .radians(a0), endAngle: .radians(a0 + 0.9), clockwise: false)
            gc.stroke(arc, with: .color(gold.opacity(0.55 * on)), lineWidth: 1)
        }

        // 4. the turbine: six red petals around the heart
        let petalSpin = t * (phase == .thinking ? 1.1 : 0.22) * (phase == .off ? 0 : 1)
        let flare = phase == .problem ? 0.5 + 0.5 * sin(t * 4) : lv
        for k in 0..<6 {
            let a = Double(k) / 6 * 2 * .pi + petalSpin
            var petal = Path()
            petal.move(to: pt(a, r * 0.25))
            petal.addLine(to: pt(a - 0.24, r * 0.41))
            petal.addLine(to: pt(a, r * (0.56 + 0.04 * flare)))
            petal.addLine(to: pt(a + 0.24, r * 0.41))
            petal.closeSubpath()
            gc.fill(petal, with: .color(red.opacity((0.55 + 0.35 * flare) * on)))
            gc.stroke(petal, with: .color(gold.opacity(0.65 * on)), lineWidth: 1)
        }

        // 5. speaking: heat rippling out from the heart
        if phase == .speaking {
            for k in 0..<3 {
                let f = (t * 0.8 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                let rr = r * (0.22 + 0.42 * f)
                gc.stroke(Path(ellipseIn: ring(rr)), with: .color(hot.opacity((1 - f) * (0.15 + 0.4 * lv))), lineWidth: 1.5)
            }
        }

        // 6. the heart: red bloom, gold collar, white-hot centre
        let pulse = phase == .idle ? 0.5 + 0.5 * sin(t * 1.4) : (phase == .off ? 0 : max(lv, 0.3))
        for k in stride(from: 5, through: 1, by: -1) {
            let g = r * 0.17 * (1 + Double(k) * 0.28)
            gc.fill(Path(ellipseIn: ring(g)), with: .color(red.opacity(0.08 * on)))
        }
        gc.stroke(Path(ellipseIn: ring(r * 0.215)), with: .color(gold.opacity(0.9 * on)), lineWidth: 1.8)
        let heart = r * (0.15 + 0.03 * pulse)
        gc.fill(Path(ellipseIn: ring(heart)), with: .radialGradient(
            Gradient(colors: [hot.opacity(0.95 * on), red.opacity(0.9 * on), red.opacity(0.0)]),
            center: c, startRadius: 0, endRadius: heart * 1.25))

        // 7. three gold particles in orbit, with fading trails
        let orbitSpeed = phase == .thinking ? 2.2 : 0.7
        for k in 0..<3 {
            for trail in 0..<5 {
                let a = t * orbitSpeed + Double(k) * 2 * .pi / 3 - Double(trail) * 0.07
                let p = pt(a, r * 0.80)
                let size = 4.5 - Double(trail) * 0.7
                gc.fill(Path(ellipseIn: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)),
                        with: .color(gold.opacity((1 - Double(trail) / 5) * 0.9 * on)))
            }
        }
    }
}
