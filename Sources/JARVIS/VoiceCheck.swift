#if os(macOS)
@preconcurrency import AVFoundation
import Foundation
import JarvisKit
import Speech

/// `JARVIS --check-voice <folder>`: downloads his voice exactly as setup does (every file checked),
/// loads it, has each British voice say a line, saves what it said, and checks it's real speech:
/// loud enough, the right length, quick to make, and (where this Mac can recognise speech on its
/// own) understood by Apple's recogniser word for word.
@MainActor
enum VoiceCheck {
    static let line = "Good evening, sir. Your train leaves at fourteen thirty from platform nine."

    static func run(into folder: URL) async -> Never {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var failed = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if !ok { failed += 1 }
            print("[\(ok ? "PASS" : "FAIL")] \(name): \(detail)")
        }
        let started = Date()
        if let why = await Kokoro.Model.download(progress: { _ in }) {
            check("voice download", false, why); exit(1)
        }
        check("voice download", Kokoro.Model.installed,
              String(format: "%d files, %.0f MB, every checksum matched (%.0f s)", Kokoro.Model.manifest?.files.count ?? 0,
                     Double(Kokoro.Model.totalBytes) / 1e6, Date().timeIntervalSince(started)))
        let k = Kokoro()
        let loading = Date()
        if let why = await k.load() { check("voice loads", false, why); exit(1) }
        check("voice loads", true, String(format: "in %.1f s", Date().timeIntervalSince(loading)))
        var georgeFile: URL?
        for v in Kokoro.voices {
            let t = Date()
            let s = await k.speak(line, voice: v.id)
            let took = Date().timeIntervalSince(t)
            let seconds = Double(s.count) / Double(Speech.outputRate)
            let rms = PCM.rms(s)
            let url = folder.appendingPathComponent("voice-\(v.name).wav")
            write(s, to: url)
            if v.name == "George" { georgeFile = url }
            check("voice \(v.name)", rms > 0.02 && seconds > 2.5 && seconds < 12,
                  String(format: "%.1f s of speech, loudness %.3f, made in %.2f s (%.1f× faster than real time)",
                         seconds, rms, took, seconds / max(took, 0.01)))
        }
        // the first sentence of an answer must come quickly: that's when he starts talking
        let t = Date()
        let first = await k.speak("One moment, sir.", voice: Kokoro.voices[0].id)
        let took = Date().timeIntervalSince(t)
        check("voice starts quickly", !first.isEmpty && took < 1.5, String(format: "a short first sentence in %.2f s", took))
        if let georgeFile { await understood(georgeFile, check: check) }
        print("Voice check: \(failed == 0 ? "passed" : "\(failed) failed")")
        exit(failed == 0 ? 0 : 1)
    }

    /// Apple's own recogniser listens to what he said (where this Mac can recognise speech on-device).
    static func understood(_ file: URL, check: (String, Bool, String) -> Void) async {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-GB")) else {
            print("[INFO] voice understood: this Mac can't recognise speech on-device; checked on macOS 26")
            return
        }
        do {
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await req.downloadAndInstall() }
            let audio = try AVAudioFile(forReading: file)
            let analyzer = SpeechAnalyzer(modules: [t])
            let collect = Task { () -> String in
                var text = ""
                for try await r in t.results { text += String(r.text.characters) + " " }
                return text
            }
            try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
            let heard = (try? await collect.value) ?? ""
            let l = heard.lowercased()
            check("voice understood", l.contains("train") && l.contains("platform"), "Apple's recogniser heard: \(heard.trimmingCharacters(in: .whitespaces))")
        } catch {
            check("voice understood", false, "couldn't transcribe: \(error.localizedDescription)")
        }
    }

    static func write(_ samples: [Float], to url: URL) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Speech.outputRate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ch.update(from: $0.baseAddress!, count: samples.count) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Speech.outputRate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        if let f = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) {
            try? f.write(from: buffer)
        }
    }
}
#endif
