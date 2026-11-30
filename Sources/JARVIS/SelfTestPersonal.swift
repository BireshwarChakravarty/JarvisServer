import AVFoundation
import Foundation
import JarvisCore

/// The 3.3 checks: Voice ID learns one voice and tells it apart from others (real macOS voices,
/// spoken through `say`), and the morning briefing comes together.
extension SelfTest {
    /// Speech from a macOS voice, as 16 kHz mono samples.
    static func spoken(_ text: String, voice: String) -> [Float]? {
        let url = tempDir().appendingPathComponent("say-\(UUID().uuidString).wav")
        let r = shell("/usr/bin/say", ["-v", voice, "-o", url.path, "--file-format=WAVE", "--data-format=LEF32@16000", text], timeout: 30)
        guard r.status == 0, let file = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil else { return nil }
        let mic = asMic([buf], silence: 0)
        return mic.flatMap { b in Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))) }
    }

    /// English voices installed here, by name.
    static func englishVoices() -> [String] {
        let out = shell("/usr/bin/say", ["-v", "?"]).out
        return out.split(separator: "\n").compactMap { line -> String? in
            guard let r = line.range(of: "\\s{2,}en_[A-Z]{2}", options: .regularExpression) else { return nil }
            return line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        }
    }

    static func voiceID() async {
        let voices = englishVoices()
        guard voices.contains("Daniel") else { record("voiceid", .skip, "no Daniel voice here (\(voices.prefix(8)))"); return }
        var enrol: [[Float]] = []
        for s in VoiceID.sentences { if let a = spoken(s, voice: "Daniel") { enrol.append(a) } }
        guard let print = VoicePrint.learn(enrol) else { record("voiceid", .fail, "couldn't learn from \(enrol.count) recordings"); return }
        let test = "What's the weather like in London today, and is there anything on my calendar?"
        var notes: [String] = [String(format: "threshold %.2f, own %@", print.threshold, print.ownScores.map { String(format: "%.2f", $0) }.joined(separator: "/"))]
        var ok = true
        if let a = spoken(test, voice: "Daniel"), let s = print.score(a) {
            notes.append(String(format: "Daniel (owner) %.2f %@", s, s >= print.threshold ? "accepted" : "REJECTED"))
            if s < print.threshold { ok = false }
        } else { ok = false; notes.append("no owner test audio") }
        let others = ["Samantha", "Karen", "Moira", "Fred", "Ralph", "Rishi", "Tessa", "Albert", "Aaron", "Arthur"].filter { voices.contains($0) }.prefix(5)
        var rejected = 0
        for v in others {
            guard let a = spoken(test, voice: v), let s = print.score(a) else { continue }
            let accepted = s >= print.threshold
            if !accepted { rejected += 1 }
            notes.append(String(format: "%@ %.2f %@", v, s, accepted ? "ACCEPTED" : "rejected"))
        }
        if others.isEmpty { notes.append("no other voices to compare") }
        ok = ok && rejected == others.count
        record("voiceid", ok ? .pass : .fail, notes.joined(separator: "; "))
    }

    static func briefing() async {
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m7.json")), timers: Timers())
        let t0 = Date()
        let text = await kit.briefing()
        let secs = Date().timeIntervalSince(t0)
        let ok = text.contains("It's ") && text.contains("Anything you'd like") && secs < 20
        record("briefing", ok ? .pass : .fail, String(format: "%.1f s: %@", secs, text))
    }
}
