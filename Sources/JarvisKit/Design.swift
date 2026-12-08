/// The one design: every surface (window, island, menu bar, settings) takes its colours, type and
/// motion from here. Colour carries meaning, never mood.
public enum Design {
    public struct RGB: Sendable, Equatable {
        public var r: Double, g: Double, b: Double
        public init(_ hex: UInt32) {
            r = Double((hex >> 16) & 0xFF) / 255
            g = Double((hex >> 8) & 0xFF) / 255
            b = Double(hex & 0xFF) / 255
        }
    }

    /// The room: deep ink, never pure black.
    public static let ink = RGB(0x070B10)
    /// Raised surfaces (cards, the ask bar).
    public static let surface = RGB(0x0D141C)
    public static let hairline = RGB(0x1F2B37)
    /// Primary text.
    public static let text = RGB(0xE8EEF3)
    /// Secondary text.
    public static let dim = RGB(0x93A3B1)

    /// JARVIS: his light, his words, his work.
    public static let him = RGB(0x8FECFF)
    /// You: your words, and anything that needs your answer.
    public static let you = RGB(0xFFC46C)
    /// Something is wrong.
    public static let problem = RGB(0xFF7A6B)
    /// He's thinking or working.
    public static let work = RGB(0xA9B4FF)

    public enum Motion {
        /// Everything eases out; nothing bounces.
        public static let easeOut = (0.2, 0.8, 0.2, 1.0)
        public static let quick = 0.18
        public static let settle = 0.45
        public static let mood = 0.9
    }
}
