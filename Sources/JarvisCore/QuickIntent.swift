import Foundation

/// A few everyday requests JARVIS answers instantly, without waiting for the brain: the time,
/// timers, music transport and volume. Anything else (or anything ambiguous) goes to the brain.
public enum QuickIntent: Equatable, Sendable {
    case time
    case date
    case timer(seconds: Int, label: String?)
    case cancelTimers
    case music(String)          // play, pause, next, previous
    case volume(String)         // up, down, mute, unmute
    case volumeLevel(Int)
    case briefing

    public static func parse(_ raw: String) -> QuickIntent? {
        let t = WakeWord.words(raw).map(\.key).joined(separator: " ")
        guard !t.isEmpty else { return nil }
        let short = t.split(separator: " ").count <= 8

        if short, ["what time is it", "what's the time", "whats the time", "time please", "tell me the time", "what is the time",
                   "the time", "current time"].contains(where: { t == $0 || t.hasPrefix($0 + " ") || t.hasSuffix(" " + $0) }) {
            return .time
        }
        if short, ["what's the date", "whats the date", "what is the date", "what day is it", "what's today's date", "today's date"]
            .contains(where: { t == $0 || t.hasPrefix($0) }) {
            return .date
        }
        if short, ["good morning", "morning briefing", "brief me", "my briefing", "what's my day", "whats my day", "what does my day look like",
                   "the briefing", "daily briefing"].contains(where: { t == $0 || t.hasPrefix($0) || t.hasSuffix($0) }) {
            return .briefing
        }
        if let secs = timerSeconds(t) {
            var label: String?
            if let r = t.range(of: " for (the )?([a-z]+)$", options: .regularExpression) {
                let w = t[r].split(separator: " ").last.map(String.init)
                if let w, Int(w) == nil, !units.keys.contains(w), !numberWords.keys.contains(w) { label = w }
            }
            return .timer(seconds: secs, label: label)
        }
        if short, t.contains("timer") || t.contains("alarm"), t.hasPrefix("cancel") || t.hasPrefix("stop") || t.hasPrefix("clear") {
            return .cancelTimers
        }
        if short {
            switch t {
            case "pause", "pause the music", "pause music", "stop the music", "stop music", "pause it": return .music("pause")
            case "play", "resume", "play music", "resume the music", "resume music", "play the music", "unpause": return .music("play")
            case "next", "next song", "next track", "skip", "skip this", "skip this song", "skip song": return .music("next")
            case "previous", "previous song", "previous track", "go back", "last song": return .music("previous")
            case "volume up", "louder", "turn it up", "turn the volume up", "turn up the volume": return .volume("up")
            case "volume down", "quieter", "softer", "turn it down", "turn the volume down", "turn down the volume": return .volume("down")
            case "mute", "mute the sound", "mute sound", "mute volume": return .volume("mute")
            case "unmute", "unmute the sound", "unmute sound": return .volume("unmute")
            default: break
            }
            if let r = t.range(of: "^(set )?(the )?volume (to )?([0-9]+)( percent)?$", options: .regularExpression) {
                let n = t[r].split(separator: " ").compactMap { Int($0) }.first
                if let n { return .volumeLevel(max(0, min(100, n))) }
            }
        }
        return nil
    }

    static let units: [String: Int] = ["second": 1, "seconds": 1, "sec": 1, "secs": 1, "minute": 60, "minutes": 60, "min": 60,
                                       "mins": 60, "hour": 3600, "hours": 3600, "hr": 3600, "hrs": 3600]
    static let numberWords: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                             "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15,
                                             "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60,
                                             "ninety": 90, "half": 0]

    /// "set a timer for 10 minutes", "timer 90 seconds", "start a 5 minute timer", "a timer for an hour and a half".
    static func timerSeconds(_ t: String) -> Int? {
        guard t.contains("timer"), !t.hasPrefix("cancel"), !t.hasPrefix("stop"), !t.contains("how long"), !t.contains("how much") else { return nil }
        let w = t.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        var total = 0
        var i = 0
        var found = false
        while i < w.count {
            if let u = units[w[i]] ?? (w[i].hasSuffix("s") ? nil : units[w[i] + "s"]), i > 0 {
                let prev = w[i - 1]
                var n: Int? = Int(prev) ?? numberWords[prev]
                if prev == "half", i > 1, w[i - 2] == "a" || w[i - 2] == "and" { n = nil; total += u / 2; found = true }
                if let k = n, prev != "half" {
                    // "twenty five minutes"
                    if i > 1, let tens = numberWords[w[i - 2]], tens >= 20, k < 10 { total += (tens + k) * u } else { total += k * u }
                    found = true
                }
                // "an hour and a half"
                if i + 3 < w.count + 0, i + 3 <= w.count - 1, w[i + 1] == "and", w[i + 2] == "a", w[i + 3] == "half" { total += u / 2 }
            }
            i += 1
        }
        return found && total > 0 ? total : nil
    }
}
