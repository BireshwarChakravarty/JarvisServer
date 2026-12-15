#if os(macOS)
import AVFoundation
import JarvisKit
import Speech
import SwiftUI

/// First-run setup: short steps, each one checked for real on this Mac before moving on.
@MainActor
@Observable
final class SetupModel {
    enum Step: Int, CaseIterable { case welcome, you, look, hearing, voice, brain, hands, tryIt }
    enum Status: Equatable { case idle, working, ok(String), failed(String) }

    var step: Step = .welcome
    var key = ""
    var hearing: Status = .idle
    var voice: Status = .idle
    var brain: Status = .idle
    var name: Status = .idle

    let settings: Settings
    let conductor: Conductor
    var onFinish: () -> Void = {}

    init(settings: Settings, conductor: Conductor) {
        self.settings = settings
        self.conductor = conductor
    }

    func next() {
        if let n = Step(rawValue: step.rawValue + 1) { step = n } else { finish() }
    }

    func back() {
        if let p = Step(rawValue: step.rawValue - 1) { step = p }
    }

    /// Microphone and speech recognition; starts listening (his name is caught but ignored until setup ends).
    func allowHearing() async {
        hearing = .working
        conductor.earsHook = { _ in }
        await conductor.start()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        // the microphone prompt may still be on screen: give the user a moment to answer it
        var waited = 0.0
        while AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined, waited < 60 {
            try? await Task.sleep(for: .milliseconds(250)); waited += 0.25
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            hearing = .ok(conductor.echoCancelling ? "He can hear you, and won't hear himself." : "He can hear you.")
        default:
            hearing = .failed(mic == .denied ? "The microphone is turned off for JARVIS. Turn it on in System Settings › Privacy & Security › Microphone, then try again."
                                             : "The microphone wasn't allowed. Try again, and choose Allow.")
        }
    }

    func checkVoice() async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { settings.geminiKey = k; key = "" }
        guard let stored = settings.geminiKey else { voice = .failed("Paste your key first."); return }
        voice = .working
        let r = await Checks.voice(key: stored, settings: settings, greet: true) { [conductor] pcm in conductor.audio.play(pcm) }
        voice = r.ok ? .ok(r.detail) : .failed(r.detail)
        conductor.keyChanged()
    }

    func skipVoice() {
        voice = .ok("He'll use the Mac's own voice. Add a key in Settings any time.")
        next()
    }

    func checkBrain() async {
        brain = .working
        let r = await Checks.brain(conductor)
        brain = r.ok ? .ok(r.detail) : .failed(r.detail)
    }

    func listenForName() async {
        name = .working
        name = await Checks.name(conductor, seconds: 15) ? .ok("He heard you.") : .failed("He didn't catch it. Try again, a little closer.")
    }

    func finish() {
        conductor.earsHook = nil
        settings.onboarded = true
        Log.info("setup", "finished")
        onFinish()
    }
}

struct SetupView: View {
    @Bindable var m: SetupModel
    let renderer: CoreRenderer?
    @Environment(Appearance.self) private var look

    var body: some View {
        ZStack {
            Ambient(phase: phase).ignoresSafeArea()
            VStack(spacing: 0) {
                Dots(current: m.step.rawValue, count: SetupModel.Step.allCases.count).padding(.top, 34)
                if let renderer {
                    let side: CGFloat = m.step == .hands ? 120 : 220      // the list of hands needs the room
                    CoreView(renderer: renderer).frame(width: side, height: side).padding(.top, 6)
                }
                VStack(alignment: .leading, spacing: 14) { content }
                    .frame(maxWidth: 520, alignment: .leading)
                    .padding(.horizontal, 32)
                Spacer(minLength: 20)
                controls.frame(maxWidth: 520).padding(.horizontal, 32).padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: phase, initial: true) { _, p in renderer?.set(phase: p) }
        .onChange(of: look.theme, initial: true) { _, t in renderer?.set(theme: t) }
    }

    private var phase: Phase {
        switch m.step {
        case .tryIt: if case .working = m.name { return .listening } else { return .standby }
        case .voice: if case .working = m.voice { return .speaking } else { return .standby }
        case .brain: if case .working = m.brain { return .thinking } else { return .standby }
        default: return .standby
        }
    }

    @ViewBuilder private var content: some View {
        switch m.step {
        case .welcome:
            Title("Good \(Self.partOfDay()).")
            Prose("I'm JARVIS. I live on this Mac, listen for my name, and get things done for you. Setting me up takes about two minutes.")
        case .you:
            Title("First, you.")
            Prose("How should I address you, and where are you? (For the weather and the time.)")
            Field("What I call you", text: Bindable(m.settings).address)
            Field("Your city (optional)", text: Bindable(m.settings).city)
        case .look:
            Title("Choose my look.")
            Prose("Four looks, each with its own light, colours and type. Change it any time.")
            ThemePicker()
        case .hearing:
            Title("Let me hear you.")
            Prose("I listen for my name on this Mac. Nothing you say leaves the Mac until you say “Jarvis”.")
            StatusLine(status: m.hearing, working: "Waiting for you to allow the microphone…")
        case .voice:
            Title("My voice.")
            Prose("My natural voice is Google's Gemini, free with a key from Google AI Studio. On the free tier, Google may use conversations to improve its products.")
            Link("Get a free key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                .font(look.theme.medium(14)).foregroundStyle(look.theme.c(\.him))
            SecureField(m.settings.geminiKey == nil ? "Paste your Gemini key" : "Key saved. Paste a new one to replace it", text: $m.key)
                .textFieldStyle(.plain).font(look.theme.body(15))
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 10).fill(look.theme.c(\.surface)).stroke(look.theme.c(\.hairline)))
            StatusLine(status: m.voice, working: "Connecting to Gemini…")
        case .brain:
            Title("My mind.")
            Prose("The real work (your calendar, mail, apps, the web) is done by Claude Code, on your own Claude plan. No API key, no extra bill.")
            StatusLine(status: m.brain, working: "Asking Claude Code…")
        case .hands:
            Title("My hands.")
            Prose("What I may touch on this Mac. Allow what you'd like me to do; anything I send waits a few seconds on screen so you can cancel it.")
            HandsAccessView()
        case .tryIt:
            Title("Say “Jarvis”.")
            Prose("Just my name, from where you normally sit. Or press ⌃Space any time to talk without it.")
            StatusLine(status: m.name, working: "Listening for you…")
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 12) {
            if m.step != .welcome {
                Button("Back") { m.back() }.buttonStyle(.plain).font(look.theme.medium(13)).foregroundStyle(look.theme.c(\.dim))
            }
            Spacer()
            switch m.step {
            case .welcome, .you, .look, .hands:
                Primary("Continue") { m.next() }
            case .hearing:
                if case .ok = m.hearing { Primary("Continue") { m.next() } }
                else { Primary(m.hearing == .working ? "Waiting for you…" : "Allow the microphone") { Task { await m.allowHearing() } }.disabled(m.hearing == .working) }
            case .voice:
                if case .ok = m.voice { Primary("Continue") { m.next() } }
                else {
                    Button("Use the Mac's voice for now") { m.skipVoice() }.buttonStyle(.plain).font(look.theme.medium(13)).foregroundStyle(look.theme.c(\.dim))
                    Primary(m.voice == .working ? "Connecting…" : "Check my voice") { Task { await m.checkVoice() } }
                        .disabled(m.voice == .working || (m.key.isEmpty && m.settings.geminiKey == nil))
                }
            case .brain:
                if case .ok = m.brain { Primary("Continue") { m.next() } }
                else {
                    if case .failed = m.brain { Button("Skip for now") { m.next() }.buttonStyle(.plain).font(look.theme.medium(13)).foregroundStyle(look.theme.c(\.dim)) }
                    Primary(m.brain == .working ? "Checking…" : (m.brain == .idle ? "Check Claude Code" : "Check again")) { Task { await m.checkBrain() } }
                        .disabled(m.brain == .working)
                }
            case .tryIt:
                if case .ok = m.name { Primary("Start using JARVIS") { m.finish() } }
                else {
                    Button("Skip") { m.finish() }.buttonStyle(.plain).font(look.theme.medium(13)).foregroundStyle(look.theme.c(\.dim))
                    Primary(m.name == .working ? "Listening…" : "I'm ready") { Task { await m.listenForName() } }.disabled(m.name == .working)
                }
            }
        }
    }

    static func partOfDay() -> String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "morning" : (h < 17 ? "afternoon" : "evening")
    }
}

private struct Title: View {
    let text: String
    @Environment(Appearance.self) private var look
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(look.theme.display(34)).foregroundStyle(look.theme.c(\.text))
    }
}

private struct Prose: View {
    let text: String
    @Environment(Appearance.self) private var look
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(look.theme.body(15)).foregroundStyle(look.theme.c(\.dim)).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Field: View {
    let label: String
    @Binding var text: String
    @Environment(Appearance.self) private var look
    init(_ l: String, text: Binding<String>) { label = l; _text = text }
    var body: some View {
        let t = look.theme
        VStack(alignment: .leading, spacing: 6) {
            Text(t.label(label)).font(t.mono(11)).tracking(t.labelTracking).foregroundStyle(t.c(\.dim))
            TextField("", text: $text).textFieldStyle(.plain).font(t.body(15)).foregroundStyle(t.c(\.text))
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 10).fill(t.c(\.surface)).stroke(t.c(\.hairline)))
        }
    }
}

private struct StatusLine: View {
    let status: SetupModel.Status
    var working = "Checking…"
    @Environment(Appearance.self) private var look
    var body: some View {
        let t = look.theme
        switch status {
        case .idle: EmptyView()
        case .working:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(working).foregroundStyle(t.c(\.dim)) }.font(t.body(14))
        case .ok(let s):
            Label(s, systemImage: "checkmark.circle.fill").foregroundStyle(t.c(\.him)).font(t.body(14))
        case .failed(let s):
            Label(s, systemImage: "exclamationmark.circle.fill").foregroundStyle(t.c(\.problem)).font(t.body(14))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Primary: View {
    let title: String
    let action: () -> Void
    @Environment(Appearance.self) private var look
    init(_ t: String, action: @escaping () -> Void) { title = t; self.action = action }
    var body: some View {
        let t = look.theme
        Button(action: action) {
            Text(t.label(title)).font(t.bold(14)).tracking(t.fonts.capsLabels ? 1 : 0).foregroundStyle(t.c(\.ink))
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(Capsule().fill(t.c(\.him)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}

private struct Dots: View {
    let current: Int
    let count: Int
    @Environment(Appearance.self) private var look
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i == current ? look.theme.c(\.him) : look.theme.c(\.dim).opacity(0.35))
                    .frame(width: i == current ? 18 : 6, height: 6)
            }
        }
        .animation(.easeOut(duration: Design.Motion.quick), value: current)
    }
}

/// The four looks as cards, each drawn in its own colours and type; choosing one restyles everything.
struct ThemePicker: View {
    @Environment(Appearance.self) private var look

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Theme.all) { th in
                Button { withAnimation(.easeOut(duration: Design.Motion.settle)) { look.theme = th } } label: {
                    ThemeCard(theme: th, selected: th.id == look.theme.id)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ThemeCard: View {
    let theme: Theme
    let selected: Bool

    var body: some View {
        let t = theme
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(RadialGradient(colors: [Color.white.opacity(0.9), t.c(\.him), t.c(\.him).opacity(0.15)],
                                             center: .center, startRadius: 0, endRadius: 22))
                    .frame(width: 40, height: 40)
                    .shadow(color: t.c(\.him).opacity(0.6), radius: 10)
                if t.light == .dots {
                    Circle().fill(.clear).frame(width: 40, height: 40)
                        .overlay(Canvas { g, sz in
                            var p = Path()
                            for x in stride(from: 3.0, to: sz.width, by: 5) { for y in stride(from: 3.0, to: sz.height, by: 5) {
                                p.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)) } }
                            g.fill(p, with: .color(t.c(\.ink)))
                        }.clipShape(Circle()))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(t.display(20)).foregroundStyle(t.c(\.text))
                Text(t.blurb).font(t.body(11.5)).foregroundStyle(t.c(\.dim)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    ForEach(Array([t.him, t.you, t.work].enumerated()), id: \.offset) { _, c in Circle().fill(Color(c)).frame(width: 7, height: 7) }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(t.c(\.ink)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? t.c(\.him) : t.c(\.hairline), lineWidth: selected ? 2 : 1))
    }
}
#endif
