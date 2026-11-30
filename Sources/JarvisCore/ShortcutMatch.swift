import Foundation

/// Finds the shortcut a spoken request means ("turn the living room lights off" → "Living Room Lights Off").
public enum ShortcutMatch {
    static let filler: Set<String> = ["the", "a", "an", "please", "turn", "switch", "set", "make", "my", "in", "to", "jarvis", "can", "you", "could", "would", "run"]
    static let synonyms: [String: String] = ["lamp": "light", "lamps": "light", "lights": "light", "bulbs": "light", "bulb": "light",
                                             "aircon": "ac", "conditioner": "ac", "lock": "lock", "locks": "lock", "blinds": "blind",
                                             "curtains": "blind", "curtain": "blind", "shades": "blind", "fans": "fan", "goodnight": "good night"]

    static func tokens(_ s: String) -> [String] {
        let base = s.lowercased().replacingOccurrences(of: "goodnight", with: "good night")
        return WakeWord.words(base).map(\.key).map { synonyms[$0] ?? $0 }.filter { !filler.contains($0) }
    }

    /// 0…1: how well a shortcut's name fits the request (on/off must agree).
    public static func score(_ request: String, _ name: String) -> Double {
        let r = Set(tokens(request)), n = Set(tokens(name))
        guard !r.isEmpty, !n.isEmpty else { return 0 }
        let onOff: Set<String> = ["on", "off", "open", "close", "up", "down", "lock", "unlock"]
        let rDir = r.intersection(onOff), nDir = n.intersection(onOff)
        if !rDir.isEmpty, !nDir.isEmpty, rDir.isDisjoint(with: nDir) { return 0 }       // "lights on" is not "lights off"
        let shared = Double(r.intersection(n).count)
        return shared / Double(n.count) * 0.7 + shared / Double(r.count) * 0.3
    }

    /// The best shortcut for a request, if any fits well enough.
    public static func best(_ request: String, among names: [String], minimum: Double = 0.5) -> String? {
        let scored = names.map { ($0, score(request, $0)) }.sorted { $0.1 > $1.1 }
        guard let top = scored.first, top.1 >= minimum else { return nil }
        return top.0
    }
}
