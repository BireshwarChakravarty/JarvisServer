import SwiftUI

/// JARVIS's look. One layout and one humane type system; a theme only changes the light:
/// the colour of his core, his words, yours, and the ambient glow for each state.
/// Colour has meaning: `his` is JARVIS, `you` is you and anything that needs you, `alert` is a fault.
struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let blurb: String
    let ink: Color              // the background
    let his: Color              // JARVIS: his words, his voice ring
    let you: Color              // you: your words, "now", timers, anything that needs your answer
    let alert: Color            // something's wrong
    let coreHot: Color          // the centre of the core
    let coreBody: Color         // its body
    let coreHalo: Color         // the glow around it
    let calm: Color             // ambient light at rest
    let thinking: Color         // ambient light while he works

    static func == (a: Theme, b: Theme) -> Bool { a.id == b.id }

    /// Dot Matrix draws his core as a grid of lights.
    var dots: Bool { id == "dotmatrix" }

    /// Text, at three strengths.
    var text: Color { Color.white.opacity(0.94) }
    var soft: Color { Color.white.opacity(0.62) }
    var faint: Color { Color.white.opacity(0.36) }

    /// The ambient light for a state.
    func ambient(_ p: CorePhase) -> Color {
        switch p {
        case .idle: return calm
        case .listening: return you
        case .thinking: return thinking
        case .speaking: return his
        case .problem: return alert
        case .off: return Color(white: 0.45)
        }
    }

    /// The core's colours for a state (hot centre, body, halo).
    func core(_ p: CorePhase) -> (Color, Color, Color) {
        switch p {
        case .listening: return (.white, you, you.opacity(0.55))
        case .thinking: return (coreHot, thinking, thinking.opacity(0.6))
        case .problem: return (.white, alert, alert.opacity(0.5))
        case .off: return (Color(white: 0.75), Color(white: 0.35), Color(white: 0.3).opacity(0.4))
        default: return (coreHot, coreBody, coreHalo)
        }
    }

    /// The classic: ice-blue light, gold for you.
    static let arc = Theme(
        id: "arc", name: "Arc Reactor", blurb: "Ice-blue light; gold for you",
        ink: Color(red: 0.016, green: 0.024, blue: 0.039),
        his: Color(red: 0.56, green: 0.93, blue: 1.0),
        you: Color(red: 1.0, green: 0.77, blue: 0.42),
        alert: Color(red: 1.0, green: 0.42, blue: 0.42),
        coreHot: Color(red: 0.92, green: 0.99, blue: 1.0),
        coreBody: Color(red: 0.30, green: 0.78, blue: 1.0),
        coreHalo: Color(red: 0.20, green: 0.55, blue: 1.0).opacity(0.55),
        calm: Color(red: 0.16, green: 0.32, blue: 0.75),
        thinking: Color(red: 0.50, green: 0.40, blue: 1.0))

    /// Hot-rod red and gold.
    static let stark = Theme(
        id: "stark", name: "Stark", blurb: "Hot-rod red and gold",
        ink: Color(red: 0.035, green: 0.016, blue: 0.02),
        his: Color(red: 1.0, green: 0.80, blue: 0.55),
        you: Color(red: 1.0, green: 0.86, blue: 0.62),
        alert: Color(red: 1.0, green: 0.42, blue: 0.42),
        coreHot: Color(red: 1.0, green: 0.96, blue: 0.90),
        coreBody: Color(red: 0.95, green: 0.25, blue: 0.22),
        coreHalo: Color(red: 0.85, green: 0.15, blue: 0.12).opacity(0.55),
        calm: Color(red: 0.55, green: 0.10, blue: 0.10),
        thinking: Color(red: 0.95, green: 0.55, blue: 0.20))

    /// Soft violet and teal light, like glass.
    static let glass = Theme(
        id: "glass", name: "Liquid Glass", blurb: "Violet and teal, soft as glass",
        ink: Color(red: 0.027, green: 0.024, blue: 0.055),
        his: Color(red: 0.72, green: 0.80, blue: 1.0),
        you: Color(red: 0.55, green: 1.0, blue: 0.85),
        alert: Color(red: 1.0, green: 0.48, blue: 0.55),
        coreHot: .white,
        coreBody: Color(red: 0.60, green: 0.45, blue: 1.0),
        coreHalo: Color(red: 0.25, green: 0.80, blue: 0.95).opacity(0.5),
        calm: Color(red: 0.38, green: 0.25, blue: 0.80),
        thinking: Color(red: 0.95, green: 0.45, blue: 0.80))

    /// Black, white and one red signal.
    static let dotMatrix = Theme(
        id: "dotmatrix", name: "Dot Matrix", blurb: "Black, white and one red signal",
        ink: Color(white: 0.012),
        his: Color(white: 0.96),
        you: Color(red: 0.98, green: 0.22, blue: 0.24),
        alert: Color(red: 1.0, green: 0.35, blue: 0.35),
        coreHot: .white,
        coreBody: Color(white: 0.80),
        coreHalo: Color(white: 0.9).opacity(0.35),
        calm: Color(white: 0.35),
        thinking: Color(red: 0.98, green: 0.22, blue: 0.24))

    static let all = [arc, stark, glass, dotMatrix]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? arc }
}

/// What the core shows.
enum CorePhase: Equatable {
    case idle, listening, thinking, speaking, off, problem
}

/// Type: SF Pro throughout. Light weights at display sizes, regular for reading, monospaced digits.
enum Fonts {
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .light) }
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .regular) }
    static func body(_ size: CGFloat = 14) -> Font { .system(size: size) }
    static func label(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .medium) }
    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .light).monospacedDigit() }
}
