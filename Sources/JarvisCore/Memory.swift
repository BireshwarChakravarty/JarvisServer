import Foundation

/// What JARVIS remembers about the user: short facts in a JSON file on this Mac.
/// The most recent facts go into both voices' instructions, so he simply knows them.
public final class Memory: @unchecked Sendable {
    public struct Fact: Codable, Equatable, Sendable {
        public var text: String
        public var added: Date
    }

    public let url: URL
    private let lock = NSLock()
    private(set) public var facts: [Fact] = []

    public init(url: URL) {
        self.url = url
        if let d = try? Data(contentsOf: url) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            facts = (try? dec.decode([Fact].self, from: d)) ?? []
        }
    }

    @discardableResult
    public func remember(_ text: String, now: Date = Date()) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "There was nothing to remember." }
        lock.lock(); defer { lock.unlock() }
        // a newer fact on the same subject replaces a near-identical older one
        facts.removeAll { Memory.similar($0.text, t) }
        facts.append(Fact(text: t, added: now))
        if facts.count > 500 { facts.removeFirst(facts.count - 500) }
        save()
        return "Noted: \(t)"
    }

    public func recall(_ about: String?) -> [Fact] {
        lock.lock(); defer { lock.unlock() }
        guard let about, !about.trimmingCharacters(in: .whitespaces).isEmpty else { return Array(facts.suffix(30)) }
        let words = Memory.keywords(about)
        return facts.filter { f in
            let k = Memory.keywords(f.text)
            return !words.isDisjoint(with: k)
        }
    }

    @discardableResult
    public func forget(_ about: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let words = Memory.keywords(about)
        guard !words.isEmpty else { return 0 }
        let before = facts.count
        facts.removeAll { !words.isDisjoint(with: Memory.keywords($0.text)) && words.isSubset(of: Memory.keywords($0.text)) }
        save()
        return before - facts.count
    }

    /// The facts to put in the voices' instructions.
    public func briefing(limit: Int = 40) -> String {
        lock.lock(); defer { lock.unlock() }
        let recent = facts.suffix(limit)
        return recent.isEmpty ? "" : recent.map { "- " + $0.text }.joined(separator: "\n")
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(facts).write(to: url, options: .atomic)
    }

    static let stop: Set<String> = ["the", "a", "an", "is", "are", "my", "i", "me", "to", "of", "and", "in", "on", "for",
                                    "that", "it", "be", "was", "about", "user", "user's", "likes", "like", "what", "do", "you", "know"]

    static func keywords(_ s: String) -> Set<String> {
        Set(WakeWord.words(s).map(\.key).filter { $0.count > 1 && !stop.contains($0) }.map { w in
            w.hasSuffix("s") && w.count > 3 ? String(w.dropLast()) : w
        })
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        let x = keywords(a), y = keywords(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        let j = Double(x.intersection(y).count) / Double(x.union(y).count)
        return j >= 0.8
    }
}
