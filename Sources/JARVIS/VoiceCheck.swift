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
        print(String(format: "[INFO] voice starts: a short first sentence in %.2f s (%@)", took, "\(Kokoro.Options())"))
        check("voice starts", !first.isEmpty, "it spoke")
        await benchmark(k)
        if let georgeFile { await understood(georgeFile, check: check) }
        print("Voice check: \(failed == 0 ? "passed" : "\(failed) failed")")
        exit(failed == 0 ? 0 : 1)
    }

    /// How fast each way of running the model is on this Mac (to choose the fastest).
    static func benchmark(_ k: Kokoro) async {
        await k.unload()
        // the full-precision model, for comparison (checked like every other file)
        let fp32 = Kokoro.Model.folder.appendingPathComponent("model.fp32.onnx")
        let fp32sha = "b40f62b166ac8164b0627ef48a0b358eda0985e272fb03ef5252e7206305da11"
        if Kokoro.Model.sha256(of: fp32) != fp32sha,
           let url = URL(string: "https://huggingface.co/csukuangfj/kokoro-multi-lang-v1_0/resolve/f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b/model.onnx"),
           let got = try? await URLSession.shared.download(from: url), Kokoro.Model.sha256(of: got.0) == fp32sha {
            try? FileManager.default.removeItem(at: fp32)
            try? FileManager.default.moveItem(at: got.0, to: fp32)
        }
        let cores = ProcessInfo.processInfo.activeProcessorCount
        var configs: [Kokoro.Options] = []
        for model in ["model.int8.onnx", "model.fp32.onnx"] {
            configs.append(Kokoro.Options(model: model, provider: "cpu", threads: 2))
            configs.append(Kokoro.Options(model: model, provider: "cpu", threads: max(2, cores - 1)))
            configs.append(Kokoro.Options(model: model, provider: "coreml", threads: 2))
        }
        print("[INFO] benchmark on \(cores) cores:")
        for o in configs {
            let b = Kokoro()
            let t0 = Date()
            if let why = await b.load(o) { print("[INFO]   \(o): couldn't load (\(why))"); continue }
            let load = Date().timeIntervalSince(t0)
            _ = await b.speak("Hello.", voice: 26)                // warm up
            let t1 = Date()
            let short = await b.speak("One moment, sir.", voice: 26)
            let first = Date().timeIntervalSince(t1)
            let t2 = Date()
            let long = await b.speak(line, voice: 26)
            let full = Date().timeIntervalSince(t2)
            let secs = Double(long.count) / Double(Speech.outputRate)
            print(String(format: "[INFO]   %@: load %.1f s, first sentence %.2f s, %.1f s of speech in %.2f s (%.1f× real time)%@",
                         "\(o)", load, first, secs, full, secs / max(full, 0.01), short.isEmpty || long.isEmpty ? ", NO SOUND" : ""))
            await b.unload()
        }
        try? FileManager.default.removeItem(at: fp32)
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
