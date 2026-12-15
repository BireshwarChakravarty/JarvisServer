/// The one design: every surface (window, island, setup, settings) takes its colours, type and the
/// style of his light from the current theme. Colour carries meaning, never mood: his colour is
/// him, yours is you, and the problem colour means something is wrong.
public enum Design {
    public struct RGB: Sendable, Equatable {
        public var r: Double, g: Double, b: Double
        public init(_ hex: UInt32) {
            r = Double((hex >> 16) & 0xFF) / 255
            g = Double((hex >> 8) & 0xFF) / 255
            b = Double(hex & 0xFF) / 255
        }
    }

    public enum Motion {
        /// Everything eases out; nothing bounces.
        public static let quick = 0.18
        public static let settle = 0.45
        public static let mood = 0.9
    }
}

/// A complete look: palette, type and the style of his light. Dark only.
public struct Theme: Sendable, Equatable, Identifiable {
    public enum ID: String, CaseIterable, Sendable, Codable {
        case arc, stark, dotMatrix, glass
    }

    /// How his light is drawn.
    public enum Light: Sendable, Equatable {
        /// A glass sphere with living filaments of light.
        case plasma
        /// The same light seen through an LED panel: a grid of round dots.
        case dots
    }

    /// PostScript names of the bundled fonts (SIL Open Font License).
    public struct Fonts: Sendable, Equatable {
        /// Large type: the clock, his words, titles.
        public var display: String
        public var text: String
        public var textMedium: String
        public var textBold: String
        /// Figures and small labels.
        public var mono: String
        /// Labels in capitals with wide spacing (Dot Matrix), or sentence case.
        public var capsLabels: Bool
    }

    public var id: ID
    public var name: String
    /// One line for the theme picker.
    public var blurb: String
    public var ink: Design.RGB        // the room
    public var surface: Design.RGB    // raised things: the ask bar, cards, the island
    public var hairline: Design.RGB
    public var text: Design.RGB
    public var dim: Design.RGB
    public var him: Design.RGB        // his light, his words, his work
    public var you: Design.RGB        // your words, and anything that needs your answer
    public var work: Design.RGB       // thinking and working
    public var problem: Design.RGB
    public var fonts: Fonts
    public var light: Light

    public static let arc = Theme(
        id: .arc, name: "Arc Reactor", blurb: "Ice-blue light on deep ink; gold for you.",
        ink: .init(0x070B10), surface: .init(0x0E151D), hairline: .init(0x1F2B37),
        text: .init(0xE8EEF3), dim: .init(0x8C9CAB),
        him: .init(0x8FECFF), you: .init(0xFFC46C), work: .init(0xA9B4FF), problem: .init(0xFF7A6B),
        fonts: Fonts(display: "Geist-Light", text: "Geist-Regular", textMedium: "Geist-Medium", textBold: "Geist-SemiBold",
                     mono: "GeistMono-Regular", capsLabels: false),
        light: .plasma)

    public static let stark = Theme(
        id: .stark, name: "Stark", blurb: "Workshop gold on warm black; hot-rod red for you.",
        ink: .init(0x0C0908), surface: .init(0x18110F), hairline: .init(0x31241F),
        text: .init(0xF5ECE7), dim: .init(0xA8948B),
        him: .init(0xFFB545), you: .init(0xFF5A48), work: .init(0xFF9466), problem: .init(0xFF3060),
        fonts: Fonts(display: "ChakraPetch-Light", text: "ChakraPetch-Regular", textMedium: "ChakraPetch-Medium",
                     textBold: "ChakraPetch-SemiBold", mono: "GeistMono-Regular", capsLabels: false),
        light: .plasma)

    public static let dotMatrix = Theme(
        id: .dotMatrix, name: "Dot Matrix", blurb: "Black, white and one red signal, like an LED panel.",
        ink: .init(0x000000), surface: .init(0x0C0C0C), hairline: .init(0x262626),
        text: .init(0xF4F4F4), dim: .init(0x8A8A8A),
        him: .init(0xF4F4F4), you: .init(0xFF2E2E), work: .init(0xBFBFBF), problem: .init(0xFF2E2E),
        fonts: Fonts(display: "Doto-ExtraBold", text: "SpaceMono-Regular", textMedium: "SpaceMono-Regular",
                     textBold: "SpaceMono-Bold", mono: "SpaceMono-Regular", capsLabels: true),
        light: .dots)

    public static let glass = Theme(
        id: .glass, name: "Midnight Glass", blurb: "Periwinkle light in deep blue glass; peach for you.",
        ink: .init(0x090B1C), surface: .init(0x141733), hairline: .init(0x2A2E56),
        text: .init(0xEEF0FF), dim: .init(0x9DA2CC),
        him: .init(0xAFBCFF), you: .init(0xFFB79C), work: .init(0xD0AEFF), problem: .init(0xFF7C8E),
        fonts: Fonts(display: "Sora-Light", text: "Manrope-Regular", textMedium: "Manrope-Medium", textBold: "Manrope-SemiBold",
                     mono: "GeistMono-Regular", capsLabels: false),
        light: .plasma)

    public static let all: [Theme] = [.arc, .stark, .dotMatrix, .glass]

    public static func of(_ id: ID) -> Theme { all.first { $0.id == id } ?? .arc }

    /// The colour of what's happening.
    public func color(_ p: Phase) -> Design.RGB {
        switch p {
        case .standby, .speaking: return him
        case .listening: return you
        case .thinking: return work
        case .off: return dim
        case .problem: return problem
        }
    }
}
