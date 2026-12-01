import Combine
import EventKit
import Foundation
import JarvisCore

/// Everything JARVIS's window shows, kept up to date from the conductor and the Mac.
final class HUDModel: ObservableObject {
    struct Event: Identifiable, Equatable { let id: String; let title: String; let start: Date; let end: Date }
    struct TimerLine: Identifiable, Equatable { let id: UUID; let label: String; let fireAt: Date; let isAlarm: Bool }

    @Published var theme: Theme = Theme.named(Settings.shared.theme)
    @Published var phase: CorePhase = .idle
    @Published var state = "Starting"
    @Published var heard = ""
    @Published var said = ""
    @Published var problem: String?
    /// A yes/no question he's waiting on (shown with Deny and Authorize).
    @Published var question: String?
    @Published var now = Date()
    @Published var weather: Weather.Compact?
    @Published var place = Settings.shared.homeCity
    /// Today's timed events still to come (or happening now), soonest first.
    @Published var agenda: [Event] = []
    @Published var calendarAllowed = true
    @Published var timers: [TimerLine] = []
    @Published var stats = SystemStats.Reading()

    /// (microphone, voice) loudness, read by the core every frame.
    var levels: () -> (Float, Float) = { (0, 0) }
    /// For snapshots: draw this exact moment instead of animating.
    var still: Date?

    var weatherSource: (() async -> Weather.Compact?)?
    var timerSource: (() -> [TimerLine])?

    private let system = SystemStats()
    private var ticker: Timer?
    private var viewers = 0
    private var lastWeather = Date.distantPast
    private var lastEvents = Date.distantPast
    private let store = EKEventStore()

    var meetings: [CoreView.Meeting] { agenda.map { CoreView.Meeting(start: $0.start, end: $0.end) } }

    /// A window showing this appeared / went away: tick only while someone is looking.
    func attach() {
        guard still == nil else { return }
        viewers += 1
        guard ticker == nil else { return }
        tick()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    func detach() {
        guard still == nil else { return }
        viewers = max(0, viewers - 1)
        if viewers == 0 { ticker?.invalidate(); ticker = nil }
    }

    private func tick() {
        now = Date()
        stats = system.read()
        let t = timerSource?() ?? []
        if t != timers { timers = t }
        if now.timeIntervalSince(lastWeather) > 1800 {
            lastWeather = now
            Task { [weak self] in
                let w = await self?.weatherSource?()
                await MainActor.run { if let w { self?.weather = w }; self?.place = Settings.shared.homeCity }
            }
        }
        if now.timeIntervalSince(lastEvents) > 60 {
            lastEvents = now
            refreshEvents()
        }
    }

    func refreshEvents() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { calendarAllowed = false; agenda = []; return }
        calendarAllowed = true
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
        agenda = events.prefix(5).map { Event(id: $0.eventIdentifier ?? UUID().uuidString, title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate) }
    }

    func setTheme(_ t: Theme) {
        theme = t
        Settings.shared.theme = t.id
    }
}

extension HUDModel {
    /// Sample content for snapshots.
    static func sample(theme: Theme, phase: CorePhase) -> HUDModel {
        let m = HUDModel()
        m.theme = theme
        m.phase = phase
        let cal = Calendar.current
        let at = cal.date(bySettingHour: 18, minute: 42, second: 7, of: Date()) ?? Date()
        m.now = at
        m.still = at
        m.state = ["Listening for “Jarvis”", "Listening", "Thinking", "Speaking"][[CorePhase.idle, .listening, .thinking, .speaking].firstIndex(of: phase) ?? 0]
        m.heard = phase == .idle ? "" : "What's on my calendar tomorrow, and will it rain?"
        m.said = phase == .speaking ? "Two meetings tomorrow, sir: the design review at 10:00 and lunch with Ravi at 13:00. Light rain after four, so take the umbrella." : ""
        m.weather = Weather.Compact(temperature: 24, summary: "Partly cloudy", high: 28, low: 20, rainChance: 30, isDay: false)
        m.place = "Kolkata"
        m.agenda = [Event(id: "a", title: "Call with Priya", start: at.addingTimeInterval(1800), end: at.addingTimeInterval(3600)),
                    Event(id: "b", title: "Dinner with family", start: at.addingTimeInterval(2.3 * 3600), end: at.addingTimeInterval(3.8 * 3600))]
        m.timers = [TimerLine(id: UUID(), label: "Pasta", fireAt: at.addingTimeInterval(372), isAlarm: false)]
        m.stats = SystemStats.Reading(cpu: 0.23, memoryUsed: 9.4e9, memoryTotal: 16e9, battery: nil, charging: false, downPerSecond: 1.84e6, upPerSecond: 2.1e5)
        m.levels = { (0.45, 0.6) }
        return m
    }
}
