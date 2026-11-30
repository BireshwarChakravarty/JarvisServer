import Foundation

/// Voice ID: a voiceprint of the owner, learnt from a few sentences, so JARVIS answers only them.
///
/// Built from scratch, on device: each 25 ms of speech becomes 19 mel-frequency cepstral
/// coefficients (the shape of the voice's spectrum); the owner's voice is a small Gaussian mixture
/// over those, and a request is scored by how much better it fits the owner than a broad model of
/// voices in general. The threshold is set from the owner's own sentences.
public struct VoicePrint: Codable, Equatable, Sendable {
    public static let version = 1
    public var version = VoicePrint.version
    public var weights: [Double]
    public var means: [[Double]]
    public var variances: [[Double]]
    public var worldMean: [Double]
    public var worldVariance: [Double]
    /// Scores the owner's own held-out sentences got (to set and explain the threshold).
    public var ownScores: [Double]
    public var threshold: Double

    /// How sure JARVIS must be: lower accepts more readily.
    public enum Strictness: String, Codable, Sendable, CaseIterable { case relaxed, normal, strict }

    public func threshold(_ s: Strictness) -> Double {
        switch s {
        case .relaxed: return threshold - 0.35
        case .normal: return threshold
        case .strict: return threshold + 0.35
        }
    }

    // MARK: learning

    /// Learns a voiceprint from several recordings of the owner (16 kHz mono). Needs at least three
    /// with enough speech in them.
    public static func learn(_ recordings: [[Float]], components k: Int = 8) -> VoicePrint? {
        let sets = recordings.map { Features.speechFrames(Features.mfcc($0)) }.filter { $0.count >= 40 }
        guard sets.count >= 3 else { return nil }
        let all = sets.flatMap { $0 }
        let model = GMM.train(all, k: k)
        let (wm, wv) = GMM.meanVariance(all)
        var print = VoicePrint(weights: model.weights, means: model.means, variances: model.variances,
                               worldMean: wm, worldVariance: wv.map { $0 * 3 }, ownScores: [], threshold: 0)
        // leave each recording out in turn: how well does a model of the rest recognise it?
        var scores: [Double] = []
        for i in sets.indices {
            let rest = sets.enumerated().filter { $0.offset != i }.flatMap(\.element)
            let m = GMM.train(rest, k: k)
            let held = VoicePrint(weights: m.weights, means: m.means, variances: m.variances,
                                  worldMean: wm, worldVariance: print.worldVariance, ownScores: [], threshold: 0)
            scores.append(held.score(frames: sets[i]))
        }
        let mean = scores.reduce(0, +) / Double(scores.count)
        let sd = (scores.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(scores.count)).squareRoot()
        print.ownScores = scores
        // well inside what the owner scores, and never below a clear margin over "voices in general"
        print.threshold = max(0.25, min(scores.min() ?? mean, mean - 2 * sd) - 0.3)
        return print
    }

    // MARK: checking

    /// Owner model versus a broad model, per frame, averaged (higher = more like the owner).
    public func score(frames: [[Double]]) -> Double {
        guard !frames.isEmpty else { return -.infinity }
        var total = 0.0
        for f in frames {
            total += GMM.logLikelihood(f, weights: weights, means: means, variances: variances)
                - GMM.logGaussian(f, mean: worldMean, variance: worldVariance)
        }
        return total / Double(frames.count)
    }

    public func score(_ samples: [Float]) -> Double? {
        let frames = Features.speechFrames(Features.mfcc(samples))
        return frames.count >= 25 ? score(frames: frames) : nil        // under ~¼ s of speech: can't tell
    }

    /// Is this the owner? nil when there's too little speech to judge.
    public func accepts(_ samples: [Float], strictness: Strictness = .normal) -> Bool? {
        guard let s = score(samples) else { return nil }
        return s >= threshold(strictness)
    }
}

// MARK: - features

public enum Features {
    static let rate = 16000.0
    static let frameLength = 400        // 25 ms
    static let hop = 160                // 10 ms
    static let fftSize = 512
    static let melBands = 26
    static let coefficients = 20        // c0 (loudness) is dropped: 19 remain

    /// Mel-frequency cepstral coefficients, one row of 19 per 10 ms, with the frame energy appended
    /// last (used to find speech, then removed).
    public static func mfcc(_ x: [Float]) -> [[Double]] {
        guard x.count >= frameLength else { return [] }
        var s = [Double](repeating: 0, count: x.count)
        s[0] = Double(x[0])
        for i in 1..<x.count { s[i] = Double(x[i]) - 0.97 * Double(x[i - 1]) }        // pre-emphasis
        let window = (0..<frameLength).map { 0.54 - 0.46 * cos(2 * Double.pi * Double($0) / Double(frameLength - 1)) }
        let filters = melFilters
        var out: [[Double]] = []
        var re = [Double](repeating: 0, count: fftSize), im = [Double](repeating: 0, count: fftSize)
        var start = 0
        while start + frameLength <= s.count {
            for i in 0..<fftSize {
                re[i] = i < frameLength ? s[start + i] * window[i] : 0
                im[i] = 0
            }
            var energy = 0.0
            for i in 0..<frameLength { energy += s[start + i] * s[start + i] }
            fft(&re, &im)
            let power = (0...(fftSize / 2)).map { (re[$0] * re[$0] + im[$0] * im[$0]) / Double(fftSize) }
            let logMel = filters.map { f in log(max(1e-10, zip(f, power).reduce(0) { $0 + $1.0 * $1.1 })) }
            var row: [Double] = []
            for c in 1..<coefficients {
                var v = 0.0
                for (m, lm) in logMel.enumerated() { v += lm * cos(Double.pi * Double(c) * (Double(m) + 0.5) / Double(melBands)) }
                row.append(v)
            }
            row.append(log(max(1e-10, energy / Double(frameLength))))
            out.append(row)
            start += hop
        }
        return out
    }

    /// Keeps the frames with speech in them (loud relative to this recording), drops the energy column.
    public static func speechFrames(_ rows: [[Double]]) -> [[Double]] {
        guard !rows.isEmpty else { return [] }
        let energies = rows.map { $0.last! }.sorted()
        let floor = energies[Int(Double(energies.count) * 0.15)]
        let peak = energies[Int(Double(energies.count - 1) * 0.95)]
        let cut = max(floor + 0.35 * (peak - floor), log(1e-6))
        return rows.filter { $0.last! >= cut }.map { Array($0.dropLast()) }
    }

    static let melFilters: [[Double]] = {
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func hz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let lo = mel(60), hi = mel(7600)
        let points = (0...(melBands + 1)).map { hz(lo + (hi - lo) * Double($0) / Double(melBands + 1)) }
        let bins = points.map { Int(($0 / rate * Double(fftSize)).rounded()) }
        return (1...melBands).map { m in
            (0...(fftSize / 2)).map { k -> Double in
                if k >= bins[m - 1] && k <= bins[m] { return bins[m] == bins[m - 1] ? 0 : Double(k - bins[m - 1]) / Double(bins[m] - bins[m - 1]) }
                if k > bins[m] && k <= bins[m + 1] { return bins[m + 1] == bins[m] ? 0 : Double(bins[m + 1] - k) / Double(bins[m + 1] - bins[m]) }
                return 0
            }
        }
    }()

    /// In-place radix-2 FFT (size must be a power of two).
    static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len)
            let wr = cos(ang), wi = sin(ang)
            var i = 0
            while i < n {
                var cr = 1.0, ci = 0.0
                for k in 0..<(len / 2) {
                    let ar = re[i + k + len / 2], ai = im[i + k + len / 2]
                    let tr = ar * cr - ai * ci, ti = ar * ci + ai * cr
                    re[i + k + len / 2] = re[i + k] - tr; im[i + k + len / 2] = im[i + k] - ti
                    re[i + k] += tr; im[i + k] += ti
                    let ncr = cr * wr - ci * wi
                    ci = cr * wi + ci * wr; cr = ncr
                }
                i += len
            }
            len <<= 1
        }
    }
}

// MARK: - a small diagonal Gaussian mixture

enum GMM {
    struct Model { var weights: [Double]; var means: [[Double]]; var variances: [[Double]] }

    static func meanVariance(_ x: [[Double]]) -> ([Double], [Double]) {
        let d = x[0].count, n = Double(x.count)
        var m = [Double](repeating: 0, count: d), v = [Double](repeating: 0, count: d)
        for r in x { for i in 0..<d { m[i] += r[i] } }
        for i in 0..<d { m[i] /= n }
        for r in x { for i in 0..<d { v[i] += (r[i] - m[i]) * (r[i] - m[i]) } }
        return (m, v.map { max(1e-3, $0 / n) })
    }

    static func logGaussian(_ x: [Double], mean: [Double], variance: [Double]) -> Double {
        var s = 0.0
        for i in 0..<x.count {
            let d = x[i] - mean[i]
            s += -0.5 * (log(2 * Double.pi * variance[i]) + d * d / variance[i])
        }
        return s / Double(x.count)                    // per dimension, so scores are comparable
    }

    static func logLikelihood(_ x: [Double], weights: [Double], means: [[Double]], variances: [[Double]]) -> Double {
        let parts = (0..<weights.count).map { log(max(1e-12, weights[$0])) / Double(x.count) + logGaussian(x, mean: means[$0], variance: variances[$0]) }
        let top = parts.max() ?? 0
        return top + log(parts.reduce(0) { $0 + exp($1 - top) })
    }

    /// k-means start (deterministic), then a few rounds of EM.
    static func train(_ x: [[Double]], k requested: Int, rounds: Int = 12) -> Model {
        let k = max(1, min(requested, x.count / 20))
        let (gm, gv) = meanVariance(x)
        var means = (0..<k).map { x[($0 * x.count) / k] }
        var variances = [[Double]](repeating: gv, count: k)
        var weights = [Double](repeating: 1 / Double(k), count: k)
        let d = gm.count
        for _ in 0..<rounds {
            var nk = [Double](repeating: 1e-6, count: k)
            var sum = [[Double]](repeating: [Double](repeating: 0, count: d), count: k)
            var sq = [[Double]](repeating: [Double](repeating: 0, count: d), count: k)
            for r in x {
                let lp = (0..<k).map { log(max(1e-12, weights[$0])) + logGaussian(r, mean: means[$0], variance: variances[$0]) * Double(d) }
                let top = lp.max()!
                let p = lp.map { exp($0 - top) }
                let z = p.reduce(0, +)
                for j in 0..<k {
                    let g = p[j] / z
                    nk[j] += g
                    for i in 0..<d { sum[j][i] += g * r[i]; sq[j][i] += g * r[i] * r[i] }
                }
            }
            for j in 0..<k {
                weights[j] = nk[j] / Double(x.count)
                for i in 0..<d {
                    let m = sum[j][i] / nk[j]
                    means[j][i] = m
                    variances[j][i] = max(gv[i] * 0.05, sq[j][i] / nk[j] - m * m)
                }
            }
        }
        return Model(weights: weights, means: means, variances: variances)
    }
}
