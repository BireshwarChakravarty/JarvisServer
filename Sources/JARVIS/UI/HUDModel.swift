import Combine
import EventKit
import Foundation
import JarvisCore

/// Everything the HUD shows, kept up to date from the conductor and the Mac.
final class HUDModel: ObservableObject {
    struct NextEvent: Equatable { let title: String; let start: Date }
    struct TimerLine: Identifiable, Equatable { let id: UUID; let label: String; let fireAt: Date; let isAlarm: Bool }

    @Published var theme: Theme = Theme.named(Settings.shared.theme)
    @Published var phase: CorePhase = .idle
    @Published var state = "Starting"
    @Published var heard = ""
    @Published var said = ""
    @Published var problem: String?
    @Published var now = Date()
    @Published var weather: Weather.Compact?
    @Published var place = Settings.shared.homeCity
    @Published var nextEvent: NextEvent?
    @Published var calendarAllowed = true
    @Published var timers: [TimerLine] = []
    @Published var stats = SystemStats.Reading()
    @Published var bootLines: [String] = []
    @Published var booting = false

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
    private var lastEvent = Date.distantPast
    private let store = EKEventStore()

    /// A window showing the HUD appeared / went away: tick only while someone is looking.
    func attach() {
        guard still == nil else { return }          // a snapshot keeps its sample content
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
        timers = timerSource?() ?? []
        if now.timeIntervalSince(lastWeather) > 1800 {
            lastWeather = now
            Task { [weak self] in
                let w = await self?.weatherSource?()
                await MainActor.run { if let w { self?.weather = w }; self?.place = Settings.shared.homeCity }
            }
        }
        if now.timeIntervalSince(lastEvent) > 60 {
            lastEvent = now
            refreshEvent()
        }
    }

    private func refreshEvent() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { calendarAllowed = false; nextEvent = nil; return }
        calendarAllowed = true
        let end = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: now))!
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
        nextEvent = events.first.map { NextEvent(title: $0.title ?? "Untitled", start: $0.startDate) }
    }

    func setTheme(_ t: Theme) {
        theme = t
        Settings.shared.theme = t.id
    }
}

extension HUDModel {
    /// Sample content for snapshots and previews.
    static func sample(theme: Theme, phase: CorePhase) -> HUDModel {
        let m = HUDModel()
        m.theme = theme
        m.phase = phase
        let cal = Calendar.current
        let at = cal.date(bySettingHour: 18, minute: 42, second: 7, of: Date())!
        m.now = at
        m.still = at
        m.state = ["Listening for “Jarvis”", "Listening", "Thinking", "Speaking"][[CorePhase.idle, .listening, .thinking, .speaking].firstIndex(of: phase) ?? 0]
        m.heard = "What's on my calendar tomorrow, and will it rain?"
        m.said = phase == .speaking ? "Two meetings tomorrow, sir: the design review at 10:00 and lunch with Ravi at 13:00. Light rain is likely after four, so I'd take the umbrella." : ""
        m.weather = Weather.Compact(temperature: 24, summary: "partly cloudy", high: 28, low: 20, rainChance: 30, isDay: false)
        m.place = "Kolkata"
        m.nextEvent = NextEvent(title: "Design review", start: cal.date(byAdding: .hour, value: 15, to: at)!)
        m.timers = [TimerLine(id: UUID(), label: "pasta", fireAt: at.addingTimeInterval(372), isAlarm: false),
                    TimerLine(id: UUID(), label: "alarm", fireAt: cal.date(byAdding: .hour, value: 12, to: at)!, isAlarm: true)]
        m.stats = SystemStats.Reading(cpu: 0.23, memoryUsed: 9.4e9, memoryTotal: 16e9, battery: nil, charging: false, downPerSecond: 1.84e6, upPerSecond: 2.1e5)
        m.levels = { (0.45, 0.6) }
        return m
    }
}
