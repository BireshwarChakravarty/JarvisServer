import AVFoundation
import CoreMedia
import Foundation
import Speech

/// Turns microphone audio into words, on this Mac.
///
/// On macOS 26 and later this is Apple's new SpeechAnalyzer (fast, accurate, no time limit, and no
/// extra permission beyond the microphone). On older systems it is the on-device SFSpeechRecognizer.
/// Either way the listener sees one thing: the text of what is being said right now, updated as
/// the words arrive, plus a signal when a phrase is final.
protocol Transcriber: AnyObject {
    /// (text of the current phrase, is it final). Called on the main queue.
    var onText: ((String, Bool) -> Void)? { get set }
    var onFailure: ((String) -> Void)? { get set }
    var name: String { get }
    func start() async throws
    func feed(_ buffer: AVAudioPCMBuffer)
    /// The phrase being heard has been used (or is stale): drop the rest of it, including its final
    /// version, so it can't be acted on twice.
    func discardCurrentPhrase()
    /// The speaker seems to have finished: ask the recogniser to finish the phrase now (recognisers
    /// often hold back the last word until then). `done` gets the final text if the recogniser gives
    /// it here, or nil once any final has gone through `onText` (or after a short wait).
    func finishPhrase(_ done: @escaping (String?) -> Void)
    func stop()
}

enum Ears {
    /// The best recogniser this Mac has.
    static func make() -> Transcriber {
        if #available(macOS 26.0, *), SpeechTranscriber.isAvailable {
            return ModernTranscriber()
        }
        return LegacyTranscriber()
    }
}

// MARK: - macOS 26+: SpeechAnalyzer

@available(macOS 26.0, *)
final class ModernTranscriber: Transcriber {
    var onText: ((String, Bool) -> Void)?
    var onFailure: ((String) -> Void)?
    let name = "SpeechAnalyzer"

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var stopped = false
    private var dropUntil: Date?

    func start() async throws {
        stopped = false
        let wanted = Locale.current.language.languageCode?.identifier == "en" ? Locale.current : Locale(identifier: "en-GB")
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw NSError(domain: "JARVIS.ears", code: 1, userInfo: [NSLocalizedDescriptionKey: "No English speech model on this Mac"]) }

        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            Log.info("ears", "downloading Apple's speech model for \(locale.identifier)…")
            try await request.downloadAndInstall()
            Log.info("ears", "speech model installed")
        }
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw NSError(domain: "JARVIS.ears", code: 2, userInfo: [NSLocalizedDescriptionKey: "Speech model has no usable audio format"])
        }
        let a = SpeechAnalyzer(modules: [t])
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        lock.lock()
        transcriber = t; analyzer = a; continuation = cont; format = fmt; converter = nil
        lock.unlock()

        resultsTask = Task { [weak self] in
            do {
                for try await r in t.results {
                    let text = String(r.text.characters)
                    let final = r.isFinal
                    if let self, let d = self.dropping() {
                        if Date() < d { if final { self.setDrop(nil) }; continue }
                        self.setDrop(nil)
                    }
                    let waiter = final ? self?.takeWaiter() : nil
                    DispatchQueue.main.async { self?.onText?(text, final); waiter?(nil) }
                }
            } catch {
                guard let self, !self.stopped else { return }
                let msg = error.localizedDescription
                Log.warn("ears", "speech analyzer stopped: \(msg)")
                DispatchQueue.main.async { self.onFailure?(msg) }
            }
        }
        try await a.prepareToAnalyze(in: fmt)
        try await a.start(inputSequence: stream)
        Log.info("ears", "listening with SpeechAnalyzer (\(locale.identifier), \(Int(fmt.sampleRate)) Hz)")
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let fmt = format, cont = continuation
        if let fmt, buffer.format != fmt, converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: fmt)
            converter?.primeMethod = .none
        }
        let conv = converter
        lock.unlock()
        guard let fmt, let cont else { return }
        if buffer.format == fmt { cont.yield(AnalyzerInput(buffer: buffer)); return }
        guard let conv, let out = AudioEngine.convert(buffer, with: conv, to: fmt) else { return }
        cont.yield(AnalyzerInput(buffer: out))
    }

    func discardCurrentPhrase() { setDrop(Date().addingTimeInterval(3)) }

    private var finishWaiter: ((String?) -> Void)?

    func finishPhrase(_ done: @escaping (String?) -> Void) {
        lock.lock(); let a = analyzer; finishWaiter = done; lock.unlock()
        guard let a else { takeWaiter()?(nil); return }
        Task { try? await a.finalize(through: nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.takeWaiter()?(nil) }
    }

    private func takeWaiter() -> ((String?) -> Void)? {
        lock.lock(); defer { lock.unlock() }
        let w = finishWaiter; finishWaiter = nil
        return w
    }
    private func dropping() -> Date? { lock.lock(); defer { lock.unlock() }; return dropUntil }
    private func setDrop(_ d: Date?) { lock.lock(); dropUntil = d; lock.unlock() }

    func stop() {
        stopped = true
        lock.lock()
        let a = analyzer, cont = continuation
        analyzer = nil; transcriber = nil; continuation = nil
        lock.unlock()
        cont?.finish()
        resultsTask?.cancel()
        resultsTask = nil
        if let a { Task { await a.cancelAndFinishNow() } }
    }
}

// MARK: - older macOS: SFSpeechRecognizer, on-device

final class LegacyTranscriber: NSObject, Transcriber {
    var onText: ((String, Bool) -> Void)?
    var onFailure: ((String) -> Void)?
    let name = "SFSpeechRecognizer"

    private let recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) ?? SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var started = Date()
    private var running = false
    private var restarting = false
    private var generation = 0
    private var failures = 0
    private var finishing: (gen: Int, done: (String?) -> Void)?
    private var finishingTask: SFSpeechRecognitionTask?
    private let lock = NSLock()

    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { s in c.resume(returning: s == .authorized) }
        }
    }

    func start() async throws {
        guard await LegacyTranscriber.authorize() else {
            throw NSError(domain: "JARVIS.ears", code: 3, userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't allowed (System Settings › Privacy & Security › Speech Recognition)"])
        }
        guard let recognizer, recognizer.isAvailable else {
            throw NSError(domain: "JARVIS.ears", code: 4, userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't available"])
        }
        running = true
        begin()
        Log.info("ears", "listening with SFSpeechRecognizer (on-device: \(recognizer.supportsOnDeviceRecognition))")
    }

    /// One recognition request; replaced after each final result and every 50 s, since a request
    /// isn't meant to run forever.
    private func begin() {
        guard running, let recognizer else { return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        r.addsPunctuation = true
        r.contextualStrings = ["Jarvis", "Hey Jarvis"]
        r.taskHint = .dictation
        lock.lock(); request = r; started = Date(); restarting = false; generation += 1; let gen = generation; lock.unlock()
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            guard let self else { return }
            self.lock.lock()
            let current = gen == self.generation
            let closing = self.finishing?.gen == gen
            self.lock.unlock()
            if closing {
                // the request we asked to finish: its final text is the whole request
                if let result, result.isFinal { self.completeFinish(gen, result.bestTranscription.formattedString) }
                else if error != nil { self.completeFinish(gen, nil) }
                return
            }
            guard current else { return }           // a replaced request's late results
            if let result {
                self.lock.lock(); self.failures = 0; self.lock.unlock()
                let text = result.bestTranscription.formattedString
                let final = result.isFinal
                DispatchQueue.main.async { self.onText?(text, final) }
                if final { self.restart() }
            } else if let error {
                let code = (error as NSError).code
                // 1110 "no speech detected" and 216/301 cancellations are routine
                let routine = [1110, 216, 301, 203].contains(code)
                self.lock.lock()
                if !routine { self.failures += 1 } else { self.failures = 0 }
                let n = self.failures
                self.lock.unlock()
                if !routine && (n == 1 || n % 10 == 0) { Log.warn("ears", "recogniser: \(error.localizedDescription) (\(code)), attempt \(n)") }
                if code == 201 && n == 3 {
                    DispatchQueue.main.async { self.onFailure?("Dictation is turned off. Turn it on in System Settings › Keyboard › Dictation so JARVIS can hear you.") }
                    return
                }
                // back off when it keeps failing, rather than retrying many times a second
                self.restart(after: routine ? 0.05 : min(30, 0.25 * pow(2, Double(min(n, 8)))))
            }
        }
    }

    private func restart(after delay: Double = 0.05) {
        guard Thread.isMainThread else { DispatchQueue.main.async { [weak self] in self?.restart(after: delay) }; return }
        lock.lock()
        restarting = true
        request?.endAudio()
        request = nil
        lock.unlock()
        task?.cancel()
        task = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.begin() }
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let r = request
        let old = !restarting && Date().timeIntervalSince(started) > 50
        if old { restarting = true }
        lock.unlock()
        r?.append(buffer)
        if old { DispatchQueue.main.async { [weak self] in self?.restart() } }
    }

    func finishPhrase(_ done: @escaping (String?) -> Void) {
        lock.lock()
        let gen = generation
        let r = request
        finishing = (gen, done)
        request = nil                    // the microphone moves to a fresh request at once
        restarting = true
        lock.unlock()
        finishingTask = task
        task = nil
        r?.endAudio()
        // the recogniser runs one request at a time: starting the next now would cancel this one
        // before it delivers its last words, so the next begins once this one has finished
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in self?.completeFinish(gen, nil) }
    }

    private func completeFinish(_ gen: Int, _ text: String?) {
        lock.lock()
        guard let f = finishing, f.gen == gen else { lock.unlock(); return }
        finishing = nil
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.finishingTask?.cancel()
            self?.finishingTask = nil
            self?.begin()
            f.done(text)
        }
    }

    func discardCurrentPhrase() {
        lock.lock(); generation += 1; lock.unlock()      // ignore the old request from now on
        DispatchQueue.main.async { [weak self] in self?.restart() }
    }

    func stop() {
        running = false
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        task?.cancel(); task = nil
    }
}
