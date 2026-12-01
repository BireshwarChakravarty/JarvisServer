import Foundation

/// Keeps JARVIS from hearing himself. While his voice is playing (and for a moment after, for the
/// room's echo to die away), microphone audio is passed on only when it is clearly louder than his
/// own echo, which is you talking over him. Otherwise silence is sent in its place, so the
/// conversation's timing stays intact. Echo cancellation removes most of his voice; this catches
/// what's left, so he never answers himself.
public struct EchoGate: Sendable {
    /// How long after his voice stops the gate stays watchful (s).
    public var holdAfter: Double = 0.4
    /// The quietest sound that can count as you talking over him (RMS, 0…1).
    public var floor: Double = 0.03
    /// How much louder than his echo you must be.
    public var margin: Double = 2.6
    /// Loud chunks in a row before it believes you're talking (a click or a cough isn't a barge-in).
    public var needLoud: Int = 2
    /// Quiet chunks in a row before it stops passing you through.
    public var releaseAfter: Int = 6

    private var lastPlaying: Double = -1_000
    private var echo: Double = 0
    private var loudRun = 0
    private var quietRun = 0
    private var open = false

    public init() {}

    /// Whether this chunk of microphone audio should reach the conversation.
    public mutating func pass(rms: Double, playing: Bool, now: Double) -> Bool {
        if playing { lastPlaying = now }
        let watchful = playing || now - lastPlaying < holdAfter
        guard watchful else {
            open = false; loudRun = 0; quietRun = 0
            echo *= 0.9
            return true
        }
        let threshold = max(floor, echo * margin)
        if rms > threshold {
            loudRun += 1; quietRun = 0
            if loudRun >= needLoud { open = true }
        } else {
            loudRun = 0; quietRun += 1
            if open && quietRun >= releaseAfter { open = false }
            if !open { echo = echo == 0 ? rms : echo * 0.85 + rms * 0.15 }    // learn what his echo sounds like
        }
        return open
    }

    /// Loudness (RMS, 0…1) of 16-bit little-endian PCM.
    public static func rms(pcm16 d: Data) -> Double {
        let n = d.count / 2
        guard n > 0 else { return 0 }
        var sum = 0.0
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                let v = Double(Int16(bitPattern: UInt16(raw[2 * i]) | (UInt16(raw[2 * i + 1]) << 8))) / 32768
                sum += v * v
            }
        }
        return (sum / Double(n)).squareRoot()
    }
}

extension Live {
    /// Splits audio into pieces of `size` bytes. Safe for slices of a larger buffer, whose indices
    /// don't start at zero (that mistake crashed JARVIS 5.1.2 when a conversation began).
    public static func chunks(_ d: Data, size: Int) -> [Data] {
        guard size > 0, !d.isEmpty else { return [] }
        var out: [Data] = []
        var i = d.startIndex
        while i < d.endIndex {
            let j = min(d.endIndex, i + size)
            out.append(Data(d[i..<j]))
            i = j
        }
        return out
    }
}
