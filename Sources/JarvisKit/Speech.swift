import Foundation

/// Turning the brain's streamed words into things he can say, one sentence at a time, as soon as
/// each is complete; and telling your words from an echo of his own.
public enum Speech {
    /// Sample rate of his voice (Kokoro) and of everything played through his speaker path.
    public static let outputRate = 24_000

    /// Takes every complete sentence off the front of `buffer` (leaving the unfinished rest), cleaned
    /// for speaking. A sentence ends at . ! ? or a line break, followed by a space or the end of a
    /// line; abbreviations, decimals and times don't end one.
    public static func sentences(from buffer: inout String) -> [String] {
        var out: [String] = []
        let chars = Array(buffer)
        var start = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            var end: Int?
            if c == "\n" {
                end = i
            } else if ".!?".contains(c), i + 1 < chars.count, chars[i + 1] == " " || chars[i + 1] == "\n" {
                // a closing quote or bracket can follow the stop
                end = i
                if c == ".", isAbbreviation(chars, before: i) { end = nil }
            }
            if let e = end {
                let s = String(chars[start...e])
                let spoken = clean(s)
                if !spoken.isEmpty { out.append(spoken) }
                start = e + 1
            }
            i += 1
        }
        buffer = String(chars[start...])
        return out
    }

    static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "e.g", "i.e", "approx", "no", "mt", "jr", "sr", "prof"]

    static func isAbbreviation(_ chars: [Swift.Character], before i: Int) -> Bool {
        var j = i - 1
        var word = ""
        while j >= 0, chars[j].isLetter || chars[j] == "." { word.insert(chars[j], at: word.startIndex); j -= 1 }
        let w = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if abbreviations.contains(w) { return true }
        // a single capital initial ("J. Smith")
        return w.count == 1 && chars[i - 1].isUppercase
    }

    /// Text as it should be spoken: no markdown, links, bullets, code or emoji.
    public static func clean(_ s: String) -> String {
        var t = s
        // [label](url) → label
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"`+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(\*\*|__|\*|_|~~)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*(#+|[-•*]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        t = String(t.unicodeScalars.filter { !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000)) })
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether what the ears heard is just his own voice coming back (most of its words are words he
    /// has just said).
    public static func isEcho(_ heard: String, of said: String) -> Bool {
        let h = WakeWord.words(heard).map { $0.lowercased() }
        guard !h.isEmpty else { return true }
        let s = Set(WakeWord.words(said).map { $0.lowercased() })
        guard !s.isEmpty else { return false }
        let shared = h.filter { s.contains($0) }.count
        return Double(shared) / Double(h.count) >= 0.6
    }

    /// Requests that mean "stop", "never mind".
    public static func isStop(_ request: String) -> Bool {
        let w = WakeWord.words(request).map { $0.lowercased() }.joined(separator: " ")
        return ["stop", "stop it", "cancel", "cancel that", "never mind", "nevermind", "forget it", "shut up", "be quiet", "quiet", "that's all", "thats all", "nothing"].contains(w)
    }
}
