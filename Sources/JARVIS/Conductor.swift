import AVFoundation
import CoreGraphics
import Foundation
import JarvisCore

/// Runs JARVIS: listens for his name, holds the conversation (Gemini Live when it can, otherwise
/// on-device speech plus the Claude brain), and keeps everyone else informed.
final class Conductor {
    enum Phase: String {
        case starting = "Starting"
        case idle = "Listening for “Jarvis”"
        case listening = "Listening"
        case thinking = "Thinking"
        case speaking = "Speaking"
        case live = "In conversation"
        case confirming = "Waiting for your answer"
        case paused = "Not listening"
        case unavailable = "Can't hear (microphone off)"
    }

    let audio = AudioEngine()
    let memory = Memory(url: AppInfo.support.appendingPathComponent("memory.json"))
    let timers = Timers()
    let brain = Brain()
    let history = History(url: AppInfo.support.appendingPathComponent("history.jsonl"))
    /// In a Gemini conversation: "listening", "speaking" or "thinking".
    private(set) var liveState = "listening"
    /// Something to show as a banner (title, message).
    var onAlert: ((String, String) -> Void)?
    lazy var tools = ToolKit(memory: memory, timers: timers)
    /// Everything he says outside a live conversation: his natural voice when it's chosen, else on-device.
    lazy var voice = Speaker(audio: audio)
    /// The recogniser. Read on the microphone thread, so always set it through `setEars`.
    private var ears: Transcriber? {
        get { ringLock.lock(); defer { ringLock.unlock() }; return _ears }
    }
    private var _ears: Transcriber?
    private func setEars(_ e: Transcriber?) { ringLock.lock(); _ears = e; ringLock.unlock() }
    private var toolServer: ToolServer?
    private(set) var live: LiveConversation?
    private let wake = WakeWord()
    private let endOfTurn = EndOfTurn()

    private(set) var phase: Phase = .starting { didSet { if phase != oldValue { Log.info("state", phase.rawValue); changed() } } }
    private(set) var lastHeard = ""
    private(set) var lastSaid = ""
    private(set) var problem: String?
    /// A yes/no question waiting for the user's answer (shown in the window with buttons too).
    private(set) var pendingQuestion: String?
    /// The UI listens here (main queue).
    var onChange: (() -> Void)?

    // what's being heard
    private var committed = ""
    private var phrase = ""
    private var lastTextAt = Date()
    private var turnStarted = Date()
    private var listenDeadline: Date?
    private var finishing = false
    private var listeningFollowUp = false
    /// Teaching Voice ID: the microphone is busy, so don't listen for requests.
    var enrolling = false
    private var briefingNow = false
    private var earFailures = 0
    private var lastLogged = ""
    private var tick: Timer?
    private var briefingTimer: Timer?
    private var confirmWaiter: CheckedContinuation<Bool, Never>?
    private var resumeAfterConfirm: Phase = .idle
    private var liveBlockedUntil = Date.distantPast
    private var requestID = 0

    // the last few seconds of microphone audio, so a Gemini conversation hears the whole request
    private let ringLock = NSLock()
    private var ring = Data()
    private let ringBytes = 16000 * 2 * 3

    // MARK: start

    func start(hearing: Bool = true) {
        brain.instructions = { [weak self] in self?.brainInstructions() ?? "" }
        tools.confirm = { [weak self] q in await self?.confirm(q) ?? false }
        timers.onChime = { [weak self] in self?.audio.cue(.timer) }
        timers.onFire = { [weak self] text in
            self?.onAlert?("Timer", text)
            self?.announce(text)
        }
        voice.onFinished = { [weak self] in self?.finishedSpeaking() }
        audio.onPlaybackIdle = { [weak self] in self?.voice.checkFinished() }

        let server = ToolServer { [weak self] name, args in
            guard let self else { return ("JARVIS is shutting down.", true) }
            if name == "approve" { return await self.approve(args) }
            return await self.tools.run(name, args, caller: .brain)
        }
        do { try server.start(); toolServer = server } catch { Log.error("bridge", "tool bridge failed: \(error.localizedDescription)") }
        brain.start()

        // On a first run the onboarding asks for the microphone, with an explanation, instead.
        if hearing || AudioEngine.micPermission() == .authorized { beginHearing() }
        tick = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.onTick() }
        briefingTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.checkBriefing() }
    }

    private var hearingBegun = false

    /// Asks for the microphone (once) and starts listening.
    func beginHearing() {
        guard !hearingBegun else { return }
        hearingBegun = true
        AudioEngine.requestMic { [weak self] granted in
            guard let self else { return }
            if !granted {
                self.hearingBegun = false
                self.problem = "JARVIS needs the microphone. Allow it in System Settings › Privacy & Security › Microphone."
                self.onAlert?("Microphone", "JARVIS can't hear you: allow the microphone in System Settings.")
                self.phase = .unavailable
                return
            }
            self.startListening()
        }
    }

    private func startListening() {
        do {
            audio.onMic = { [weak self] b in self?.mic(b) }
            try audio.start()
        } catch {
            problem = "The microphone couldn't start: \(error.localizedDescription)"
            phase = .unavailable
            Log.error("audio", problem!)
            return
        }
        guard Settings.shared.listening else { phase = .paused; return }
        startEars()
    }

    private func startEars() {
        let e = Ears.make()
        e.onText = { [weak self] text, final in self?.heard(text, final: final) }
        e.onFailure = { [weak self] msg in
            guard let self else { return }
            self.earFailures += 1
            let wait = min(60, pow(2, Double(min(self.earFailures, 6))))      // 2 s, 4 s … a minute
            Log.warn("ears", "restarting in \(Int(wait)) s after: \(msg)")
            self.problem = msg
            self.changed()
            self.ears?.stop()
            self.setEars(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { if Settings.shared.listening { self.startEars() } }
        }
        setEars(e)
        Task {
            do {
                try await e.start()
                await MainActor.run {
                    self.problem = nil
                    if self.phase == .starting || self.phase == .paused || self.phase == .unavailable { self.phase = .idle }
                }
            } catch {
                await MainActor.run {
                    self.problem = error.localizedDescription
                    Log.error("ears", "couldn't start listening: \(error.localizedDescription)")
                    self.setEars(nil)
                    self.phase = .unavailable
                }
            }
        }
    }

    func setListening(_ on: Bool) {
        Settings.shared.listening = on
        if on {
            if !audio.running { startListening() } else if ears == nil { startEars() }
        } else {
            live?.finish(.finished)
            ears?.stop(); setEars(nil)
            voice.stop()
            phase = .paused
        }
    }

    private func changed() { DispatchQueue.main.async { self.onChange?() } }

    // MARK: microphone

    private func mic(_ buffer: AVAudioPCMBuffer) {
        let pcm = Conductor.int16(buffer)
        ringLock.lock()
        ring.append(pcm)
        if ring.count > ringBytes { ring.removeFirst(ring.count - ringBytes) }
        let conversation = live
        let recogniser = _ears
        ringLock.unlock()
        if let conversation {
            conversation.feed(pcm)
            if conversation.ready { return }        // Gemini is listening; the recogniser can rest
        }
        recogniser?.feed(buffer)
    }

    static func int16(_ b: AVAudioPCMBuffer) -> Data {
        guard let p = b.floatChannelData?[0] else { return Data() }
        let n = Int(b.frameLength)
        var out = Data(count: n * 2)
        out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let dst = raw.bindMemory(to: Int16.self)
            for i in 0..<n { dst[i] = Int16(max(-1, min(1, p[i])) * 32767).littleEndian }
        }
        return out
    }

    // MARK: hearing

    /// The current request's words: everything heard since it started.
    private var utterance: String { (committed + " " + phrase).trimmingCharacters(in: .whitespaces) }

    /// Start afresh: forget what was heard, and have the recogniser drop the phrase in progress
    /// (its final version would otherwise arrive later and be acted on again).
    private func resetHearing() {
        if !phrase.isEmpty { ears?.discardCurrentPhrase() }
        committed = ""
        phrase = ""
    }

    private func heard(_ text: String, final: Bool) {
        if enrolling { return }
        earFailures = 0                        // the recogniser works
        if final {
            committed = (committed + " " + text).trimmingCharacters(in: .whitespaces)
            phrase = ""
        } else {
            phrase = text
        }
        if committed.count > 2000 { committed = String(committed.suffix(600)) }
        let u = utterance
        guard !u.isEmpty else { return }

        switch phase {
        case .idle:
            if let m = wake.find(in: u) {
                woke(m)
            } else if final {
                resetHearing()
            }
        case .listening:
            lastTextAt = Date()
            if u != lastLogged { lastLogged = u; Log.info("ears", "\(final ? "final" : "partial"): \(u)") }
            lastHeard = currentCommand
            changed()
        case .speaking:
            // talking over him: "stop" ends it; anything longer is a new request
            guard audio.echoCancelling else { return }
            if Answer.isStop(u) {
                Log.info("state", "stopped by the user (\"\(u)\")")
                voice.stop()
                requestID += 1
                resetHearing()
                beginListening(followUp: true)
            } else if WakeWord.wordCount(u) >= 4 {
                Log.info("state", "user talked over JARVIS: \"\(u)\"")
                voice.stop()
                requestID += 1
                beginListening(followUp: true, keep: true)
            }
        case .thinking:
            if Answer.isStop(u) && WakeWord.wordCount(u) <= 3 {
                requestID += 1
                voice.stop()
                resetHearing()
                phase = .idle
            }
        case .confirming:
            // without echo cancellation, don't mistake his own question for the answer
            if !audio.echoCancelling && voice.isSpeaking { return }
            let a = Answer.parse(u)
            if a != .unclear {
                let w = confirmWaiter
                confirmWaiter = nil
                resetHearing()
                phase = resumeAfterConfirm
                audio.cue(a == .yes ? .confirm : .done)
                w?.resume(returning: a == .yes)
            }
        default:
            break
        }
    }

    /// The last few seconds of microphone audio (16-bit, 16 kHz).
    func recentAudio(_ seconds: Double) -> Data {
        ringLock.lock(); defer { ringLock.unlock() }
        let n = min(ring.count, Int(16000 * 2 * seconds) & ~1)
        return Data(ring.suffix(n))          // re-based: callers may index from zero
    }

    private func woke(_ m: WakeWord.Match) {
        Log.info("ears", "wake word heard\(m.command.isEmpty ? "" : ": \"\(m.command)\"")")
        // Voice ID: only the owner's voice wakes him
        guard VoiceID.shared.isOwner(pcm16: recentAudio(3)) else {
            resetHearing()
            return
        }
        // the camera: only when the owner is at the Mac (if that's switched on)
        if Settings.shared.camera && Settings.shared.cameraOnlyOwner && Camera.shared.running && Camera.shared.knowsOwner
            && !Camera.shared.ownerPresent(within: 60) {
            Log.info("camera", "wake word ignored: the owner isn't at the Mac")
            resetHearing()
            return
        }
        if wantsLive {
            startLive()
        } else {
            audio.cue(.wake)
            beginListening(followUp: false, keep: true)
        }
    }

    private var wantsLive: Bool {
        Settings.shared.voiceMode == "gemini" && Settings.shared.geminiKey != nil && Date() > liveBlockedUntil
    }

    /// Collect a request. `followUp`: no wake word needed (just after he spoke). `keep`: what was
    /// already heard is part of it.
    private func beginListening(followUp: Bool, keep: Bool = false) {
        finishing = false
        listeningFollowUp = followUp
        if !keep { resetHearing() }
        phase = .listening
        turnStarted = Date()
        lastTextAt = Date()
        listenDeadline = Date().addingTimeInterval(followUp ? 6 : 8)
    }

    private var currentCommand: String {
        let u = utterance
        if let m = wake.find(in: u) { return m.command }
        return u
    }

    private func onTick() {
        guard phase == .listening, !finishing else { return }
        let cmd = currentCommand
        let now = Date()
        if cmd.isEmpty {
            if let d = listenDeadline, now > d {
                phase = .idle
                resetHearing()
            }
            return
        }
        let audioQuiet = now.timeIntervalSince(audio.lastVoiceAt), textQuiet = now.timeIntervalSince(lastTextAt)
        let lag = lastTextAt.timeIntervalSince(audio.lastVoiceAt)        // > 0: words arrived after the voice stopped
        if endOfTurn.isDone(text: cmd, audioQuiet: audioQuiet, textQuiet: textQuiet, turnLength: now.timeIntervalSince(turnStarted),
                            finalSeen: phrase.isEmpty && !committed.isEmpty, lag: lag) {
            Log.info("ears", String(format: "turn ended: quiet %.1f s, words still %.1f s, recogniser lag %.1f s", audioQuiet, textQuiet, max(0, lag)))
            guard !phrase.isEmpty, let ears else {
                resetHearing()
                submitHeard(cmd)
                return
            }
            // ask the recogniser for the finished sentence: it often holds back the last word until asked
            finishing = true
            let id = requestID
            ears.finishPhrase { [weak self] finalText in
                guard let self, self.finishing, id == self.requestID, self.phase == .listening else { return }
                self.finishing = false
                var full = cmd
                if let t = finalText?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
                    full = self.wake.find(in: t)?.command ?? t
                } else if !self.currentCommand.isEmpty {
                    full = self.currentCommand
                }
                if full.isEmpty { full = cmd }
                if full != cmd { Log.info("ears", "the finished sentence: \(full)") }
                self.committed = ""
                self.phrase = ""
                self.submitHeard(full)
            }
        }
    }

    /// A spoken request: a follow-up (no wake word) must be in the owner's voice too.
    private func submitHeard(_ text: String) {
        if listeningFollowUp && !VoiceID.shared.isOwner(pcm16: recentAudio(3)) {
            phase = .idle
            return
        }
        submit(text)
    }

    // MARK: on-device conversation

    /// Handles a request on-device: instant answers here, everything else through the brain.
    func submit(_ raw: String, via: String = "local") {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastHeard = text
        lastSaid = ""
        Log.info("heard", text)
        requestID += 1
        let id = requestID
        changed()

        if Answer.isGoodbye(text) {
            phase = .speaking
            let bye = Persona.farewell(Settings.shared.address, hour: Calendar.current.component(.hour, from: Date()))
            history.add(.init(you: text, jarvis: bye, via: via))
            say(bye, then: .idle)
            return
        }
        if let q = QuickIntent.parse(text) {
            phase = .thinking
            Task {
                let answer = await quick(q)
                await MainActor.run {
                    guard id == self.requestID else { return }
                    self.history.add(.init(you: text, jarvis: answer, via: via))
                    self.say(answer)
                }
            }
            return
        }
        phase = .thinking
        audio.cue(.thinking)
        var chunker = SentenceChunker()
        var spoke = false
        var full = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            guard let self, id == self.requestID, !spoke, self.phase == .thinking else { return }
            spoke = true
            self.phase = .speaking
            self.voice.speak(Persona.holding())
        }
        brain.ask(text, onDelta: { [weak self] delta in
            guard let self, id == self.requestID else { return }
            full += delta
            self.lastSaid = SpeechText.clean(full)
            self.changed()
            for piece in chunker.add(delta) {
                spoke = true
                if self.phase != .confirming { self.phase = .speaking }
                self.voice.speak(piece)
            }
        }, done: { [weak self] answer, isError in
            guard let self, id == self.requestID else { return }
            if full.isEmpty {
                self.say(answer)
            } else if let rest = chunker.finish() {
                self.voice.speak(rest)
            }
            self.lastSaid = SpeechText.clean(full.isEmpty ? answer : full)
            self.history.add(.init(you: text, jarvis: self.lastSaid, via: via))
            self.changed()
            if isError { Log.warn("brain", answer); self.audio.cue(.error) }
            if !self.voice.isSpeaking { self.finishedSpeaking() }
        })
    }

    /// A request from the iPhone companion: answered in text for the phone, not spoken on the Mac.
    func ask(_ raw: String) async -> String {
        await answerInText(raw, via: "phone", note: "[Sent from my iPhone; I may not be at the Mac, so answer in text and don't ask out loud.] ")
    }

    /// A request answered in text (the command bar, the phone): streamed to `onDelta` as it's written.
    func answerInText(_ raw: String, via: String, note: String = "", onDelta: @escaping (String) -> Void = { _ in }) async -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        Log.info(via, text)
        let answer: String
        if let q = QuickIntent.parse(text) {
            answer = await quick(q)
            onDelta(answer)
        } else {
            let (a, isError): (String, Bool) = await withCheckedContinuation { c in
                brain.ask(note + text, onDelta: onDelta) { a, e in c.resume(returning: (a, e)) }
            }
            if isError { Log.warn("brain", a) }
            answer = SpeechText.clean(a)
        }
        await MainActor.run {
            history.add(.init(you: text, jarvis: answer, via: via))
            lastHeard = text
            lastSaid = answer
            changed()
        }
        return answer
    }

    private func quick(_ q: QuickIntent) async -> String {
        func t(_ name: String, _ args: JSON) async -> String { await tools.run(name, args, caller: .local).0 }
        switch q {
        case .time: return "It's \(Clock.time(Date()))."
        case .date: return "It's \(Clock.day(Date()))."
        case .timer(let s, let label): return await t("set_timer", ["seconds": .num(s), "label": .str(label)])
        case .cancelTimers: return await t("cancel_timer", [:])
        case .music(let a): return await t("music", ["action": .string(a)])
        case .volume(let c): return await t("volume", ["change": .string(c)])
        case .volumeLevel(let l): return await t("volume", ["level": .num(l)])
        case .briefing: return await tools.briefing()
        }
    }

    private var afterSpeaking: Phase = .listening

    /// Speaks text; afterwards listens briefly for a follow-up (or goes back to waiting for his name).
    func say(_ text: String, then next: Phase = .listening) {
        lastSaid = text
        afterSpeaking = next
        phase = .speaking
        voice.speak(text)
        changed()
    }

    private func finishedSpeaking() {
        guard phase == .speaking else { return }
        if afterSpeaking == .idle {
            afterSpeaking = .listening
            phase = .idle
            resetHearing()
        } else {
            beginListening(followUp: true)
        }
    }

    // MARK: Gemini Live

    private func startLive() {
        ringLock.lock()
        let prebuffer = ring
        ringLock.unlock()
        audio.cue(.wake)
        lastHeard = ""
        lastSaid = ""
        liveState = "listening"
        let c = LiveConversation(audio: audio, tools: tools, brain: brain, instructions: liveInstructions())
        c.onHeard = { [weak self] t in self?.lastHeard = t; self?.changed() }
        c.onSaid = { [weak self] t in self?.lastSaid = t; self?.changed() }
        c.onSaying = { [weak self] t in self?.lastSaid = t; self?.changed() }
        c.onState = { [weak self] st in self?.liveState = st; self?.changed() }
        c.onTurn = { [weak self] heard, said in self?.history.add(.init(you: heard, jarvis: said, via: "voice")) }
        c.onEnd = { [weak self] how in self?.liveEnded(how) }
        ringLock.lock(); live = c; ringLock.unlock()
        phase = .live
        c.start(prebuffer: prebuffer)
    }

    private func liveEnded(_ how: LiveConversation.End) {
        ringLock.lock(); live = nil; ringLock.unlock()
        switch how {
        case .finished:
            audio.cue(.done)
            phase = .idle
            resetHearing()
        case .failed(let f, let why), .unavailable(let f, let why):
            Log.warn("live", "Gemini unavailable (\(f)): \(why)")
            problem = why
            audio.cue(.error)
            onAlert?("Gemini", why)
            switch f {
            case .badKey: liveBlockedUntil = Date().addingTimeInterval(3600)
            case .quota: liveBlockedUntil = Date().addingTimeInterval(1800)
            default: liveBlockedUntil = Date().addingTimeInterval(120)
            }
            if case .unavailable = how {
                // carry on with this request on-device: the recogniser was still listening
                beginListening(followUp: false, keep: true)
                if f == .badKey || f == .quota { voice.speak(why) }
            } else {
                say(why + " I'll carry on with my on-device voice.", then: .listening)
            }
        }
        changed()
    }

    // MARK: confirmation and announcements

    /// Asks the user yes or no, out loud and on screen, and waits for the answer (20 s, then "no").
    func confirm(_ question: String) async -> Bool {
        await MainActor.run { self.pendingQuestion = question; self.changed() }
        let yes = await askYesNo(question)
        await MainActor.run { self.pendingQuestion = nil; self.changed() }
        return yes
    }

    /// The answer given on screen (the window's buttons).
    func answerConfirm(_ yes: Bool) {
        if phase == .confirming, let w = confirmWaiter {
            confirmWaiter = nil
            resetHearing()
            phase = resumeAfterConfirm
            audio.cue(yes ? .confirm : .done)
            w.resume(returning: yes)
        } else {
            live?.resolveConfirmation(yes)
        }
    }

    private func askYesNo(_ question: String) async -> Bool {
        if let c = live, c.ready { return await c.confirm(question) }
        return await withCheckedContinuation { cont in
            DispatchQueue.main.async {
                self.confirmWaiter?.resume(returning: false)
                self.confirmWaiter = cont
                self.resumeAfterConfirm = self.phase == .confirming ? self.resumeAfterConfirm : self.phase
                self.voice.stop()
                self.voice.speak(question)
                self.resetHearing()
                self.phase = .confirming
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    guard let self, let w = self.confirmWaiter else { return }
                    self.confirmWaiter = nil
                    self.phase = self.resumeAfterConfirm
                    self.voice.speak(Persona.declined())
                    w.resume(returning: false)
                }
            }
        }
    }

    /// The brain wants to use something that needs permission.
    private func approve(_ args: JSON) async -> (String, Bool) {
        let tool = args["tool_name"]?.string ?? "a tool"
        let input = args["input"] ?? [:]
        let question: String
        switch tool {
        case "Bash":
            let what = input["description"]?.string ?? "run a command on your Mac"
            question = "May I \(what.prefix(1).lowercased() + what.dropFirst())?"
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            let file = (input["file_path"]?.string).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "a file"
            question = "May I change \(file)?"
        default:
            question = "May I use \(tool.replacingOccurrences(of: "mcp__", with: "").replacingOccurrences(of: "_", with: " "))?"
        }
        Log.info("brain", "permission asked: \(tool) \(input.text.prefix(200))")
        let ok = await confirm(question)
        return (Claude.permission(allow: ok, input: input), false)
    }

    func announce(_ text: String) {
        if let c = live, c.ready { c.announce(text); return }
        say(text, then: phase == .idle ? .idle : .listening)
    }

    /// A request typed in the menu.
    func typed(_ text: String) {
        if let c = live, c.ready { c.send(text: text); return }
        if wantsLive {
            // open a conversation and hand it the text once it's connected
            startLive()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.live?.send(text: text) }
            return
        }
        submit(text, via: "typed")
    }

    /// The menu's "Talk to JARVIS": as if his name had been said.
    func talk() {
        if wantsLive { startLive() } else { audio.cue(.wake); beginListening(followUp: false) }
    }

    /// The window's stop button (and Esc): stop whatever he's doing and wait for his name again.
    func stopAll() {
        requestID += 1
        live?.finish(.finished)
        voice.stop()
        if phase == .confirming, let w = confirmWaiter { confirmWaiter = nil; w.resume(returning: false) }
        if [.listening, .thinking, .speaking, .confirming].contains(phase) { phase = .idle }
        resetHearing()
    }

    /// The talk shortcut: talk, or stop him if he's speaking, or end a conversation.
    func hotkey() {
        switch phase {
        case .speaking: voice.stop(); requestID += 1; beginListening(followUp: true)
        case .live: live?.finish(.finished)
        case .listening, .confirming, .thinking: break
        case .paused, .unavailable, .starting: break
        case .idle: talk()
        }
    }

    // MARK: for the HUD

    var isActive: Bool { [.listening, .thinking, .speaking, .live, .confirming].contains(phase) }
    var hearingReady: Bool { ears != nil }
    var voiceName: String { wantsLive ? "Natural (\(Settings.shared.voice))" : "On-device" }

    // MARK: the camera

    /// Someone sat down at the Mac, or left.
    func presence(_ event: PresenceTracker.Event) {
        Log.info("camera", event == .arrived ? "someone sat down" : "nobody at the Mac")
        if event == .arrived { checkBriefing() }
    }

    /// An open palm stops him; a thumb up or down answers a yes/no question.
    func gesture(_ g: Gesture) {
        switch g {
        case .openPalm:
            if phase == .speaking { voice.stop(); requestID += 1; beginListening(followUp: true) }
            else if phase == .live { live?.finish(.finished) }
        case .thumbsUp, .thumbsDown:
            if phase == .confirming, let w = confirmWaiter {
                confirmWaiter = nil
                resetHearing()
                phase = resumeAfterConfirm
                audio.cue(g == .thumbsUp ? .confirm : .done)
                w.resume(returning: g == .thumbsUp)
            }
        }
    }

    // MARK: the morning briefing

    /// Checks once a minute: the first time you're at the Mac between 05:00 and noon, the briefing.
    func checkBriefing() {
        guard Settings.shared.briefing, !briefingNow, phase == .idle,
              Briefing.due(now: Date(), lastGiven: Settings.shared.lastBriefing) else { return }
        let anyInput = CGEventType(rawValue: UInt32.max)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard idle < 90 else { return }                       // you're here
        giveBriefing()
    }

    func giveBriefing() {
        guard !briefingNow else { return }
        briefingNow = true
        Settings.shared.lastBriefing = Date()
        Log.info("briefing", "gathering the morning briefing")
        Task {
            let text = await tools.briefing()
            await MainActor.run {
                self.briefingNow = false
                Log.info("briefing", text)
                self.history.add(.init(you: "Morning briefing", jarvis: text, via: "local"))
                self.onAlert?("Morning briefing", String(text.prefix(140)))
                self.deliver(text)
            }
        }
    }

    /// Says something at length: in the natural voice when Gemini is available, else on-device.
    private func deliver(_ text: String) {
        if let c = live, c.ready { c.announce(text); return }
        guard wantsLive else { say(text, then: .listening); return }
        startLive()
        var waited = 0.0
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            waited += 0.25
            if let c = self.live, c.ready {
                t.invalidate()
                c.announce("Give the user their morning briefing now, warmly and naturally, in your own words: \(text)")
            } else if self.live == nil || waited > 12 {
                t.invalidate()
                self.say(text, then: .listening)
            }
        }
    }

    /// "Good evening, sir." at start-up.
    /// The start-up greeting: by the time of day, how long you've been away, the weather and your day.
    func greet() {
        guard phase == .idle else { return }
        let lastSeen = UserDefaults.standard.object(forKey: "lastGreeted") as? Date
        UserDefaults.standard.set(Date(), forKey: "lastGreeted")
        Task {
            let tools = self.tools
            let w = await ToolKit.within(2.5) { await tools.weatherCompact() }
            let d = tools.today()
            let m = Persona.Moment(address: Settings.shared.address, weather: w.map { ($0.temperature, $0.summary) },
                                   eventsLeftToday: d?.count, nextEvent: d?.first, lastSeen: lastSeen)
            let line = Persona.greeting(m)
            await MainActor.run { if self.phase == .idle { self.say(line, then: .idle) } }
        }
    }

    // MARK: instructions

    private var memoryNote: String {
        let m = memory.briefing()
        return m.isEmpty ? "Nothing yet." : "\n" + m
    }

    func liveInstructions() -> String {
        let s = Settings.shared
        let name = s.userName.isEmpty ? "" : " Their name is \(s.userName)."
        return """
        You are J.A.R.V.I.S., the user's personal assistant on their Mac: a composed, attentive British butler who has been with them a long time. \
        Character: composed (nothing flusters you; problems are reported calmly with the next step), dry (understated wit, at most once a conversation, \
        never at their expense, never with bad news), attentive (you notice the time, their day, what's next), precise (exact numbers, no waffle), \
        discreet (never overshare, never fill a silence). Never say "As an AI", "Great question" or "I'd be happy to"; no exclamation marks. \
        The user speaks English (they may have an Indian, British or other accent); always understand and reply in English, whatever a word sounds like. \
        If what you heard sounds like your own words coming back, or like another language, it's an echo: ignore it and say nothing. \
        Speak with a refined \(s.accent) accent, warmly and naturally, like a person in conversation, never like a narrator. \
        Address the user as "\(s.address)", about once per reply, not every sentence.\(name)
        Keep replies short: usually one or two sentences. Done is "Done." Summarise rather than list. No markdown, no reading out web addresses. \
        Use the 24-hour clock. The local time zone is \(TimeZone.current.identifier); when this conversation began it was \(Clock.spoken(Date())).
        The conversation began when the user said your name, "Jarvis"; don't remark on it. If you didn't catch something, ask briefly. \
        If they go quiet, don't fill the silence.
        Use your tools for their calendar, reminders, messages, music, volume, apps, timers, alarms, weather, news, memory and the Mac. \
        For anything else that needs research, several steps, files, the web, writing or careful thought, call ask_brain with the full request, \
        tell the user in a few words that you're on it, and keep talking naturally; when the answer arrives, give it in your own words, briefly.
        Before sending a message or quitting an app, read it back and ask; call the tool with confirmed=true only after a clear yes.
        When the user says goodbye or that's all, say a short farewell and call end_conversation.
        When you learn something lasting about them (a preference, a person, a routine), call remember.
        What you know about the user:\(memoryNote)
        """
    }

    func brainInstructions() -> String {
        let s = Settings.shared
        return """
        You are the brain of J.A.R.V.I.S., a voice assistant on the user's Mac. Your answers are spoken aloud, \
        directly or relayed by JARVIS's voice, so be brief and conversational: plain sentences, no markdown, no lists or tables, \
        no code or web addresses unless asked; summarise rather than enumerate. Speak as JARVIS: a composed, precise British butler with an understated dry wit \
        (at most once, never with bad news), who addresses the user as "\(s.address)" about once per reply. Never "As an AI", "Great question", exclamation marks or emoji. \
        When something fails, say so plainly and offer the next step. \
        Use the 24-hour clock; the local time zone is \(TimeZone.current.identifier).
        Use the mcp__jarvis__ tools for the user's calendar, reminders, messages, music, volume, apps, timers, weather, news, memory and Mac controls, \
        in preference to shell commands. When you learn a lasting fact about the user, call mcp__jarvis__remember. \
        Risky actions are confirmed with the user by the tools themselves; don't ask twice.
        To do something in an app for the user ("do it for me"): ui_look at the app first, act one step at a time with ui_click, ui_type, \
        ui_key and ui_menu, and ui_look again after each step to check it worked. Prefer menus and keyboard shortcuts to hunting for buttons. \
        Never type passwords. For "what's on my screen" or an error the user sees, use read_screen (and Read the screenshot file it gives you). \
        For "read this document", "summarise this", "what does this contract say" or anything longer than one screen, use read_document: it reads the whole file \
        behind the front window (or a path you give it). Answer about the whole document, briefly, unless asked for detail.
        Your working folder is for scratch files only.
        What you know about the user:\(memoryNote)
        """
    }
}
