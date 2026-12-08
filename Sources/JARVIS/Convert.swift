#if os(macOS)
@preconcurrency import AVFoundation

/// Converts one buffer of audio to another format (rate, channels, sample type).
enum Convert {
    /// Hands the converter its one input buffer. AVAudioConverter calls the input block
    /// synchronously, inside `convert`, so this is never touched from two threads at once.
    private final class OneBuffer: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
        init(_ b: AVAudioPCMBuffer) { buffer = b }
    }

    static func buffer(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(input.frameLength) * format.sampleRate / input.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
        let source = OneBuffer(input)
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            guard let b = source.buffer else { status.pointee = .noDataNow; return nil }
            source.buffer = nil
            status.pointee = .haveData
            return b
        }
        return err == nil && out.frameLength > 0 ? out : nil
    }
}
#endif
