#if os(macOS)
import AVFoundation
import Foundation
import Speech

/// Listens on the Mac, with Apple's on-device speech recognition, for his name. Nothing leaves the
/// Mac here: this only decides when a conversation starts.
///
/// Recognition runs continuously, so the analyser is restarted every few minutes to keep its
/// memory and transcript short.
@MainActor
final class Ears {
    /// Text recognised so far in the current stretch of speech (partial results included).
    var onText: ((String) -> Void)?
    var onProblem: ((String) -> Void)?
    private(set) var listening = false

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
        do {
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
                onProblem?("Speech recognition doesn't support \(locale.identifier) on this Mac."); return
            }
            let t = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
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
            onProblem?("Speech recognition couldn't start: \(error.localizedDescription)")
        }
    }

    func stop() async {
        guard listening else { return }
        listening = false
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

    var due: Bool { listening && Date().timeIntervalSince(started) > 240 }

    /// Microphone audio (16 kHz mono float), converted to what the analyser wants.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard listening, let input, let format else { return }
        if buffer.format == format { input.yield(AnalyzerInput(buffer: buffer)); return }
        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter else { return }
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buffer
        }
        if err == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }
}
#endif
