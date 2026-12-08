#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

/// The window: the room, his light at its centre, his words beneath it, work in progress to the
/// side, and a place to type. Everything else stays quiet.
struct RoomView: View {
    let renderer: CoreRenderer?
    @Bindable var conductor: Conductor
    var openSettings: () -> Void

    var body: some View {
        GeometryReader { g in
            let size = min(g.size.height * 0.5, g.size.width * 0.44)
            ZStack {
                Ambient(phase: conductor.phase).ignoresSafeArea()
                VStack(spacing: 0) {
                    Spacer(minLength: 44)
                    ZStack {
                        Instruments(phase: conductor.phase, history: conductor.history,
                                    working: conductor.jobs.filter { $0.status == .working }.count, size: size)
                        if let renderer {
                            CoreView(renderer: renderer).frame(width: size * 1.5, height: size * 1.5)
                        }
                    }
                    .frame(height: size)
                    StateLine(phase: conductor.phase)
                        .padding(.top, 6)
                    Words(heard: conductor.heard, said: conductor.said)
                        .frame(maxWidth: 760)
                        .fixedSize(horizontal: false, vertical: true)       // his words are never cropped
                        .layoutPriority(1)
                        .padding(.top, 18)
                        .padding(.horizontal, 32)
                    Spacer(minLength: 16)
                    if let b = conductor.blocker {
                        Blocker(text: b, action: openSettings).padding(.bottom, 12)
                    }
                    AskBar(conductor: conductor, openSettings: openSettings)
                        .frame(maxWidth: 620)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 26)
                }
                .frame(maxWidth: .infinity)
                VStack {
                    HStack(alignment: .top) {
                        Clock()
                        Spacer()
                        WorkList(jobs: conductor.jobs).frame(width: 280)
                    }
                    Spacer()
                }
                .padding(.horizontal, 28)
                .padding(.top, 34)
            }
            .onChange(of: conductor.phase) { _, p in renderer?.set(phase: p) }
            .onChange(of: conductor.micLevel) { _, _ in renderer?.set(level: level) }
            .onChange(of: conductor.voiceLevel) { _, _ in renderer?.set(level: level) }
        }
        .preferredColorScheme(.dark)
    }

    private var level: Float {
        conductor.phase == .speaking ? conductor.voiceLevel : (conductor.phase == .listening ? conductor.micLevel : 0)
    }
}

/// The room's light: a wash of the colour of what's happening, from the centre.
struct Ambient: View {
    let phase: Phase
    var body: some View {
        ZStack {
            Color(Design.ink)
            RadialGradient(colors: [Look.color(phase).opacity(0.16), .clear], center: UnitPoint(x: 0.5, y: 0.36),
                           startRadius: 0, endRadius: 640)
        }
        .animation(.easeOut(duration: Design.Motion.mood), value: phase)
    }
}

enum Look {
    static func color(_ p: Phase) -> Color {
        switch p {
        case .standby, .speaking: return Color(Design.him)
        case .listening: return Color(Design.you)
        case .thinking: return Color(Design.work)
        case .off: return Color(Design.dim)
        case .problem: return Color(Design.problem)
        }
    }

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
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Look.color(phase)).frame(width: 6, height: 6)
            Text(Look.word(phase))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(Design.dim))
                .lineLimit(1)
        }
        .animation(.easeOut(duration: Design.Motion.quick), value: phase)
    }
}

/// What you said (in your colour), and what he's saying, large, like a film's subtitles.
struct Words: View {
    let heard: String
    let said: String
    var body: some View {
        VStack(spacing: 12) {
            if !heard.isEmpty {
                Text("“\(heard.trimmingCharacters(in: .whitespaces))”")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color(Design.you))
                    .lineLimit(2)
                    .transition(.opacity)
            }
            if !said.isEmpty {
                Text(Self.latest(said))
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Color(Design.text))
                    .lineSpacing(5)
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

struct Clock: View {
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            VStack(alignment: .leading, spacing: 2) {
                Text(ctx.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .font(.system(size: 34, weight: .thin))
                    .monospacedDigit()
                    .foregroundStyle(Color(Design.text))
                Text(ctx.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.system(size: 13))
                    .foregroundStyle(Color(Design.dim))
            }
            .environment(\.locale, Locale(identifier: "en_GB"))
        }
    }
}

/// Work he's doing in the background, quietly, top right.
struct WorkList: View {
    let jobs: [Job]
    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(jobs.suffix(4)) { j in
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(j.request).lineLimit(1).truncationMode(.tail)
                            .font(.system(size: 13)).foregroundStyle(Color(Design.text))
                        Circle().fill(color(j.status)).frame(width: 6, height: 6)
                    }
                    Text(detail(j)).lineLimit(1)
                        .font(.system(size: 12)).foregroundStyle(Color(Design.dim))
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.easeOut(duration: Design.Motion.settle), value: jobs)
    }

    func color(_ s: Job.Status) -> Color {
        switch s { case .working: Color(Design.work); case .done: Color(Design.him); case .failed: Color(Design.problem) }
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
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color(Design.problem)).frame(width: 6, height: 6)
            Text(text).font(.system(size: 13)).foregroundStyle(Color(Design.text)).lineLimit(2)
            Button("Settings", action: action).buttonStyle(.borderless).foregroundStyle(Color(Design.him))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Capsule().fill(Color(Design.surface)).stroke(Color(Design.problem).opacity(0.35)))
    }
}

/// Type instead of talk; mute; settings. Liquid Glass, because it's the thing you touch.
struct AskBar: View {
    @Bindable var conductor: Conductor
    var openSettings: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button {
                conductor.setMuted(!conductor.settings.muted)
            } label: {
                Image(systemName: conductor.settings.muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(conductor.settings.muted ? Color(Design.dim) : Color(Design.ink))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(conductor.settings.muted ? Color(Design.surface) : Look.color(conductor.phase)))
            }
            .buttonStyle(.plain)
            .help(conductor.settings.muted ? "Turn the microphone on" : "Turn the microphone off")
            TextField("Ask JARVIS anything…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .onSubmit {
                    conductor.ask(text)
                    text = ""
                }
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(Color(Design.dim))
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.leading, 8).padding(.trailing, 16).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}
#endif
