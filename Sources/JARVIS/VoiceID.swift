import AVFoundation
import Foundation
import JarvisCore

/// The owner's voiceprint on this Mac, and the check JARVIS runs before answering.
final class VoiceID {
    static let shared = VoiceID()
    private let url = AppInfo.support.appendingPathComponent("voiceprint.json")
    private(set) var print: VoicePrint?

    /// Sentences to read when teaching JARVIS your voice: varied sounds, natural length.
    static let sentences = [
        "Jarvis, what's on my calendar for tomorrow morning?",
        "Please remind me to call the bank at half past four.",
        "The quick brown fox jumps over the lazy dog by the river.",
        "Could you play some quiet music while I finish this report?",
        "How warm will it be this weekend, and should I take an umbrella?",
    ]

    init() {
        if let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(VoicePrint.self, from: d), p.version == VoicePrint.version {
            print = p
        }
    }

    var enrolled: Bool { print != nil }
    var active: Bool { enrolled && Settings.shared.voiceID }

    func learn(_ recordings: [[Float]]) -> Bool {
        guard let p = VoicePrint.learn(recordings) else { return false }
        print = p
        try? JSONEncoder().encode(p).write(to: url, options: .atomic)
        Settings.shared.voiceID = true
        Log.info("voiceid", String(format: "voiceprint learnt; own scores %@, threshold %.2f", p.ownScores.map { String(format: "%.2f", $0) }.joined(separator: " "), p.threshold))
        return true
    }

    func forget() {
        print = nil
        try? FileManager.default.removeItem(at: url)
        Settings.shared.voiceID = false
    }

    /// Is this audio (16-bit, 16 kHz) the owner? True when Voice ID is off or there's too little to judge.
    func isOwner(pcm16 data: Data) -> Bool {
        guard active, let p = print else { return true }
        let samples = VoiceID.floats(data)
        guard let score = p.score(samples) else { return true }
        let ok = score >= p.threshold(VoicePrint.Strictness(rawValue: Settings.shared.voiceIDStrictness) ?? .normal)
        Log.info("voiceid", String(format: "%@ (score %.2f, needs %.2f)", ok ? "owner's voice" : "not the owner's voice", score,
                                    p.threshold(VoicePrint.Strictness(rawValue: Settings.shared.voiceIDStrictness) ?? .normal)))
        return ok
    }

    static func floats(_ d: Data) -> [Float] {
        let n = d.count / 2
        var out = [Float](repeating: 0, count: n)
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                let v = Int16(bitPattern: UInt16(raw[2 * i]) | UInt16(raw[2 * i + 1]) << 8)
                out[i] = Float(v) / 32768
            }
        }
        return out
    }
}

/// Records a few seconds from the microphone (16 kHz mono) for Voice ID.
final class Recorder {
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var recording = false

    func start(_ audio: AudioEngine) {
        lock.lock(); samples = []; recording = true; lock.unlock()
        audio.onMicExtra = { [weak self] b in
            guard let self, let p = b.floatChannelData?[0] else { return }
            self.lock.lock(); if self.recording { self.samples.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(b.frameLength))) }; self.lock.unlock()
        }
    }

    func stop(_ audio: AudioEngine) -> [Float] {
        audio.onMicExtra = nil
        lock.lock(); recording = false; let s = samples; lock.unlock()
        return s
    }
}
