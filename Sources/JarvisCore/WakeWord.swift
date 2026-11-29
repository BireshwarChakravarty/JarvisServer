import Foundation

/// Finds the wake word in what the on-device recogniser heard, and what was said after it.
///
/// JARVIS listens with Apple's speech recogniser (told to expect "Jarvis"), so wake detection is a
/// matter of spotting the name in the live transcript. The recogniser sometimes writes the name a
/// little differently, so close spellings count too; words that are common in their own right
/// ("service", "nervous") do not, so ordinary talk near the Mac doesn't wake him.
public struct WakeWord: Sendable {
    public let name: String
    public let variants: Set<String>

    public init(name: String = "jarvis") {
        let n = name.lowercased()
        self.name = n
        var v: Set<String> = [n, n + "s", n + "'s"]
        if n == "jarvis" {
            v.formUnion(["jarvis", "jervis", "jarvus", "jarvas", "javis", "jarviz", "jarbis", "garvis", "jarves", "jarvi", "travis", "jarvis."])
        }
        self.variants = v
    }

    public struct Match: Equatable, Sendable {
        /// Words said after the wake word in the same breath ("what's the time"); may be empty.
        public let command: String
        /// Words said before it ("hey", "okay"), which are ignored.
        public let before: String
    }

    /// The last mention of the wake word in `transcript`, if any.
    public func find(in transcript: String) -> Match? {
        let words = WakeWord.words(transcript)
        guard let i = words.lastIndex(where: { variants.contains($0.key) }) else { return nil }
        let after = words[(i + 1)...].map(\.raw).joined(separator: " ")
        let before = words[..<i].map(\.raw).joined(separator: " ")
        return Match(command: WakeWord.tidy(after), before: before)
    }

    /// True when the transcript is only the wake word with filler ("Jarvis?", "hey Jarvis").
    public func isBareCall(_ transcript: String) -> Bool {
        guard let m = find(in: transcript) else { return false }
        return m.command.isEmpty
    }

    struct Word { let raw: String; let key: String }

    /// How many words are in the text.
    public static func wordCount(_ text: String) -> Int { words(text).count }

    static func words(_ text: String) -> [Word] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { piece in
            let raw = String(piece)
            let key = raw.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
                .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            return key.isEmpty ? nil : Word(raw: raw, key: key)
        }
    }

    /// Strips leading punctuation and commas left over from cutting the transcript at the name.
    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        while let f = t.first, ",.;:!?-–—".contains(f) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        return t
    }
}

/// Decides when someone has finished speaking a request, from the stream of partial transcripts.
///
/// People pause mid-sentence; ending on the first pause is what made V2 cut people off. So the turn
/// ends only after a quiet gap, and the gap is longer when the words so far sound unfinished
/// ("set a timer for", "and then") than when they sound complete.
public struct EndOfTurn: Sendable {
    public var completeGap: TimeInterval = 1.3
    public var unfinishedGap: TimeInterval = 2.2
    public var maxTurn: TimeInterval = 45

    public init() {}

    static let danglers: Set<String> = [
        "and", "or", "but", "so", "to", "for", "the", "a", "an", "of", "in", "on", "at", "with", "about", "from",
        "my", "your", "is", "are", "was", "then", "that", "which", "because", "if", "um", "uh", "er", "like",
        "into", "by", "set", "make", "send", "tell", "remind", "play", "open", "call", "text", "what's", "whats",
    ]

    /// How long a pause after `text` means the speaker is done.
    public func gap(after text: String) -> TimeInterval {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return unfinishedGap }
        let last = WakeWord.words(t).last?.key ?? ""
        if t.hasSuffix(",") || EndOfTurn.danglers.contains(last) { return unfinishedGap }
        return completeGap
    }

    /// If the microphone never goes quiet (a noisy room), give up waiting this long after the words stop.
    public var noisyRoomExtra: TimeInterval = 1.6

    /// Done when BOTH the room and the words have been still for the pause that fits how the words end.
    /// The recogniser's text can run a second or more behind the audio, so neither alone is enough:
    /// a quiet room with words still arriving means it's catching up; a pause in the words while the
    /// microphone still hears speech means it's lagging. `finalSeen`: the recogniser marked the phrase
    /// complete, which allows a quicker end.
    /// `audioQuiet`: time since the microphone last heard voice; `textQuiet`: since the transcript last changed.
    /// `lag`: how far the recogniser's words are running behind the audio (the last words arrived this long
    /// after the speaker went quiet). A lagging recogniser may still be delivering the end of the sentence,
    /// so the wait for settled words grows by that much (at most `maxLag`).
    public var maxLag: TimeInterval = 2.5

    public func isDone(text: String, audioQuiet: TimeInterval, textQuiet: TimeInterval, turnLength: TimeInterval,
                       finalSeen: Bool = false, lag: TimeInterval = 0) -> Bool {
        if turnLength >= maxTurn { return true }
        let g = gap(after: text)
        let behind = min(max(0, lag), maxLag)
        if finalSeen && g == completeGap && audioQuiet >= 0.5 && textQuiet >= 0.3 + behind { return true }
        if audioQuiet >= g && textQuiet >= g + behind { return true }
        return textQuiet >= g + behind + noisyRoomExtra
    }

    public func isDone(text: String, silentFor: TimeInterval, turnLength: TimeInterval) -> Bool {
        isDone(text: text, audioQuiet: silentFor, textQuiet: silentFor, turnLength: turnLength)
    }
}

/// Recognises short spoken answers: yes / no to a confirmation, and "stop" while JARVIS is talking.
public enum Answer: Equatable, Sendable {
    case yes, no, unclear

    static let yesWords: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "go", "do", "confirm",
                                        "confirmed", "absolutely", "definitely", "please", "affirmative", "correct", "right", "proceed"]
    static let noWords: Set<String> = ["no", "nope", "nah", "don't", "dont", "cancel", "stop", "wait", "negative", "never", "abort"]

    public static func parse(_ text: String) -> Answer {
        let w = WakeWord.words(text).map(\.key)
        guard !w.isEmpty else { return .unclear }
        let lower = w.joined(separator: " ")
        if lower.contains("go ahead") || lower.contains("do it") || lower.contains("send it") { return .yes }
        if lower.contains("don't") || lower.contains("do not") || lower.contains("not now") || lower.contains("hold on") { return .no }
        let y = w.contains(where: yesWords.contains), n = w.contains(where: noWords.contains)
        if y && !n { return .yes }
        if n && !y { return .no }
        return .unclear
    }

    /// "stop", "quiet", "enough", "shut up", or the wake word: the user wants him to stop talking.
    public static func isStop(_ text: String, wake: WakeWord = WakeWord()) -> Bool {
        let w = WakeWord.words(text).map(\.key)
        if w.isEmpty { return false }
        let stops: Set<String> = ["stop", "quiet", "enough", "silence", "pause", "hush", "cancel"]
        if w.count <= 4 && w.contains(where: stops.contains) { return true }
        let joined = w.joined(separator: " ")
        if joined.contains("shut up") || joined.contains("that's enough") || joined.contains("thats enough") { return true }
        return w.contains(where: wake.variants.contains)
    }

    /// "that's all", "goodbye", "thank you, that's it": the conversation is over.
    public static func isGoodbye(_ text: String) -> Bool {
        let t = WakeWord.words(text).map(\.key).joined(separator: " ")
        let phrases = ["that's all", "thats all", "that's it", "thats it", "goodbye", "good bye", "bye", "never mind",
                       "nevermind", "that will be all", "that'll be all", "go to sleep", "thanks that's all", "dismissed"]
        return phrases.contains { t == $0 || t.hasSuffix(" " + $0) || t.hasPrefix($0 + " ") && t.count < $0.count + 12 }
    }
}
