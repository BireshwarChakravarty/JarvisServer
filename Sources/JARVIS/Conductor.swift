#if os(macOS)
import AVFoundation
import Foundation
import JarvisKit
import Speech

/// Runs the conversation: feeds every input from the ears, the voice, the brain and the clock into
/// the conversation's rules, and carries out what they decide. The screen reads its state.
@MainActor
@Observable
final class Conductor {
    private(set) var phase: Phase = .standby
    private(set) var heard = ""
    private(set) var said = ""
    private(set) var jobs: [Job] = []
    private(set) var micLevel: Float = 0
    private(set) var voiceLevel: Float = 0
    /// Something the user needs to fix before he can work (no key, no microphone…).
    private(set) var blocker: String?
    private(set) var echoCancelling = false

    let settings: Settings
    @ObservationIgnored private var c = Conversation()
    @ObservationIgnored private let audio = AudioEngine()
    @ObservationIgnored private let ears = Ears()
    @ObservationIgnored private let live = LiveClient()
    @ObservationIgnored private var brain: Brain!
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var woke = false
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private let started = Date()
    @ObservationIgnored private var lastTick: Double = 0

    init(settings: Settings) {
        self.settings = settings
        brain = Brain { [weak settings] in settings?.character ?? Character() }
        brain.onEvent = { [weak self] id, e in self?.input(.brain(jobID: id, e)) }
        brain.onFailed = { [weak self] id, why in self?.input(.brainFailed(jobID: id, reason: why)) }
        live.onEvent = { [weak self] e in self?.input(.live(e)) }
        live.onClosed = { [weak self] why in self?.input(.liveClosed(reason: why)) }
        ears.onText = { [weak self] text in self?.input(.heardOnMac(text)) }
        ears.onProblem = { [weak self] why in self?.blocker = why }
        audio.onDrained = { [weak self] in self?.input(.playbackDrained) }
        audio.onMic = { [weak self] pcm, buffer in
            Task { @MainActor in self?.mic(pcm, buffer) }
        }
    }

    var now: Double { Date().timeIntervalSince(started) }

    /// Asks for the microphone, starts listening for his name, and starts the clock.
    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            blocker = "JARVIS needs the microphone. Allow it in System Settings › Privacy & Security › Microphone."
            return
        }
        _ = await withCheckedContinuation { cont in SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) } }
        do {
            try audio.start()
            echoCancelling = audio.echoCancelling
        } catch {
            blocker = error.localizedDescription
            return
        }
        await ears.start()
        if settings.muted { input(.mute(true)) }
        if settings.geminiKey == nil { blocker = "Add your free Gemini key in Settings so he can talk." }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickFrame() }
        }
    }

    func stop() {
        timer?.invalidate()
        live.disconnect()
        brain.shutdown()
        audio.stop()
    }

    // MARK: Inputs from the screen

    func ask(_ text: String) { input(.typed(text)) }

    func setMuted(_ on: Bool) {
        settings.muted = on
        input(.mute(on))
    }

    func keyChanged() {
        blocker = settings.geminiKey == nil ? "Add your free Gemini key in Settings so he can talk." : nil
    }

    // MARK: The loop

    private func input(_ i: Conversation.Input) {
        if case .heardOnMac = i, c.phase == .standby || c.phase == .off { woke = true }
        let before = c.inConversation
        for e in c.handle(i, now: now) { perform(e) }
        if case .heardOnMac = i, c.inConversation, !before { refreshEars() }       // don't hear the same "Jarvis" twice
        if before, !c.inConversation { refreshEars() }
        publish()
    }

    private func perform(_ e: Conversation.Effect) {
        switch e {
        case .connectLive(let resume):
            guard let key = settings.geminiKey else {
                input(.liveClosed(reason: "Add your free Gemini key in Settings so he can talk."))
                return
            }
            let setup = Live.Setup(voice: settings.voice, languageCode: "en-GB",
                                   instruction: settings.character.voice(now: Date()),
                                   tools: [Conversation.doTask], resumeHandle: resume)
            live.connect(key: key, setup: setup)
        case .disconnectLive:
            live.disconnect()
        case .send(let m):
            live.send(m)
        case .streamMic(let on):
            if on, woke {
                // "Jarvis, …" arrives whole: start with the last few seconds
                let pre = audio.recent(2.5)
                if !pre.isEmpty, let m = try? Live.audio(pre) { live.send(m) }
            }
            woke = false
        case .play(let pcm):
            audio.play(pcm)
        case .stopPlayback:
            audio.stopPlayback()
        case .startJob(let id, let request):
            brain.submit(id: id, request: request)
        case .cancelJob(let id):
            brain.cancel(id: id)
        }
    }

    /// Microphone audio: to the ears always (for his name), to the voice only in a conversation.
    private func mic(_ pcm: Data, _ buffer: AVAudioPCMBuffer) {
        ears.feed(buffer)
        guard c.inConversation, live.isOpen, !settings.muted else { return }
        // without echo cancellation he'd hear himself: don't send while he's speaking
        if !audio.echoCancelling && audio.isPlaying { return }
        if let m = try? Live.audio(pcm) { live.send(m) }
    }

    private func tickFrame() {
        micLevel = settings.muted ? 0 : audio.micLevel
        voiceLevel = audio.outLevel
        // the conversation's clock, about twice a second
        if now - lastTick >= 0.5 { lastTick = now; input(.tick) }
        if !c.inConversation, ears.due { refreshEars() }
    }

    private func refreshEars() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            await ears.refresh()
            refreshing = false
        }
    }

    private func publish() {
        phase = c.phase
        heard = c.heard
        said = c.said
        jobs = c.jobs
    }
}
#endif
