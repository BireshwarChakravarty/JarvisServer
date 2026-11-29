import Foundation

/// Every exchange with JARVIS, kept on this Mac as one JSON line each, for the History window.
public final class History: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var time: Date
        public var you: String
        public var jarvis: String
        /// "voice" (Gemini Live), "local" (on-device) or "typed".
        public var via: String

        public init(time: Date = Date(), you: String, jarvis: String, via: String) {
            self.id = UUID(); self.time = time; self.you = you; self.jarvis = jarvis; self.via = via
        }
    }

    public let url: URL
    public let keepDays: Int
    private let lock = NSLock()
    private(set) public var entries: [Entry] = []

    public init(url: URL, keepDays: Int = 90, now: Date = Date()) {
        self.url = url
        self.keepDays = keepDays
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            entries = text.split(separator: "\n").compactMap { try? dec.decode(Entry.self, from: Data($0.utf8)) }
        }
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86400)
        if entries.contains(where: { $0.time < cutoff }) {
            entries.removeAll { $0.time < cutoff }
            rewrite()
        }
    }

    public func add(_ e: Entry) {
        let you = e.you.trimmingCharacters(in: .whitespacesAndNewlines), said = e.jarvis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !you.isEmpty || !said.isEmpty else { return }
        var entry = e
        entry.you = you; entry.jarvis = said
        lock.lock(); defer { lock.unlock() }
        entries.append(entry)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let line = try? enc.encode(entry) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line + Data("\n".utf8)); try? h.close()
        } else {
            try? (line + Data("\n".utf8)).write(to: url)
        }
    }

    /// Entries matching every word of the query (in what was said either way), newest first.
    public func search(_ query: String) -> [Entry] {
        lock.lock(); let all = entries; lock.unlock()
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        let hits = words.isEmpty ? all : all.filter { e in
            let hay = (e.you + " " + e.jarvis).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        return hits.sorted { $0.time > $1.time }
    }

    /// Entries grouped by calendar day, newest day first.
    public func days(_ list: [Entry], calendar: Calendar = .current) -> [(day: Date, entries: [Entry])] {
        let groups = Dictionary(grouping: list) { calendar.startOfDay(for: $0.time) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.time > $1.time }) }
    }

    public func clear() {
        lock.lock(); entries = []; lock.unlock()
        try? FileManager.default.removeItem(at: url)
    }

    private func rewrite() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let text = entries.compactMap { try? enc.encode($0) }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        try? (text.isEmpty ? "" : text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
