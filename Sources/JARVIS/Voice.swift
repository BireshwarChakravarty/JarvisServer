import AVFoundation
import Foundation
import JarvisCore

/// JARVIS's on-device voice: Apple's best installed English voice, played through the shared
/// engine (so echo cancellation knows what he's saying). Used when Gemini isn't available.
final class LocalVoice: NSObject {
    private let synth = AVSpeechSynthesizer()
    private let audio: AudioEngine
    private var queued = 0
    private let lock = NSLock()
    /// Called on the main queue when everything queued has been spoken.
    var onFinished: (() -> Void)?

    init(audio: AudioEngine) {
        self.audio = audio
        super.init()
    }

    var isSpeaking: Bool {
        lock.lock(); let q = queued; lock.unlock()
        return q > 0 || audio.isPlaying
    }

    /// The best British (else any English) voice installed: premium, then enhanced, then default.
    static func bestVoice(preferred: String = "") -> AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices()
        if !preferred.isEmpty, let v = all.first(where: { $0.identifier == preferred }) { return v }
        func rank(_ v: AVSpeechSynthesisVoice) -> Int {
            var r = 0
            switch v.quality {
            case .premium: r += 300
            case .enhanced: r += 200
            default: r += 100
            }
            if v.language == "en-GB" { r += 50 } else if v.language.hasPrefix("en-") { r += 10 } else { r -= 1000 }
            if v.gender == .male { r += 5 }
            if v.voiceTraits.contains(.isNoveltyVoice) { r -= 2000 }
            return r
        }
        return all.filter { $0.language.hasPrefix("en") }.max { rank($0) < rank($1) }
    }

    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $0.language == "en-GB" ? 1 : 0, $0.name) > ($1.quality.rawValue, $1.language == "en-GB" ? 1 : 0, $1.name) }
    }

    func utterance(_ text: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = LocalVoice.bestVoice(preferred: Settings.shared.localVoiceID)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        u.pitchMultiplier = 0.96
        u.postUtteranceDelay = 0.05
        return u
    }

    /// Speaks text (cleaned for speech). Several calls queue up in order.
    func speak(_ raw: String) {
        let text = SpeechText.clean(raw)
        guard !text.isEmpty else { return }
        lock.lock(); queued += 1; lock.unlock()
        synth.write(utterance(text)) { [weak self] buffer in
            guard let self else { return }
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                // an empty buffer marks the end of this utterance
                self.lock.lock(); self.queued = max(0, self.queued - 1); let q = self.queued; self.lock.unlock()
                if q == 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.checkFinished() } }
                return
            }
            self.audio.play(buffer: pcm)
        }
    }

    func checkFinished() {
        if !isSpeaking { onFinished?() }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        lock.lock(); queued = 0; lock.unlock()
        audio.flush()
    }

    /// Renders speech to buffers without playing it (self-test, and the speech-recognition check).
    static func render(_ text: String, completion: @escaping ([AVAudioPCMBuffer]) -> Void) -> AVSpeechSynthesizer {
        let s = AVSpeechSynthesizer()
        var out: [AVAudioPCMBuffer] = []
        let u = AVSpeechUtterance(string: text)
        u.voice = bestVoice()
        s.write(u) { buffer in
            if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 { out.append(pcm) } else { completion(out) }
        }
        return s
    }
}

/// A Gemini Live connection: one WebSocket to Google, speaking the protocol in JarvisCore.Live.
final class GeminiSocket: NSObject, URLSessionWebSocketDelegate {
    enum Failure: Error, CustomStringConvertible {
        case closed(Live.Failure, code: Int, reason: String)
        case timeout
        var description: String {
            switch self {
            case .closed(let f, let code, let reason): return "\(f) (\(code)) \(reason)"
            case .timeout: return "timed out waiting for Gemini"
            }
        }
        var kind: Live.Failure {
            if case .closed(let f, _, _) = self { return f }
            return .network
        }
    }

    /// Every event from the server, on the main queue.
    var onEvent: ((Live.Event) -> Void)?
    /// The connection ended (nil: we closed it ourselves).
    var onClose: ((Failure?) -> Void)?

    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var setupWaiter: CheckedContinuation<Void, Error>?
    private var closeCode = 0
    private var closeReason = ""
    private var closedByUs = false
    private(set) var ready = false
    private let sendQueue = DispatchQueue(label: "jarvis.gemini.send")
    private let taskLock = NSLock()

    override init() {
        super.init()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    /// Connects and sends the setup; returns once Gemini says the session is ready.
    func connect(key: String, config: Live.Config) async throws {
        let t = session.webSocketTask(with: Live.url(key: key))
        t.maximumMessageSize = 32 * 1024 * 1024
        taskLock.lock(); task = t; taskLock.unlock()
        t.resume()
        receive()
        try await t.send(.string(Live.setup(config).text))
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            DispatchQueue.main.async {
                if self.ready { c.resume(); return }
                if self.finished { c.resume(throwing: Failure.closed(Live.classify(code: self.closeCode, reason: self.closeReason), code: self.closeCode, reason: self.closeReason)); return }
                self.setupWaiter = c
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                    guard let self, let w = self.setupWaiter else { return }
                    self.setupWaiter = nil
                    w.resume(throwing: Failure.timeout)
                }
            }
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let data: Data
                switch message {
                case .data(let d): data = d
                case .string(let s): data = Data(s.utf8)
                @unknown default: data = Data()
                }
                let events = Live.events(from: data)
                DispatchQueue.main.async {
                    for e in events {
                        if e == .setupComplete {
                            self.ready = true
                            self.setupWaiter?.resume(); self.setupWaiter = nil
                        }
                        self.onEvent?(e)
                    }
                }
                self.receive()
            case .failure(let error):
                // the delegate's close callback usually carries the server's reason; give it a moment
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.finish(error: error) }
            }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        self.closeCode = closeCode.rawValue
        self.closeReason = reason.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private var finished = false
    private func finish(error: Error?) {
        guard !finished else { return }
        finished = true
        ready = false
        if closeCode == 0, let t = task { closeCode = t.closeCode.rawValue; if closeReason.isEmpty, let r = t.closeReason { closeReason = String(decoding: r, as: UTF8.self) } }
        let failure: Failure? = closedByUs ? nil
            : .closed(Live.classify(code: closeCode, reason: closeReason.isEmpty ? (error?.localizedDescription ?? "") : closeReason),
                      code: closeCode, reason: closeReason.isEmpty ? (error?.localizedDescription ?? "") : closeReason)
        if let w = setupWaiter {
            setupWaiter = nil
            w.resume(throwing: failure ?? Failure.timeout)
        }
        session.finishTasksAndInvalidate()
        onClose?(failure)
    }

    func send(_ json: JSON) {
        taskLock.lock(); let task = self.task; taskLock.unlock()
        guard let task else { return }
        let text = json.text
        sendQueue.async {
            task.send(.string(text)) { error in
                if let error { Log.warn("gemini", "send failed: \(error.localizedDescription)") }
            }
        }
    }

    func close() {
        closedByUs = true
        taskLock.lock(); let t = task; task = nil; taskLock.unlock()
        t?.cancel(with: .normalClosure, reason: nil)
        ready = false
        session.finishTasksAndInvalidate()              // a URLSession keeps its delegate alive until invalidated
    }
}

/// Everything JARVIS says outside a live conversation (greetings, timers, the briefing, answers to
/// typed requests): in his natural Gemini voice when that's chosen and available, otherwise Apple's
/// on-device voice. A quiet Gemini connection is kept for half a minute after he speaks, so a
/// second line follows straight on.
final class Speaker {
    let local: LocalVoice
    private let audio: AudioEngine
    private var socket: GeminiSocket?
    private var connecting = false
    private var lines: [String] = []
    private var talking = false
    private var discarding = false
    private var watchdog: DispatchWorkItem?
    private var idleClose: DispatchWorkItem?
    private var unavailableUntil = Date.distantPast
    /// Called on the main queue when everything has been said.
    var onFinished: (() -> Void)?

    init(audio: AudioEngine) {
        self.audio = audio
        local = LocalVoice(audio: audio)
        local.onFinished = { [weak self] in self?.checkFinished() }
    }

    /// The natural voice will be used.
    var natural: Bool {
        Settings.shared.voiceMode == "gemini" && Settings.shared.geminiKey != nil && Date() > unavailableUntil && audio.running
    }

    var isSpeaking: Bool { local.isSpeaking || talking || !lines.isEmpty || audio.isPlaying }

    func speak(_ raw: String) {
        let text = SpeechText.clean(raw)
        guard !text.isEmpty else { return }
        guard natural else { local.speak(text); return }
        lines.append(text)
        next()
    }

    private func next() {
        guard !talking, !lines.isEmpty else { return }
        guard let s = socket, s.ready else { if !connecting { connect() }; return }
        let line = lines.removeFirst()
        talking = true
        discarding = false
        idleClose?.cancel()
        s.send(Live.text("Say exactly this, word for word, and nothing else: \(line)"))
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.talking else { return }
            Log.warn("voice", "the natural voice didn't finish a line; carrying on")
            self.talking = false
            self.next()
            self.checkFinished()
        }
        watchdog?.cancel(); watchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: w)
    }

    private func connect() {
        guard let key = Settings.shared.geminiKey else { fallBack(); return }
        connecting = true
        let s = GeminiSocket()
        let cfg = Live.Config(model: LiveConversation.preferredModel, voice: Settings.shared.voice,
                              instructions: "You are the voice of JARVIS, a composed British butler. Speak with a refined \(Settings.shared.accent) accent, warmly and naturally. "
                                + "You'll be given lines to say. Say each line exactly as written, word for word, and nothing else: never answer it, add to it or comment on it.",
                              tools: [])
        s.onEvent = { [weak self] e in self?.handle(e) }
        s.onClose = { [weak self, weak s] _ in
            guard let self, let s, s === self.socket else { return }
            self.socket = nil
            if self.talking { self.talking = false; self.next() }
        }
        Task {
            do {
                try await s.connect(key: key, config: cfg)
                await MainActor.run { self.connecting = false; self.socket = s; self.next() }
            } catch {
                await MainActor.run {
                    self.connecting = false
                    self.unavailableUntil = Date().addingTimeInterval(120)
                    Log.warn("voice", "natural voice unavailable (\(error)); using the on-device voice for now")
                    self.fallBack()
                }
            }
        }
    }

    /// Whatever is waiting is said on-device instead.
    private func fallBack() {
        let waiting = lines
        lines = []
        talking = false
        for l in waiting { local.speak(l) }
        checkFinished()
    }

    private func handle(_ e: Live.Event) {
        switch e {
        case .audio(let d, let rate):
            if !discarding { audio.play(pcm16: d, rate: rate) }
        case .turnComplete:
            watchdog?.cancel()
            talking = false
            discarding = false
            if lines.isEmpty { closeLater(); checkFinished() } else { next() }
        default:
            break
        }
    }

    private func closeLater() {
        idleClose?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.talking, self.lines.isEmpty else { return }
            self.socket?.close(); self.socket = nil
        }
        idleClose = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
    }

    func checkFinished() {
        if !isSpeaking { onFinished?() }
    }

    /// Stops at once (the user talked over him). A line already being generated is thrown away.
    func stop() {
        lines = []
        if talking { discarding = true }
        talking = false
        watchdog?.cancel()
        local.stop()
    }
}
