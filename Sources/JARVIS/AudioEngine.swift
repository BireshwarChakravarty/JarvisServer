#if os(macOS)
@preconcurrency import AVFoundation
import JarvisKit

/// The microphone and the speaker, through one engine so Apple's voice processing can remove his
/// own voice from what the microphone hears (echo cancellation, noise suppression, gain control).
///
/// Microphone audio comes out as 16 kHz mono 16-bit PCM in ~100 ms chunks, the format both the
/// voice (Gemini) and the Mac's speech recognition take. The last few seconds are kept, so when you
/// say "Jarvis, what's on today?" the whole sentence can be sent, not just what follows the name.
/// His voice goes in as 24 kHz 16-bit PCM and is played as it arrives.
final class AudioEngine: @unchecked Sendable {
    /// 16 kHz mono 16-bit PCM, about 100 ms at a time. Called on the audio thread.
    var onMic: ((Data, AVAudioPCMBuffer) -> Void)?
    /// Everything he said has finished playing. Called on the main thread.
    var onDrained: (() -> Void)?
    /// Whether echo cancellation is actually running.
    private(set) var echoCancelling = false
    private(set) var running = false

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let micFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let voiceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Speech.outputRate), channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var ring = Data()                         // the last few seconds, 16 kHz s16le
    private let ringBytes = 16_000 * 2 * 3            // 3 s
    private var pending = Data()                      // under 100 ms, waiting to be a chunk
    private var queued = 0                            // buffers scheduled and not yet played
    private var generation = 0                        // bumps on stop, so stale completions are ignored
    private var micLevelValue: Float = 0
    private var outLevelValue: Float = 0

    var micLevel: Float { lock.withLock { micLevelValue } }
    var outLevel: Float { lock.withLock { outLevelValue } }
    var isPlaying: Bool { lock.withLock { queued > 0 } }

    init() {
        engine.attach(player)
    }

    /// Starts the engine, with or without Apple's voice processing (echo cancellation). Blocking:
    /// call it off the main thread, with a time limit (some audio devices make it hang).
    func start(echoCancellation: Bool, microphone: Bool = true) throws {
        guard !running else { return }
        if !microphone {
            // the build's check: speaker only; recorded speech stands in for the microphone
            Log.info("audio", "starting the speaker only (recorded speech instead of the microphone)")
            let mixer = engine.mainMixerNode
            Log.info("audio", "output: \(Int(engine.outputNode.outputFormat(forBus: 0).sampleRate)) Hz")
            engine.connect(player, to: mixer, format: voiceFormat)
            engine.prepare()
            Log.info("audio", "prepared")
            try engine.start()
            Log.info("audio", "running")
            running = true
            return
        }
        Log.info("audio", "starting\(echoCancellation ? " with echo cancellation" : " without echo cancellation")")
        if echoCancellation {
            try engine.inputNode.setVoiceProcessingEnabled(true)       // must be set while stopped
            echoCancelling = engine.inputNode.isVoiceProcessingEnabled
        } else {
            echoCancelling = false
        }
        engine.connect(player, to: engine.mainMixerNode, format: voiceFormat)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        Log.info("audio", "input \(Int(inFormat.sampleRate)) Hz × \(inFormat.channelCount)")
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw Problem.noMicrophone }
        converter = AVAudioConverter(from: inFormat, to: micFormat)
        input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
            self?.capture(buffer)
        }
        engine.prepare()
        try engine.start()
        running = true
        // macOS lowers other apps' audio while voice processing runs; keep that gentle
        if echoCancelling {
            var ducking = AVAudioVoiceProcessingOtherAudioDuckingConfiguration()
            ducking.enableAdvancedDucking = true
            ducking.duckingLevel = .min
            input.voiceProcessingOtherAudioDuckingConfiguration = ducking
        }
    }

    func stop() {
        guard running else { return }
        stopPlayback()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }

    enum Problem: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }

    // MARK: Microphone

    private func capture(_ buffer: AVAudioPCMBuffer) {
        guard !injecting, let converter, let out = Convert.buffer(buffer, with: converter, to: micFormat) else { return }
        deliver(out)
    }

    /// Microphone audio at 16 kHz mono: kept, measured, and handed on in 100 ms chunks.
    private func deliver(_ out: AVAudioPCMBuffer) {
        guard let ch = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        let pcm = PCM.int16(samples)
        let level = PCM.meter(PCM.rms(samples))
        var chunks: [Data] = []
        lock.withLock {
            micLevelValue = level
            ring.append(pcm)
            if ring.count > ringBytes { ring.removeFirst(ring.count - ringBytes) }
            pending.append(pcm)
            while pending.count >= 3_200 {                    // 100 ms
                chunks.append(pending.prefix(3_200))
                pending.removeFirst(3_200)
            }
        }
        for c in chunks { onMic?(Data(c), out) }
    }

    /// For the build's end-to-end check: plays a recording into the microphone path, at real-time
    /// pace, exactly as if it had been spoken into the microphone.
    private var injecting = false

    func inject(_ url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        guard let conv = AVAudioConverter(from: file.processingFormat, to: micFormat),
              let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return }
        try file.read(into: all)
        guard let pcm = Convert.buffer(all, with: conv, to: micFormat), let ch = pcm.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(pcm.frameLength))) + [Float](repeating: 0, count: 16_000 * 2)
        injecting = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var i = 0
            while i < samples.count, let self {
                let n = min(1_600, samples.count - i)
                if let b = AVAudioPCMBuffer(pcmFormat: self.micFormat, frameCapacity: AVAudioFrameCount(n)) {
                    b.frameLength = AVAudioFrameCount(n)
                    samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
                    self.deliver(b)
                }
                i += n
                Thread.sleep(forTimeInterval: 0.1)
            }
            self?.injecting = false
        }
    }

    /// The last `seconds` of microphone audio.
    func recent(_ seconds: Double) -> Data {
        lock.withLock {
            let n = min(ring.count, Int(16_000 * 2 * seconds) & ~1)
            return Data(ring.suffix(n))
        }
    }

    // MARK: His voice

    /// Plays a piece of his voice (24 kHz s16le) right after what's already queued.
    func play(_ pcm16: Data) {
        let samples = PCM.floats(pcm16)
        guard !samples.isEmpty, running,
              let buf = AVAudioPCMBuffer(pcmFormat: voiceFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let level = PCM.meter(PCM.rms(samples))
        let gen: Int = lock.withLock { queued += 1; outLevelValue = level; return generation }
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let drained: Bool = self.lock.withLock {
                guard gen == self.generation else { return false }
                self.queued = max(0, self.queued - 1)
                if self.queued == 0 { self.outLevelValue = 0 }
                return self.queued == 0
            }
            if drained { DispatchQueue.main.async { self.onDrained?() } }
        }
        if !player.isPlaying { player.play() }
    }

    /// Silences him at once (you talked over him) and drops whatever was queued.
    func stopPlayback() {
        lock.withLock { generation += 1; queued = 0; outLevelValue = 0 }
        player.stop()
    }
}
#endif
