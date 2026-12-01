import AppKit
import Contacts
import EventKit
import Foundation
import JarvisCore
import SQLite3

/// Who asked for a tool: the voice (Gemini, which can hear the user's yes) or the brain (Claude,
/// which can't, so JARVIS asks the user himself before anything risky).
enum Caller { case voice, brain, local }

/// Carries out JARVIS's tools on this Mac.
final class ToolKit {
    let memory: Memory
    let timers: Timers
    let events = EKEventStore()
    let contacts = CNContactStore()
    /// Asks the user a yes/no question out loud; set by the conductor.
    var confirm: (String) async -> Bool = { _ in false }
    private var placeCache: [String: Weather.Place] = [:]

    init(memory: Memory, timers: Timers) {
        self.memory = memory
        self.timers = timers
    }

    /// Runs a tool and returns (text for the model, is it an error).
    func run(_ name: String, _ args: JSON, caller: Caller) async -> (String, Bool) {
        guard let spec = Tools.named(name) else { return ("There's no tool called \(name).", true) }
        if spec.risky {
            switch caller {
            case .voice:
                if args["confirmed"]?.bool != true {
                    return ("Not done yet: first read this back to the user and ask them to confirm, then call \(name) again with confirmed=true.", true)
                }
            case .brain, .local:
                let ok = await confirm(confirmation(for: name, args))
                if !ok { return ("The user said no, so it wasn't done.", true) }
            }
        }
        Log.info("tools", "\(name) \(args.text.prefix(200)) (from \(caller))")
        do {
            let text = try await perform(name, args)
            return (text, false)
        } catch {
            Log.warn("tools", "\(name) failed: \(error.localizedDescription)")
            return (error.localizedDescription, true)
        }
    }

    func confirmation(for name: String, _ a: JSON) -> String {
        switch name {
        case "messages_send": return "Shall I send \(a["to"]?.string ?? "them") this message: \(a["text"]?.string ?? "")?"
        case "whatsapp_send": return "Shall I send \(a["to"]?.string ?? "them") this on WhatsApp: \(a["text"]?.string ?? "")?"
        case "email_send": return "Shall I email \(a["to"]?.string ?? "them"), subject \(a["subject"]?.string ?? "none"): \(a["body"]?.string ?? "")?"
        case "email_reply": return "Shall I send this reply: \(a["body"]?.string ?? "")?"
        case "quit_app": return "Shall I quit \(a["name"]?.string ?? "that app")? Anything unsaved could be lost."
        default: return "Shall I go ahead with \(name.replacingOccurrences(of: "_", with: " "))?"
        }
    }

    struct Problem: LocalizedError {
        let text: String
        init(_ t: String) { text = t }
        var errorDescription: String? { text }
    }

    private func perform(_ name: String, _ a: JSON) async throws -> String {
        switch name {
        case "get_time":
            return "It is \(Clock.spoken(Date())) (\(TimeZone.current.identifier))."
        case "set_timer":
            guard let s = a["seconds"]?.int, s > 0 else { throw Problem("How long should the timer be?") }
            return timers.add(seconds: s, label: a["label"]?.string)
        case "set_alarm":
            guard let t = a["time"]?.string else { throw Problem("What time should the alarm be?") }
            return try timers.addAlarm(time: t, label: a["label"]?.string)
        case "list_timers":
            return timers.describe()
        case "cancel_timer":
            return timers.cancel(label: a["label"]?.string)
        case "get_weather":
            return try await weather(place: a["place"]?.string, when: a["when"]?.string ?? "now")
        case "get_news":
            return try await news(topic: a["topic"]?.string, count: a["count"]?.int ?? 5)
        case "calendar_events":
            return try await calendarEvents(day: a["day"]?.string, days: a["days"]?.int ?? 1)
        case "calendar_add":
            return try await calendarAdd(a)
        case "reminders_list":
            return try await remindersList(list: a["list"]?.string)
        case "reminders_add":
            return try await remindersAdd(a)
        case "reminders_done":
            return try await remindersDone(a["title"]?.string ?? "")
        case "messages_send":
            return try await sendMessage(to: a["to"]?.string ?? "", text: a["text"]?.string ?? "")
        case "messages_read":
            return try await readMessages(from: a["from"]?.string, count: a["count"]?.int ?? 5, unread: a["unread"]?.bool ?? false)
        case "whatsapp_read":
            let who = a["from"]?.string
            var fr: [String] = []
            if let who, !who.isEmpty { fr = await handleFragments(for: who) }
            return try WhatsApp().read(from: who, count: a["count"]?.int ?? 5, unread: a["unread"]?.bool ?? false, fragments: fr)
        case "whatsapp_send":
            let to = a["to"]?.string ?? "", text = a["text"]?.string ?? ""
            guard !text.isEmpty else { throw Problem("What should the message say?") }
            let (h, name) = try await handle(for: to)
            guard !h.contains("@") else { throw Problem("WhatsApp needs a phone number for \(name).") }
            return try await WhatsApp().send(phone: WhatsApp.international(h, region: Settings.shared.newsRegion), name: name, text: text)
        case "email_list":
            let q = a["query"]?.string
            let unread = a["unread"]?.bool ?? (q == nil || q!.isEmpty)
            let n = a["count"]?.int ?? 5
            switch Settings.shared.emailProvider {
            case "gmail": return Mail.describe(try await Gmail.shared.list(query: q, unread: unread, count: n), unreadOnly: unread)
            case "mailspring": return Mail.describe(try Mailspring().list(query: q, unread: unread, count: n), unreadOnly: unread)
            default: throw Problem(ToolKit.noEmail)
            }
        case "email_read":
            let id = a["id"]?.string ?? ""
            let (m, body): (Mail.Summary, String)
            switch Settings.shared.emailProvider {
            case "gmail": (m, body) = try await Gmail.shared.read(id: id)
            case "mailspring": (m, body) = try Mailspring().read(id: id)
            default: throw Problem(ToolKit.noEmail)
            }
            return "From \(m.from), \(m.date). Subject: \(m.subject).\n\n\(body.prefix(4000))"
        case "email_send":
            let to = try await emailAddress(a["to"]?.string ?? "")
            let subject = a["subject"]?.string ?? "", body = a["body"]?.string ?? ""
            switch Settings.shared.emailProvider {
            case "gmail": try await Gmail.shared.send(to: to, subject: subject, body: body); return "Sent to \(to)."
            case "mailspring": return try await Mailspring().compose(to: to, subject: subject, body: body)
            default: throw Problem(ToolKit.noEmail)
            }
        case "email_reply":
            let id = a["id"]?.string ?? "", body = a["body"]?.string ?? ""
            switch Settings.shared.emailProvider {
            case "gmail": return try await Gmail.shared.reply(id: id, body: body)
            case "mailspring":
                let (m, _) = try Mailspring().read(id: id)
                return try await Mailspring().compose(to: Mail.address(m.from), subject: Mail.replySubject(m.subject), body: body)
            default: throw Problem(ToolKit.noEmail)
            }
        case "briefing":
            return await briefing()
        case "home":
            let names = homeShortcuts()
            if names.isEmpty {
                return "There are no home shortcuts yet. In the Shortcuts app, make shortcuts with Home actions (like \"Lights Off\" or \"Good Night\") in a folder called \(Settings.shared.homeFolder)."
            }
            let request = a["request"]?.string ?? ""
            if a["list"]?.bool == true || request.isEmpty { return "Home shortcuts: " + names.joined(separator: ", ") + "." }
            guard let match = ShortcutMatch.best(request, among: names) else {
                return "None of your home shortcuts matches that. You have: " + names.joined(separator: ", ") + "."
            }
            return try shortcut(match, input: nil)
        case "read_screen":
            let r = try await ScreenReader.read(wholeScreen: a["whole_screen"]?.bool ?? false)
            let text = r.lines.joined(separator: "\n")
            return "\(r.app)\(r.title.isEmpty ? "" : " — \(r.title)"):\n\(text.prefix(5000))\n\n(Screenshot saved at \(r.imagePath); the brain can Read it to see the layout.)"
        case "read_document":
            if let p = a["path"]?.string, !p.isEmpty {
                return DocumentReader.describe(try DocumentReader.read(URL(fileURLWithPath: (p as NSString).expandingTildeInPath)))
            }
            switch DocumentReader.frontSource() {
            case .file(let url):
                return DocumentReader.describe(try DocumentReader.read(url))
            case .web(let address, let title):
                if address.lowercased().hasSuffix(".pdf"), let url = URL(string: address) {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    let local = AppInfo.support.appendingPathComponent("Brain/web-document.pdf")
                    try data.write(to: local)
                    return DocumentReader.describe(try DocumentReader.read(local))
                }
                return "The front window is a web page, “\(title)”: \(address). Fetch that address to read the whole page."
            case .none(let why):
                throw Problem(why)
            }
        case "ui_look":
            return try await MainActor.run { try UIControl.shared.look(app: a["app"]?.string) }
        case "ui_click":
            let e = try await MainActor.run { try UIControl.shared.find(a["target"]?.string ?? "") }
            if UIControl.isRisky(e.label) || UIControl.isRisky(e.value) {
                guard await confirm("Shall I press \(e.label.isEmpty ? e.value : e.label)?") else { return "The user said no, so I didn't press it." }
            }
            return await MainActor.run { UIControl.shared.click(e) }
        case "ui_type":
            return try await MainActor.run { try UIControl.shared.type(a["text"]?.string ?? "", into: a["target"]?.string) }
        case "ui_key":
            return try await MainActor.run { try UIControl.shared.key(a["keys"]?.string ?? "") }
        case "ui_menu":
            let path = a["path"]?.string ?? ""
            let last = path.split(separator: ">").last.map(String.init) ?? path
            var allow = false
            if UIControl.isRisky(last) {
                guard await confirm("Shall I choose \(last.trimmingCharacters(in: .whitespaces))?") else { return "The user said no." }
                allow = true
            }
            return try await MainActor.run { try UIControl.shared.menu(path, app: a["app"]?.string, allowRisky: allow) }
        case "music":
            return try music(a["action"]?.string ?? "", query: a["query"]?.string)
        case "volume":
            return try volume(level: a["level"]?.int, change: a["change"]?.string)
        case "open_app":
            return try openApp(a["name"]?.string ?? "")
        case "quit_app":
            return try quitApp(a["name"]?.string ?? "")
        case "open_url":
            return try openURL(a["url"]?.string ?? "")
        case "mac":
            return try macAction(a["action"]?.string ?? "")
        case "run_shortcut":
            return try shortcut(a["name"]?.string ?? "", input: a["input"]?.string)
        case "remember":
            return memory.remember(a["fact"]?.string ?? "")
        case "recall":
            let facts = memory.recall(a["about"]?.string)
            return facts.isEmpty ? "I don't have anything remembered about that." : facts.map(\.text).joined(separator: "\n")
        case "forget":
            let n = memory.forget(a["about"]?.string ?? "")
            return n == 0 ? "I didn't have anything matching that." : "Forgotten (\(n) item\(n == 1 ? "" : "s"))."
        default:
            throw Problem("\(name) is handled by the conversation, not here.")
        }
    }

    // MARK: the morning briefing

    /// Waits for `work` at most `seconds`, else gives nil (a slow service mustn't hold up the morning).
    static func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await work() }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    /// Timed events left today, soonest first (nil without calendar access).
    func today(now: Date = Date()) -> [(title: String, start: Date)]? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        return events.events(matching: events.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
            .map { ($0.title ?? "An event", $0.startDate) }
    }

    /// Gathers the day's essentials. Anything not set up or not allowed is simply left out.
    func briefing(now: Date = Date()) async -> String {
        var b = Briefing()
        b.date = now
        b.address = Settings.shared.address
        b.name = Settings.shared.userName
        b.place = Settings.shared.homeCity
        async let weather = ToolKit.within(6) { [self] in await self.weatherCompact() }
        async let news = ToolKit.within(6) { [self] in try? await self.newsHeadlines(count: 3) }
        async let email = ToolKit.within(6) { [self] in await self.unreadEmailCount() }
        b.weather = await weather
        b.headlines = await news ?? []
        b.unreadEmail = await email ?? 0
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            b.events = events.events(matching: events.predicateForEvents(withStart: now, end: end, calendars: nil))
                .sorted { $0.startDate < $1.startDate }
                .map { ($0.title ?? "an event", $0.isAllDay ? "all day" : Clock.time($0.startDate)) }
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            let pred = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
            let due: [EKReminder] = await withCheckedContinuation { c in events.fetchReminders(matching: pred) { c.resume(returning: $0 ?? []) } }
            b.reminders = due.compactMap(\.title)
        }
        b.unreadMessages = unreadCount(path: ProcessInfo.processInfo.environment["JARVIS_MESSAGES_DB"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path,
            sql: "SELECT COUNT(*) AS n FROM message WHERE is_from_me = 0 AND is_read = 0 AND associated_message_type = 0")
        b.unreadWhatsApp = unreadCount(path: WhatsApp.databasePath,
            sql: "SELECT SUM(ZUNREADCOUNT) AS n FROM ZWACHATSESSION WHERE ZSESSIONTYPE IN (0, 1)")
        return b.text()
    }

    private func unreadCount(path: String, sql: String) -> Int {
        guard let db = ReadOnlyDB(path: path), let r = try? db.rows(sql).first else { return 0 }
        return Int(r["n"] ?? "") ?? 0
    }

    func unreadEmailCount() async -> Int? {
        switch Settings.shared.emailProvider {
        case "gmail": return (try? await Gmail.shared.list(query: nil, unread: true, count: 20))?.count
        case "mailspring": return (try? Mailspring().list(query: nil, unread: true, count: 20))?.count
        default: return nil
        }
    }

    func newsHeadlines(count: Int) async throws -> [String] {
        let data = try await fetch(News.url(topic: nil, region: Settings.shared.newsRegion))
        return News.headlines(from: String(decoding: data, as: UTF8.self), count: count)
    }

    // MARK: weather and news

    private func fetch(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("JARVIS/\(AppInfo.version) (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw Problem("The service answered \(h.statusCode).") }
        return data
    }

    func weather(place: String?, when: String) async throws -> String {
        let name = (place?.isEmpty == false ? place! : Settings.shared.homeCity)
        let p: Weather.Place
        if let cached = placeCache[name.lowercased()] { p = cached } else {
            guard let found = Weather.place(from: try await fetch(Weather.geocodeURL(name))) else { throw Problem("I couldn't find a place called \(name).") }
            placeCache[name.lowercased()] = found
            p = found
        }
        let data = try await fetch(Weather.forecastURL(lat: p.lat, lon: p.lon))
        guard let report = Weather.report(from: data, place: p.name, when: when) else { throw Problem("The weather service sent something I couldn't read.") }
        return report
    }

    /// The HUD's weather panel: the home city's weather now.
    func weatherCompact() async -> Weather.Compact? {
        let name = Settings.shared.homeCity
        do {
            let p: Weather.Place
            if let cached = placeCache[name.lowercased()] { p = cached } else {
                guard let found = Weather.place(from: try await fetch(Weather.geocodeURL(name))) else { return nil }
                placeCache[name.lowercased()] = found
                p = found
            }
            return Weather.compact(from: try await fetch(Weather.forecastURL(lat: p.lat, lon: p.lon)))
        } catch {
            return nil
        }
    }

    func news(topic: String?, count: Int) async throws -> String {
        let data = try await fetch(News.url(topic: topic, region: Settings.shared.newsRegion))
        let items = News.headlines(from: String(decoding: data, as: UTF8.self), count: max(1, min(count, 10)))
        if items.isEmpty { return "I couldn't find any headlines\(topic.map { " about \($0)" } ?? "")." }
        return "Headlines\(topic.map { " about \($0)" } ?? ""):\n" + items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    // MARK: calendar and reminders

    func calendarAccess() async throws {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return }
        let ok = (try? await events.requestFullAccessToEvents()) ?? false
        if !ok { throw Problem("I don't have access to your calendars. Allow it in System Settings › Privacy & Security › Calendars.") }
    }

    func remindersAccess() async throws {
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { return }
        let ok = (try? await events.requestFullAccessToReminders()) ?? false
        if !ok { throw Problem("I don't have access to your reminders. Allow it in System Settings › Privacy & Security › Reminders.") }
    }

    static func dayStart(_ word: String?) -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let w = word?.lowercased().trimmingCharacters(in: .whitespaces), !w.isEmpty, w != "today" else { return today }
        if w == "tomorrow" { return cal.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400) }
        if w == "yesterday" { return cal.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86400) }
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        if let i = names.firstIndex(where: { w.hasSuffix($0) }) {
            let now = cal.component(.weekday, from: today) - 1
            var delta = (i - now + 7) % 7
            if delta == 0 && w.hasPrefix("next") { delta = 7 }
            return cal.date(byAdding: .day, value: delta, to: today) ?? today.addingTimeInterval(Double(delta) * 86400)
        }
        if let d = Clock.parseLocal(w) { return cal.startOfDay(for: d) }
        return today
    }

    func calendarEvents(day: String?, days: Int) async throws -> String {
        try await calendarAccess()
        let start = ToolKit.dayStart(day)
        let end = Calendar.current.date(byAdding: .day, value: max(1, min(days, 31)), to: start) ?? start.addingTimeInterval(Double(max(1, min(days, 31))) * 86400)
        let pred = events.predicateForEvents(withStart: start, end: end, calendars: nil)
        let list = events.events(matching: pred).sorted { $0.startDate < $1.startDate }
        let label = days > 1 ? "from \(Clock.day(start)) for \(days) days" : Clock.day(start)
        if list.isEmpty { return "Nothing in the calendar \(label)." }
        let lines = list.prefix(30).map { e -> String in
            let when = e.isAllDay ? "all day" : "\(Clock.time(e.startDate))–\(Clock.time(e.endDate))"
            let dayPrefix = days > 1 ? "\(Clock.day(e.startDate)) " : ""
            var s = "\(dayPrefix)\(when): \(e.title ?? "Untitled")"
            if let loc = e.location, !loc.isEmpty { s += " at \(loc)" }
            return s
        }
        return "Calendar \(label):\n" + lines.joined(separator: "\n")
    }

    func calendarAdd(_ a: JSON) async throws -> String {
        try await calendarAccess()
        guard let title = a["title"]?.string, let startText = a["start"]?.string, let start = Clock.parseLocal(startText) else {
            throw Problem("I need a title and a start time for the event.")
        }
        let e = EKEvent(eventStore: events)
        e.title = title
        e.startDate = start
        e.endDate = start.addingTimeInterval(TimeInterval((a["minutes"]?.int ?? 60) * 60))
        if let loc = a["location"]?.string { e.location = loc }
        guard let cal = events.defaultCalendarForNewEvents else { throw Problem("There's no default calendar to add to.") }
        e.calendar = cal
        try events.save(e, span: .thisEvent)
        return "Added \"\(title)\" on \(Clock.day(start)) at \(Clock.time(start)) to \(cal.title)."
    }

    private func reminders(in list: String?, completed: Bool = false) async throws -> [EKReminder] {
        try await remindersAccess()
        var cals = events.calendars(for: .reminder)
        if let list, !list.isEmpty {
            let match = cals.filter { $0.title.lowercased().contains(list.lowercased()) }
            if !match.isEmpty { cals = match }
        }
        let pred = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: cals)
        return await withCheckedContinuation { c in
            events.fetchReminders(matching: pred) { r in c.resume(returning: r ?? []) }
        }
    }

    func remindersList(list: String?) async throws -> String {
        let items = try await reminders(in: list)
        if items.isEmpty { return "No open reminders\(list.map { " in \($0)" } ?? "")." }
        let lines = items.prefix(30).map { r -> String in
            var s = r.title ?? "Untitled"
            if let d = r.dueDateComponents?.date ?? r.dueDateComponents.flatMap({ Calendar.current.date(from: $0) }) {
                s += " (due \(Clock.day(d)) \(Clock.time(d)))"
            }
            return s
        }
        return "Reminders:\n" + lines.joined(separator: "\n")
    }

    func remindersAdd(_ a: JSON) async throws -> String {
        try await remindersAccess()
        guard let title = a["title"]?.string, !title.isEmpty else { throw Problem("What should the reminder say?") }
        let r = EKReminder(eventStore: events)
        r.title = title
        var cal = events.defaultCalendarForNewReminders()
        if let list = a["list"]?.string, let m = events.calendars(for: .reminder).first(where: { $0.title.lowercased() == list.lowercased() }) { cal = m }
        guard let cal else { throw Problem("There's no reminders list to add to.") }
        r.calendar = cal
        var when = ""
        if let dueText = a["due"]?.string, let due = Clock.parseLocal(dueText) {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
            when = " for \(Clock.day(due)) at \(Clock.time(due))"
        }
        try events.save(r, commit: true)
        return "Reminder added\(when): \(title)."
    }

    func remindersDone(_ title: String) async throws -> String {
        let items = try await reminders(in: nil)
        guard let r = items.first(where: { ($0.title ?? "").lowercased().contains(title.lowercased()) }) else {
            throw Problem("I couldn't find an open reminder matching \"\(title)\".")
        }
        r.isCompleted = true
        try events.save(r, commit: true)
        return "Marked done: \(r.title ?? title)."
    }

    // MARK: messages

    func contactsAccess() async -> Bool {
        if CNContactStore.authorizationStatus(for: .contacts) == .authorized { return true }
        return (try? await contacts.requestAccess(for: .contacts)) ?? false
    }

    /// A phone number or email for a name ("Mum", "Priya Sharma"); numbers and emails pass straight through.
    func handle(for who: String) async throws -> (handle: String, name: String) {
        let w = who.trimmingCharacters(in: .whitespaces)
        if w.contains("@") || w.filter(\.isNumber).count >= 7 { return (w, w) }
        guard await contactsAccess() else { throw Problem("I need access to Contacts to find \(w). Allow it in System Settings › Privacy & Security › Contacts.") }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        let found = (try? contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: w), keysToFetch: keys)) ?? []
        guard let c = found.first else { throw Problem("I couldn't find \(w) in your contacts.") }
        let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let mobile = c.phoneNumbers.first { ($0.label ?? "").lowercased().contains("mobile") || ($0.label ?? "").lowercased().contains("iphone") } ?? c.phoneNumbers.first
        if let n = mobile?.value.stringValue { return (n, name) }
        if let e = c.emailAddresses.first?.value as String? { return (e, name) }
        throw Problem("\(name) has no phone number or email in Contacts.")
    }

    func sendMessage(to who: String, text: String) async throws -> String {
        guard !text.isEmpty else { throw Problem("What should the message say?") }
        let (h, name) = try await handle(for: who)
        for service in ["iMessage", "SMS", "RCS"] {
            let script = """
            tell application "Messages"
                set s to 1st account whose service type = \(service)
                send \(text.appleScriptQuoted) to participant \(h.appleScriptQuoted) of s
            end tell
            """
            let r = appleScript(script, timeout: 20)
            if r.ok { return "Sent to \(name)." }
            if r.err.contains("-1743") || r.err.lowercased().contains("not authori") {
                throw Problem("macOS hasn't let me control Messages. Allow JARVIS under System Settings › Privacy & Security › Automation.")
            }
        }
        throw Problem("Messages couldn't send that to \(name).")
    }

    /// Every number and email a contact has, as fragments to match message handles against
    /// (the last nine digits of a phone number, so +91 98… and 098… both match).
    func handleFragments(for who: String) async -> [String] {
        let w = who.trimmingCharacters(in: .whitespaces)
        if w.contains("@") { return [w.lowercased()] }
        if w.filter(\.isNumber).count >= 7 { return [String(w.filter(\.isNumber).suffix(9))] }
        // reading only: use Contacts if already allowed, never stop to ask (a name still matches chat names)
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [] }
        let keys = [CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        let found = (try? contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: w), keysToFetch: keys)) ?? []
        var out: [String] = []
        for c in found.prefix(3) {
            out += c.phoneNumbers.map { String($0.value.stringValue.filter(\.isNumber).suffix(9)) }.filter { $0.count >= 7 }
            out += c.emailAddresses.map { ($0.value as String).lowercased() }
        }
        return Array(Set(out))
    }

    static let noEmail = "Email isn't set up yet. Choose Gmail or Mailspring under Settings › Messages."

    /// An email address for a name ("Priya") or an address as given.
    func emailAddress(_ who: String) async throws -> String {
        let w = who.trimmingCharacters(in: .whitespaces)
        if w.contains("@") { return w }
        guard await contactsAccess() else { throw Problem("I need access to Contacts to find \(w)'s email address.") }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        let found = (try? contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: w), keysToFetch: keys)) ?? []
        guard let e = found.lazy.compactMap({ $0.emailAddresses.first?.value as String? }).first else {
            throw Problem("I couldn't find an email address for \(w) in your contacts.")
        }
        return e
    }

    func readMessages(from who: String?, count: Int, unread: Bool = false) async throws -> String {
        let noAccess = "I can't read your messages without Full Disk Access. Turn it on for JARVIS in System Settings › Privacy & Security › Full Disk Access."
        let path = ProcessInfo.processInfo.environment["JARVIS_MESSAGES_DB"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); throw Problem(noAccess) }
        defer { sqlite3_close(db) }
        var binds: [String] = []
        var conditions = ["m.is_from_me = 0", "m.associated_message_type = 0"]
        if unread { conditions.append("m.is_read = 0") }
        if let who, !who.isEmpty {
            let frags = await handleFragments(for: who)
            var any = frags.map { _ in "h.id LIKE ?" }
            binds += frags.map { "%\($0)%" }
            any.append("c.display_name LIKE ?")                    // a group chat by its name
            binds.append("%\(who)%")
            conditions.append("(" + any.joined(separator: " OR ") + ")")
        }
        let sql = """
        SELECT m.text, m.attributedBody, h.id, m.date, c.display_name FROM message m
        LEFT JOIN handle h ON m.handle_id = h.ROWID
        LEFT JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
        LEFT JOIN chat c ON c.ROWID = cmj.chat_id
        WHERE \(conditions.joined(separator: " AND ")) ORDER BY m.date DESC LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Problem(noAccess) }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var idx: Int32 = 1
        for b in binds { sqlite3_bind_text(stmt, idx, b, -1, transient); idx += 1 }
        sqlite3_bind_int(stmt, idx, Int32(max(1, min(count, 20))))
        var lines: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var text = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            if text.isEmpty, let blob = sqlite3_column_blob(stmt, 1) {
                text = ToolKit.textFromAttributedBody(Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 1)))) ?? ""
            }
            if text.isEmpty { continue }
            let sender = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "unknown"
            let raw = sqlite3_column_int64(stmt, 3)
            let date = Date(timeIntervalSinceReferenceDate: raw > 10_000_000_000 ? Double(raw) / 1e9 : Double(raw))
            let group = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
            let name = contactName(sender) ?? sender
            lines.append("\(Clock.day(date)) \(Clock.time(date)) from \(name)\(group.isEmpty ? "" : " in \(group)"): \(text)")
        }
        if lines.isEmpty { return "No \(unread ? "unread " : "")messages\(who.map { " from \($0)" } ?? "")." }
        return lines.joined(separator: "\n")
    }

    /// Newer macOS keeps message text inside a serialised attributed string.
    static func textFromAttributedBody(_ d: Data) -> String? {
        let bytes = [UInt8](d)
        guard let r = d.range(of: Data("NSString".utf8)) else { return nil }
        var i = r.upperBound + 5
        guard i < bytes.count else { return nil }
        var len = Int(bytes[i])
        i += 1
        if len == 0x81, i + 1 < bytes.count { len = Int(bytes[i]) | Int(bytes[i + 1]) << 8; i += 2 }
        else if len == 0x82, i + 3 < bytes.count { len = Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16; i += 3 }
        guard len > 0, i + len <= bytes.count else { return nil }
        return String(bytes: bytes[i..<(i + len)], encoding: .utf8)
    }

    private func contactName(_ handle: String) -> String? {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return nil }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey] as [CNKeyDescriptor]
        let pred: NSPredicate = handle.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: handle)
            : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
        guard let c = (try? contacts.unifiedContacts(matching: pred, keysToFetch: keys))?.first else { return nil }
        let n = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? nil : n
    }

    // MARK: music and volume

    private var spotifyPlaying: Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first != nil else { return false }
        return appleScript("tell application \"Spotify\" to return player state as string", timeout: 4).out == "playing"
    }

    func music(_ action: String, query: String?) throws -> String {
        if spotifyPlaying, ["pause", "next", "previous", "now_playing", "play"].contains(action) {
            let cmd: String
            switch action {
            case "pause": cmd = "pause"
            case "next": cmd = "next track"
            case "previous": cmd = "previous track"
            case "play": cmd = "play"
            default: cmd = "return (name of current track) & \" by \" & (artist of current track)"
            }
            let r = appleScript("tell application \"Spotify\" to \(cmd)")
            guard r.ok else { throw Problem("Spotify didn't respond.") }
            return action == "now_playing" ? "Playing \(r.out) on Spotify." : "Done."
        }
        let script: String
        switch action {
        case "play": script = "tell application \"Music\" to play"
        case "pause": script = "tell application \"Music\" to pause"
        case "next": script = "tell application \"Music\" to next track"
        case "previous": script = "tell application \"Music\" to previous track"
        case "shuffle_on": script = "tell application \"Music\" to set shuffle enabled to true"
        case "shuffle_off": script = "tell application \"Music\" to set shuffle enabled to false"
        case "now_playing":
            script = """
            tell application "Music"
                if player state is playing then
                    return (name of current track) & " by " & (artist of current track)
                else
                    return "nothing"
                end if
            end tell
            """
        case "play_query":
            guard let q = query, !q.isEmpty else { throw Problem("What should I play?") }
            script = """
            tell application "Music"
                if exists (playlist \(q.appleScriptQuoted)) then
                    play playlist \(q.appleScriptQuoted)
                else
                    set found to (search playlist "Library" for \(q.appleScriptQuoted))
                    if found is {} then return "none"
                    play item 1 of found
                end if
                delay 0.5
                return (name of current track) & " by " & (artist of current track)
            end tell
            """
        default: throw Problem("I don't know the music action \(action).")
        }
        let r = appleScript(script, timeout: 20)
        if !r.ok {
            if r.err.contains("-1743") { throw Problem("macOS hasn't let me control Music. Allow JARVIS under System Settings › Privacy & Security › Automation.") }
            throw Problem("Music didn't respond: \(r.err.prefix(120))")
        }
        switch action {
        case "now_playing": return r.out == "nothing" ? "Nothing is playing." : "Playing \(r.out)."
        case "play_query":
            if r.out == "none" {
                if let q = query, let url = URL(string: "music://music.apple.com/search?term=\(q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") {
                    NSWorkspace.shared.open(url)
                }
                return "\(query ?? "That") isn't in your library; I've opened the search in Music."
            }
            return "Playing \(r.out)."
        default: return "Done."
        }
    }

    func volume(level: Int?, change: String?) throws -> String {
        if let level {
            appleScript("set volume output volume \(max(0, min(100, level)))")
            return "Volume set to \(max(0, min(100, level)))%."
        }
        switch change {
        case "mute": appleScript("set volume with output muted"); return "Muted."
        case "unmute": appleScript("set volume without output muted"); return "Unmuted."
        case "up", "down":
            let cur = Int(appleScript("output volume of (get volume settings)").out) ?? 50
            let new = max(0, min(100, cur + (change == "up" ? 12 : -12)))
            appleScript("set volume output volume \(new)")
            return "Volume \(new)%."
        default:
            let cur = appleScript("output volume of (get volume settings)").out
            return "The volume is \(cur)%."
        }
    }

    // MARK: apps, web and the Mac

    func openApp(_ name: String) throws -> String {
        guard !name.isEmpty else { throw Problem("Which app?") }
        let r = shell("/usr/bin/open", ["-a", name])
        if r.status != 0 { throw Problem("I couldn't find an app called \(name).") }
        return "Opened \(name)."
    }

    func quitApp(_ name: String) throws -> String {
        let n = name.lowercased()
        let apps = NSWorkspace.shared.runningApplications.filter { ($0.localizedName ?? "").lowercased() == n }
        let target = apps.isEmpty ? NSWorkspace.shared.runningApplications.filter { ($0.localizedName ?? "").lowercased().contains(n) && $0.activationPolicy == .regular } : apps
        guard let app = target.first else { throw Problem("\(name) isn't running.") }
        app.terminate()
        return "Quit \(app.localizedName ?? name)."
    }

    func openURL(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        var url: URL?
        if t.hasPrefix("http://") || t.hasPrefix("https://") { url = URL(string: t) }
        else if !t.contains(" "), t.contains("."), let u = URL(string: "https://" + t) { url = u }
        else { url = URL(string: "https://www.google.com/search?q=" + (t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) }
        guard let url, NSWorkspace.shared.open(url) else { throw Problem("I couldn't open that.") }
        return "Opened \(url.host ?? t)."
    }

    func macAction(_ action: String) throws -> String {
        switch action {
        case "lock":
            let r = appleScript("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
            if !r.ok { shell("/usr/bin/pmset", ["displaysleepnow"]) }
            return "Locked."
        case "sleep_display":
            shell("/usr/bin/pmset", ["displaysleepnow"])
            return "Display off."
        case "dark_mode_on", "dark_mode_off":
            let on = action == "dark_mode_on"
            let r = appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)")
            if !r.ok { throw Problem("macOS didn't let me change the appearance. Allow JARVIS to control System Events under Privacy & Security › Automation.") }
            return on ? "Dark mode on." : "Dark mode off."
        case "screenshot":
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Screenshot \(f.string(from: Date())).png").path
            let r = shell("/usr/sbin/screencapture", ["-x", path])
            if r.status != 0 { throw Problem("The screenshot didn't work; JARVIS may need Screen Recording permission.") }
            return "Screenshot saved to your Desktop."
        case "battery":
            return battery()
        case "status":
            var parts = [battery()]
            let up = ProcessInfo.processInfo.systemUptime
            parts.append("Up for \(Int(up / 86400)) days \(Int(up.truncatingRemainder(dividingBy: 86400) / 3600)) hours.")
            if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
               let free = v.volumeAvailableCapacityForImportantUsage {
                parts.append("\(free / 1_000_000_000) GB free on the disk.")
            }
            let mem = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
            parts.append("\(mem) GB of memory, macOS \(ProcessInfo.processInfo.operatingSystemVersionString).")
            return parts.joined(separator: " ")
        default:
            throw Problem("I don't know the Mac action \(action).")
        }
    }

    func battery() -> String {
        let out = shell("/usr/bin/pmset", ["-g", "batt"]).out
        guard let line = out.split(separator: "\n").first(where: { $0.contains("%") }) else { return "This Mac runs on mains power." }
        let fields = line.split(separator: "\t").last.map(String.init) ?? String(line)
        let bits = fields.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        let pct = bits.first ?? ""
        let state = bits.count > 1 ? bits[1] : ""
        return "Battery \(pct), \(state)."
    }

    private var homeCache: (names: [String], at: Date) = ([], .distantPast)

    /// The shortcuts in the Home folder (or all of them if that folder doesn't exist).
    func homeShortcuts() -> [String] {
        if Date().timeIntervalSince(homeCache.at) < 60 { return homeCache.names }
        let folder = shell("/usr/bin/shortcuts", ["list", "--folder-name", Settings.shared.homeFolder], timeout: 15)
        var names = folder.status == 0 ? folder.out.split(separator: "\n").map(String.init) : []
        if names.isEmpty { names = shell("/usr/bin/shortcuts", ["list"], timeout: 15).out.split(separator: "\n").map(String.init) }
        names = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        homeCache = (names, Date())
        return names
    }

    func shortcut(_ name: String, input: String?) throws -> String {
        guard !name.isEmpty else { throw Problem("Which shortcut?") }
        let tmp = FileManager.default.temporaryDirectory
        let outURL = tmp.appendingPathComponent("jarvis-shortcut-\(UUID().uuidString).txt")
        var args = ["run", name, "--output-path", outURL.path]
        if let input, !input.isEmpty {
            let inURL = tmp.appendingPathComponent("jarvis-shortcut-in-\(UUID().uuidString).txt")
            try? input.write(to: inURL, atomically: true, encoding: .utf8)
            args += ["--input-path", inURL.path]
        }
        let r = shell("/usr/bin/shortcuts", args, timeout: 60)
        defer { try? FileManager.default.removeItem(at: outURL) }
        if r.status != 0 { throw Problem("The shortcut \(name) didn't run: \(r.err.prefix(120))") }
        let out = (try? String(contentsOf: outURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.isEmpty ? "Ran \(name)." : "Ran \(name): \(out.prefix(600))"
    }
}
