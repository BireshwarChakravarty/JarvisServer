import Foundation

/// Finds "Jarvis" in what the Mac's on-device speech recognition heard, and what was asked after it.
/// Recognition sometimes spells the name differently; these are the spellings it actually produces.
public struct WakeWord: Sendable {
    public struct Match: Sendable, Equatable {
        /// What followed the name ("what time is it"), or empty if the name was said alone.
        public var command: String
    }

    static let names: Set<String> = ["jarvis", "jarvis's", "jarvas", "jervis", "javis", "jarvi"]

    public init() {}

    /// The last time the name was said, and what came after it.
    public func find(in heard: String) -> Match? {
        let words = Self.words(heard)
        guard let i = words.lastIndex(where: { Self.names.contains($0.lowercased()) }) else { return nil }
        let rest = words[(i + 1)...].joined(separator: " ")
        return Match(command: Self.tidy(rest))
    }

    /// Words, with punctuation that recognition adds around them taken off.
    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0.isWhitespace }).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:\"“”‘’"))
        }.filter { !$0.isEmpty }
    }

    /// Drops the filler people put straight after a name ("Jarvis, um, could you…").
    static func tidy(_ s: String) -> String {
        var w = words(s)
        while let f = w.first?.lowercased(), ["um", "uh", "er", "hey", "please", "so"].contains(f) { w.removeFirst() }
        return w.joined(separator: " ")
    }

    public static func wordCount(_ s: String) -> Int { words(s).count }
}
