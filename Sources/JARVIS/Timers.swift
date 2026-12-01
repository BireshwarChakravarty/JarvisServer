import AppKit
import Foundation
import JarvisCore

/// Countdown timers and alarms. They ring with a sound and JARVIS says what finished; alarms are
/// saved, so they survive a restart.
final class Timers {
    struct Item: Codable, Equatable {
        let id: UUID
        let label: String
        let fireAt: Date
        let isAlarm: Bool
        var seconds: Int? = nil
    }

    private(set) var items: [Item] = []
    private var timers: [UUID: Timer] = [:]
    /// Called on the main queue when one goes off, with what to say.
    var onFire: ((String) -> Void)?
    /// Plays the timer's sound (set by the app, so it's JARVIS's own).
    var onChime: (() -> Void)?
    private let url = AppInfo.support.appendingPathComponent("timers.json")

    init() {
        if let d = try? Data(contentsOf: url) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            let saved = (try? dec.decode([Item].self, from: d)) ?? []
            for i in saved where i.fireAt > Date().addingTimeInterval(-60) { schedule(i) }
        }
    }

    @discardableResult
    func add(seconds: Int, label: String?) -> String {
        let item = Item(id: UUID(), label: (label?.isEmpty == false ? label! : Timers.length(seconds)), fireAt: Date().addingTimeInterval(TimeInterval(seconds)), isAlarm: false, seconds: seconds)
        schedule(item)
        return "Timer set: \(Timers.length(seconds))\(label.map { " for \($0)" } ?? ""), ending at \(Clock.time(item.fireAt))."
    }

    func addAlarm(time: String, label: String?) throws -> String {
        let parts = time.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces).prefix(2)) }
        guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
            throw ToolKit.Problem("I need the alarm time as hours and minutes, like 06:30.")
        }
        let cal = Calendar.current
        guard var when = cal.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) else {
            throw ToolKit.Problem("I couldn't work out that time.")
        }
        if when <= Date() { when = cal.date(byAdding: .day, value: 1, to: when) ?? when.addingTimeInterval(86400) }
        let item = Item(id: UUID(), label: label ?? "alarm", fireAt: when, isAlarm: true)
        schedule(item)
        let day = cal.isDateInToday(when) ? "today" : "tomorrow"
        return "Alarm set for \(Clock.time(when)) \(day)\(label.map { " (\($0))" } ?? "")."
    }

    func describe() -> String {
        if items.isEmpty { return "No timers or alarms are set." }
        return items.sorted { $0.fireAt < $1.fireAt }.map { i in
            let left = Int(i.fireAt.timeIntervalSinceNow)
            return i.isAlarm ? "Alarm \(i.label) at \(Clock.time(i.fireAt))" : "\(i.label): \(Timers.length(max(0, left))) left"
        }.joined(separator: "\n")
    }

    func cancel(label: String?) -> String {
        let l = label?.lowercased().trimmingCharacters(in: .whitespaces) ?? "all"
        let doomed = (l.isEmpty || l == "all") ? items : items.filter { $0.label.lowercased().contains(l) }
        if doomed.isEmpty { return items.isEmpty ? "There were no timers running." : "No timer matches \(label ?? "")." }
        for i in doomed { timers[i.id]?.invalidate(); timers[i.id] = nil }
        items.removeAll { doomed.contains($0) }
        save()
        return doomed.count == 1 ? "Cancelled \(doomed[0].label)." : "Cancelled \(doomed.count) timers."
    }

    private func schedule(_ item: Item) {
        items.append(item)
        let t = Timer(fire: max(item.fireAt, Date().addingTimeInterval(0.5)), interval: 0, repeats: false) { [weak self] _ in self?.fire(item) }
        RunLoop.main.add(t, forMode: .common)
        timers[item.id] = t
        save()
    }

    private func fire(_ item: Item) {
        timers[item.id] = nil
        items.removeAll { $0.id == item.id }
        save()
        onChime?()
        let a = Settings.shared.address
        let auto = item.seconds.map { item.label == Timers.length($0) } ?? false
        let text = item.isAlarm ? Persona.alarm(label: item.label, at: Clock.time(item.fireAt), address: a)
            : Persona.timerDone(label: auto ? "timer" : item.label, minutes: item.seconds.map { $0 >= 60 ? $0 / 60 : 0 }, address: a)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { self.onFire?(text) }
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try? enc.encode(items.filter(\.isAlarm)).write(to: url, options: .atomic)
    }

    static func length(_ s: Int) -> String {
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour\(h == 1 ? "" : "s")") }
        if m > 0 { parts.append("\(m) minute\(m == 1 ? "" : "s")") }
        if sec > 0 && h == 0 { parts.append("\(sec) second\(sec == 1 ? "" : "s")") }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }
}
