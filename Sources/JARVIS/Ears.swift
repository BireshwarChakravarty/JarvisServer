#if os(macOS)
@preconcurrency import AVFoundation
import Foundation
import Speech

/// Listens on the Mac, with Apple's on-device speech recognition, for his name. Nothing leaves the
/// Mac here: this only decides when a conversation starts.
///
/// It uses Apple's on-device transcriber where the Mac has it, and Apple's older recogniser (locked
/// to on-device) where it doesn't. Recognition runs continuously, so it's restarted regularly to
/// keep its memory and transcript short.
@MainActor
final class Ears {
    /// Text recognised so far in the current stretch of speech (partial results included).
    var onText: ((String) -> Void)?
    var onProblem: ((String) -> Void)?
    private(set) var listening = false

    // Apple's older recogniser, on-device only, for Macs without the new transcriber
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var legacy = false
    /// Which recogniser is current: messages from one that's been replaced are ignored.
    private var generation = 0

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var started = Date.distantPast
    private let locale: Locale

    init(locale: Locale = Locale(identifier: "en-GB")) {
        self.locale = locale
    }

    /// Prepares recognition for this Mac's language (downloading Apple's model once, if needed).
    func start() async {
        guard !listening else { return }
        if !SpeechTranscriber.isAvailable {
            startLegacy()
            return
        }
        do {
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
                startLegacy(); return
            }
            let t = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
                Log.info("ears", "downloading Apple's speech model for \(supported.identifier)")
                try await req.downloadAndInstall()
            }
            let a = SpeechAnalyzer(modules: [t])
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t])
            let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
            try await a.start(inputSequence: stream)
            transcriber = t
            analyzer = a
            input = cont
            converter = nil
            started = Date()
            listening = true
            results = Task { [weak self] in
                do {
                    for try await r in t.results {
                        let text = String(r.text.characters)
                        await MainActor.run { self?.onText?(text) }
                    }
                } catch {
                    await MainActor.run { self?.onProblem?("Speech recognition stopped: \(error.localizedDescription)") }
                }
            }
        } catch {
            Log.info("ears", "Apple's transcriber couldn't start (\(error.localizedDescription)); using the older recogniser")
            startLegacy()
        }
    }

    /// The older recogniser, kept on the Mac (`requiresOnDeviceRecognition`).
    private func startLegacy() {
        let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        // GitHub's virtual Macs can't recognise speech on-device at all. Only for the build's check
        // (recorded speech, never a microphone) may Apple's servers recognise the test sentence.
        let buildCheck = ProcessInfo.processInfo.environment["JARVIS_TEST_SPEECH"] != nil
        guard let r, r.supportsOnDeviceRecognition || buildCheck else {
            onProblem?("This Mac can't recognise speech on-device, so he can't hear his name. Typing still works.")
            return
        }
        Log.info("ears", "speech recognition permission: \(SFSpeechRecognizer.authorizationStatus().rawValue == 3 ? "allowed" : "\(SFSpeechRecognizer.authorizationStatus().rawValue)")")
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = r.supportsOnDeviceRecognition || !buildCheck
        req.taskHint = .dictation
        recognizer = r
        request = req
        legacy = true
        started = Date()
        listening = true
        generation += 1
        let mine = generation
        task = r.recognitionTask(with: req) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, mine == self.generation else { return }      // a replaced recogniser
                if let error { Log.info("ears", "recogniser: \(error.localizedDescription)") }
                if let text { self.onText?(text) }
                if ended, self.listening, self.legacy {
                    // a recogniser that fails at once (no permission, no network) waits before retrying
                    if Date().timeIntervalSince(self.started) < 3 { try? await Task.sleep(for: .seconds(5)) }
                    await self.refresh()
                }
            }
        }
        Log.info("ears", "using Apple's on-device recogniser")
    }

    func stop() async {
        guard listening else { return }
        listening = false
        if legacy {
            legacy = false
            request?.endAudio()
            task?.cancel()
            task = nil
            request = nil
            recognizer = nil
            return
        }
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        results?.cancel()
        results = nil
        analyzer = nil
        transcriber = nil
    }

    /// Restarts recognition: after a conversation, and every few minutes, so nothing old lingers.
    func refresh() async {
        await stop()
        await start()
    }

    /// The older recogniser stops itself after about a minute; the new one is refreshed every few.
    var due: Bool { listening && Date().timeIntervalSince(started) > (legacy ? 50 : 240) }

    /// Microphone audio (16 kHz mono float), converted to what the analyser wants.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard listening else { return }
        if legacy { request?.append(buffer); return }
        guard let input, let format else { return }
        if buffer.format == format { input.yield(AnalyzerInput(buffer: buffer)); return }
        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter, let out = Convert.buffer(buffer, with: converter, to: format) else { return }
        input.yield(AnalyzerInput(buffer: out))
    }
}
#endif
