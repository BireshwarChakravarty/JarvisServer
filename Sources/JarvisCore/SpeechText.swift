import Foundation

/// Turns the brain's written answer into something that sounds right spoken aloud, and cuts a
/// streaming answer into pieces that can be spoken while the rest is still being written.
public enum SpeechText {
    /// Removes markdown and things that read badly aloud (code blocks, URLs, bullet marks, emoji).
    public static func clean(_ text: String) -> String {
        var t = text
        // code blocks are summarised rather than read
        t = t.replacingOccurrences(of: "```[\\s\\S]*?```", with: " (I've put the details on screen.) ", options: .regularExpression)
        t = t.replacingOccurrences(of: "`([^`]*)`", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^)]*\\)", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "https?://\\S+", with: "the link", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^\\s{0,3}#{1,6}\\s*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^\\s*[-*•]\\s+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^\\s*(\\d+)[.)]\\s+", with: "$1. ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\*\\*|__|(?<![\\w*])\\*(?!\\s)|(?<!\\s)\\*(?![\\w*])", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^\\s*\\|.*\\|\\s*$", with: "", options: .regularExpression)
        t = t.unicodeScalars.filter { !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000 && $0.value != 0x2014 && $0.value != 0x2013)) }
            .map(String.init).joined()
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*\\n+\\s*", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Collects streamed text and hands back complete sentences as soon as each one ends.
/// The first piece is allowed to be short so JARVIS starts speaking quickly; later pieces are
/// grouped into fuller phrases so the voice keeps a natural rhythm.
public struct SentenceChunker: Sendable {
    private var buffer = ""
    private var emitted = 0
    public var firstMin = 12
    public var laterMin = 60

    public init() {}

    /// Adds streamed text; returns any pieces now ready to speak.
    public mutating func add(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let cut = nextCut() {
            let idx = buffer.index(buffer.startIndex, offsetBy: cut)
            let piece = String(buffer[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[idx...])
            if !piece.isEmpty { out.append(piece); emitted += 1 }
        }
        return out
    }

    /// Whatever is left at the end of the stream.
    public mutating func finish() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private func nextCut() -> Int? {
        let minLen = emitted == 0 ? firstMin : laterMin
        let chars = Array(buffer)
        guard chars.count > minLen else { return nil }
        var i = minLen
        while i < chars.count - 1 {
            let c = chars[i]
            if ".!?;:".contains(c) || c == "\n" {
                let next = chars[i + 1]
                // "3.5", "e.g." and "Mr." are not sentence ends
                if c == ".", next.isNumber || next.isLetter { i += 1; continue }
                if next.isWhitespace {
                    let word = SentenceChunker.wordBefore(chars, i)
                    if c == "." && SentenceChunker.abbreviations.contains(word.lowercased()) { i += 1; continue }
                    return i + 1
                }
            }
            i += 1
        }
        return nil
    }

    static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "e.g", "i.e", "approx", "no", "jr", "sr"]

    static func wordBefore(_ chars: [Character], _ i: Int) -> String {
        var j = i - 1
        var w: [Character] = []
        while j >= 0, !chars[j].isWhitespace { w.insert(chars[j], at: 0); j -= 1 }
        return String(w)
    }
}
