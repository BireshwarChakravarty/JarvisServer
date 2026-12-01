import Foundation

/// JARVIS's character, in one place (see docs/CHARACTER.md). Every line he speaks on his own
/// initiative comes from here, so he sounds like one person everywhere.
public enum Persona {
    /// What he knows when he greets you.
    public struct Moment {
        public var now: Date
        public var address: String
        public var weather: (temperature: Int, summary: String)?
        public var eventsLeftToday: Int?
        public var nextEvent: (title: String, start: Date)?
        public var lastSeen: Date?
        public var calendar: Calendar

        public init(now: Date = Date(), address: String, weather: (temperature: Int, summary: String)? = nil, eventsLeftToday: Int? = nil,
                    nextEvent: (title: String, start: Date)? = nil, lastSeen: Date? = nil, calendar: Calendar = .current) {
            self.now = now; self.address = address; self.weather = weather; self.eventsLeftToday = eventsLeftToday
            self.nextEvent = nextEvent; self.lastSeen = lastSeen; self.calendar = calendar
        }

        var hour: Int { calendar.component(.hour, from: now) }
        var lateNight: Bool { hour < 5 }
        var firstToday: Bool { lastSeen.map { !calendar.isDate($0, inSameDayAs: now) } ?? true }
        var hoursAway: Double { lastSeen.map { now.timeIntervalSince($0) / 3600 } ?? 0 }
    }

    /// "Good morning" … by the clock.
    public static func partOfDay(_ hour: Int) -> String {
        hour < 5 ? "Good evening" : (hour < 12 ? "Good morning" : (hour < 17 ? "Good afternoon" : "Good evening"))
    }

    /// The greeting when he starts up, in one or two short sentences.
    public static func greeting(_ m: Moment, pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        let a = m.address
        if m.lateNight {
            return choose(["Still up, \(a)? I'm here.", "Burning the midnight oil, \(a)? All systems ready.", "Quietly at your service, \(a)."], pick)
        }
        var opening: String
        if !m.firstToday && m.hoursAway >= 3 {
            opening = choose(["Welcome back, \(a).", "Ah, there you are, \(a).", "Good to have you back, \(a)."], pick)
        } else {
            opening = "\(partOfDay(m.hour)), \(a)."
        }
        var details: [String] = []
        if let w = m.weather { details.append("\(numberWord(w.temperature)) degrees and \(w.summary.lowercased())") }
        if let next = m.nextEvent, m.calendar.isDate(next.start, inSameDayAs: m.now) {
            let n = m.eventsLeftToday ?? 1
            details.append(n > 1 ? "\(numberWord(n).lowercased()) things today, the first at \(clock(next.start, m.calendar))"
                                 : "\(next.title) at \(clock(next.start, m.calendar))")
        } else if m.eventsLeftToday == 0 && m.hour < 17 {
            details.append("a clear calendar")
        }
        if details.isEmpty {
            opening += " " + choose(["All systems are ready.", "Everything's in order.", "At your service."], pick)
            return opening
        }
        let sentence = details.joined(separator: ", and ")
        return opening + " " + sentence.prefix(1).uppercased() + sentence.dropFirst() + "."
    }

    /// While the brain works on something longer.
    public static func holding(_ pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        choose(["One moment.", "Let me look.", "Bear with me.", "Just a moment.", "Looking now."], pick)
    }

    public static func farewell(_ address: String, hour: Int, pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        if hour >= 22 || hour < 5 { return choose(["Good night, \(address).", "Sleep well, \(address).", "Very good. Good night."], pick) }
        return choose(["Very good, \(address).", "Of course.", "I'll be here.", "Very good."], pick)
    }

    /// When a yes-or-no question gets no yes.
    public static func declined(_ pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        choose(["I'll leave it, then.", "Very well, I'll leave it.", "Leaving it as it is."], pick)
    }

    public static func done(_ pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        choose(["Done.", "Very good.", "All set."], pick)
    }

    /// A timer or alarm going off.
    public static func timerDone(label: String, minutes: Int?, address: String) -> String {
        let what = label.isEmpty || label == "timer" ? "Your timer" : "Your \(label)"
        if let m = minutes, m > 0 { return "\(what), \(address). \(numberWord(m)) minute\(m == 1 ? "" : "s"), as requested." }
        return "\(what), \(address). Time's up."
    }

    public static func alarm(label: String, at time: String, address: String) -> String {
        label.isEmpty || label == "alarm" ? "It's \(time), \(address)." : "It's \(time), \(address). \(label.prefix(1).uppercased() + label.dropFirst())."
    }

    // MARK: helpers

    static func choose(_ options: [String], _ pick: (Int) -> Int) -> String {
        options[min(options.count - 1, max(0, pick(options.count)))]
    }

    static func clock(_ d: Date, _ cal: Calendar) -> String {
        String(format: "%02d:%02d", cal.component(.hour, from: d), cal.component(.minute, from: d))
    }

    /// Small numbers as words, the way he'd say them; larger ones as digits.
    public static func numberWord(_ n: Int) -> String {
        let words = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve",
                     "Thirteen", "Fourteen", "Fifteen", "Sixteen", "Seventeen", "Eighteen", "Nineteen", "Twenty"]
        if n >= 0 && n < words.count { return words[n] }
        if n < 0 && -n < words.count { return "Minus " + words[-n].lowercased() }
        return String(n)
    }
}
