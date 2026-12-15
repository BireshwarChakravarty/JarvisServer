#if os(macOS)
import JarvisKit
import SwiftUI

/// The instruments around his light. Nothing here is decoration:
/// - the voice ring: 160 fine marks, the last few seconds of sound going round, gold when it's
///   your voice and ice when it's his;
/// - the work ring: an arc that sweeps while the brain is working, one segment per job;
/// - the outer scale: twelve fine marks that give the light its frame.
struct Instruments: View {
    let phase: Phase
    /// The last few seconds of sound, oldest first (0…1).
    let history: [Float]
    let working: Int
    let size: CGFloat
    @Environment(Appearance.self) private var look

    var body: some View {
        TimelineView(.animation) { ctx in
            Canvas { g, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                let R = size * 0.27                       // the sphere's radius, in points
                let t = ctx.date.timeIntervalSinceReferenceDate
                voiceRing(g, c, R)
                workRing(g, c, R, t)
                scale(g, c, R)
            }
        }
        .frame(width: size * 1.5, height: size * 1.5)
        .allowsHitTesting(false)
    }

    private var voiceColor: Color {
        switch phase {
        case .standby, .off: look.theme.c(\.dim)
        default: look.theme.color(of: phase)
        }
    }

    private func voiceRing(_ g: GraphicsContext, _ c: CGPoint, _ R: CGFloat) {
        let n = 160
        let inner = R * 1.2
        let live = phase == .listening || phase == .speaking
        var path = Path()
        for i in 0..<n {
            // the newest sound sits at the top and runs clockwise into the past
            let idx = history.count - 1 - i * history.count / n
            let v = idx >= 0 && idx < history.count ? CGFloat(history[idx]) : 0
            let a = -Double.pi / 2 + Double(i) / Double(n) * 2 * .pi
            let len = 1.5 + (live ? v * R * 0.16 : v * R * 0.04)
            let dx = CGFloat(cos(a)), dy = CGFloat(sin(a))
            path.move(to: CGPoint(x: c.x + dx * inner, y: c.y + dy * inner))
            path.addLine(to: CGPoint(x: c.x + dx * (inner + len), y: c.y + dy * (inner + len)))
        }
        if look.theme.light == .dots {
            // LED style: each mark is a column of dots
            var dots = Path()
            for i in stride(from: 0, to: n, by: 2) {
                let idx = history.count - 1 - i * history.count / n
                let v = idx >= 0 && idx < history.count ? CGFloat(history[idx]) : 0
                let a = -Double.pi / 2 + Double(i) / Double(n) * 2 * .pi
                let count = 1 + Int((live ? v : v * 0.25) * 5)
                for k in 0..<count {
                    let r = inner + CGFloat(k) * 4
                    let p = CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
                    dots.addEllipse(in: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2))
                }
            }
            g.fill(dots, with: .color(voiceColor.opacity(live ? 0.9 : 0.35)))
        } else {
            g.stroke(path, with: .color(voiceColor.opacity(live ? 0.85 : 0.35)), lineWidth: 1)
        }
    }

    private func workRing(_ g: GraphicsContext, _ c: CGPoint, _ R: CGFloat, _ t: Double) {
        let r = R * 1.44
        var track = Path()
        track.addArc(center: c, radius: r, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
        g.stroke(track, with: .color(look.theme.c(\.hairline)), lineWidth: 1)
        guard working > 0 else { return }
        // one sweeping segment per job, turning steadily while he works
        for j in 0..<min(working, 3) {
            let start = Angle.radians(t * 1.6 + Double(j) * 2 * .pi / Double(min(working, 3)))
            var arc = Path()
            arc.addArc(center: c, radius: r, startAngle: start, endAngle: start + .degrees(56), clockwise: false)
            g.stroke(arc, with: .color(look.theme.c(\.work)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let head = CGPoint(x: c.x + r * CGFloat(cos(start.radians + 56 * .pi / 180)),
                               y: c.y + r * CGFloat(sin(start.radians + 56 * .pi / 180)))
            g.fill(Path(ellipseIn: CGRect(x: head.x - 2.5, y: head.y - 2.5, width: 5, height: 5)), with: .color(.white))
        }
    }

    private func scale(_ g: GraphicsContext, _ c: CGPoint, _ R: CGFloat) {
        let r = R * 1.62
        var ticks = Path()
        for h in 0..<12 {
            let a = -Double.pi / 2 + Double(h) / 12 * 2 * .pi
            let l: CGFloat = h % 3 == 0 ? 7 : 4
            ticks.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r))
            ticks.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r + l), y: c.y + CGFloat(sin(a)) * (r + l)))
        }
        g.stroke(ticks, with: .color(look.theme.c(\.dim).opacity(0.45)), lineWidth: 1)
    }
}
#endif
