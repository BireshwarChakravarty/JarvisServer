import AVFoundation
import Foundation
import JarvisCore

/// One spoken conversation with Gemini Live: microphone in, JARVIS's natural voice out, tools in
/// between. It starts when the wake word is heard and ends when the user says goodbye or goes quiet.
final class LiveConversation {
    enum End: Equatable {
        case finished
        case failed(Live.Failure, String)
        /// Couldn't connect at all: the caller should handle this request on-device instead.
        case unavailable(Live.Failure, String)
    }

    var onEnd: ((End) -> Void)?
    var onHeard: ((String) -> Void)?
    var onSaid: ((String) -> Void)?
    var onState: ((String) -> Void)?
    /// His words so far in the current reply (live captions).
    var onSaying: ((String) -> Void)?
    /// A finished exchange (what was heard, what he said), for the history.
    var onTurn: ((String, String) -> Void)?
    /// Every tool Gemini calls (for the log and the self-test).
    var onToolCall: ((String) -> Void)?

    private let audio: AudioEngine
    private let tools: ToolKit
    private let brain: Brain
    private let instructions: String
    private var socket: GeminiSocket?
    private var resumeHandle: String?
    private var model = ""
    private(set) var ready = false
    private var everConnected = false
    private var ended = false

    private let micLock = NSLock()
    private var pendingAudio = Data()
    /// Keeps him from hearing (and answering) his own voice.
    private var gate = EchoGate()
    private var lastActivity = Date()
    private var modelSpeaking = false
    private var idleTimer: Timer?
    private var brainCalls: Set<String> = []
    private var confirmWaiter: CheckedContinuation<Bool, Never>?
    private var farewell = false
    private var heard = "", said = ""

    static var preferredModel: String {
        get { UserDefaults.standard.string(forKey: "liveModel") ?? Live.models[0] }
        set { UserDefaults.standard.set(newValue, forKey: "liveModel") }
    }

    init(audio: AudioEngine, tools: ToolKit, brain: Brain, instructions: String) {
        self.audio = audio
        self.tools = tools
        self.brain = brain
        self.instructions = instructions
    }

    // MARK: connecting

    /// Connects (trying each model) and starts streaming. `prebuffer` is the audio from just before
    /// the wake word was recognised, so the whole request reaches Gemini.
    func start(prebuffer: Data) {
        micLock.lock(); pendingAudio = prebuffer; micLock.unlock()
        Task { await connect(resume: false) }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkIdle() }
    }

    private func connect(resume: Bool) async {
        guard let key = Settings.shared.geminiKey else {
            await MainActor.run { finish(.unavailable(.badKey, "There's no Gemini key")) }
            return
        }
        var order = Live.models
        if !resume, let i = order.firstIndex(of: LiveConversation.preferredModel) { order.insert(order.remove(at: i), at: 0) }
        if resume { order = [model] }
        var lastFailure: GeminiSocket.Failure = .timeout
        for m in order {
            let s = GeminiSocket()
            let cfg = Live.Config(model: m, voice: Settings.shared.voice, instructions: instructions,
                                  tools: Tools.forVoice, resumeHandle: resume ? resumeHandle : nil)
            s.onEvent = { [weak self] e in self?.handle(e) }
            s.onClose = { [weak self, weak s] f in
                guard let self, let s, s === self.socket else { return }
                self.socketClosed(f)
            }
            do {
                let t0 = Date()
                try await s.connect(key: key, config: cfg)
                await MainActor.run {
                    self.micLock.lock()
                    let old = self.socket
                    self.socket = s
                    self.ready = true
                    self.micLock.unlock()
                    old?.close()
                    self.model = m
                    self.everConnected = true
                    LiveConversation.preferredModel = m
                    Log.info("live", "connected to \(m) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms\(resume ? " (resumed)" : "")")
                    self.flushPending()
                    self.onState?("listening")
                }
                return
            } catch let f as GeminiSocket.Failure {
                lastFailure = f
                Log.warn("live", "\(m): \(f.description)")
                s.close()
                if f.kind == .model || f.kind == .setup { continue }   // try the next model
                break
            } catch {
                Log.warn("live", "\(m): \(error.localizedDescription)")
                s.close()
                break
            }
        }
        let f = lastFailure
        await MainActor.run {
            if self.everConnected { self.finish(.failed(f.kind, Live.explain(f.kind))) }
            else { self.finish(.unavailable(f.kind, Live.explain(f.kind))) }
        }
    }

    private func socketClosed(_ f: GeminiSocket.Failure?) {
        micLock.lock(); ready = false; micLock.unlock()
        guard !ended else { return }
        if let f { Log.warn("live", "connection closed: \(f.description)") }
        if farewell { finish(.finished); return }
        // the server closes connections after about ten minutes; carry on where we were
        if resumeHandle != nil {
            Task { await connect(resume: true) }
        } else {
            finish(.failed(f?.kind ?? .network, Live.explain(f?.kind ?? .network)))
        }
    }

    // MARK: microphone

    /// Microphone audio (16-bit, 16 kHz), from the audio thread.
    func feed(_ pcm16: Data) {
        guard !ended else { return }
        let rms = EchoGate.rms(pcm16: pcm16)
        let playing = audio.isPlaying || modelSpeaking
        micLock.lock()
        // while he speaks, only you talking clearly over him gets through; otherwise silence goes instead
        let through = gate.pass(rms: rms, playing: playing, now: Date().timeIntervalSinceReferenceDate)
        let chunk = through ? pcm16 : Data(count: pcm16.count)
        if ready, let s = socket {
            micLock.unlock()
            s.send(Live.audio(chunk))
        } else {
            pendingAudio.append(pcm16)
            if pendingAudio.count > 16000 * 2 * 12 { pendingAudio.removeFirst(pendingAudio.count - 16000 * 2 * 12) }
            micLock.unlock()
        }
    }

    private func flushPending() {
        micLock.lock()
        let d = pendingAudio
        pendingAudio = Data()
        let s = socket
        micLock.unlock()
        guard let s, !d.isEmpty else { return }
        for piece in Live.chunks(d, size: 16000 * 2 / 10) { s.send(Live.audio(piece)) }    // 100 ms pieces
    }

    // MARK: events

    private func handle(_ e: Live.Event) {
        switch e {
        case .audio(let d, let rate):
            if !modelSpeaking { modelSpeaking = true; onState?("speaking") }
            audio.play(pcm16: d, rate: rate)
            lastActivity = Date()
        case .interrupted:
            audio.flush()
            modelSpeaking = false
            said = ""
            onState?("listening")
        case .turnComplete:
            modelSpeaking = false
            lastActivity = Date()
            if !said.isEmpty { onSaid?(said); Log.info("live", "said: \(said.prefix(200))") }
            if !heard.isEmpty { Log.info("live", "heard: \(heard.prefix(200))") }
            if !said.isEmpty || !heard.isEmpty { onTurn?(heard, said) }
            said = ""
            heard = ""
            onState?("listening")
        case .inputTranscript(let t):
            heard += t
            lastActivity = Date()
            onHeard?(heard)
        case .outputTranscript(let t):
            said += t
            onSaying?(said)
        case .toolCall(let calls):
            for c in calls { run(c) }
        case .toolCallCancellation(let ids):
            for id in ids { brainCalls.remove(id) }
        case .goAway(let left):
            Log.info("live", "server will close in \(left) s; reconnecting")
            if resumeHandle != nil, !ended {
                micLock.lock()
                let old = socket
                ready = false
                socket = nil
                micLock.unlock()
                old?.close()
                Task { await connect(resume: true) }
            }
        case .resumeHandle(let h):
            resumeHandle = h
        case .error(let m):
            Log.warn("live", "server error: \(m)")
        case .text, .generationComplete, .setupComplete, .voiceActivityStart:
            break
        }
    }

    private func respond(_ call: Live.FunctionCall, _ text: String, _ scheduling: Live.Scheduling?) {
        socket?.send(Live.toolResponse(id: call.id, name: call.name, result: text, scheduling: scheduling))
    }

    private func run(_ call: Live.FunctionCall) {
        lastActivity = Date()
        onToolCall?(call.name)
        Log.info("live", "tool: \(call.name) \(call.args.text.prefix(200))")
        let asyncTools = model.hasPrefix("gemini-3.8")
        switch call.name {
        case "end_conversation":
            farewell = true
            respond(call, "Goodbye said; the conversation is ending.", .silent)
            waitForSilenceThenEnd()
        case "answer_confirmation":
            let yes = call.args["approved"]?.bool ?? false
            confirmWaiter?.resume(returning: yes)
            confirmWaiter = nil
            respond(call, yes ? "Thank you; going ahead." : "Understood; it won't be done.", .silent)
        case "ask_brain":
            let request = call.args["request"]?.string ?? ""
            brainCalls.insert(call.id)
            onState?("thinking")
            Log.info("live", "asking the brain: \(request.prefix(200))")
            brain.ask(request) { [weak self] answer, isError in
                guard let self, self.brainCalls.remove(call.id) != nil, !self.ended else { return }
                let text = isError ? "The brain couldn't do it: \(answer)" : answer
                self.respond(call, text, asyncTools ? .whenIdle : nil)
                self.lastActivity = Date()
            }
        default:
            Task {
                let (text, _) = await tools.run(call.name, call.args, caller: .voice)
                await MainActor.run { self.respond(call, text, asyncTools ? .interrupt : nil) }
            }
        }
    }

    /// Asks the user a yes/no question for the brain, through the conversation.
    func confirm(_ question: String) async -> Bool {
        guard ready, socket != nil else { return false }
        return await withCheckedContinuation { c in
            DispatchQueue.main.async {
                self.confirmWaiter?.resume(returning: false)
                self.confirmWaiter = c
                self.lastActivity = Date()
                self.socket?.send(Live.text("[A note from JARVIS's brain, not said by the user] Before I continue, ask the user exactly this and wait for their answer, then call answer_confirmation: \(question)"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                    if let w = self?.confirmWaiter { self?.confirmWaiter = nil; w.resume(returning: false) }
                }
            }
        }
    }

    /// The user answered on screen instead of out loud.
    func resolveConfirmation(_ yes: Bool) {
        guard let w = confirmWaiter else { return }
        confirmWaiter = nil
        w.resume(returning: yes)
        socket?.send(Live.text("[A note from JARVIS, not said by the user] The user answered \(yes ? "yes" : "no") on screen. Acknowledge it in a few words and carry on."))
    }

    /// Something JARVIS should say now (a timer went off).
    func announce(_ text: String) {
        lastActivity = Date()
        socket?.send(Live.text("[A note from JARVIS, not said by the user] Tell the user this now, briefly and naturally: \(text)"))
    }

    /// A typed request.
    func send(text: String) {
        lastActivity = Date()
        socket?.send(Live.text(text))
    }

    // MARK: ending

    private func checkIdle() {
        guard !ended else { return }
        if modelSpeaking || audio.isPlaying || !brainCalls.isEmpty || confirmWaiter != nil { lastActivity = Date(); return }
        if Date().timeIntervalSince(lastActivity) > 15 {
            Log.info("live", "quiet for 15 s; ending the conversation")
            finish(.finished)
        }
    }

    private func waitForSilenceThenEnd() {
        var waited = 0.0
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            waited += 0.25
            if (!self.audio.isPlaying && !self.modelSpeaking && waited > 1) || waited > 12 {
                t.invalidate()
                self.finish(.finished)
            }
        }
    }

    func finish(_ how: End) {
        guard !ended else { return }
        ended = true
        idleTimer?.invalidate()
        idleTimer = nil
        confirmWaiter?.resume(returning: false)
        confirmWaiter = nil
        micLock.lock()
        let s = socket
        ready = false
        socket = nil
        micLock.unlock()
        s?.close()
        onEnd?(how)
    }
}
