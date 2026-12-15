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

/// The whole conversation as one state machine: every input from the ears, the voice, the brain and
/// the clock goes in; the state and the things to do come out. No audio, sockets or timers in here,
/// so every rule can be tested.
public struct Conversation: Sendable {
    public enum Input: Sendable {
        /// What the Mac's own speech recognition heard (only used to catch "Jarvis").
        case heardOnMac(String)
        case typed(String)
        case live(Live.Event)
        case liveClosed(reason: String?)
        case brain(jobID: String, ClaudeStream.Event)
        case brainFailed(jobID: String, reason: String)
        /// The speaker finished playing everything he said.
        case playbackDrained
        case mute(Bool)
        /// You pressed Stop (or Esc twice): he stops talking at once and listens.
        case hush
        /// Something the Mac needs him to tell you unprompted (a timer has ended).
        case announce(String)
        /// The keyboard shortcut: talk to him without saying his name; pressed again, it ends.
        case summon
        /// One of his quick hands finished (music, volume, timers…).
        case handsResult(id: String, reply: MCP.Reply)
        case tick
    }

    public enum Effect: Equatable, Sendable {
        case connectLive(resume: String?)
        case disconnectLive
        /// Something for the voice (the active provider encodes it).
        case voice(VoiceCommand)
        /// Whether microphone audio goes to the voice. Only while you're talking to him.
        case streamMic(Bool)
        case play(Data)
        case stopPlayback
        case startJob(id: String, request: String)
        case cancelJob(id: String)
        /// Offline: say this in the Mac's own voice.
        case speakLocally(String)
        /// Run one of his quick hands in the app, now.
        case handsCall(id: String, name: String, args: JSONValue)
    }

    /// The one tool the voice has: hand real work to the brain.
    public static let doTask = Live.Tool(
        name: "do_task",
        description: "Hand a job to your engineering mind, which can act on this Mac: calendar, reminders, mail, messages, files, apps, settings, the web, and anything that needs checking rather than guessing. Use it for anything beyond conversation and quick facts. Describe the job completely in plain words, including names, times and the exact wording of any message. It runs in the background; tell the user briefly that you're on it, and keep talking with them meanwhile.",
        parameters: [
            "type": "OBJECT",
            "properties": ["request": ["type": "STRING", "description": "The complete job, in plain words."]],
            "required": ["request"],
        ])

    /// Hands the voice uses itself, for things that should happen at once: no round trip through
    /// the brain. Everything else (and anything that sends) goes through do_task.
    public static let quickTools: [Live.Tool] = ["now", "music", "volume", "timer_start", "timers", "timer_cancel", "open", "weather"]
        .compactMap { Hands.tool($0) }
        .map { Live.Tool(name: $0.name, description: $0.description, parameters: Live.schema($0.schema), nonBlocking: false) }

    /// Every tool the voice is given.
    public static let voiceTools: [Live.Tool] = [doTask] + quickTools

    // MARK: State

    public private(set) var phase: Phase = .standby
    /// What you said in this exchange.
    public private(set) var heard = ""
    /// What he's saying in this exchange.
    public private(set) var said = ""
    public private(set) var jobs: [Job] = []
    public private(set) var connected = false

    /// How long he waits for a follow-up after speaking, before going back to standby.
    public var followUpSeconds: Double = 8
    /// Whether the Gemini voice can be used (a key, and the internet). Without it he still listens,
    /// works and answers, in the Mac's own voice.
    public var voiceAvailable = true
    /// Offline: how long a request must stay unchanged before it counts as finished.
    public var settleSeconds: Double = 1.3
    private var offline = false
    private var dictated = ""
    private var dictatedAt: Double = 0
    private var connecting = false
    private var ready = false
    private var micOpen = false
    private var muted = false
    private var playing = false
    private var turnDone = true
    private var lastActivity: Double = 0
    private var resumeHandle: String?
    private var pending: [VoiceCommand] = []    // waiting for the connection
    private var toolNames: [String: String] = [:]
    private var jobCounter = 0
    private let wake = WakeWord()

    public init() {}

    public var inConversation: Bool { phase == .listening || phase == .thinking || phase == .speaking }

    // MARK: Rules

    public mutating func handle(_ input: Input, now: Double) -> [Effect] {
        var fx: [Effect] = []
        switch input {
        case .heardOnMac(let text):
            if offline, phase == .listening {
                // offline, the Mac's own recognition hears the whole request
                let command = wake.find(in: text)?.command ?? text
                if command != dictated { dictated = command; dictatedAt = now; heard = command }
                break
            }
            guard !muted, !inConversation, let m = wake.find(in: text) else { break }
            if !voiceAvailable {
                offline = true
                dictated = m.command
                dictatedAt = now
                heard = m.command
                said = ""
                phase = .listening
                lastActivity = now
                break
            }
            // The voice hears the request itself: the microphone stream starts with the last few
            // seconds of audio, so "Jarvis, what's on today?" arrives whole, however the Mac's
            // recognition split it.
            lastActivity = now
            heard = ""
            said = ""
            phase = .listening
            fx += open()

        case .typed(let text):
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { break }
            lastActivity = now
            if playing { fx.append(.stopPlayback); playing = false }
            heard = t
            said = ""
            phase = .thinking
            if !voiceAvailable {
                offline = true
                fx += startOfflineJob(t)
                break
            }
            fx += open()
            fx += send(.text(t))

        case .live(let e):
            fx += live(e, now: now)

        case .liveClosed(let reason):
            connected = false; ready = false; connecting = false
            if micOpen { micOpen = false; fx.append(.streamMic(false)) }
            if playing { playing = false; fx.append(.stopPlayback) }
            let working = jobs.contains { $0.status == .working }
            if let reason, inConversation || working {
                phase = .problem(reason)
            } else if inConversation, resumeHandle != nil {
                // the connection's normal end: carry on where we were
                fx += open()
            } else if case .problem = phase {
            } else {
                phase = muted ? .off : .standby
            }

        case .brain(let id, let e):
            fx += brain(id, e, now: now)

        case .brainFailed(let id, let reason):
            guard let i = jobs.firstIndex(where: { $0.id == id }) else { break }
            jobs[i].status = .failed
            jobs[i].result = reason
            if offline, id.hasPrefix("local-") {
                said = reason
                phase = .speaking
                playing = true
                fx.append(.speakLocally(reason))
                break
            }
            fx += respond(to: id, result: ["ok": false, "error": .string(reason)])

        case .playbackDrained:
            playing = false
            if offline, phase == .speaking { offline = false; phase = muted ? .off : .standby; break }
            if turnDone, phase == .speaking { phase = .listening; lastActivity = now }

        case .mute(let on):
            muted = on
            if on {
                if micOpen { micOpen = false; fx.append(.streamMic(false)); fx += send(.audioStreamEnd) }
                if playing { playing = false; fx.append(.stopPlayback) }
                phase = .off
            } else if phase == .off {
                phase = .standby
            }

        case .hush:
            guard phase == .speaking || playing else { break }
            playing = false
            turnDone = true
            fx.append(.stopPlayback)
            if offline { offline = false; phase = muted ? .off : .standby }
            else { phase = .listening; lastActivity = now }

        case .announce(let note):
            guard !muted else { break }
            lastActivity = now
            if !voiceAvailable {
                offline = true
                said = note
                phase = .speaking
                playing = true
                fx.append(.speakLocally(note))
                break
            }
            if !inConversation { heard = ""; said = ""; phase = .thinking }
            fx += open()
            fx += send(.text("(Not from the user; a note from this Mac: \(note) Tell them now, in a sentence.)"))

        case .summon:
            guard !muted else { break }
            lastActivity = now
            if phase == .speaking || playing {
                playing = false
                turnDone = true
                fx.append(.stopPlayback)
                if offline { offline = false; phase = .standby } else { phase = .listening }
            } else if inConversation {
                // pressed again: that's all for now
                if offline { offline = false; dictated = "" }
                if micOpen { micOpen = false; fx.append(.streamMic(false)); fx += send(.audioStreamEnd) }
                phase = .standby
                if !jobs.contains(where: { $0.status == .working }) { fx += close() }
            } else if !voiceAvailable {
                offline = true
                dictated = ""
                dictatedAt = now
                heard = ""
                said = ""
                phase = .listening
            } else {
                heard = ""
                said = ""
                phase = .listening
                fx += open()
            }

        case .handsResult(let id, let reply):
            let name = toolNames[id] ?? "tool"
            let result: JSONValue = reply.isError ? ["ok": false, "error": .string(reply.text)] : ["ok": true, "result": .string(reply.text)]
            fx += send(.toolResult(id: id, name: name, result: result, scheduling: nil))

        case .tick:
            if offline, phase == .listening {
                if !dictated.isEmpty, now - dictatedAt >= settleSeconds {
                    phase = .thinking
                    fx += startOfflineJob(dictated)
                } else if dictated.isEmpty, now - dictatedAt > 6 {
                    offline = false
                    phase = .standby            // he heard his name and nothing after it
                }
                break
            }
            // the conversation ends after a quiet spell, unless he's still talking or working
            guard phase == .listening, !playing, now - lastActivity > followUpSeconds else { break }
            if micOpen { micOpen = false; fx.append(.streamMic(false)); fx += send(.audioStreamEnd) }
            phase = .standby
            if !jobs.contains(where: { $0.status == .working }) { fx += close() }
        }
        return fx
    }

    private mutating func live(_ e: Live.Event, now: Double) -> [Effect] {
        var fx: [Effect] = []
        switch e {
        case .ready:
            connected = true; connecting = false; ready = true
            if !muted, phase == .listening || phase == .thinking, !micOpen { micOpen = true; fx.append(.streamMic(true)) }
            for m in pending { fx.append(.voice(m)) }
            pending = []
        case .heard(let t):
            lastActivity = now
            if !said.isEmpty, turnDone { heard = ""; said = "" }     // a new request after his answer
            heard += t
            if phase != .speaking { phase = .listening }
        case .userStopped:
            lastActivity = now
            if phase == .listening, !heard.isEmpty { phase = .thinking }
        case .audio(let pcm):
            guard !muted else { break }
            lastActivity = now
            turnDone = false
            playing = true
            phase = .speaking
            fx.append(.play(pcm))
        case .said(let t):
            lastActivity = now
            said += t
        case .interrupted:
            // you talked over him: silence at once, and listen
            if playing { playing = false; fx.append(.stopPlayback) }
            turnDone = true
            phase = .listening
            lastActivity = now
        case .generationComplete:
            break
        case .turnComplete:
            turnDone = true
            lastActivity = now
            if !playing, phase == .speaking || phase == .thinking { phase = .listening }
        case .toolCall(let call):
            lastActivity = now
            toolNames[call.id] = call.name
            if call.name == Self.doTask.name, let request = call.args["request"]?.string, !request.isEmpty {
                jobCounter += 1
                let id = call.id.isEmpty ? "job-\(jobCounter)" : call.id
                jobs.append(Job(id: id, request: request))
                fx.append(.startJob(id: id, request: request))
            } else if Self.quickTools.contains(where: { $0.name == call.name }) {
                fx.append(.handsCall(id: call.id, name: call.name, args: call.args))
            } else {
                fx += send(.toolResult(id: call.id, name: call.name, result: ["ok": false, "error": "No such tool."], scheduling: nil))
            }
        case .toolCancelled(let ids):
            for id in ids where jobs.contains(where: { $0.id == id && $0.status == .working }) {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].status = .failed; jobs[i].result = "Cancelled." }
                fx.append(.cancelJob(id: id))
            }
        case .goAway:
            // reconnect at the next resumable point; the handle keeps the conversation
            break
        case .resumable(let handle):
            resumeHandle = handle
        case .notResumable:
            break
        }
        return fx
    }

    private mutating func brain(_ id: String, _ e: ClaudeStream.Event, now: Double) -> [Effect] {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].status == .working else { return [] }
        switch e {
        case .tool(let name):
            jobs[i].step = name
        case .text(let t):
            jobs[i].result += t
        case .done(let result, let ok):
            jobs[i].status = ok ? .done : .failed
            if !result.isEmpty { jobs[i].result = result }
            if offline, id.hasPrefix("local-") {
                let line = ok ? jobs[i].result : "I couldn't do that. \(jobs[i].result)"
                said = line
                phase = .speaking
                playing = true
                return [.speakLocally(line)]
            }
            return respond(to: id, result: ok ? ["ok": true, "result": .string(jobs[i].result)]
                                              : ["ok": false, "error": .string(jobs[i].result)])
        case .retrying(let reason, _):
            jobs[i].step = "Retrying (\(reason))"
        case .started:
            break
        }
        return []
    }

    private mutating func startOfflineJob(_ request: String) -> [Effect] {
        jobCounter += 1
        let id = "local-\(jobCounter)"
        heard = request
        jobs.append(Job(id: id, request: request))
        return [.startJob(id: id, request: request)]
    }

    /// A job's result goes back to the voice, to be said once he's free (or at once if you're waiting).
    private mutating func respond(to id: String, result: JSONValue) -> [Effect] {
        let name = toolNames[id] ?? Self.doTask.name
        let waiting = phase == .listening || phase == .thinking
        var fx = send(.toolResult(id: id, name: name, result: result, scheduling: waiting ? .interrupt : .whenIdle))
        if !connected && !connecting { fx = open() + fx }
        return fx
    }

    private mutating func open() -> [Effect] {
        if connected || connecting {
            if ready, !micOpen, !muted, inConversation { micOpen = true; return [.streamMic(true)] }
            return []
        }
        connecting = true
        return [.connectLive(resume: resumeHandle)]
    }

    private mutating func close() -> [Effect] {
        guard connected || connecting else { return [] }
        connected = false; connecting = false; ready = false
        return [.disconnectLive]
    }

    private mutating func send(_ command: VoiceCommand) -> [Effect] {
        if ready { return [.voice(command)] }
        pending.append(command)
        return []
    }
}
