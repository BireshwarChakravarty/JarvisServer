import SwiftUI

/// The look of the HUD. Every theme is dark, and each has its own design language: tiles, type,
/// numerals, backdrop and core, not just colours.
struct Theme: Identifiable, Equatable {
    enum Style { case dotMatrix, stark, glass, hologram, chronograph }

    let id: String
    let name: String
    let blurb: String
    let style: Style
    let background: Color
    let tile: Color              // the usual tile
    let tileAlt: Color           // the feature tiles (light in Dot Matrix)
    let altInk: Color            // text on a feature tile
    let line: Color              // hairlines
    let primary: Color           // the core and key figures
    let accent: Color            // the one colour that means "live"
    let text: Color
    let dim: Color               // labels and secondary text
    let radius: CGFloat
    let design: Font.Design      // body type
    let numerals: Font.Design    // big figures
    let numeralWeight: Font.Weight
    let tracking: CGFloat        // label letter-spacing

    static func == (a: Theme, b: Theme) -> Bool { a.id == b.id }

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: design)
    }

    func numeral(_ size: CGFloat) -> Font {
        .system(size: size, weight: numeralWeight, design: numerals)
    }

    func label(_ s: String) -> String { s.uppercased() }

    /// Light tiles exist only in Dot Matrix; elsewhere the feature tile is a richer dark.
    var hasLightTiles: Bool { style == .dotMatrix }

    // MARK: the five themes

    /// Black glass, white LEDs, a single red signal. Tiles in charcoal and paper white.
    static let dotMatrix = Theme(
        id: "dotmatrix", name: "Dot Matrix", blurb: "Black, white and one red signal",
        style: .dotMatrix,
        background: Color(white: 0.0),
        tile: Color(white: 0.085),
        tileAlt: Color(white: 0.925),
        altInk: Color(white: 0.06),
        line: Color(white: 1, opacity: 0.06),
        primary: Color(white: 0.97),
        accent: Color(red: 0.93, green: 0.11, blue: 0.14),
        text: Color(white: 0.93),
        dim: Color(white: 0.50),
        radius: 26, design: .monospaced, numerals: .monospaced, numeralWeight: .regular, tracking: 2.8)

    /// Hot-rod red and gold, refined: hairline gold, a quiet reactor, thin figures.
    static let stark = Theme(
        id: "stark", name: "Stark", blurb: "Hot-rod red and gold leaf",
        style: .stark,
        background: Color(red: 0.035, green: 0.012, blue: 0.016),
        tile: Color(red: 0.075, green: 0.030, blue: 0.034),
        tileAlt: Color(red: 0.12, green: 0.035, blue: 0.042),
        altInk: Color(red: 0.98, green: 0.93, blue: 0.86),
        line: Color(red: 0.86, green: 0.68, blue: 0.36).opacity(0.28),
        primary: Color(red: 0.92, green: 0.20, blue: 0.20),
        accent: Color(red: 0.90, green: 0.72, blue: 0.40),
        text: Color(red: 0.97, green: 0.93, blue: 0.88),
        dim: Color(red: 0.66, green: 0.55, blue: 0.47),
        radius: 14, design: .default, numerals: .default, numeralWeight: .thin, tracking: 2.4)

    /// Frosted glass over a slow aurora: Apple-calm, soft and luminous.
    static let glass = Theme(
        id: "glass", name: "Glass", blurb: "Frosted panes over a slow aurora",
        style: .glass,
        background: Color(red: 0.020, green: 0.022, blue: 0.045),
        tile: Color(white: 1, opacity: 0.055),
        tileAlt: Color(white: 1, opacity: 0.10),
        altInk: Color.white,
        line: Color(white: 1, opacity: 0.13),
        primary: Color.white,
        accent: Color(red: 0.55, green: 0.62, blue: 1.0),
        text: Color(white: 0.96),
        dim: Color(white: 1, opacity: 0.52),
        radius: 28, design: .rounded, numerals: .rounded, numeralWeight: .ultraLight, tracking: 1.4)

    /// A film-style hologram: cyan wireframe, scan lines, fine readouts.
    static let hologram = Theme(
        id: "hologram", name: "Hologram", blurb: "Cyan wireframe and scan lines",
        style: .hologram,
        background: Color(red: 0.004, green: 0.020, blue: 0.032),
        tile: Color(red: 0.30, green: 0.85, blue: 1.0).opacity(0.035),
        tileAlt: Color(red: 0.30, green: 0.85, blue: 1.0).opacity(0.075),
        altInk: Color(red: 0.80, green: 0.97, blue: 1.0),
        line: Color(red: 0.35, green: 0.88, blue: 1.0).opacity(0.30),
        primary: Color(red: 0.45, green: 0.92, blue: 1.0),
        accent: Color(red: 1.0, green: 0.62, blue: 0.25),
        text: Color(red: 0.82, green: 0.96, blue: 1.0),
        dim: Color(red: 0.35, green: 0.62, blue: 0.70),
        radius: 3, design: .monospaced, numerals: .monospaced, numeralWeight: .light, tracking: 2.6)

    /// A luxury watch dial: champagne gold on black lacquer, serif figures, guilloché.
    static let chronograph = Theme(
        id: "chronograph", name: "Chronograph", blurb: "Champagne gold on black lacquer",
        style: .chronograph,
        background: Color(red: 0.018, green: 0.017, blue: 0.016),
        tile: Color(red: 0.050, green: 0.047, blue: 0.044),
        tileAlt: Color(red: 0.075, green: 0.068, blue: 0.060),
        altInk: Color(red: 0.95, green: 0.90, blue: 0.80),
        line: Color(red: 0.86, green: 0.76, blue: 0.58).opacity(0.20),
        primary: Color(red: 0.90, green: 0.80, blue: 0.62),
        accent: Color(red: 0.86, green: 0.30, blue: 0.22),
        text: Color(red: 0.95, green: 0.92, blue: 0.86),
        dim: Color(red: 0.60, green: 0.55, blue: 0.47),
        radius: 18, design: .default, numerals: .serif, numeralWeight: .light, tracking: 3.0)

    static let all = [dotMatrix, stark, glass, hologram, chronograph]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? dotMatrix }
}

/// What the core shows.
enum CorePhase: Equatable {
    case idle, listening, thinking, speaking, off, problem
}
