#if os(macOS)
@preconcurrency import AVFoundation
import JarvisKit
import SwiftUI

/// "Check this Mac": what GitHub's machines can't test, tested where it matters. Real microphone,
/// real speakers, his name, his own echo, the Gemini key, Claude Code on your plan. Every line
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
    private let synth = AVSpeechSynthesizer()

    init(conductor: Conductor) {
        self.conductor = conductor
    }

    func run() async {
        guard !running else { return }
        running = true
        defer { running = false; prompt = nil; conductor.earsHook = nil; conductor.brainHook = nil }
        lines = [
            Line(id: "mic", title: "Microphone access"),
            Line(id: "echo", title: "Echo cancellation"),
            Line(id: "hear", title: "Hears you"),
            Line(id: "name", title: "Catches “Jarvis”"),
            Line(id: "self", title: "Doesn't hear himself"),
            Line(id: "voice", title: "Gemini voice"),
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
        var caught = false
        conductor.earsHook = { text in if WakeWord().find(in: text) != nil { caught = true } }
        let nameStart = Date()
        while !caught, Date().timeIntervalSince(nameStart) < 10 { try? await Task.sleep(for: .milliseconds(100)) }
        conductor.earsHook = nil
        set("name", caught ? .passed : .failed, caught ? "Heard it." : "Didn't catch it in 10 seconds.")
        await conductor.ears.refresh()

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
        // Gemini: does the key work and does the voice accept his setup?
        set("voice", .running, "")
        if let key = conductor.settings.geminiKey {
            let client = LiveClient()
            var ready = false
            var didClose = false
            var why: String?
            client.onEvent = { if $0 == .ready { ready = true } }
            client.onClosed = { didClose = true; why = $0 }
            client.connect(key: key, setup: Live.Setup(voice: conductor.settings.voice, languageCode: "en-GB",
                                                       instruction: conductor.settings.character.voice(now: Date()),
                                                       tools: [Conversation.doTask]))
            let t = Date()
            while !ready, !didClose, Date().timeIntervalSince(t) < 12 { try? await Task.sleep(for: .milliseconds(100)) }
            client.disconnect()
            if ready { set("voice", .passed, "Connected; voice “\(conductor.settings.voice)”.") }
            else { set("voice", .failed, why ?? (didClose ? "Gemini closed the connection." : "No answer from Gemini in 12 seconds.")) }
        } else {
            set("voice", .failed, "No Gemini key yet. Add it above.")
        }

        // Claude Code: does it answer on the plan?
        set("brain", .running, "")
        guard Brain.claudePath() != nil else { set("brain", .failed, "Claude Code isn't installed."); finish(); return }
        var answer: (String, Bool)?
        conductor.brainHook = { id, e in
            guard id == "mac-check" else { return false }
            if case .done(let r, let ok) = e { answer = (r, ok) }
            return true
        }
        conductor.brain.submit(id: "mac-check", request: "This is a connection check. Reply with exactly the word: ready")
        let t = Date()
        while answer == nil, Date().timeIntervalSince(t) < 90 { try? await Task.sleep(for: .milliseconds(200)) }
        conductor.brainHook = nil
        if let (r, ok) = answer, ok, r.lowercased().contains("ready") { set("brain", .passed, "Answered.") }
        else if let (r, _) = answer { set("brain", .failed, r.isEmpty ? "It answered with an error." : String(r.prefix(160))) }
        else { conductor.brain.cancel(id: "mac-check"); set("brain", .failed, "No answer in 90 seconds.") }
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
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-GB")
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Live.outputRate), channels: 1, interleaved: false)!
        // the synthesiser calls back on its own thread, one buffer at a time, then once with an empty one
        final class Collected: @unchecked Sendable {
            let lock = NSLock()
            var pcm = Data()
            var finished = false
            var converter: AVAudioConverter?
        }
        let box = Collected()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            synth.write(u) { buffer in
                box.lock.lock(); defer { box.lock.unlock() }
                guard let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else {
                    if !box.finished { box.finished = true; done.resume() }
                    return
                }
                if box.converter == nil { box.converter = AVAudioConverter(from: b.format, to: target) }
                if let c = box.converter, let out = Convert.buffer(b, with: c, to: target), let ch = out.floatChannelData?[0] {
                    box.pcm.append(PCM.int16(Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))))
                }
            }
        }
        let pcm = box.lock.withLock { box.pcm }
        conductor.audio.play(pcm)
        let seconds = Double(pcm.count) / Double(Live.outputRate * 2)
        try? await Task.sleep(for: .seconds(seconds + 0.3))
    }
}

/// The check's results, in Settings.
struct MacCheckView: View {
    var check: MacCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(check.running ? "Checking…" : "Check this Mac") { Task { await check.run() } }
                    .disabled(check.running)
                if let p = check.prompt {
                    Text(p).font(.callout.weight(.semibold)).foregroundStyle(Color(Design.you))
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
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(Design.him))
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(Design.problem))
        case .info: Image(systemName: "info.circle.fill").foregroundStyle(Color(Design.you))
        }
    }
}
#endif
