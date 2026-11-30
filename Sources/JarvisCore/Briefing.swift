import Foundation

/// The morning briefing: the day's essentials in a few spoken sentences. The app gathers the parts
/// (each may be missing); this decides what to say and in what order.
public struct Briefing: Sendable {
    public var address = "sir"
    public var name = ""
    public var date = Date()
    public var weather: Weather.Compact?
    public var place = ""
    public var events: [(title: String, time: String)] = []
    public var reminders: [String] = []
    public var unreadMessages = 0
    public var unreadWhatsApp = 0
    public var unreadEmail = 0
    public var headlines: [String] = []

    public init() {}

    /// When the morning briefing may be given: from 05:00 until noon, once a day.
    public static func due(now: Date, lastGiven: Date?, calendar: Calendar = .current) -> Bool {
        let h = calendar.component(.hour, from: now)
        guard (5..<12).contains(h) else { return false }
        guard let last = lastGiven else { return true }
        return !calendar.isDate(last, inSameDayAs: now)
    }

    public func text(calendar: Calendar = .current) -> String {
        var s: [String] = []
        let h = calendar.component(.hour, from: date)
        let greeting = h < 12 ? "Good morning" : (h < 17 ? "Good afternoon" : "Good evening")
        let who = name.isEmpty ? address : name
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEEE d MMMM"
        s.append("\(greeting), \(who). It's \(f.string(from: date)).")

        if let w = weather {
            var line = "In \(place.isEmpty ? "town" : place) it's \(w.temperature) degrees and \(w.summary), with a high of \(w.high)"
            line += w.rainChance >= 40 ? " and a \(w.rainChance) percent chance of rain, so you may want an umbrella." : "."
            s.append(line)
        }

        switch events.count {
        case 0: s.append("Your calendar is clear today.")
        case 1: s.append("You have one thing today: \(events[0].title) at \(events[0].time).")
        default:
            let first = events[0]
            let rest = events.count - 1
            s.append("You have \(events.count) things today, starting with \(first.title) at \(first.time), then \(rest == 1 ? "one more" : "\(rest) more").")
        }

        if !reminders.isEmpty {
            let shown = reminders.prefix(3).joined(separator: ", ")
            s.append(reminders.count > 3 ? "Reminders due: \(shown), and \(reminders.count - 3) more." : "Reminders due: \(shown).")
        }

        var waiting: [String] = []
        if unreadEmail > 0 { waiting.append("\(unreadEmail) unread email\(unreadEmail == 1 ? "" : "s")") }
        if unreadMessages > 0 { waiting.append("\(unreadMessages) unread message\(unreadMessages == 1 ? "" : "s")") }
        if unreadWhatsApp > 0 { waiting.append("\(unreadWhatsApp) on WhatsApp") }
        if !waiting.isEmpty { s.append("Waiting for you: " + Briefing.list(waiting) + ".") }

        if !headlines.isEmpty {
            let top = headlines.prefix(3).map { Briefing.trimSource($0) }
            s.append("In the news: " + top.joined(separator: "; ") + ".")
        }
        s.append("Anything you'd like me to start with?")
        return s.joined(separator: " ")
    }

    static func list(_ items: [String]) -> String {
        items.count <= 1 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    /// "Big story - BBC" → "Big story".
    static func trimSource(_ h: String) -> String {
        guard let r = h.range(of: " - ", options: .backwards) else { return h }
        return String(h[..<r.lowerBound])
    }
}
