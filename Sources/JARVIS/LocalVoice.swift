#if os(macOS)
@preconcurrency import AVFoundation
import JarvisKit

/// His offline voice: the best English voice installed on this Mac (premium, then enhanced),
/// rendered to audio and played through his own audio path, so echo cancellation still applies.
@MainActor
final class LocalVoice {
    private let synth = AVSpeechSynthesizer()

    /// The best British voice installed, or the best English one.
    static var best: AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        func rank(_ v: AVSpeechSynthesisVoice) -> Int {
            let q = v.quality == .premium ? 30 : (v.quality == .enhanced ? 20 : 10)
            return q + (v.language == "en-GB" ? 5 : 0) + (v.gender == .male ? 1 : 0)
        }
        return voices.max { rank($0) < rank($1) } ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    /// The whole line as 24 kHz 16-bit PCM.
    func render(_ text: String) async -> Data {
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.best
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Speech.outputRate), channels: 1, interleaved: false)!
        // the synthesiser calls back on its own thread, one buffer at a time, then once with an empty one
        final class Collected: @unchecked Sendable {
            let lock = NSLock()
            var pcm = Data()
            var finished = false
            var converter: AVAudioConverter?
        }
        let box = Collected()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            synth.write(u) { @Sendable buffer in
                box.lock.lock(); defer { box.lock.unlock() }
                guard let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else {
                    if !box.finished { box.finished = true; done.resume() }
                    return
                }
                if box.converter == nil { box.converter = AVAudioConverter(from: b.format, to: target) }
                if let c = box.converter, let out = Convert.buffer(b, with: c, to: target), let ch = out.floatChannelData?[0] {
                    box.pcm.append(PCM.int16(Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))))
                }
            }
        }
        return box.lock.withLock { box.pcm }
    }
}
#endif
