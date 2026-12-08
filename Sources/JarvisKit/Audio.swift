import Foundation

/// Small, exact audio helpers: format conversion and loudness. The Mac's own audio engine does the
/// heavy lifting (echo cancellation, resampling); these sit at the edges.
public enum PCM {
    /// Float samples (-1…1) to 16-bit little-endian PCM, clipping anything out of range.
    public static func int16(_ samples: [Float]) -> Data {
        var d = Data(count: samples.count * 2)
        d.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            for (i, s) in samples.enumerated() {
                let v = Int16(max(-1, min(1, s)) * 32767)
                raw.storeBytes(of: v.littleEndian, toByteOffset: i * 2, as: Int16.self)
            }
        }
        return d
    }

    /// 16-bit little-endian PCM to float samples. Safe for slices of a larger buffer.
    public static func floats(_ pcm16: Data) -> [Float] {
        let n = pcm16.count / 2
        var out = [Float](repeating: 0, count: n)
        pcm16.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                let v = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(v) / 32768
            }
        }
        return out
    }

    /// Loudness (RMS, 0…1).
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// A level for the screen (0…1) from loudness: perceptual, so quiet speech still shows.
    public static func meter(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)                     // about -60 (silence) … 0 (full scale)
        return max(0, min(1, (db + 55) / 45))
    }
}
