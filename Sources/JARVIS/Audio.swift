import AVFoundation
import Foundation

/// The one audio engine everything shares: the microphone in, JARVIS's voice out.
///
/// Apple's voice processing is switched on for both, which is what makes talking over him work:
/// it knows exactly what the speakers are playing (his voice goes through this same engine) and
/// removes it from the microphone, so he doesn't hear himself. Microphone audio is handed on as
/// 16 kHz mono, the rate both Apple's recogniser and Gemini Live want.
final class AudioEngine {
    static let micRate: Double = 16000
    static let playRate: Double = 24000

    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let micFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioEngine.micRate, channels: 1, interleaved: false)!
    let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioEngine.playRate, channels: 1, interleaved: false)!

    /// Called on the audio thread with each 16 kHz mono buffer.
    var onMic: ((AVAudioPCMBuffer) -> Void)?
    /// A second listener (Voice ID recording).
    var onMicExtra: ((AVAudioPCMBuffer) -> Void)?
    /// Microphone loudness (0…1, smoothed) for the menu bar and for noticing speech.
    private(set) var micLevel: Float = 0
    /// When the microphone last heard something louder than the room's background noise.
    private(set) var lastVoiceAt = Date.distantPast
    private var noiseFloor: Float = 0.01
    /// Loudness of what he is saying, for the HUD.
    private(set) var outLevel: Float = 0

    private(set) var running = false
    private(set) var echoCancelling = false
    private var micConverter: AVAudioConverter?
    private var micConverterInput: AVAudioFormat?
    private var playConverters: [String: AVAudioConverter] = [:]
    private let lock = NSLock()
    private var pending = 0
    private var generation = 0
    private var observer: NSObjectProtocol?
    var onPlaybackIdle: (() -> Void)?

    var isPlaying: Bool { lock.lock(); defer { lock.unlock() }; return pending > 0 }

    static func micPermission() -> AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    static func requestMic(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
    }

    /// Starts the engine. Voice processing is tried first; without it (no microphone, an odd
    /// device) the engine still runs, and JARVIS simply doesn't listen while he speaks.
    func start(echoCancellation: Bool = true) throws {
        guard !running else { return }
        _ = engine.outputNode                         // the output side must exist before voice processing is enabled
        let input = engine.inputNode
        if echoCancellation {
            do {
                try input.setVoiceProcessingEnabled(true)
                if #available(macOS 14.0, *) {
                    // keep music and other apps at normal volume while he listens
                    input.voiceProcessingOtherAudioDuckingConfiguration =
                        AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                }
                input.isVoiceProcessingAGCEnabled = true
                echoCancelling = true
            } catch {
                echoCancelling = false
                Log.warn("audio", "voice processing unavailable: \(error.localizedDescription)")
            }
        }
        if player.engine == nil { engine.attach(player) }
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        installTap()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            guard echoCancelling else { throw error }
            // some devices (and virtual machines) can't run voice processing: listen without it
            Log.warn("audio", "voice processing couldn't start (\(error.localizedDescription)); listening without echo cancellation")
            engine.stop()
            try? input.setVoiceProcessingEnabled(false)
            echoCancelling = false
            engine.connect(player, to: engine.mainMixerNode, format: playFormat)
            installTap()
            engine.prepare()
            try engine.start()
        }
        player.play()
        running = true
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.restartAfterRouteChange()
            }
        }
        let f = input.outputFormat(forBus: 0)
        Log.info("audio", "engine started: input \(Int(f.sampleRate)) Hz × \(f.channelCount), echo cancellation \(echoCancelling ? "on" : "off")")
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        running = false
    }

    /// A headset plugged in, a display with speakers connected: the engine stops itself; start it again.
    private func restartAfterRouteChange() {
        Log.info("audio", "audio devices changed; restarting the engine")
        engine.inputNode.removeTap(onBus: 0)
        micConverter = nil
        running = false
        do {
            engine.connect(player, to: engine.mainMixerNode, format: playFormat)
            installTap()
            engine.prepare()
            try engine.start()
            player.play()
            running = true
        } catch {
            Log.error("audio", "couldn't restart after the device change: \(error.localizedDescription)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.running else { return }
                try? self.start(echoCancellation: self.echoCancelling)
            }
        }
    }

    private func installTap() {
        let input = engine.inputNode
        input.removeTap(onBus: 0)                     // installing over an existing tap is fatal
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            Log.warn("audio", "no microphone input available")
            return
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.handleMic(buffer)
        }
    }

    private func handleMic(_ buffer: AVAudioPCMBuffer) {
        guard let mono = AudioEngine.firstChannel(buffer) else { return }
        // smoothed loudness
        if let p = mono.floatChannelData?[0] {
            var sum: Float = 0
            let n = Int(mono.frameLength)
            for i in 0..<n { sum += p[i] * p[i] }
            let rms = n > 0 ? sqrt(sum / Float(n)) : 0
            micLevel = micLevel * 0.6 + min(1, rms * 8) * 0.4
            // voice or not, against a slowly learnt noise floor (so a fan or traffic isn't "speech")
            noiseFloor = rms < noiseFloor ? noiseFloor * 0.9 + rms * 0.1 : noiseFloor * 0.998 + rms * 0.002
            if rms > max(0.006, noiseFloor * 2.5) { lastVoiceAt = Date() }
        }
        guard let out = convertMic(mono) else { return }
        onMic?(out)
        onMicExtra?(out)
    }

    /// Voice processing can deliver several channels; channel 0 is the processed microphone.
    static func firstChannel(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let n = b.frameLength
        guard n > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: b.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: n) else { return nil }
        out.frameLength = n
        let dst = out.floatChannelData![0]
        if let src = b.floatChannelData {
            if b.format.isInterleaved {
                let stride = Int(b.format.channelCount)
                for i in 0..<Int(n) { dst[i] = src[0][i * stride] }
            } else {
                dst.update(from: src[0], count: Int(n))
            }
        } else if let src = b.int16ChannelData {
            let stride = b.format.isInterleaved ? Int(b.format.channelCount) : 1
            for i in 0..<Int(n) { dst[i] = Float(src[0][i * stride]) / 32768 }
        } else {
            return nil
        }
        return out
    }

    private func convertMic(_ mono: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if mono.format.sampleRate == AudioEngine.micRate { return mono }
        if micConverter == nil || micConverterInput?.sampleRate != mono.format.sampleRate {
            micConverter = AVAudioConverter(from: mono.format, to: micFormat)
            micConverterInput = mono.format
        }
        guard let conv = micConverter else { return nil }
        return AudioEngine.convert(mono, with: conv, to: micFormat)
    }

    /// Streaming conversion: the converter keeps its filter state between calls.
    static func convert(_ buffer: AVAudioPCMBuffer, with conv: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        let status = conv.convert(to: out, error: &err) { _, inStatus in
            if fed { inStatus.pointee = .noDataNow; return nil }
            fed = true
            inStatus.pointee = .haveData
            return buffer
        }
        if status == .error { return nil }
        return out.frameLength > 0 ? out : nil
    }

    // MARK: playback

    /// Gemini's voice: 16-bit little-endian mono PCM.
    func play(pcm16 data: Data, rate: Int) {
        let count = data.count / 2
        guard count > 0, let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(count)) else { return }
        buf.frameLength = AVAudioFrameCount(count)
        let dst = buf.floatChannelData![0]
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<count {
                let lo = UInt16(raw[2 * i]), hi = UInt16(raw[2 * i + 1])
                dst[i] = Float(Int16(bitPattern: lo | (hi << 8))) / 32768
            }
        }
        play(buffer: buf)
    }

    /// Any buffer (the on-device voice, chimes): converted to the player's format and queued.
    func play(buffer: AVAudioPCMBuffer) {
        guard running, buffer.frameLength > 0 else { return }
        var b = buffer
        if b.format.channelCount != 1 || b.format.commonFormat != .pcmFormatFloat32 || b.format.isInterleaved {
            guard let m = AudioEngine.firstChannel(b) else { return }
            b = m
        }
        if b.format.sampleRate != AudioEngine.playRate {
            let key = "\(b.format.sampleRate)"
            if playConverters[key] == nil { playConverters[key] = AVAudioConverter(from: b.format, to: playFormat) }
            guard let conv = playConverters[key], let c = AudioEngine.convert(b, with: conv, to: playFormat) else { return }
            b = c
        }
        if let p = b.floatChannelData?[0] {
            var peak: Float = 0
            for i in stride(from: 0, to: Int(b.frameLength), by: 8) { peak = max(peak, abs(p[i])) }
            outLevel = min(1, peak * 1.4)
        }
        lock.lock(); pending += 1; let gen = generation; lock.unlock()
        player.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            if gen == self.generation { self.pending = max(0, self.pending - 1) }
            let idle = self.pending == 0 && gen == self.generation
            self.lock.unlock()
            if idle {
                self.outLevel = 0
                DispatchQueue.main.async { self.onPlaybackIdle?() }
            }
        }
        if !player.isPlaying { player.play() }
    }

    /// Stops his voice at once (the user talked over him).
    func flush() {
        lock.lock(); generation += 1; pending = 0; lock.unlock()
        player.stop()
        outLevel = 0
        if running { player.play() }
        // a fresh converter so no half-converted audio leaks into the next reply
        playConverters.removeAll()
    }

    enum Cue { case wake, done, thinking, error }

    /// Interface sounds (Settings › General can turn them off).
    func cue(_ c: Cue) {
        guard Settings.shared.sounds else { return }
        switch c {
        case .wake: tones([880, 1320], length: 0.09, volume: 0.18)
        case .done: tones([1320, 880], length: 0.08, volume: 0.12)
        case .thinking: tones([660], length: 0.05, volume: 0.07)
        case .error: tones([440, 330], length: 0.14, volume: 0.15)
        }
    }

    /// Kept for callers that just want the listening chime.
    func chime(up: Bool = true) { cue(up ? .wake : .done) }

    private func tones(_ notes: [Double], length: Double, volume: Double) {
        let sr = AudioEngine.playRate
        let noteLen = Int(sr * length)
        let total = noteLen * notes.count
        guard total > 0, let buf = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(total)) else { return }
        buf.frameLength = AVAudioFrameCount(total)
        let p = buf.floatChannelData![0]
        for (k, f) in notes.enumerated() {
            for i in 0..<noteLen {
                let t = Double(i) / sr
                let env = min(1, Double(i) / 200) * max(0, 1 - Double(i) / Double(noteLen))
                p[k * noteLen + i] = Float(sin(2 * .pi * f * t) * volume * env)
            }
        }
        play(buffer: buf)
    }
}
