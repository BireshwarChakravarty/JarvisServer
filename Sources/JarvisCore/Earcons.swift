import Foundation

/// JARVIS's own interface sounds, synthesised from scratch. Short, quiet and never a copy of a
/// system sound; each theme has its own family so the sounds match the look.
public enum Earcon: String, CaseIterable, Sendable {
    case wake        // he's listening
    case done        // a request finished
    case thinking    // the brain has it
    case error       // something didn't work
    case confirm     // a yes was heard
    case timer       // a timer or alarm went off

    /// One family per theme.
    public enum Family: String, Sendable {
        case dotMatrix, stark, glass, hologram, chronograph
        public init(theme: String) {
            switch theme {
            case "dotmatrix": self = .dotMatrix
            case "stark": self = .stark
            case "glass": self = .glass
            case "arc": self = .hologram          // the classic: soft synthetic tones
            default: self = Family(rawValue: theme) ?? .hologram
            }
        }
    }

    /// A note: start (s), pitch (Hz), length (s), loudness, and its timbre.
    struct Note { var at: Double; var hz: Double; var len: Double; var amp: Double }

    struct Voice {
        var partials: [(ratio: Double, amp: Double)]
        var attack: Double
        var decay: Double          // exponential: higher = shorter
        var fm: (ratio: Double, index: Double)? = nil
        var echo: (delay: Double, feedback: Double)? = nil
    }

    static func voice(_ f: Family) -> Voice {
        switch f {
        case .dotMatrix:   return Voice(partials: [(1, 1)], attack: 0.002, decay: 18)                                   // pure digital blips
        case .stark:       return Voice(partials: [(1, 1), (2.76, 0.28), (5.4, 0.1)], attack: 0.003, decay: 7,
                                        echo: (0.09, 0.22))                                                              // warm struck metal
        case .glass:       return Voice(partials: [(1, 1), (2, 0.35), (3.01, 0.18), (4.2, 0.08)], attack: 0.006, decay: 5,
                                        echo: (0.13, 0.3))                                                               // soft glassy chimes
        case .hologram:    return Voice(partials: [(1, 1)], attack: 0.002, decay: 12, fm: (2.0, 1.6))                     // synthetic FM bleeps
        case .chronograph: return Voice(partials: [(1, 1), (3.0, 0.22), (4.16, 0.12)], attack: 0.001, decay: 10)           // a fine bell and a tick
        }
    }

    func notes(_ f: Family) -> [Note] {
        // pitches per family: brighter for Glass and Hologram, lower and warmer for Stark and Chronograph
        let base: Double = [Family.dotMatrix: 1046.5, .stark: 784.0, .glass: 1318.5, .hologram: 987.8, .chronograph: 880.0][f] ?? 1046.5
        let fifth = base * 1.5, octave = base * 2, third = base * 1.26
        switch self {
        case .wake:     return [Note(at: 0, hz: base, len: 0.12, amp: 0.16), Note(at: 0.075, hz: fifth, len: 0.16, amp: 0.14)]
        case .done:     return [Note(at: 0, hz: fifth, len: 0.10, amp: 0.10), Note(at: 0.06, hz: base, len: 0.16, amp: 0.09)]
        case .thinking: return [Note(at: 0, hz: octave, len: 0.06, amp: 0.05)]
        case .error:    return [Note(at: 0, hz: base * 0.5, len: 0.16, amp: 0.13), Note(at: 0.12, hz: base * 0.42, len: 0.22, amp: 0.12)]
        case .confirm:  return [Note(at: 0, hz: third, len: 0.08, amp: 0.09), Note(at: 0.05, hz: octave, len: 0.14, amp: 0.08)]
        case .timer:
            let motif = [base, third, fifth, octave]
            var n: [Note] = []
            for rep in 0..<3 { for (i, hz) in motif.enumerated() { n.append(Note(at: Double(rep) * 0.95 + Double(i) * 0.11, hz: hz, len: 0.35, amp: 0.15)) } }
            return n
        }
    }

    /// The sound as mono samples at `rate`, peaking well below full scale.
    public func render(_ family: Family, rate: Double = 24000) -> [Float] {
        let v = Earcon.voice(family)
        let ns = notes(family)
        let tail = (v.echo.map { $0.delay * 3 } ?? 0) + 0.05
        let length = (ns.map { $0.at + $0.len }.max() ?? 0) + tail
        var out = [Double](repeating: 0, count: Int(length * rate))
        for n in ns {
            let start = Int(n.at * rate), count = Int(n.len * rate)
            for i in 0..<count where start + i < out.count {
                let t = Double(i) / rate
                let env = min(1, t / v.attack) * exp(-t * v.decay) * min(1, Double(count - i) / (rate * 0.01))
                var s = 0.0
                for p in v.partials {
                    var phase = 2 * .pi * n.hz * p.ratio * t
                    if let fm = v.fm { phase += fm.index * exp(-t * 20) * sin(2 * .pi * n.hz * fm.ratio * t) }
                    s += p.amp * sin(phase)
                }
                out[start + i] += s * n.amp * env
            }
        }
        if let e = v.echo {
            let d = Int(e.delay * rate)
            if d > 0 { for i in d..<out.count { out[i] += out[i - d] * e.feedback } }
        }
        // a chronograph sound starts with the tick of an escapement
        if family == .chronograph && self != .timer {
            for i in 0..<min(out.count, Int(0.004 * rate)) { out[i] += (i % 2 == 0 ? 0.08 : -0.08) * (1 - Double(i) / (0.004 * rate)) }
        }
        let peak = out.map(abs).max() ?? 0
        let limit = 0.5
        let scale = peak > limit ? limit / peak : 1
        return out.map { Float($0 * scale) }
    }

    /// The samples as a 16-bit WAV file (for playing before the audio engine is running).
    public func wav(_ family: Family, rate: Int = 24000) -> Data {
        let samples = render(family, rate: Double(rate))
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + samples.count * 2)); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(samples.count * 2))
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32767))) }
        return d
    }
}
