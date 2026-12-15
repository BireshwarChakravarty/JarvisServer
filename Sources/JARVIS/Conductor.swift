#if os(macOS)
import AVFoundation
import Foundation
import JarvisKit
import Network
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
    /// The last six seconds of sound (yours while you talk, his while he speaks), for the voice ring.
    private(set) var history: [Float] = Array(repeating: 0, count: 120)

    let settings: Settings
    @ObservationIgnored private var c = Conversation()
    @ObservationIgnored var audio = AudioEngine()
    @ObservationIgnored let ears = Ears()
    @ObservationIgnored private let live = LiveClient()
    @ObservationIgnored var brain: Brain!
    /// His hands: the tools Claude Code uses, served from inside the app.
    let hands: MacHands
    @ObservationIgnored let handsServer: HandsServer
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var woke = false
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private let started = Date()
    @ObservationIgnored private var lastTick: Double = 0
    @ObservationIgnored private var startedListening = false
    @ObservationIgnored private let localVoice = LocalVoice()
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var online = true
    /// While the Mac check runs, what the ears hear goes to it instead of the conversation.
    @ObservationIgnored var earsHook: ((String) -> Void)?
    /// While the Mac check runs, the brain's events for its own job go to it.
    @ObservationIgnored var brainHook: ((String, ClaudeStream.Event) -> Bool)?
    /// While a check runs, a failed job of its own goes to it.
    @ObservationIgnored var brainFailHook: ((String, String) -> Bool)?

    init(settings: Settings) {
        self.settings = settings
        let hands = MacHands(timeZone: { .current }, city: { [weak settings] in
            guard let c = settings?.city, !c.isEmpty else { return nil }
            return c
        })
        self.hands = hands
        let server = HandsServer { name, args in await hands.run(name, args) }
        handsServer = server
        server.start()
        brain = Brain { [weak settings] in settings?.character ?? Character() }
        brain.mcpConfig = { server.mcpConfig }
        hands.announce = { [weak self] note in self?.input(.announce(note)) }
        brain.onEvent = { [weak self] id, e in
            guard let self else { return }
            if let hook = self.brainHook, hook(id, e) { return }
            self.input(.brain(jobID: id, e))
        }
        brain.onFailed = { [weak self] id, why in
            guard let self else { return }
            if let hook = self.brainFailHook, hook(id, why) { return }
            self.input(.brainFailed(jobID: id, reason: why))
        }
        live.onEvent = { [weak self] e in self?.input(.live(e)) }
        live.onClosed = { [weak self] why in self?.input(.liveClosed(reason: why)) }
        ears.onText = { [weak self] text in
            guard let self else { return }
            if let hook = self.earsHook { hook(text) } else { self.input(.heardOnMac(text)) }
        }
        ears.onProblem = { [weak self] why in
            Log.info("ears", why)
            self?.blocker = why
        }
        network.pathUpdateHandler = { @Sendable [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.online = path.status == .satisfied
                Log.info("app", self.online ? "online" : "offline")
                self.updateVoice()
            }
        }
        network.start(queue: .main)
        wire(audio)
    }

    var now: Double { Date().timeIntervalSince(started) }

    private func wire(_ a: AudioEngine) {
        a.onDrained = { [weak self] in self?.input(.playbackDrained) }
        a.onMic = { [weak self] pcm, buffer in
            Task { @MainActor in self?.mic(pcm, buffer) }
        }
    }

    /// Starts audio away from the main thread, with a time limit: with echo cancellation if this
    /// Mac's devices allow it, and without if it fails or hangs. Each attempt builds its engine on
    /// a background thread too, so even a wedged audio system can't freeze the window.
    private func startAudio() async -> String? {
        // the build's virtual sound card can't do voice processing (it hangs); real Macs can
        let tryEcho = ProcessInfo.processInfo.environment["JARVIS_ECHO_CANCELLATION"] != "off"
        let microphone = !Self.testSpeech
        for echo in tryEcho ? [true, false] : [false] {
            let box = EngineBox()
            let outcome = await Self.within(6) {
                let e = AudioEngine()
                box.engine = e
                try e.start(echoCancellation: echo, microphone: microphone)
            }
            switch outcome {
            case .finished(nil):
                guard let e = box.engine else { continue }
                audio = e
                wire(e)
                echoCancelling = e.echoCancelling
                return nil
            case .finished(let error?):
                Log.info("audio", "couldn't start\(echo ? " with echo cancellation" : ""): \(error.localizedDescription)")
            case .timedOut:
                Log.info("audio", "didn't start within 6 seconds\(echo ? " with echo cancellation" : "")")
            }
            if !microphone, let e = box.engine {
                // speaker only, for the build's check: keep this engine for the recorded speech
                audio = e
                wire(e)
                return "The speaker couldn't be started."
            }
        }
        return "The microphone and speakers couldn't be started."
    }

    final class EngineBox: @unchecked Sendable { var engine: AudioEngine? }

    /// The build's end-to-end check supplies recorded speech instead of a microphone.
    static var testSpeech: Bool { ProcessInfo.processInfo.environment["JARVIS_TEST_SPEECH"] != nil }

    enum Outcome: Sendable { case finished((any Error)?), timedOut }

    /// Runs blocking work on another thread; gives up waiting after `seconds`.
    nonisolated static func within(_ seconds: Double, _ work: @escaping @Sendable () throws -> Void) async -> Outcome {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<Outcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var failure: (any Error)?
                do { try work() } catch { failure = error }
                if once.claim() { c.resume(returning: .finished(failure)) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if once.claim() { c.resume(returning: .timedOut) }
            }
        }
    }

    /// Asks for the microphone, starts listening for his name, and starts the clock.
    func start() async {
        guard !startedListening else { return }
        startedListening = true
        let mic = Self.testSpeech ? .authorized : AVCaptureDevice.authorizationStatus(for: .audio)
        Log.info("app", "starting; microphone permission: \(Self.testSpeech ? "not needed (recorded speech)" : Self.describe(mic))")
        if mic == .denied || mic == .restricted {
            blocker = "JARVIS needs the microphone. Allow it in System Settings › Privacy & Security › Microphone."
            return
        }
        if mic == .notDetermined {
            // Starting the microphone shows macOS's question; don't freeze waiting for the answer.
            // When it's allowed, restart the audio so the microphone delivers sound.
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable ok in
                Task { @MainActor in self.micAnswered(ok) }
            }
        }
        SFSpeechRecognizer.requestAuthorization { @Sendable status in
            Log.info("app", "speech recognition permission: \(status == .authorized ? "allowed" : "not allowed (\(status.rawValue))")")
        }
        if let problem = await startAudio() {
            blocker = problem
            // the build's check feeds recorded speech straight to the ears, speaker or not
            if !Self.testSpeech { return }
        }
        Log.info("audio", "engine started, echo cancellation \(audio.echoCancelling ? "on" : "off")")
        await ears.start()
        Log.info("ears", ears.listening ? "listening for his name" : "not listening")
        if let path = ProcessInfo.processInfo.environment["JARVIS_TEST_SPEECH"] {
            try? await Task.sleep(for: .seconds(3))
            do { try audio.inject(URL(fileURLWithPath: path)); Log.info("test", "speech played into the microphone path") }
            catch { Log.info("test", "couldn't play the test speech: \(error.localizedDescription)") }
            // Where the build machine can't permit speech recognition at all, the test's written
            // transcript stands in for the ears (said plainly in the log); everything after the
            // ears is still the real thing.
            if SFSpeechRecognizer.authorizationStatus() != .authorized, !SpeechTranscriber.isAvailable,
               let heard = ProcessInfo.processInfo.environment["JARVIS_TEST_HEARD"] {
                try? await Task.sleep(for: .seconds(2.5))
                Log.info("test", "speech recognition isn't permitted on this machine; using the test transcript")
                input(.heardOnMac(heard))
            }
        }
        if settings.muted { input(.mute(true)) }
        updateVoice()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickFrame() }
        }
    }

    private func micAnswered(_ ok: Bool) {
        Log.info("app", "microphone \(ok ? "allowed" : "not allowed")")
        guard ok else {
            blocker = "JARVIS needs the microphone. Allow it in System Settings › Privacy & Security › Microphone."
            return
        }
        audio.stop()
        Task { if let problem = await startAudio() { blocker = problem } }
    }

    func stop() {
        timer?.invalidate()
        live.disconnect()
        brain.shutdown()
        audio.stop()
    }

    // MARK: Inputs from the screen

    func ask(_ text: String) { input(.typed(text)) }

    /// Stop: he stops talking at once.
    func hush() { input(.hush) }

    /// The keyboard shortcut: talk to him (or, pressed again, that's all).
    func summon() { input(.summon) }

    func setMuted(_ on: Bool) {
        settings.muted = on
        input(.mute(on))
    }

    func keyChanged() { updateVoice() }

    /// The Gemini voice needs a key and the internet; without them he answers in the Mac's own voice.
    private func updateVoice() {
        let hasKey = settings.geminiKey != nil
        c.voiceAvailable = hasKey && online
        if !hasKey { blocker = "Add your free Gemini key in Settings for his natural voice. Until then he uses the Mac's own." }
        else if blocker?.hasPrefix("Add your free Gemini key") == true { blocker = nil }
    }

    // MARK: The loop

    private func input(_ i: Conversation.Input) {
        if case .heardOnMac = i, c.phase == .standby || c.phase == .off { woke = true }
        let before = c.inConversation
        let was = c.phase
        let effects = c.handle(i, now: now)
        Self.log(i)
        if c.phase != was { Log.info("state", "\(Look.word(c.phase))") }
        for e in effects { perform(e) }
        // online, the voice hears the request itself: start the ears afresh so the same "Jarvis"
        // isn't heard twice. Offline, the ears must keep listening to hear the rest of the request.
        if case .heardOnMac = i, c.inConversation, !before, c.voiceAvailable { refreshEars() }
        if before, !c.inConversation { refreshEars() }
        publish()
    }

    private func perform(_ e: Conversation.Effect) {
        switch e {
        case .connectLive(let resume):
            Log.info("voice", resume == nil ? "connecting" : "resuming")
            guard let key = settings.geminiKey else {
                input(.liveClosed(reason: "Add your free Gemini key in Settings so he can talk."))
                return
            }
            let setup = Live.Setup(voice: settings.voice, languageCode: "en-GB",
                                   instruction: settings.character.voice(now: Date()),
                                   tools: Conversation.voiceTools, resumeHandle: resume, options: settings.voiceOptions)
            live.connect(key: key, setup: setup)
        case .disconnectLive:
            live.disconnect()
        case .voice(let m):
            live.send(m)
        case .streamMic(let on):
            if on, woke {
                // "Jarvis, …" arrives whole: start with the last few seconds
                let pre = audio.recent(2.5)
                if !pre.isEmpty { live.sendAudio(pre) }
            }
            woke = false
        case .play(let pcm):
            audio.play(pcm)
        case .stopPlayback:
            audio.stopPlayback()
        case .startJob(let id, let request):
            Log.info("brain", "\(id) asked: \(request)")
            brain.submit(id: id, request: request)
        case .cancelJob(let id):
            brain.cancel(id: id)
        case .handsCall(let id, let name, let args):
            Log.info("voice", "quick \(name)")
            Task {
                let reply = await hands.run(name, args)
                Log.info("hands", "\(name): \(reply.isError ? "problem: " : "")\(reply.text.prefix(200))")
                input(.handsResult(id: id, reply: reply))
            }
        case .speakLocally(let line):
            Log.info("said", line)
            Task {
                let pcm = await localVoice.render(line)
                if pcm.isEmpty { input(.playbackDrained) } else { audio.play(pcm) }
            }
        }
    }

    /// Microphone audio: to the ears always (for his name), to the voice only in a conversation.
    private func mic(_ pcm: Data, _ buffer: AVAudioPCMBuffer) {
        ears.feed(buffer)
        guard c.inConversation, live.isOpen, !settings.muted else { return }
        // without echo cancellation he'd hear himself: don't send while he's speaking
        if !audio.echoCancelling && audio.isPlaying { return }
        live.sendAudio(pcm)
    }

    private func tickFrame() {
        micLevel = settings.muted ? 0 : audio.micLevel
        voiceLevel = audio.outLevel
        let sound = phase == .speaking ? voiceLevel : (phase == .standby || phase == .off ? 0 : micLevel)
        history.removeFirst()
        history.append(sound)
        // the conversation's clock, about twice a second
        if now - lastTick >= 0.5 { lastTick = now; input(.tick) }
        if !c.inConversation, ears.due { refreshEars() }
    }

    private func refreshEars() {
        Log.info("ears", "refresh")
        guard !refreshing else { return }
        refreshing = true
        Task {
            await ears.refresh()
            refreshing = false
        }
    }

    static func describe(_ s: AVAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "allowed"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }

    /// The log: what was heard and done, never audio or keys.
    static func log(_ i: Conversation.Input) {
        switch i {
        case .heardOnMac: break
        case .typed(let t): Log.info("typed", t)
        case .live(let e):
            switch e {
            case .ready: Log.info("voice", "ready")
            case .heard(let t): Log.info("heard", t)
            case .said(let t): Log.info("said", t)
            case .interrupted: Log.info("voice", "interrupted")
            case .turnComplete: Log.info("voice", "turn complete")
            case .toolCall(let call): Log.info("voice", "tool \(call.name): \(call.args["request"]?.string ?? "")")
            case .toolCancelled(let ids): Log.info("voice", "cancelled \(ids.joined(separator: ","))")
            case .goAway(let s): Log.info("voice", "going away in \(s.map { String($0) } ?? "?") s")
            case .resumable: Log.info("voice", "resumable")
            default: break
            }
        case .liveClosed(let why): Log.info("voice", "closed\(why.map { ": \($0)" } ?? "")")
        case .brain(let id, let e):
            switch e {
            case .started(_, let model): Log.info("brain", "\(id) started (\(model ?? "default model"))")
            case .tool(let n): Log.info("brain", "\(id) using \(n)")
            case .done(let r, let ok): Log.info("brain", "\(id) \(ok ? "done" : "failed"): \(r)")
            case .retrying(let why, let n): Log.info("brain", "\(id) retrying (\(why), attempt \(n))")
            case .text: break
            }
        case .brainFailed(let id, let why): Log.info("brain", "\(id) failed: \(why)")
        case .playbackDrained, .tick: break
        case .hush: Log.info("voice", "stopped by you")
        case .announce(let note): Log.info("voice", "telling you: \(note)")
        case .summon: Log.info("voice", "shortcut")
        case .handsResult: break
        case .mute(let on): Log.info("mic", on ? "off" : "on")
        }
    }

    /// Shows a moment of a conversation without one happening (for photographs of the window).
    func preview(_ phase: Phase, heard: String, said: String, jobs: [Job], level: Float) {
        timer?.invalidate()
        blocker = nil
        self.phase = phase
        self.heard = heard
        self.said = said
        self.jobs = jobs
        micLevel = phase == .listening ? level : 0
        voiceLevel = phase == .speaking ? level : 0
        let sounding = phase == .listening || phase == .speaking
        history = (0..<120).map { (i: Int) -> Float in
            guard sounding else { return 0 }
            let x = Double(i)
            let shape: Double = abs(sin(x * 0.37) * cos(x * 0.11))
            return level * Float(0.35 + 0.65 * shape)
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
