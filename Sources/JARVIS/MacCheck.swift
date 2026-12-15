#if os(macOS)
@preconcurrency import AVFoundation
import JarvisKit
import SwiftUI

/// "Check this Mac": what GitHub's machines can't test, tested where it matters. Real microphone,
/// real speakers, his name, his own echo, his voice, Claude Code on your plan. Every line
/// says plainly what happened.
@MainActor
@Observable
final class MacCheck {
    enum Result: Equatable { case waiting, running, passed, failed, info }
    struct Line: Identifiable, Equatable {
        let id: String
        var title: String
        var result: Result = .waiting
        var detail = ""
    }

    private(set) var lines: [Line] = []
    private(set) var running = false
    /// What the user should do right now ("Say “Jarvis”"), if anything.
    private(set) var prompt: String?

    private let conductor: Conductor

    init(conductor: Conductor) {
        self.conductor = conductor
    }

    func run() async {
        guard !running else { return }
        running = true
        defer { running = false; prompt = nil }
        lines = [
            Line(id: "mic", title: "Microphone access"),
            Line(id: "echo", title: "Echo cancellation"),
            Line(id: "hear", title: "Hears you"),
            Line(id: "name", title: "Catches “Jarvis”"),
            Line(id: "self", title: "Doesn't hear himself"),
            Line(id: "voice", title: "His voice (on this Mac)"),
            Line(id: "brain", title: "Claude Code on your plan"),
        ]
        Log.info("check", "started")

        let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        set("mic", micOK ? .passed : .failed, micOK ? "Allowed." : "Not allowed. Turn it on in System Settings › Privacy & Security › Microphone.")
        set("echo", conductor.audio.echoCancelling ? .passed : .failed,
            conductor.audio.echoCancelling ? "On." : "Off: this microphone and speaker don't support it, so he won't listen while he's speaking.")
        guard micOK, conductor.audio.running else {
            for id in ["hear", "name", "self"] { set(id, .failed, "Needs the microphone.") }
            await voiceAndBrain()
            return
        }

        // Hears you
        set("hear", .running, "")
        prompt = "Say a few words…"
        var peak: Float = 0
        let hearStart = Date()
        while Date().timeIntervalSince(hearStart) < 8 {
            peak = max(peak, conductor.audio.micLevel)
            if peak > 0.3 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        set("hear", peak > 0.3 ? .passed : .failed,
            peak > 0.3 ? String(format: "Level %.0f%%.", peak * 100) : "Very quiet (\(Int(peak * 100))%). Check the input device in System Settings › Sound.")

        // His name
        set("name", .running, "")
        prompt = "Say “Jarvis”"
        let caught = await Checks.name(conductor, seconds: 10)
        set("name", caught ? .passed : .failed, caught ? "Heard it." : "Didn't catch it in 10 seconds.")

        // His own voice must not come back through the microphone
        set("self", .running, "")
        prompt = "Stay quiet for a moment…"
        let line = "The quick brown fox jumps over the lazy dog, twice."
        var heard = ""
        conductor.earsHook = { text in heard = text }
        await speakThroughHim(line)
        try? await Task.sleep(for: .seconds(1.5))
        conductor.earsHook = nil
        let leaked = ["quick", "brown", "fox", "lazy", "dog"].filter { heard.lowercased().contains($0) }
        if leaked.count >= 2 {
            set("self", conductor.audio.echoCancelling ? .failed : .info,
                conductor.audio.echoCancelling ? "He heard himself (\(leaked.joined(separator: ", "))). Lower the speaker volume or use headphones, and tell me."
                                               : "He hears himself here, so he won't listen while he speaks.")
        } else {
            set("self", .passed, "He didn't hear his own voice.")
        }
        await conductor.ears.refresh()
        prompt = nil
        await voiceAndBrain()
    }

    private func voiceAndBrain() async {
        set("voice", .running, "")
        if Kokoro.Model.installed {
            let r = await Checks.voice(conductor, speak: "This is my voice, \(conductor.settings.address).") { _ in }
            // how quickly he can speak on this Mac: the time to make a typical sentence
            let t = Date()
            let pcm = await conductor.render("Your next meeting is the design review, at fourteen thirty.")
            let took = Date().timeIntervalSince(t)
            let seconds = Double(pcm.count) / Double(Speech.outputRate * 2)
            let speed = String(format: "%.1f s of speech made in %.1f s", seconds, took)
            Log.info("check", "voice speed: \(speed)")
            set("voice", r.ok ? (took < seconds ? .passed : .info) : .failed,
                r.ok ? "\(conductor.settings.voice), running on this Mac (\(speed)\(took < seconds ? "" : "; slower than he speaks, so long answers may pause between sentences")))." : r.detail)
        } else {
            set("voice", .failed, "Not downloaded yet: Settings › His voice.")
        }
        set("brain", .running, "")
        let b = await Checks.brain(conductor)
        set("brain", b.ok ? .passed : .failed, b.detail)
        finish()
    }

    private func finish() {
        let s = lines.map { "\($0.title): \($0.result) \($0.detail)" }.joined(separator: " | ")
        Log.info("check", s)
    }

    private func set(_ id: String, _ r: Result, _ detail: String) {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[i].result = r
        lines[i].detail = detail
    }

    /// Says a line in Apple's voice, played through his own audio path (so echo cancellation applies).
    private func speakThroughHim(_ text: String) async {
        let pcm = await LocalVoice().render(text)
        conductor.audio.play(pcm)
        let seconds = Double(pcm.count) / Double(Speech.outputRate * 2)
        try? await Task.sleep(for: .seconds(seconds + 0.3))
    }
}

/// The check's results, in Settings.
struct MacCheckView: View {
    var check: MacCheck
    @Environment(Appearance.self) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(check.running ? "Checking…" : "Check this Mac") { Task { await check.run() } }
                    .disabled(check.running)
                if let p = check.prompt {
                    Text(p).font(.callout.weight(.semibold)).foregroundStyle(look.theme.c(\.you))
                }
            }
            ForEach(check.lines) { l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    icon(l.result).frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l.title)
                        if !l.detail.isEmpty { Text(l.detail).font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    @ViewBuilder func icon(_ r: MacCheck.Result) -> some View {
        switch r {
        case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.mini)
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(look.theme.c(\.him))
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(look.theme.c(\.problem))
        case .info: Image(systemName: "info.circle.fill").foregroundStyle(look.theme.c(\.you))
        }
    }
}
#endif
