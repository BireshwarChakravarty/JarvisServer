import Foundation

/// What JARVIS is doing, as the screen shows it.
public enum Phase: Equatable, Sendable {
    /// Listening on the Mac for "Jarvis"; nothing leaves the Mac.
    case standby
    /// You're talking to him.
    case listening
    /// He's working out what to say.
    case thinking
    case speaking
    /// The microphone is off.
    case off
    case problem(String)
}

/// A piece of real work handed to the brain (Claude), which runs while the conversation carries on.
public struct Job: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable { case working, done, failed }
    public var id: String
    public var request: String
    public var status: Status = .working
    /// The tool the brain is using right now ("Calendar", "Mail"…), for the screen.
    public var step: String?
    public var result = ""

    public init(id: String, request: String, status: Status = .working, step: String? = nil, result: String = "") {
        self.id = id
        self.request = request
        self.status = status
        self.step = step
        self.result = result
    }
}

/// The whole conversation as one state machine: every input from the ears, the brain, the speaker
/// and the clock goes in; the state and the things to do come out. No audio, processes or timers in
/// here, so every rule can be tested.
///
/// Everything happens on the Mac: the Mac's own speech recognition hears you, Claude Code (on your
/// plan) thinks and acts, and his voice (Kokoro) speaks each sentence as soon as Claude writes it.
public struct Conversation: Sendable {
    public enum Input: Sendable {
        /// What the Mac's speech recognition has heard in the current stretch (it grows as you talk).
        case heard(String)
        case typed(String)
        /// The keyboard shortcut: talk to him without saying his name; pressed again, that's all.
        case summon
        case brain(jobID: String, ClaudeStream.Event)
        case brainFailed(jobID: String, reason: String)
        /// Everything he was asked to say has been said.
        case playbackDrained
        case mute(Bool)
        /// You pressed Stop (or Esc): he stops talking at once and listens.
        case hush
        /// Something the Mac needs him to tell you unprompted (a timer has ended).
        case announce(String)
        case tick
    }

    public enum Effect: Equatable, Sendable {
        case startJob(id: String, request: String)
        case cancelJob(id: String)
        /// Say this line, after anything already queued.
        case say(String)
        /// Stop talking now, and drop anything still queued.
        case stopSpeaking
        /// Start a new stretch of recognition, so what was heard before doesn't carry over.
        case freshEars
    }

    // MARK: State

    public private(set) var phase: Phase = .standby
    /// What you said in this exchange.
    public private(set) var heard = ""
    /// What he's said in this exchange.
    public private(set) var said = ""
    public private(set) var jobs: [Job] = []

    /// How long a request must stay unchanged before it counts as finished.
    public var settleSeconds: Double = 1.3
    /// After he answers, how long he listens for a follow-up without his name.
    public var followUpSeconds: Double = 8
    /// After his name alone (or the shortcut), how long he waits for the request.
    public var requestSeconds: Double = 7
    /// Words heard this soon after he stops speaking may still be his own voice.
    public var echoGuardSeconds: Double = 0.8

    private var dictated = ""
    private var dictatedAt: Double = 0
    private var listenStarted: Double = 0
    private var followUp = false
    private var muted = false
    private var speaking = false
    /// Streamed words not yet a whole sentence.
    private var pending = ""
    /// The job whose words are being spoken; nil when he's been told to be quiet.
    private var voiced: String?
    private var spokeFor: Set<String> = []
    private var jobCounter = 0
    private let wake = WakeWord()

    public init() {}

    public var inConversation: Bool { phase == .listening || phase == .thinking || phase == .speaking }
    private var working: Bool { jobs.contains { $0.status == .working } }

    // MARK: Rules

    public mutating func handle(_ input: Input, now: Double) -> [Effect] {
        var fx: [Effect] = []
        switch input {
        case .heard(let text):
            guard !muted else { break }
            switch phase {
            case .standby, .problem:
                guard let m = wake.find(in: text) else { break }
                fx += listen(now: now, followUp: false, fresh: false)
                dictated = m.command
                dictatedAt = now
                heard = m.command
            case .listening:
                if followUp, now - listenStarted < echoGuardSeconds { break }
                let command = wake.find(in: text)?.command ?? text
                if followUp, Speech.isEcho(command, of: said) { break }
                if command != dictated { dictated = command; dictatedAt = now; heard = command }
            case .speaking, .thinking:
                // only his name interrupts him (anything else may be his own voice)
                guard let m = wake.find(in: text), !Speech.isEcho(text, of: said) || m.command.isEmpty else { break }
                fx += quiet()
                fx += listen(now: now, followUp: false, fresh: false)
                dictated = m.command
                dictatedAt = now
                heard = m.command
            case .off:
                break
            }

        case .typed(let text):
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { break }
            if speaking || voiced != nil { fx += quiet() }
            fx += submit(t, now: now)

        case .summon:
            guard !muted else { break }
            switch phase {
            case .speaking, .thinking:
                fx += quiet()
                fx += listen(now: now, followUp: false, fresh: true)
            case .listening:
                fx += standby()
            default:
                fx += listen(now: now, followUp: false, fresh: true)
            }

        case .brain(let id, let e):
            fx += brain(id, e, now: now)

        case .brainFailed(let id, let reason):
            guard let i = jobs.firstIndex(where: { $0.id == id }) else { break }
            jobs[i].status = .failed
            jobs[i].result = reason
            if voiced == id { pending = ""; fx += say(reason) ; spokeFor.insert(id) }
            fx += afterJob(now: now)

        case .playbackDrained:
            speaking = false
            guard phase == .speaking else { break }
            if voiced != nil, working { phase = .thinking; break }      // more to come
            fx += listen(now: now, followUp: true, fresh: true)

        case .mute(let on):
            muted = on
            if on {
                if speaking || voiced != nil { fx += quiet() }
                phase = .off
            } else if phase == .off {
                phase = .standby
                fx.append(.freshEars)
            }

        case .hush:
            guard speaking || phase == .speaking || voiced != nil else { break }
            fx += quiet()
            fx += listen(now: now, followUp: true, fresh: true)

        case .announce(let note):
            guard !muted else { break }
            if !inConversation { heard = "" ; said = "" }
            fx += say(note)

        case .tick:
            guard phase == .listening else { break }
            if !dictated.isEmpty, now - dictatedAt >= settleSeconds {
                fx += submit(dictated, now: now)
            } else if dictated.isEmpty, now - listenStarted > (followUp ? followUpSeconds : requestSeconds) {
                fx += standby()
            }
        }
        return fx
    }

    private mutating func brain(_ id: String, _ e: ClaudeStream.Event, now: Double) -> [Effect] {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].status == .working else { return [] }
        var fx: [Effect] = []
        switch e {
        case .tool(let name):
            jobs[i].step = name
            // words before a tool are a whole thought ("Checking your calendar")
            if voiced == id, !pending.trimmingCharacters(in: .whitespaces).isEmpty {
                let line = Speech.clean(pending)
                pending = ""
                if !line.isEmpty { fx += say(line); spokeFor.insert(id) }
            }
        case .text(let t):
            jobs[i].result += t
            guard voiced == id else { break }
            pending += t
            for line in Speech.sentences(from: &pending) { fx += say(line); spokeFor.insert(id) }
        case .done(let result, let ok):
            jobs[i].status = ok ? .done : .failed
            if !result.isEmpty { jobs[i].result = result }
            if voiced == id {
                let rest = Speech.clean(pending)
                pending = ""
                if !rest.isEmpty { fx += say(rest); spokeFor.insert(id) }
                if !spokeFor.contains(id) {
                    // nothing was streamed: say the result itself
                    let line = Speech.clean(ok ? jobs[i].result : "I couldn't do that. \(jobs[i].result)")
                    if !line.isEmpty { fx += say(line); spokeFor.insert(id) }
                }
            }
            fx += afterJob(now: now)
        case .retrying(let reason, _):
            jobs[i].step = "Retrying (\(reason))"
        case .started:
            break
        }
        return fx
    }

    /// A job finished: if he has nothing left to say, he listens for a follow-up.
    private mutating func afterJob(now: Double) -> [Effect] {
        if !working { voiced = nil }
        guard !speaking, phase == .thinking, !working else { return [] }
        return listen(now: now, followUp: true, fresh: true)
    }

    private mutating func submit(_ request: String, now: Double) -> [Effect] {
        heard = request
        dictated = ""
        if Speech.isStop(request) {
            var fx = quiet()
            for j in jobs where j.status == .working { fx.append(.cancelJob(id: j.id)) }
            for i in jobs.indices where jobs[i].status == .working { jobs[i].status = .failed; jobs[i].result = "Cancelled." }
            return fx + standby()
        }
        jobCounter += 1
        let id = "job-\(jobCounter)"
        jobs.append(Job(id: id, request: request))
        if jobs.count > 20 { jobs.removeFirst(jobs.count - 20) }
        said = ""
        pending = ""
        voiced = id
        phase = .thinking
        return [.startJob(id: id, request: request)]
    }

    private mutating func say(_ line: String) -> [Effect] {
        guard !muted else { return [] }
        said += (said.isEmpty ? "" : " ") + line
        speaking = true
        phase = .speaking
        return [.say(line)]
    }

    /// Stops him talking, and keeps the rest of the current job's words unsaid.
    private mutating func quiet() -> [Effect] {
        let wasSpeaking = speaking
        speaking = false
        pending = ""
        voiced = nil
        return wasSpeaking ? [.stopSpeaking] : []
    }

    private mutating func listen(now: Double, followUp: Bool, fresh: Bool) -> [Effect] {
        phase = .listening
        self.followUp = followUp
        listenStarted = now
        dictated = ""
        dictatedAt = now
        if !followUp { heard = ""; said = "" }
        return fresh ? [.freshEars] : []
    }

    private mutating func standby() -> [Effect] {
        phase = muted ? .off : .standby
        dictated = ""
        followUp = false
        return [.freshEars]
    }
}
