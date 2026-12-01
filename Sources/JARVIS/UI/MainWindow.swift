import AppKit
import JarvisCore
import SwiftUI

/// What the window can ask JARVIS to do.
struct MainActions {
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var send: (String) -> Void = { _ in }
    var answer: (Bool) -> Void = { _ in }
    var settings: () -> Void = {}
}

/// The window's own state (not JARVIS's): what's typed, whether history is open.
final class MainUI: ObservableObject {
    @Published var typed = ""
    @Published var historyOpen = false
    @Published var historyQuery = ""
    @Published var focusAsk = 0              // bumped to put the cursor in the ask field
    @Published var shown = false             // the entrance has played
}

/// JARVIS's window: one place for everything, like JARVIS 2. Closing it only hides it; he keeps
/// listening, and the Dock icon or the menu bar brings him back.
final class MainWindow: NSObject, NSWindowDelegate {
    let hud: HUDModel
    let ui = MainUI()
    let history: History
    var actions = MainActions()
    /// The first-run setup, shown over the window while it's needed.
    var setup: OnboardingModel?
    private var window: NSWindow?

    init(hud: HUDModel, history: History) {
        self.hud = hud
        self.history = history
    }

    /// The window itself (for the showcase's photographs).
    var nsWindow: NSWindow? { window }

    var visible: Bool { (window?.isVisible ?? false) && !(window?.isMiniaturized ?? false) }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "JARVIS"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = .black
            w.contentMinSize = NSSize(width: 900, height: 620)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setFrameAutosaveName("JARVIS main window")
            w.contentView = NSHostingView(rootView: MainView(hud: hud, ui: ui, history: history, actions: { [weak self] in self?.actions ?? MainActions() },
                                                             setup: setup))
            if !w.setFrameUsingName("JARVIS main window") { w.center() }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }
    func toggle() { visible ? hide() : show() }

    /// Opens the window with the cursor in the ask field.
    func ask() {
        show()
        ui.focusAsk += 1
    }

    /// Closing hides: JARVIS keeps listening.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}

// MARK: - the view

struct MainView: View {
    @ObservedObject var hud: HUDModel
    @ObservedObject var ui: MainUI
    let history: History
    let actions: () -> MainActions
    var setup: OnboardingModel?
    @FocusState var askFocused: Bool

    private var settled: Bool { ui.shown || hud.still != nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        let t = hud.theme
        GeometryReader { geo in
            // one calm column in the middle (core, what was said, the command bar) with the
            // time, day and vitals beside the core; sized from the window so nothing falls off
            let core = max(160, min(geo.size.width * 0.42, geo.size.height - 330, 440))
            let side = max(180, min(320, (geo.size.width - core) / 2 - 64))
            ZStack {
                AmbientLight(theme: t, phase: hud.phase)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        clock(t)
                        today(t).padding(.top, 34)
                    }
                    .frame(width: side, alignment: .leading)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        weather(t)
                        vitals(t).padding(.top, 34)
                    }
                    .frame(width: side, alignment: .trailing)
                }
                .padding(.horizontal, 44).padding(.top, 38)
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(settled ? 1 : 0).offset(y: settled ? 0 : -8)
                .animation(.easeOut(duration: 0.7).delay(0.35), value: settled)

                VStack(spacing: 0) {
                    CoreView(theme: t, phase: hud.phase, levels: hud.levels, still: hud.still, meetings: hud.meetings)
                        .frame(width: core, height: core)
                        .scaleEffect(settled ? 1 : 0.7).opacity(settled ? 1 : 0)
                        .animation(.spring(response: 0.9, dampingFraction: 0.8), value: settled)
                        .padding(.top, 30)
                    status(t).padding(.top, 6)
                    // a waiting question takes this place; what was said steps aside for it
                    dialogue(t).padding(.top, 12)
                        .opacity(hud.question == nil ? 1 : 0)
                    Spacer(minLength: 0)
                    commandBar(t).padding(.bottom, 22)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let q = hud.question { confirm(t, q).transition(.opacity.combined(with: .scale(scale: 0.97))) }
                if ui.historyOpen {
                    // the rest steps back; a click outside closes it
                    Color.black.opacity(0.45).ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { ui.historyOpen = false }
                        .transition(.opacity)
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        HistoryDrawer(history: history, theme: t, query: $ui.historyQuery, still: hud.still) { ui.historyOpen = false }
                            .frame(width: 400)
                    }
                    .transition(.move(edge: .trailing))
                }
                if let setup { SetupLayer(m: setup) }
            }
            .animation(.easeOut(duration: 0.25), value: hud.question)
            .animation(.spring(response: 0.4, dampingFraction: 0.9), value: ui.historyOpen)
        }
        .background(t.ink)
        .preferredColorScheme(.dark)
        .onAppear { hud.attach(); ui.shown = true }
        .onDisappear { hud.detach(); ui.shown = false }
        .onChange(of: ui.focusAsk) { _, _ in askFocused = true }
        .onExitCommand { if ui.historyOpen { ui.historyOpen = false } else { actions().stop() } }
    }

    // MARK: corners

    private func clock(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(greeting).font(Fonts.body(13)).foregroundStyle(t.soft)
            Text(Clock.time(hud.now)).font(Fonts.display(58)).foregroundStyle(t.text).monospacedDigit()
                .contentTransition(.numericText()).animation(.easeOut(duration: 0.3), value: Clock.time(hud.now))
            Text(Clock.day(hud.now)).font(Fonts.body(13)).foregroundStyle(t.faint)
        }
    }

    private var greeting: String {
        let name = Settings.shared.userName.trimmingCharacters(in: .whitespaces)
        let part = Persona.partOfDay(Calendar.current.component(.hour, from: hud.now))
        return name.isEmpty ? part : "\(part), \(name)"
    }

    @ViewBuilder private func weather(_ t: Theme) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let w = hud.weather {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: Look.weatherSymbol(w)).font(.system(size: 22, weight: .light)).foregroundStyle(t.soft)
                    Text("\(w.temperature)°").font(Fonts.display(46)).foregroundStyle(t.text)
                }
                Text(w.summary.prefix(1).uppercased() + w.summary.dropFirst()).font(Fonts.body(13)).foregroundStyle(t.soft)
                Text("High \(w.high)°  ·  Low \(w.low)°  ·  Rain \(w.rainChance)%").font(Fonts.body(12)).foregroundStyle(t.faint).monospacedDigit()
                Text(hud.place).font(Fonts.body(12)).foregroundStyle(t.faint)
            } else {
                Text("Weather").font(Fonts.body(13)).foregroundStyle(t.faint)
                Text(hud.place).font(Fonts.body(12)).foregroundStyle(t.faint)
            }
        }
    }

    private func today(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Today").font(Fonts.label(12)).foregroundStyle(t.faint)
            if hud.agenda.isEmpty && hud.timers.isEmpty {
                Text(hud.calendarAllowed ? "Nothing else today" : "Calendar not connected").font(Fonts.body(13)).foregroundStyle(t.soft)
            }
            ForEach(hud.agenda.prefix(3)) { e in
                let now = e.start <= hud.now
                HStack(spacing: 12) {
                    Text(now ? "Now" : Clock.time(e.start)).font(Fonts.body(13)).monospacedDigit().foregroundStyle(now ? t.you : t.soft).frame(width: 44, alignment: .leading)
                    Text(e.title).font(Fonts.body(13)).foregroundStyle(t.text).lineLimit(1)
                }
            }
            ForEach(hud.timers.prefix(2)) { tm in
                HStack(spacing: 12) {
                    Text(tm.isAlarm ? Clock.time(tm.fireAt) : Look.countdown(tm.fireAt, from: hud.now)).font(Fonts.body(13)).monospacedDigit()
                        .foregroundStyle(t.you).frame(width: 44, alignment: .leading)
                    Label(tm.label, systemImage: tm.isAlarm ? "alarm" : "timer").font(Fonts.body(13)).foregroundStyle(t.text).lineLimit(1)
                }
            }
        }
    }

    private func vitals(_ t: Theme) -> some View {
        let s = hud.stats
        return VStack(alignment: .trailing, spacing: 7) {
            vital(t, "Processor", "\(Int((s.cpu * 100).rounded()))%", s.cpu)
            vital(t, "Memory", "\(Look.gigabytes(s.memoryUsed)) of \(Int((s.memoryTotal / 1_073_741_824).rounded())) GB", s.memoryTotal > 0 ? s.memoryUsed / s.memoryTotal : 0)
            HStack(spacing: 8) {
                Text("Network").font(Fonts.body(12)).foregroundStyle(t.faint)
                Text("↓ \(SystemStats.rate(s.downPerSecond))  ↑ \(SystemStats.rate(s.upPerSecond))").font(Fonts.body(12)).monospacedDigit().foregroundStyle(t.soft)
            }
            if let b = s.battery { vital(t, s.charging ? "Charging" : "Battery", "\(b)%", Double(b) / 100) }
        }
    }

    private func vital(_ t: Theme, _ name: String, _ value: String, _ v: Double) -> some View {
        HStack(spacing: 10) {
            Text(name).font(Fonts.body(12)).foregroundStyle(t.faint)
            Text(value).font(Fonts.body(12)).monospacedDigit().foregroundStyle(t.soft)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(t.his.opacity(0.7)).frame(width: max(2, 64 * min(1, max(0, v))))
            }
            .frame(width: 64, height: 3)
        }
    }

    // MARK: centre

    private func status(_ t: Theme) -> some View {
        let colour: Color = {
            switch hud.phase {
            case .listening: return t.you
            case .thinking: return t.thinking
            case .speaking: return t.his
            case .problem: return t.alert
            default: return t.faint
            }
        }()
        return HStack(spacing: 8) {
            Circle().fill(colour).frame(width: 6, height: 6)
            Text(Look.stateWord(hud.phase, hud.state)).font(Fonts.label(13)).foregroundStyle(t.soft)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .animation(.easeOut(duration: 0.3), value: hud.phase)
    }

    private func dialogue(_ t: Theme) -> some View {
        VStack(spacing: 10) {
            if let p = hud.problem, hud.phase == .problem || hud.phase == .off {
                Text(p).font(Fonts.body(14)).foregroundStyle(t.alert.opacity(0.9)).multilineTextAlignment(.center)
            }
            if !hud.heard.isEmpty {
                Text(hud.heard).font(Fonts.body(15)).foregroundStyle(t.you.opacity(0.9)).lineLimit(1).truncationMode(.head).multilineTextAlignment(.center)
            }
            if !hud.said.isEmpty {
                Text(hud.said).font(Fonts.display(22)).foregroundStyle(t.text).lineSpacing(3).lineLimit(3)
                    .minimumScaleFactor(0.85).truncationMode(.head)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
        }
        .frame(maxWidth: 720)
        .frame(height: 132, alignment: .top)
        .padding(.horizontal, 40)
        .animation(.easeOut(duration: 0.25), value: hud.said)
    }

    // MARK: the command bar

    private func commandBar(_ t: Theme) -> some View {
        let active = [CorePhase.listening, .speaking, .thinking].contains(hud.phase)
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { active ? actions().stop() : actions().talk() } label: {
                    Image(systemName: active ? "stop.fill" : "mic.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(active ? Color.black.opacity(0.85) : t.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(active ? (hud.phase == .listening ? t.you : t.his) : Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help(active ? "Stop" : "Talk to JARVIS (⌥Space)")
                TextField("Ask JARVIS anything…", text: $ui.typed)
                    .textFieldStyle(.plain)
                    .font(Fonts.body(15))
                    .foregroundStyle(t.text)
                    .focused($askFocused)
                    .onSubmit(send)
                if !ui.typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                            .frame(width: 30, height: 30).background(Circle().fill(t.his))
                    }
                    .buttonStyle(.plain)
                }
                Divider().frame(height: 22).overlay(Color.white.opacity(0.12))
                iconButton(t, "clock.arrow.circlepath", "History") { ui.historyOpen.toggle() }
                iconButton(t, "gearshape", "Settings") { actions().settings() }
            }
            .padding(.leading, 7).padding(.trailing, 12).padding(.vertical, 6)
            .frame(width: 600)
            .modifier(Glass(still: hud.still != nil))
            Text(Settings.shared.hotkey ? "Say “Jarvis”, or press ⌥Space to talk" : "Say “Jarvis” to talk").font(Fonts.body(11)).foregroundStyle(t.faint)
        }
    }

    private func iconButton(_ t: Theme, _ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(t.soft).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func send() {
        let text = ui.typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        ui.typed = ""
        actions().send(text)
    }

    // MARK: a question that needs your answer

    private func confirm(_ t: Theme, _ q: String) -> some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                Label("Needs your answer", systemImage: "hand.raised.fill").font(Fonts.label(12)).foregroundStyle(t.you)
                Text(q).font(Fonts.title(19)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Say “yes” or “no”").font(Fonts.body(12)).foregroundStyle(t.faint)
                    Spacer()
                    Button("Don't") { actions().answer(false) }.keyboardShortcut(.cancelAction).controlSize(.large)
                    Button("Go ahead") { actions().answer(true) }.keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent).tint(t.you)
                }
            }
            .padding(22)
            .frame(width: 480)
            .modifier(Glass(still: hud.still != nil, radius: 20))
            .padding(.bottom, 120)
        }
    }
}

/// Frosted glass for the few things you touch (the command bar, a question).
struct Glass: ViewModifier {
    var still = false
    var radius: CGFloat = 26
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if still {
            content.background(shape.fill(Color(white: 0.14).opacity(0.85))).overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape).overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
    }
}

/// The room's light: deep ink, washed with the colour of what he's doing.
struct AmbientLight: View {
    let theme: Theme
    let phase: CorePhase
    var body: some View {
        let c = theme.ambient(phase)
        ZStack {
            theme.ink
            RadialGradient(colors: [c.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: 620)
            RadialGradient(colors: [c.opacity(0.10), .clear], center: .bottom, startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: phase)
        .animation(.easeInOut(duration: 0.8), value: theme)
    }
}

/// Small helpers for words and numbers on screen.
enum Look {
    static func weatherSymbol(_ w: Weather.Compact) -> String {
        let s = w.summary.lowercased()
        if s.contains("thunder") { return "cloud.bolt" }
        if s.contains("snow") || s.contains("sleet") { return "snowflake" }
        if s.contains("rain") || s.contains("drizzle") || s.contains("shower") { return "cloud.rain" }
        if s.contains("fog") || s.contains("mist") || s.contains("haze") { return "cloud.fog" }
        if s.contains("partly") || s.contains("mostly clear") { return w.isDay ? "cloud.sun" : "cloud.moon" }
        if s.contains("cloud") || s.contains("overcast") { return "cloud" }
        return w.isDay ? "sun.max" : "moon.stars"
    }

    static func countdown(_ until: Date, from now: Date) -> String {
        let s = max(0, Int(until.timeIntervalSince(now)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func gigabytes(_ b: Double) -> String { String(format: "%.1f", b / 1_073_741_824) }

    static func stateWord(_ p: CorePhase, _ state: String) -> String {
        switch p {
        case .idle: return "Listening for “Jarvis”"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .off: return "Not listening"
        case .problem: return "Needs attention"
        }
    }
}

/// History, inside the window: what was said, by day.
struct HistoryDrawer: View {
    let history: History
    let theme: Theme
    @Binding var query: String
    var still: Date?
    let close: () -> Void

    var body: some View {
        let t = theme
        let groups = history.days(history.search(query)).map { DayGroup(day: $0.day, entries: $0.entries) }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("History").font(Fonts.title(20)).foregroundStyle(t.text)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(t.soft).frame(width: 26, height: 26) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22).padding(.top, 44).padding(.bottom, 12)
            TextField("Search", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal, 22).padding(.bottom, 12)
            Divider().overlay(Color.white.opacity(0.08))
            if groups.isEmpty {
                Spacer()
                Text(query.isEmpty ? "Nothing yet. Say “Jarvis” and ask me something." : "Nothing matches.")
                    .font(Fonts.body(13)).foregroundStyle(t.soft).frame(maxWidth: .infinity)
                Spacer()
            } else {
                MaybeScroll(scrolls: still == nil) {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(groups) { g in
                            Text(dayTitle(g.day)).font(Fonts.label(12)).foregroundStyle(t.faint).padding(.top, 6)
                            ForEach(g.entries) { e in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(Clock.time(e.time)).font(Fonts.body(11)).monospacedDigit().foregroundStyle(t.faint)
                                        Spacer()
                                    }
                                    if !e.you.isEmpty { Text(e.you).font(Fonts.body(13)).foregroundStyle(t.you.opacity(0.9)).textSelection(.enabled) }
                                    if !e.jarvis.isEmpty { Text(e.jarvis).font(Fonts.body(14)).foregroundStyle(t.text).textSelection(.enabled) }
                                }
                            }
                        }
                    }
                    .padding(22)
                }
            }
        }
        .background(Color(white: 0.055).overlay(t.ink.opacity(0.6)))
        .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1) }
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return Clock.day(d)
    }
}

struct DayGroup: Identifiable {
    let day: Date
    let entries: [History.Entry]
    var id: Date { day }
}

/// The first-run setup over the window, while it's needed.
struct SetupLayer: View {
    @ObservedObject var m: OnboardingModel
    var body: some View {
        if m.visible { OnboardingView(m: m).transition(.opacity) }
    }
}

/// A scroll view, except in snapshots (which can't draw scrolling content).
struct MaybeScroll<Content: View>: View {
    let scrolls: Bool
    @ViewBuilder let content: Content
    var body: some View {
        if scrolls { ScrollView { content }.scrollIndicators(.never) }
        else { VStack(spacing: 0) { content; Spacer(minLength: 0) }.frame(maxHeight: .infinity, alignment: .top).clipped() }
    }
}
