#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

/// The window: the room, his light at its centre with its instruments, his words beneath it, the
/// time and his status in the corners, work in progress to the side, and a place to type.
struct RoomView: View {
    let renderer: CoreRenderer?
    @Bindable var conductor: Conductor
    var openSettings: () -> Void
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        GeometryReader { g in
            let size = min(g.size.height * 0.48, g.size.width * 0.42)
            ZStack {
                Ambient(phase: conductor.phase).ignoresSafeArea()
                VStack(spacing: 0) {
                    Spacer(minLength: 56)
                    ZStack {
                        Instruments(phase: conductor.phase, history: conductor.history,
                                    working: conductor.jobs.filter { $0.status == .working }.count, size: size)
                        if let renderer {
                            CoreView(renderer: renderer).frame(width: size * 1.5, height: size * 1.5)
                        }
                    }
                    .frame(height: size)
                    StateLine(phase: conductor.phase).padding(.top, 10)
                    Words(heard: conductor.heard, said: conductor.said)
                        .frame(maxWidth: 780)
                        .fixedSize(horizontal: false, vertical: true)       // his words are never cropped
                        .layoutPriority(1)
                        .padding(.top, 16)
                        .padding(.horizontal, 40)
                    Spacer(minLength: 16)
                    if let b = conductor.blocker {
                        Blocker(text: b, action: openSettings).padding(.bottom, 12)
                    }
                    if let p = conductor.hands.pending {
                        Countdown(pending: p, hands: conductor.hands)
                            .frame(maxWidth: 640)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    AskBar(conductor: conductor, openSettings: openSettings)
                        .frame(maxWidth: 640)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 26)
                }
                .frame(maxWidth: .infinity)
                VStack {
                    HStack(alignment: .top) {
                        Clock(address: conductor.settings.address)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 18) {
                            Status(conductor: conductor)
                            WorkList(jobs: conductor.jobs).frame(width: 300)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 32)
                .padding(.top, 40)
            }
            .onChange(of: conductor.phase, initial: true) { _, p in renderer?.set(phase: p) }
            .onChange(of: t, initial: true) { _, th in renderer?.set(theme: th) }
            .onChange(of: conductor.micLevel) { _, _ in renderer?.set(level: level) }
            .onChange(of: conductor.voiceLevel) { _, _ in renderer?.set(level: level) }
        }
        .preferredColorScheme(.dark)
    }

    private var level: Float {
        conductor.phase == .speaking ? conductor.voiceLevel : (conductor.phase == .listening ? conductor.micLevel : 0)
    }
}

/// The room's light: deep ink, washed with the colour of what's happening; Dot Matrix adds the
/// faint grid of an LED panel.
struct Ambient: View {
    let phase: Phase
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        ZStack {
            t.c(\.ink)
            RadialGradient(colors: [t.color(of: phase).opacity(t.light == .dots ? 0.07 : 0.15), .clear],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 680)
            if t.light == .dots {
                Canvas { g, size in
                    let step: CGFloat = 14
                    var dots = Path()
                    var y: CGFloat = step / 2
                    while y < size.height {
                        var x: CGFloat = step / 2
                        while x < size.width {
                            dots.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                            x += step
                        }
                        y += step
                    }
                    g.fill(dots, with: .color(.white.opacity(0.06)))
                }
            }
        }
        .animation(.easeOut(duration: Design.Motion.mood), value: phase)
    }
}

enum Look {
    static func word(_ p: Phase) -> String {
        switch p {
        case .standby: return "Say “Jarvis”"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .off: return "Microphone off"
        case .problem(let why): return why
        }
    }
}

struct StateLine: View {
    let phase: Phase
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        HStack(spacing: 8) {
            Circle().fill(t.color(of: phase)).frame(width: 6, height: 6)
                .shadow(color: t.color(of: phase).opacity(0.8), radius: 4)
            Text(t.label(Look.word(phase)))
                .font(t.mono(12))
                .tracking(t.labelTracking)
                .foregroundStyle(t.c(\.dim))
                .lineLimit(1)
        }
        .animation(.easeOut(duration: Design.Motion.quick), value: phase)
    }
}

/// What you said (in your colour), and what he's saying, large, like a film's subtitles.
struct Words: View {
    let heard: String
    let said: String
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        VStack(spacing: 14) {
            if !heard.isEmpty {
                Text("“\(heard.trimmingCharacters(in: .whitespaces))”")
                    .font(t.body(16))
                    .foregroundStyle(t.c(\.you))
                    .lineLimit(2)
                    .transition(.opacity)
            }
            if !said.isEmpty {
                Text(Self.latest(said))
                    .font(t.display(t.light == .dots ? 26 : 28))
                    .foregroundStyle(t.c(\.text))
                    .lineSpacing(6)
                    .lineLimit(4)
                    .transition(.opacity)
            }
        }
        .multilineTextAlignment(.center)
        .animation(.easeOut(duration: Design.Motion.settle), value: said.isEmpty)
    }

    /// Long answers: the latest sentences, so the words on screen follow his voice.
    static func latest(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 190 else { return t }
        var sentences: [String] = []
        t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { sub, _, _, _ in
            if let sub { sentences.append(sub.trimmingCharacters(in: .whitespaces)) }
        }
        var out: [String] = []
        for s in sentences.reversed() {
            if (out.joined(separator: " ").count + s.count) > 190 && !out.isEmpty { break }
            out.insert(s, at: 0)
        }
        return out.joined(separator: " ")
    }
}

/// The time, the date and a greeting, top left.
struct Clock: View {
    let address: String
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        TimelineView(.everyMinute) { ctx in
            VStack(alignment: .leading, spacing: 4) {
                // hours and minutes with digits of even width; the colon set apart (some display
                // faces swap in a different colon with tabular figures)
                HStack(spacing: 2) {
                    Text(Self.part(ctx.date, "HH")).monospacedDigit()
                    if t.light == .dots {
                        // Doto's own colon has a bar through it: two lit pixels instead
                        VStack(spacing: 13) {
                            Rectangle().frame(width: 6, height: 6)
                            Rectangle().frame(width: 6, height: 6)
                        }
                        .padding(.horizontal, 5)
                    } else {
                        Text(":").padding(.bottom, 4)
                    }
                    Text(Self.part(ctx.date, "mm")).monospacedDigit()
                }
                .font(t.display(52))
                .foregroundStyle(t.c(\.text))
                Text(t.label(ctx.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))))
                    .font(t.mono(12)).tracking(t.labelTracking)
                    .foregroundStyle(t.c(\.dim))
                Text(Self.greeting(ctx.date, address))
                    .font(t.body(15))
                    .foregroundStyle(t.c(\.him))
                    .padding(.top, 10)
            }
            .environment(\.locale, Locale(identifier: "en_GB"))
        }
    }

    static func part(_ d: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = format
        return f.string(from: d)
    }

    static func greeting(_ d: Date, _ address: String) -> String {
        let h = Calendar.current.component(.hour, from: d)
        let part = h < 5 ? "Working late" : h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
        return "\(part), \(address.isEmpty ? "sir" : address)."
    }
}

/// His systems at a glance: voice, brain, microphone.
struct Status: View {
    var conductor: Conductor
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        let voice = conductor.kokoroReady ? (conductor.settings.voice, t.c(\.him)) : ("Mac voice", t.c(\.dim))
        let brain = Brain.claudePath() == nil ? ("Not installed", t.c(\.problem)) : ("Claude Code", t.c(\.him))
        let mic = conductor.settings.muted ? ("Off", t.c(\.dim)) : (conductor.echoCancelling ? "On · echo-free" : "On", t.c(\.him))
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
            row(t, "Voice", voice.0, voice.1)
            row(t, "Brain", brain.0, brain.1)
            row(t, "Mic", mic.0, mic.1)
        }
    }

    @ViewBuilder func row(_ t: Theme, _ k: String, _ v: String, _ c: Color) -> some View {
        GridRow {
            Text(t.label(k)).font(t.mono(11)).tracking(t.labelTracking).foregroundStyle(t.c(\.dim))
            HStack(spacing: 6) {
                Text(v).font(t.mono(11)).foregroundStyle(t.c(\.text))
                Circle().fill(c).frame(width: 5, height: 5)
            }
        }
    }
}

/// Work he's doing in the background, as quiet cards, top right.
struct WorkList: View {
    let jobs: [Job]
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(jobs.suffix(4)) { j in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(j.request).lineLimit(2).font(t.body(13)).foregroundStyle(t.c(\.text))
                        Text(t.label(detail(j))).lineLimit(1).font(t.mono(10.5)).tracking(t.labelTracking)
                            .foregroundStyle(color(j.status, t))
                    }
                    Spacer(minLength: 0)
                    if j.status == .working { ProgressView().controlSize(.mini).tint(t.c(\.work)) }
                    else { Circle().fill(color(j.status, t)).frame(width: 6, height: 6).padding(.top, 5) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(t.c(\.surface).opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.c(\.hairline)))
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.easeOut(duration: Design.Motion.settle), value: jobs)
    }

    func color(_ s: Job.Status, _ t: Theme) -> Color {
        switch s { case .working: t.c(\.work); case .done: t.c(\.him); case .failed: t.c(\.problem) }
    }

    func detail(_ j: Job) -> String {
        switch j.status {
        case .working: return j.step.map { "Working · \(Self.friendly($0))" } ?? "Working"
        case .done: return "Done"
        case .failed: return j.result.isEmpty ? "Didn't work" : j.result
        }
    }

    /// "mcp__jarvis__calendar" → "Calendar"; "WebSearch" → "Searching the web".
    static func friendly(_ tool: String) -> String {
        switch tool {
        case "WebSearch": return "Searching the web"
        case "WebFetch": return "Reading a page"
        default:
            let last = tool.split(separator: "_").last.map(String.init) ?? tool
            return last.prefix(1).uppercased() + last.dropFirst()
        }
    }
}

struct Blocker: View {
    let text: String
    let action: () -> Void
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        HStack(spacing: 10) {
            Circle().fill(t.c(\.problem)).frame(width: 6, height: 6)
            Text(text).font(t.body(13)).foregroundStyle(t.c(\.text)).lineLimit(2)
            Button("Settings", action: action).buttonStyle(.borderless).font(t.medium(13)).foregroundStyle(t.c(\.him))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Capsule().fill(t.c(\.surface)).stroke(t.c(\.problem).opacity(0.35)))
    }
}

/// Type instead of talk; mute; change the look; settings. Liquid Glass, because it's what you touch.
struct AskBar: View {
    @Bindable var conductor: Conductor
    var openSettings: () -> Void
    @Environment(Appearance.self) private var look
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let t = look.theme
        HStack(spacing: 12) {
            Button {
                conductor.setMuted(!conductor.settings.muted)
            } label: {
                Image(systemName: conductor.settings.muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(conductor.settings.muted ? t.c(\.dim) : t.c(\.ink))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(conductor.settings.muted ? t.c(\.surface) : t.color(of: conductor.phase)))
            }
            .buttonStyle(.plain)
            .help(conductor.settings.muted ? "Turn the microphone on" : "Turn the microphone off")
            TextField("", text: $text, prompt: Text("Ask JARVIS anything…   ⌃Space to talk").foregroundStyle(t.c(\.dim)))
                .textFieldStyle(.plain)
                .font(t.body(15))
                .foregroundStyle(t.c(\.text))
                .focused($focused)
                .onSubmit {
                    conductor.ask(text)
                    text = ""
                }
            Menu {
                ForEach(Theme.all) { th in
                    Button { look.theme = th } label: {
                        if th.id == t.id { Label(th.name, systemImage: "checkmark") } else { Text(th.name) }
                    }
                }
            } label: {
                Image(systemName: "paintpalette").font(.system(size: 14)).foregroundStyle(t.c(\.dim))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Change his look")
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(t.c(\.dim))
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 8)
        .glassEffect(.regular.tint(t.c(\.surface).opacity(0.4)), in: .capsule)
    }
}
#endif
