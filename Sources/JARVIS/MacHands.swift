#if os(macOS)
import AppKit
import ApplicationServices
import Contacts
import EventKit
import Foundation
import JarvisKit

/// What JARVIS's hands do on this Mac. The brain calls these through the hands server. Anything
/// that sends gets a few seconds' countdown on screen first, with Cancel and Now; anything that
/// needs a permission asks for it the first time, and says plainly when it's missing.
@MainActor
@Observable
final class MacHands {
    /// Something about to be sent, waiting out its countdown.
    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let what: String
        let detail: String
        let deadline: Date
        let seconds: Double
    }

    struct RunningTimer: Identifiable, Equatable {
        let id = UUID()
        let label: String
        let ends: Date
    }

    private(set) var pending: Pending?
    private(set) var timers: [RunningTimer] = []
    /// Tells the user something out loud (a timer has ended).
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    /// Shows on screen what he's looking at or about to press (screen rects as Accessibility gives them).
    @ObservationIgnored var ink: ([(rect: CGRect, label: String)], _ strong: Bool, _ seconds: Double) -> Void = { _, _, _ in }
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var timerTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var controls: [AXUIElement] = []
    @ObservationIgnored private var controlsPID: pid_t = 0
    @ObservationIgnored private let timeZone: () -> TimeZone
    @ObservationIgnored private let city: () -> String?

    init(timeZone: @escaping () -> TimeZone, city: @escaping () -> String?) {
        self.timeZone = timeZone
        self.city = city
    }

    // MARK: The brain's calls

    func run(_ name: String, _ a: JSONValue) async -> MCP.Reply {
        Log.info("hands", name)
        let tz = timeZone()
        switch name {
        case "now":
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.timeZone = tz
            f.dateFormat = "EEEE d MMMM yyyy, HH:mm:ss"
            return MCP.Reply("\(f.string(from: Date())) (\(tz.identifier))")
        case "calendar_events":
            let from = a["from"]?.string.flatMap { Hands.date($0, in: tz)?.date } ?? Date()
            let to = a["to"]?.string.flatMap { Hands.date($0, in: tz) }.map { $0.allDay ? $0.date.addingTimeInterval(86400) : $0.date }
                ?? Calendar.current.startOfDay(for: Date()).addingTimeInterval(2 * 86400)
            return await Self.events(from: from, to: to, tz: tz)
        case "calendar_add":
            guard let title = a["title"]?.string, let start = a["start"]?.string.flatMap({ Hands.date($0, in: tz) }) else {
                return .error("I need a title and a start time like 2026-03-14T15:30.")
            }
            let end = a["end"]?.string.flatMap { Hands.date($0, in: tz)?.date }
            return await Self.addEvent(title: title, start: start, end: end, location: a["location"]?.string,
                                       notes: a["notes"]?.string, tz: tz)
        case "reminders":
            return await Self.reminders(tz: tz)
        case "reminder_add":
            guard let title = a["title"]?.string else { return .error("What should the reminder say?") }
            return await Self.addReminder(title: title, due: a["due"]?.string.flatMap { Hands.date($0, in: tz) }, tz: tz)
        case "reminder_done":
            guard let title = a["title"]?.string else { return .error("Which reminder?") }
            return await Self.completeReminder(matching: title)
        case "timer_start":
            guard let minutes = a["minutes"]?.number, minutes > 0, minutes <= 24 * 60 else { return .error("How many minutes?") }
            return startTimer(seconds: minutes * 60, label: a["label"]?.string)
        case "timers":
            if timers.isEmpty { return MCP.Reply("No timers are running.") }
            return MCP.Reply(timers.map { "\($0.label): \(Hands.duration($0.ends.timeIntervalSinceNow)) left" }.joined(separator: "; "))
        case "timer_cancel":
            return cancelTimer(label: a["label"]?.string)
        case "weather":
            let place = a["place"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? city()
            guard let place else { return .error("I don't know the user's city; ask them, or set it in JARVIS's settings.") }
            return await Self.weather(place)
        case "music":
            guard let action = a["action"]?.string,
                  let script = Hands.musicScript(action: action, query: a["query"]?.string) else {
                return .error("Unknown music action, or nothing to search for.")
            }
            let r = await Shell.osascript(script)
            return r.ok ? MCP.Reply(r.out.isEmpty ? "Done." : r.out) : .error(Self.appleScriptProblem(r.err, app: "Music"))
        case "volume":
            var script: [String] = []
            if let m = a["mute"], case .bool(let on) = m { script.append("set volume output muted \(on)") }
            if let l = a["level"]?.number { script.append("set volume output volume \(Int(min(100, max(0, l))))") }
            guard !script.isEmpty else { return .error("Give a level from 0 to 100, or mute.") }
            let r = await Shell.osascript(script.joined(separator: "\n"))
            return r.ok ? MCP.Reply("Done.") : .error(r.err)
        case "open":
            guard let t = a["target"]?.string, !t.isEmpty else { return .error("Open what?") }
            return await open(t)
        case "contacts":
            guard let n = a["name"]?.string, !n.isEmpty else { return .error("Whose details?") }
            return await Self.contacts(n)
        case "send_message":
            guard let to = a["to"]?.string, let text = a["text"]?.string, !to.isEmpty, !text.isEmpty else {
                return .error("I need who to send it to and the exact words.")
            }
            guard await confirm("Message to \(to)", "“\(text)”") else { return .error("The user cancelled; nothing was sent.") }
            let r = await Shell.osascript(Hands.messageScript(to: to, text: text))
            return r.ok ? MCP.Reply("Sent to \(to).") : .error(Self.appleScriptProblem(r.err, app: "Messages"))
        case "send_mail":
            guard let to = a["to"]?.string, let subject = a["subject"]?.string, let body = a["body"]?.string, !to.isEmpty else {
                return .error("I need the address, a subject and the message.")
            }
            guard await confirm("Email to \(to)", subject) else { return .error("The user cancelled; nothing was sent.") }
            let r = await Shell.osascript(Hands.mailScript(to: to, subject: subject, body: body))
            return r.ok ? MCP.Reply("Sent to \(to).") : .error(Self.appleScriptProblem(r.err, app: "Mail"))
        case "find_files":
            guard let q = a["query"]?.string, !q.isEmpty else { return .error("Find what?") }
            return await Self.find(q, byName: a["by"]?.string != "content")
        case "screenshot":
            return await Self.screenshot()
        case "ui_look":
            return look(app: a["app"]?.string)
        case "ui_press":
            guard let n = a["number"]?.number else { return .error("Which number?") }
            return press(Int(n))
        case "ui_type":
            guard let text = a["text"]?.string else { return .error("Type what?") }
            return await typeText(text, into: a["number"]?.number.map { Int($0) })
        case "ui_keys":
            guard let k = a["keys"]?.string, let combo = Hands.keys(k) else { return .error("I don't know that key combination.") }
            return await keys(combo)
        default:
            return .error("Unknown tool \(name).")
        }
    }

    // MARK: Countdown before sending

    /// Shows what's about to happen with a countdown; true if it should go ahead (the countdown ran
    /// out, or Now), false if the user cancelled.
    func confirm(_ what: String, _ detail: String) async -> Bool {
        if let mode = ProcessInfo.processInfo.environment["JARVIS_CONFIRM"] { return mode != "cancel" }
        if pending != nil { decide(false) }
        let seconds = 6.0
        let p = Pending(what: what, detail: detail, deadline: Date().addingTimeInterval(seconds), seconds: seconds)
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            decision = c
            pending = p
            Log.info("hands", "countdown: \(what)")
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                if self?.pending?.id == p.id { self?.decide(true) }
            }
        }
    }

    /// Shows a countdown without anything to send (for photographs of the window).
    func preview(_ what: String?, _ detail: String = "") {
        pending = what.map { Pending(what: $0, detail: detail, deadline: Date().addingTimeInterval(5), seconds: 6) }
    }

    /// Cancel (false) or Now (true).
    func decide(_ go: Bool) {
        guard let c = decision else { return }
        Log.info("hands", go ? "going ahead" : "cancelled")
        decision = nil
        pending = nil
        c.resume(returning: go)
    }

    // MARK: Timers

    private func startTimer(seconds: Double, label: String?) -> MCP.Reply {
        let name = label.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? "timer"
        let t = RunningTimer(label: name, ends: Date().addingTimeInterval(seconds))
        timers.append(t)
        timerTasks[t.id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.timers.removeAll { $0.id == t.id }
            self.timerTasks[t.id] = nil
            NSSound(named: "Glass")?.play()
            Log.info("hands", "timer finished: \(name)")
            self.announce(name == "timer" ? "The timer has finished." : "The \(name) timer has finished.")
        }
        let ends = Hands.spoken(t.ends, in: timeZone(), withDay: false)
        return MCP.Reply("Timer \(name == "timer" ? "" : "for \(name) ")set for \(Hands.duration(seconds)), ending at \(ends).")
    }

    private func cancelTimer(label: String?) -> MCP.Reply {
        let match: RunningTimer?
        if let label, !label.isEmpty {
            match = timers.first { $0.label.localizedCaseInsensitiveContains(label) || label.localizedCaseInsensitiveContains($0.label) }
        } else {
            match = timers.count == 1 ? timers[0] : nil
        }
        guard let t = match else {
            return .error(timers.isEmpty ? "No timers are running." : "Which one? Running: \(timers.map(\.label).joined(separator: ", ")).")
        }
        timerTasks[t.id]?.cancel()
        timerTasks[t.id] = nil
        timers.removeAll { $0.id == t.id }
        return MCP.Reply("Cancelled the \(t.label) timer.")
    }

    // MARK: Opening things

    private func open(_ target: String) async -> MCP.Reply {
        let t = target.trimmingCharacters(in: .whitespaces)
        if let u = URL(string: t), let scheme = u.scheme, scheme.count > 1 {
            return NSWorkspace.shared.open(u) ? MCP.Reply("Opened \(t).") : .error("Couldn't open \(t).")
        }
        if t.hasPrefix("/") || t.hasPrefix("~") {
            let path = (t as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else { return .error("There's nothing at \(t).") }
            return NSWorkspace.shared.open(URL(fileURLWithPath: path)) ? MCP.Reply("Opened \(t).") : .error("Couldn't open \(t).")
        }
        if !t.contains(" "), t.contains("."), let u = URL(string: "https://\(t)"), !t.lowercased().hasSuffix(".app") {
            return NSWorkspace.shared.open(u) ? MCP.Reply("Opened \(u.absoluteString).") : .error("Couldn't open \(t).")
        }
        let r = await Shell.run("/usr/bin/open", ["-a", t])
        return r.ok ? MCP.Reply("Opened \(t).") : .error("There's no app called \(t) on this Mac.")
    }

    // MARK: Other apps' controls (Accessibility)

    private static func trusted() -> Bool {
        if AXIsProcessTrusted() { return true }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        return false
    }

    private static let noAccessibility = "JARVIS needs Accessibility permission to use other apps' controls: System Settings, Privacy & Security, Accessibility, then turn on JARVIS."

    /// The app the user is working in: the named one, or the one in front that isn't JARVIS.
    private func targetApp(_ name: String?) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let name, !name.isEmpty {
            return apps.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
                ?? apps.first { $0.localizedName?.localizedCaseInsensitiveContains(name) == true }
        }
        let me = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != me { return front }
        // JARVIS is in front: the app whose window is next down
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in windows where (w["kCGWindowLayer"] as? Int) == 0 {
            if let pid = w["kCGWindowOwnerPID"] as? pid_t, pid != me,
               let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                return app
            }
        }
        return nil
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func text(_ e: AXUIElement, _ name: String) -> String? {
        (attr(e, name) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Where a control is on screen (top-left origin of the main display).
    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static func element(_ v: CFTypeRef?) -> AXUIElement? {
        guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(v, to: AXUIElement.self)
    }

    private func look(app name: String?) -> MCP.Reply {
        guard Self.trusted() else { return .error(Self.noAccessibility) }
        guard let app = targetApp(name) else { return .error(name.map { "\($0) isn't running." } ?? "No app is in front.") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1.5)
        guard let window = Self.element(Self.attr(root, "AXFocusedWindow")) ?? Self.element(Self.attr(root, "AXMainWindow")) else {
            return .error("\(app.localizedName ?? "That app") has no window open.")
        }
        var found: [(AXUIElement, String)] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 30, found.count < 150 else { return }
            let role = Self.text(e, "AXRole") ?? ""
            if let kind = Hands.kind(role: role) ?? (role == "AXSecureTextField" ? "password field" : nil) {
                let label = Self.text(e, "AXTitle") ?? Self.text(e, "AXDescription") ?? Self.text(e, "AXPlaceholderValue")
                    ?? Self.text(e, "AXHelp") ?? (role == "AXSecureTextField" ? nil : Self.text(e, "AXValue"))
                let enabled = (Self.attr(e, "AXEnabled") as? Bool) ?? true
                if label != nil || kind == "field" || kind == "text area" || kind == "password field" {
                    var line = "\(kind)"
                    if let label { line += " “\(label.prefix(60))”" }
                    if kind == "field" || kind == "text area", let v = Self.text(e, "AXValue"), v != label { line += " = “\(v.prefix(40))”" }
                    if !enabled { line += " (disabled)" }
                    found.append((e, line))
                }
            }
            guard let kids = Self.attr(e, "AXChildren") as? [AXUIElement] else { return }
            for k in kids { walk(k, depth + 1) }
        }
        walk(window, 0)
        controls = found.map(\.0)
        controlsPID = app.processIdentifier
        let marks: [(rect: CGRect, label: String)] = found.enumerated().compactMap { i, f in
            guard let r = Self.frame(f.0) else { return nil }
            return (rect: r, label: "\(i + 1)")
        }
        ink(marks, false, 3)
        let title = Self.text(window, "AXTitle").map { " “\($0)”" } ?? ""
        if found.isEmpty { return MCP.Reply("\(app.localizedName ?? "The app")'s window\(title) has no controls I can reach.") }
        let lines = found.enumerated().map { "#\($0.offset + 1) \($0.element.1)" }
        return MCP.Reply("\(app.localizedName ?? "App") window\(title):\n" + lines.joined(separator: "\n"))
    }

    private func control(_ n: Int) -> AXUIElement? {
        guard n >= 1, n <= controls.count, NSRunningApplication(processIdentifier: controlsPID) != nil else { return nil }
        return controls[n - 1]
    }

    private func press(_ n: Int) -> MCP.Reply {
        guard Self.trusted() else { return .error(Self.noAccessibility) }
        guard let e = control(n) else { return .error("There's no #\(n); look again with ui_look.") }
        if let f = Self.frame(e) { ink([(rect: f, label: "\(n)")], true, 1.4) }
        let r = AXUIElementPerformAction(e, "AXPress" as CFString)
        return r == .success ? MCP.Reply("Pressed #\(n).") : .error("#\(n) couldn't be pressed (\(r.rawValue)).")
    }

    private static func isSecure(_ e: AXUIElement) -> Bool {
        text(e, "AXRole") == "AXSecureTextField" || text(e, "AXSubrole") == "AXSecureTextField"
    }

    private func typeText(_ text: String, into n: Int?) async -> MCP.Reply {
        guard Self.trusted() else { return .error(Self.noAccessibility) }
        if let n {
            guard let e = control(n) else { return .error("There's no #\(n); look again with ui_look.") }
            if Self.isSecure(e) { return .error("That's a password field. JARVIS never types passwords.") }
            if let f = Self.frame(e) { ink([(rect: f, label: "\(n)")], true, 1.6) }
            NSRunningApplication(processIdentifier: controlsPID)?.activate()
            _ = AXUIElementSetAttributeValue(e, "AXFocused" as CFString, NSNumber(value: true))
            if AXUIElementSetAttributeValue(e, "AXValue" as CFString, text as CFString) == .success {
                return MCP.Reply("Typed into #\(n).")
            }
        } else {
            guard let app = targetApp(nil) else { return .error("No app is in front.") }
            app.activate()
            try? await Task.sleep(for: .milliseconds(250))
            let system = AXUIElementCreateSystemWide()
            if let focused = Self.element(Self.attr(system, "AXFocusedUIElement")), Self.isSecure(focused) {
                return .error("That's a password field. JARVIS never types passwords.")
            }
        }
        try? await Task.sleep(for: .milliseconds(150))
        let source = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 16, units.count)])
            for down in [true, false] {
                let ev = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                ev?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                ev?.post(tap: .cghidEventTap)
            }
            i += 16
            try? await Task.sleep(for: .milliseconds(8))
        }
        return MCP.Reply("Typed it.")
    }

    private func keys(_ combo: (code: UInt16, modifiers: Set<String>)) async -> MCP.Reply {
        guard Self.trusted() else { return .error(Self.noAccessibility) }
        guard let app = targetApp(nil) else { return .error("No app is in front.") }
        app.activate()
        try? await Task.sleep(for: .milliseconds(250))
        var flags = CGEventFlags()
        if combo.modifiers.contains("cmd") { flags.insert(.maskCommand) }
        if combo.modifiers.contains("shift") { flags.insert(.maskShift) }
        if combo.modifiers.contains("option") { flags.insert(.maskAlternate) }
        if combo.modifiers.contains("control") { flags.insert(.maskControl) }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let ev = CGEvent(keyboardEventSource: source, virtualKey: combo.code, keyDown: down)
            ev?.flags = flags
            ev?.post(tap: .cghidEventTap)
        }
        return MCP.Reply("Pressed it in \(app.localizedName ?? "the app").")
    }

    // MARK: Calendar and reminders (EventKit)

    nonisolated private static func calendarAccess(_ store: EKEventStore, reminders: Bool) async -> Bool {
        let status = EKEventStore.authorizationStatus(for: reminders ? .reminder : .event)
        if status == .fullAccess { return true }
        if status == .denied || status == .restricted { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let done: @Sendable (Bool, (any Error)?) -> Void = { ok, _ in c.resume(returning: ok) }
            if reminders { store.requestFullAccessToReminders(completion: done) } else { store.requestFullAccessToEvents(completion: done) }
        }
    }

    nonisolated private static func noAccess(_ what: String) -> MCP.Reply {
        .error("JARVIS doesn't have access to \(what): System Settings, Privacy & Security, \(what.capitalized), then allow JARVIS.")
    }

    nonisolated private static func events(from: Date, to: Date, tz: TimeZone) async -> MCP.Reply {
        let store = EKEventStore()
        guard await calendarAccess(store, reminders: false) else { return noAccess("calendars") }
        let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        let span = "\(Hands.spoken(from, in: tz)) to \(Hands.spoken(to, in: tz))"
        if found.isEmpty { return MCP.Reply("Nothing in the calendar from \(span).") }
        let lines = found.prefix(60).map { e -> String in
            var l = e.isAllDay ? "\(Hands.day(e.startDate, in: tz)), all day: " :
                "\(Hands.spoken(e.startDate, in: tz))–\(Hands.spoken(e.endDate, in: tz, withDay: false)): "
            l += e.title ?? "(untitled)"
            if let loc = e.location, !loc.isEmpty { l += " at \(loc)" }
            if let c = e.calendar?.title { l += " [\(c)]" }
            return l
        }
        return MCP.Reply("From \(span):\n" + lines.joined(separator: "\n"))
    }

    nonisolated private static func addEvent(title: String, start: (date: Date, allDay: Bool), end: Date?, location: String?,
                                             notes: String?, tz: TimeZone) async -> MCP.Reply {
        let store = EKEventStore()
        guard await calendarAccess(store, reminders: false) else { return noAccess("calendars") }
        guard let cal = store.defaultCalendarForNewEvents else { return .error("There's no calendar to add it to.") }
        let e = EKEvent(eventStore: store)
        e.title = title
        e.calendar = cal
        e.isAllDay = start.allDay
        e.startDate = start.date
        e.endDate = end ?? start.date.addingTimeInterval(start.allDay ? 86400 : 3600)
        e.location = location
        e.notes = notes
        do {
            try store.save(e, span: .thisEvent)
            return MCP.Reply("Added “\(title)” on \(start.allDay ? Hands.day(start.date, in: tz) : Hands.spoken(start.date, in: tz)) to \(cal.title).")
        } catch {
            return .error("Couldn't add it: \(error.localizedDescription)")
        }
    }

    nonisolated private static func openReminders(_ store: EKEventStore) async -> [EKReminder] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let box = ReminderBox()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            store.fetchReminders(matching: predicate) { @Sendable rs in
                box.set(rs ?? [])
                c.resume()
            }
        }
        return box.items
    }

    nonisolated private static func reminders(tz: TimeZone) async -> MCP.Reply {
        let store = EKEventStore()
        guard await calendarAccess(store, reminders: true) else { return noAccess("reminders") }
        let rs = await openReminders(store)
        if rs.isEmpty { return MCP.Reply("No open reminders.") }
        let lines = rs.prefix(80).map { r -> String in
            var l = r.title ?? "(untitled)"
            if let due = r.dueDateComponents.flatMap({ Calendar.current.date(from: $0) }) { l += ", due \(Hands.spoken(due, in: tz))" }
            if let list = r.calendar?.title { l += " [\(list)]" }
            return l
        }
        return MCP.Reply(lines.joined(separator: "\n"))
    }

    nonisolated private static func addReminder(title: String, due: (date: Date, allDay: Bool)?, tz: TimeZone) async -> MCP.Reply {
        let store = EKEventStore()
        guard await calendarAccess(store, reminders: true) else { return noAccess("reminders") }
        guard let list = store.defaultCalendarForNewReminders() else { return .error("There's no reminders list to add it to.") }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = list
        if let due {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            r.dueDateComponents = cal.dateComponents(due.allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: due.date)
            if !due.allDay { r.addAlarm(EKAlarm(absoluteDate: due.date)) }
        }
        do {
            try store.save(r, commit: true)
            return MCP.Reply("Added the reminder “\(title)”\(due.map { ", due \($0.allDay ? Hands.day($0.date, in: tz) : Hands.spoken($0.date, in: tz))" } ?? "").")
        } catch {
            return .error("Couldn't add it: \(error.localizedDescription)")
        }
    }

    nonisolated private static func completeReminder(matching title: String) async -> MCP.Reply {
        let store = EKEventStore()
        guard await calendarAccess(store, reminders: true) else { return noAccess("reminders") }
        let rs = await openReminders(store)
        guard let r = rs.first(where: { $0.title?.caseInsensitiveCompare(title) == .orderedSame })
                ?? rs.first(where: { $0.title?.localizedCaseInsensitiveContains(title) == true }) else {
            return .error("No open reminder matches “\(title)”.")
        }
        r.isCompleted = true
        do {
            try store.save(r, commit: true)
            return MCP.Reply("Marked “\(r.title ?? title)” as done.")
        } catch {
            return .error("Couldn't change it: \(error.localizedDescription)")
        }
    }

    // MARK: Contacts

    nonisolated private static func contacts(_ name: String) async -> MCP.Reply {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .denied || status == .restricted { return noAccess("contacts") }
        if status == .notDetermined {
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                store.requestAccess(for: .contacts) { @Sendable ok, _ in c.resume(returning: ok) }
            }
            if !ok { return noAccess("contacts") }
        }
        let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                                       CNContactPhoneNumbersKey, CNContactEmailAddressesKey].map { $0 as CNKeyDescriptor }
        guard let people = try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys),
              !people.isEmpty else {
            return .error("No one called \(name) in the contacts.")
        }
        let lines = people.prefix(8).map { p -> String in
            var who = [p.givenName, p.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            if who.isEmpty { who = p.organizationName }
            if !p.nickname.isEmpty { who += " (\(p.nickname))" }
            let phones = p.phoneNumbers.map { "\(CNLabeledValue<NSString>.localizedString(forLabel: $0.label ?? "")): \($0.value.stringValue)" }
            let mails = p.emailAddresses.map { $0.value as String }
            return ([who] + phones + mails).joined(separator: "; ")
        }
        return MCP.Reply(lines.joined(separator: "\n"))
    }

    // MARK: Weather

    nonisolated private static func weather(_ place: String) async -> MCP.Reply {
        do {
            guard let gu = Hands.geocodeURL(place) else { return .error("Bad place name.") }
            let (gd, _) = try await URLSession.shared.data(from: gu)
            guard let p = Hands.place(from: try JSONDecoder().decode(JSONValue.self, from: gd)) else {
                return .error("I couldn't find a place called \(place).")
            }
            guard let fu = Hands.forecastURL(latitude: p.latitude, longitude: p.longitude) else { return .error("Bad place.") }
            let (fd, _) = try await URLSession.shared.data(from: fu)
            guard let report = Hands.weatherReport(try JSONDecoder().decode(JSONValue.self, from: fd), place: p.name) else {
                return .error("The weather service gave an answer I couldn't read.")
            }
            return MCP.Reply(report)
        } catch {
            return .error("The weather service couldn't be reached: \(error.localizedDescription)")
        }
    }

    // MARK: Files and the screen

    nonisolated private static func find(_ q: String, byName: Bool) async -> MCP.Reply {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let r = await Shell.run("/usr/bin/mdfind", ["-onlyin", home] + (byName ? ["-name", q] : [q]))
        let hits = r.out.split(separator: "\n").map(String.init)
            .filter { !$0.contains("/Library/") && !$0.contains("/.") }
        if hits.isEmpty { return MCP.Reply("Nothing found for “\(q)”.") }
        let shown = hits.prefix(25).map { $0.hasPrefix(home) ? "~" + $0.dropFirst(home.count) : $0 }
        return MCP.Reply(shown.joined(separator: "\n") + (hits.count > 25 ? "\n(and \(hits.count - 25) more)" : ""))
    }

    nonisolated private static func screenshot() async -> MCP.Reply {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
            return .error("JARVIS needs Screen Recording permission to see the screen: System Settings, Privacy & Security, Screen & System Audio Recording, then turn on JARVIS.")
        }
        let path = NSTemporaryDirectory() + "jarvis-screen-\(UUID().uuidString).jpg"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let shot = await Shell.run("/usr/sbin/screencapture", ["-x", "-m", "-t", "jpg", path])
        guard shot.ok, FileManager.default.fileExists(atPath: path) else { return .error("Couldn't take a screenshot.") }
        _ = await Shell.run("/usr/bin/sips", ["-Z", "1600", "-s", "formatOptions", "70", path])
        guard let data = FileManager.default.contents(atPath: path) else { return .error("Couldn't read the screenshot.") }
        return MCP.Reply("The user's screen right now.", image: (data.base64EncodedString(), "image/jpeg"))
    }

    nonisolated private static func appleScriptProblem(_ err: String, app: String) -> String {
        if err.contains("-1743") || err.localizedCaseInsensitiveContains("not authorized") {
            return "JARVIS isn't allowed to control \(app): System Settings, Privacy & Security, Automation, JARVIS, then turn on \(app)."
        }
        if err.contains("-1728") || err.localizedCaseInsensitiveContains("can't get") {
            return "\(app) couldn't find that. (\(err.prefix(160)))"
        }
        return "\(app) said: \(err.prefix(200))"
    }
}

/// Hands reminders from EventKit's callback thread back to the caller.
private final class ReminderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [EKReminder] = []
    func set(_ v: [EKReminder]) { lock.withLock { value = v } }
    var items: [EKReminder] { lock.withLock { value } }
}

/// Runs a command away from the main thread.
enum Shell {
    struct Result: Sendable {
        let status: Int32
        let out: String
        let err: String
        var ok: Bool { status == 0 }
    }

    static func run(_ path: String, _ args: [String]) async -> Result {
        await withCheckedContinuation { (c: CheckedContinuation<Result, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    c.resume(returning: Result(status: -1, out: "", err: error.localizedDescription)); return
                }
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let o = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                let trim: (Data) -> String = { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
                c.resume(returning: Result(status: p.terminationStatus, out: trim(o), err: trim(errBox.data)))
            }
        }
    }

    static func osascript(_ script: String) async -> Result {
        await run("/usr/bin/osascript", ["-e", script])
    }

    private final class DataBox: @unchecked Sendable { var data = Data() }
}
#endif
