#if os(macOS)
import CryptoKit
import CSherpaOnnx
import Foundation
import JarvisKit

/// His voice: Kokoro, a small open neural voice (Apache 2.0), run entirely on the Mac by sherpa-onnx.
/// No key, no internet once it's downloaded, no limits. The model (about 150 MB) is downloaded once
/// during setup from a pinned revision, and every file is checked against its SHA-256.
final class Kokoro: @unchecked Sendable {
    struct Voice: Identifiable, Equatable, Sendable {
        let id: Int32
        let name: String
        let blurb: String
    }

    /// The British men's voices in Kokoro v1.0 (speaker numbers in its voices file).
    static let voices = [
        Voice(id: 26, name: "George", blurb: "Warm, measured"),
        Voice(id: 27, name: "Lewis", blurb: "Deeper, unhurried"),
        Voice(id: 24, name: "Daniel", blurb: "Crisp, brisk"),
        Voice(id: 25, name: "Fable", blurb: "Lighter, storyteller"),
    ]
    static func voice(named name: String) -> Voice { voices.first { $0.name == name } ?? voices[0] }

    static let sampleRate = 24_000

    /// How the model runs: which file, on what, with how many threads.
    struct Options: Sendable, CustomStringConvertible {
        var model = "model.int8.onnx"
        var provider = "cpu"
        var threads = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        var description: String { "\(model), \(provider), \(threads) threads" }
    }

    private let queue = DispatchQueue(label: "jarvis.kokoro", qos: .userInitiated)
    private var tts: OpaquePointer?
    private let lock = NSLock()

    /// Whether the model is loaded and ready to speak.
    var ready: Bool { lock.withLock { tts != nil } }

    deinit { if let tts { SherpaOnnxDestroyOfflineTts(tts) } }

    /// Frees the model (to load it differently).
    func unload() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                if let t = self.lock.withLock({ self.tts }) { SherpaOnnxDestroyOfflineTts(t) }
                self.lock.withLock { self.tts = nil }
                c.resume()
            }
        }
    }

    /// Loads the model (about a second or two); returns why it couldn't.
    func load(_ options: Options = Options()) async -> String? {
        if ready { return nil }
        guard Model.installed else { return "His voice isn't downloaded yet." }
        guard FileManager.default.fileExists(atPath: Model.folder.appendingPathComponent(options.model).path) else { return "\(options.model) is missing." }
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            queue.async {
                let dir = Model.folder.path
                var config = SherpaOnnxOfflineTtsConfig()
                let paths: [String] = [options.model, "voices.bin", "tokens.txt", "espeak-ng-data", "lexicon-gb-en.txt"].map { "\(dir)/\($0)" }
                let values: [String] = paths + ["en-gb-x-rp", options.provider]
                let strings: [UnsafeMutablePointer<CChar>?] = values.map { strdup($0) }
                defer { strings.forEach { free($0) } }
                config.model.kokoro.model = UnsafePointer(strings[0])
                config.model.kokoro.voices = UnsafePointer(strings[1])
                config.model.kokoro.tokens = UnsafePointer(strings[2])
                config.model.kokoro.data_dir = UnsafePointer(strings[3])
                config.model.kokoro.lexicon = UnsafePointer(strings[4])
                config.model.kokoro.lang = UnsafePointer(strings[5])
                config.model.kokoro.length_scale = 1.0
                config.model.provider = UnsafePointer(strings[6])
                config.model.num_threads = Int32(options.threads)
                config.model.debug = 0
                config.max_num_sentences = 1
                guard let t = SherpaOnnxCreateOfflineTts(&config) else {
                    c.resume(returning: "His voice couldn't be loaded."); return
                }
                self.lock.withLock { self.tts = t }
                c.resume(returning: nil)
            }
        }
    }

    /// One line, spoken: 24 kHz mono samples. Empty if it couldn't.
    func speak(_ text: String, voice: Int32, speed: Float = 1.0) async -> [Float] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        return await withCheckedContinuation { (c: CheckedContinuation<[Float], Never>) in
            queue.async {
                guard let tts = self.lock.withLock({ self.tts }) else { c.resume(returning: []); return }
                var g = SherpaOnnxGenerationConfig()
                g.sid = voice
                g.speed = speed
                g.silence_scale = 0.2
                guard let audio = SherpaOnnxOfflineTtsGenerateWithConfig(tts, t, &g, nil, nil) else {
                    c.resume(returning: []); return
                }
                defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
                let n = Int(audio.pointee.n)
                guard n > 0, let s = audio.pointee.samples else { c.resume(returning: []); return }
                c.resume(returning: Array(UnsafeBufferPointer(start: s, count: n)))
            }
        }
    }

    // MARK: The model files

    enum Model {
        struct Manifest: Decodable, Sendable {
            struct File: Decodable, Sendable { let path: String; let size: Int; let sha256: String }
            let source: String
            let revision: String
            let files: [File]
        }

        static var folder: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("JARVIS/Voice/kokoro-int8-multi-lang-v1_0", isDirectory: true)
        }

        static let manifest: Manifest? = {
            var candidates: [URL] = []
            if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Voice/kokoro-manifest.json")) }
            var dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            for _ in 0..<6 { candidates.append(dir.appendingPathComponent("App/Voice/kokoro-manifest.json")); dir.deleteLastPathComponent() }
            guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Manifest.self, from: data)
        }()

        static var totalBytes: Int { manifest?.files.reduce(0) { $0 + $1.size } ?? 0 }

        /// Every file present, at its size, and verified when it was downloaded.
        static var installed: Bool {
            guard let m = manifest else { return false }
            let marker = folder.appendingPathComponent(".verified")
            guard (try? String(contentsOf: marker, encoding: .utf8)) == m.revision else { return false }
            return m.files.allSatisfy { f in
                let a = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(f.path).path)
                return (a?[.size] as? NSNumber)?.intValue == f.size
            }
        }

        /// Downloads whatever's missing, checking every file; reports progress from 0 to 1.
        static func download(progress: @escaping @Sendable (Double) -> Void) async -> String? {
            guard let m = manifest else { return "The list of voice files is missing from the app." }
            let fm = FileManager.default
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.removeItem(at: folder.appendingPathComponent(".verified"))
            let total = Double(max(1, totalBytes))
            var done = 0.0
            for f in m.files {
                let dest = folder.appendingPathComponent(f.path)
                if let a = try? fm.attributesOfItem(atPath: dest.path), (a[.size] as? NSNumber)?.intValue == f.size,
                   sha256(of: dest) == f.sha256 {
                    done += Double(f.size); progress(done / total); continue
                }
                let encoded = f.path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
                guard let url = URL(string: "\(m.source)/resolve/\(m.revision)/\(encoded)") else { return "Bad voice file address." }
                var lastError = "unknown"
                var ok = false
                for attempt in 1...3 {
                    do {
                        let (tmp, response) = try await URLSession.shared.download(from: url)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                            lastError = "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"; continue
                        }
                        guard sha256(of: tmp) == f.sha256 else { lastError = "checksum mismatch"; continue }
                        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? fm.removeItem(at: dest)
                        try fm.moveItem(at: tmp, to: dest)
                        ok = true
                        break
                    } catch {
                        lastError = error.localizedDescription
                        try? await Task.sleep(for: .seconds(Double(attempt)))
                    }
                }
                guard ok else { return "Couldn't download his voice (\(f.path): \(lastError)). Check the internet connection and try again." }
                done += Double(f.size)
                progress(done / total)
            }
            try? m.revision.write(to: folder.appendingPathComponent(".verified"), atomically: true, encoding: .utf8)
            return nil
        }

        static func sha256(of url: URL) -> String? {
            guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? h.close() }
            var hasher = SHA256()
            while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }
}
#endif
