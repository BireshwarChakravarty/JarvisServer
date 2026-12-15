import Foundation

/// Google's Gemini Live protocol (speech to speech over one WebSocket), as documented for
/// `gemini-4-live`: wire names are camelCase, audio goes up as 16 kHz and comes back as 24 kHz,
/// 16-bit little-endian PCM.
public enum Live {
    public static let model = "models/gemini-4-live"
    public static let inputRate = 16_000
    public static let outputRate = 24_000

    public static func url(key: String) -> URL? {
        var c = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        c?.queryItems = [URLQueryItem(name: "key", value: key)]
        return c?.url
    }

    // MARK: What JARVIS sends

    public struct Tool: Sendable, Equatable {
        public var name: String
        public var description: String
        public var parameters: JSONValue
        /// Runs in the background while the conversation carries on.
        public var nonBlocking: Bool

        public init(name: String, description: String, parameters: JSONValue, nonBlocking: Bool = true) {
            self.name = name
            self.description = description
            self.parameters = parameters
            self.nonBlocking = nonBlocking
        }

        var wire: JSONValue {
            [
                "name": .string(name),
                "description": .string(description),
                "parameters": parameters,
                "behavior": .string(nonBlocking ? "NON_BLOCKING" : "BLOCKING"),
            ]
        }
    }

    /// A JSON Schema (as MCP tools describe their arguments) in the form Gemini's function
    /// declarations take: OpenAPI-style upper-case type names, and only the keys it knows.
    public static func schema(_ s: JSONValue) -> JSONValue {
        guard case .object(let o) = s else { return s }
        var out: [String: JSONValue] = [:]
        for (k, v) in o {
            switch k {
            case "type": if let t = v.string { out[k] = .string(t.uppercased()) }
            case "properties":
                if case .object(let props) = v { out[k] = .object(props.mapValues { schema($0) }) }
            case "items": out[k] = schema(v)
            case "description", "enum", "required", "nullable", "format": out[k] = v
            default: break
            }
        }
        if case .array(let r)? = out["required"], r.isEmpty { out["required"] = nil }
        return .object(out)
    }

    /// The optional parts of a setup. Each can be left out, so if Gemini ever rejects one (a voice
    /// name it doesn't know, a language it doesn't support) JARVIS can find which and work without it.
    public enum Option: String, CaseIterable, Sendable, Codable {
        case voice              // a chosen voice name
        case language           // languageCode (en-GB)
        case transcripts        // input and output transcription (his words on screen)
        case functions          // do_task, his link to the brain
        case nonBlocking        // do_task runs in the background
        case search             // Google Search grounding
        case interruptions      // talking over him stops him
        case compression        // long conversations (sliding window)
        case resumption         // reconnect without losing the conversation

        /// What it is, in words, for telling the user what Gemini refused.
        public var label: String {
            switch self {
            case .voice: return "the voice name"
            case .language: return "British English"
            case .transcripts: return "showing his words on screen"
            case .functions: return "handing work to Claude"
            case .nonBlocking: return "working in the background"
            case .search: return "web search"
            case .interruptions: return "talking over him"
            case .compression: return "long conversations"
            case .resumption: return "resuming a dropped conversation"
            }
        }
    }

    public struct Setup: Sendable {
        public var voice: String
        public var languageCode: String?
        public var instruction: String
        public var tools: [Tool]
        public var googleSearch: Bool
        public var resumeHandle: String?
        /// The optional parts to include (all of them unless Gemini rejected one).
        public var options: Set<Option>

        public init(voice: String, languageCode: String? = nil, instruction: String, tools: [Tool] = [],
                    googleSearch: Bool = true, resumeHandle: String? = nil, options: Set<Option> = Set(Option.allCases)) {
            self.voice = voice
            self.languageCode = languageCode
            self.instruction = instruction
            self.tools = tools
            self.googleSearch = googleSearch
            self.resumeHandle = resumeHandle
            self.options = options
        }

        /// The first message on a connection. Fast mode (no thinking level), so tool results can be
        /// scheduled; sliding-window compression and resumption so a conversation can outlive the
        /// 10-minute connection and 15-minute session limits.
        public func message() throws -> String {
            let on = options
            var speech: [String: JSONValue] = [:]
            if on.contains(.voice), !voice.isEmpty {
                speech["voiceConfig"] = ["prebuiltVoiceConfig": ["voiceName": .string(voice)]]
            }
            if on.contains(.language), let languageCode { speech["languageCode"] = .string(languageCode) }
            var generation: [String: JSONValue] = ["responseModalities": ["AUDIO"]]
            if !speech.isEmpty { generation["speechConfig"] = .object(speech) }
            var toolList: [JSONValue] = []
            if on.contains(.functions), !tools.isEmpty {
                let declarations: [JSONValue] = tools.map { t in
                    var w = t.wire
                    if !on.contains(.nonBlocking), case .object(var o) = w { o["behavior"] = nil; w = .object(o) }
                    return w
                }
                toolList.append(["functionDeclarations": .array(declarations)])
            }
            if on.contains(.search), googleSearch { toolList.append(["googleSearch": [:]]) }
            var setup: [String: JSONValue] = [
                "model": .string(Live.model),
                "generationConfig": .object(generation),
                "systemInstruction": ["parts": [["text": .string(instruction)]]],
            ]
            if on.contains(.interruptions) { setup["realtimeInputConfig"] = ["activityHandling": "START_OF_ACTIVITY_INTERRUPTS"] }
            if on.contains(.compression) { setup["contextWindowCompression"] = ["slidingWindow": [:]] }
            if on.contains(.resumption) { setup["sessionResumption"] = resumeHandle.map { ["handle": .string($0)] } ?? [:] }
            if on.contains(.transcripts) {
                setup["inputAudioTranscription"] = [:]
                setup["outputAudioTranscription"] = [:]
            }
            if !toolList.isEmpty { setup["tools"] = .array(toolList) }
            return try JSON.encode(JSONValue.object(["setup": .object(setup)]))
        }
    }

    /// Why a connection to his voice ended, as the user should read it. Gemini puts its reason in
    /// the close message; the HTTP status covers a refusal before the conversation even starts.
    public static func explain(closeCode: Int?, reason: String?, httpStatus: Int?) -> String {
        let r = (reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let l = r.lowercased()
        if l.contains("api key") || l.contains("api_key") || httpStatus == 401 || httpStatus == 403 {
            return "Gemini didn't accept the key. Check it was copied whole, from Google AI Studio."
        }
        if l.contains("quota") || l.contains("resource_exhausted") || l.contains("rate limit") || httpStatus == 429 {
            return "Gemini's free allowance is used up for now. Try again later."
        }
        if l.contains("not found") && l.contains("model") || httpStatus == 404 {
            return "Gemini says the voice model isn't available to this key\(r.isEmpty ? "" : ": \(r)")."
        }
        if !r.isEmpty { return "Gemini closed the connection: \(r)" }
        if let httpStatus, httpStatus >= 400 { return "Gemini refused the connection (HTTP \(httpStatus))." }
        if let closeCode { return "Gemini closed the connection (code \(closeCode)) without saying why." }
        return "The connection to Gemini dropped."
    }

    /// Microphone audio: 16-bit little-endian PCM at 16 kHz.
    public static func audio(_ pcm16: Data) throws -> String {
        try JSON.encode(JSONValue.object(["realtimeInput": ["audio": [
            "data": .string(pcm16.base64EncodedString()),
            "mimeType": .string("audio/pcm;rate=\(inputRate)"),
        ]]]))
    }

    /// The microphone paused (muted, or the Mac stopped listening).
    public static func audioStreamEnd() throws -> String {
        try JSON.encode(JSONValue.object(["realtimeInput": ["audioStreamEnd": true]]))
    }

    /// Something typed instead of said.
    public static func text(_ s: String) throws -> String {
        try JSON.encode(JSONValue.object(["realtimeInput": ["text": .string(s)]]))
    }

    /// When a tool's result should be spoken.
    public enum Scheduling: String, Sendable {
        /// Say it now, even mid-sentence.
        case interrupt = "INTERRUPT"
        /// Say it once he's finished what he's saying.
        case whenIdle = "WHEN_IDLE"
        /// Note it without saying anything.
        case silent = "SILENT"
    }

    public static func toolResponse(id: String, name: String, result: JSONValue, scheduling: Scheduling? = nil) throws -> String {
        var response: [String: JSONValue] = ["result": result]
        if let scheduling { response["scheduling"] = .string(scheduling.rawValue) }
        return try JSON.encode(JSONValue.object(["toolResponse": ["functionResponses": [[
            "id": .string(id), "name": .string(name), "response": .object(response),
        ]]]]))
    }

    /// Changes his instructions mid-conversation (e.g. the time of day, or what's on your calendar).
    public static func contextUpdate(instruction: String) throws -> String {
        try JSON.encode(JSONValue.object(["contextUpdate": ["systemInstruction": ["parts": [["text": .string(instruction)]]]]]))
    }

    // MARK: What comes back

    public struct ToolCall: Sendable, Equatable {
        public var id: String
        public var name: String
        public var args: JSONValue
    }

    public enum Event: Sendable, Equatable {
        case ready
        /// His voice: 16-bit PCM at 24 kHz.
        case audio(Data)
        /// What he's saying, as text, a piece at a time.
        case said(String)
        /// What he heard you say, a piece at a time.
        case heard(String)
        /// You talked over him: stop playing at once.
        case interrupted
        case generationComplete
        case turnComplete
        case toolCall(ToolCall)
        case toolCancelled([String])
        /// The connection will close soon; reconnect with the latest handle.
        case goAway(seconds: Double?)
        case resumable(handle: String)
        case notResumable
        /// You stopped talking (the voice's own speech detection).
        case userStopped
    }

    /// Turns one server message into the events it carries (one message can carry several).
    public static func events(from text: String) throws -> [Event] {
        let m = try JSONDecoder().decode(ServerMessage.self, from: Data(text.utf8))
        var out: [Event] = []
        if m.setupComplete != nil { out.append(.ready) }
        if let c = m.serverContent {
            if let t = c.inputTranscription?.text, !t.isEmpty { out.append(.heard(t)) }
            for p in c.modelTurn?.parts ?? [] {
                if let d = p.inlineData, d.mimeType.hasPrefix("audio/pcm"), let pcm = Data(base64Encoded: d.data) {
                    out.append(.audio(pcm))
                }
            }
            if let t = c.outputTranscription?.text, !t.isEmpty { out.append(.said(t)) }
            if c.interrupted == true { out.append(.interrupted) }
            if c.generationComplete == true { out.append(.generationComplete) }
            if c.turnComplete == true { out.append(.turnComplete) }
        }
        for f in m.toolCall?.functionCalls ?? [] {
            out.append(.toolCall(ToolCall(id: f.id ?? "", name: f.name, args: f.args ?? .object([:]))))
        }
        if let ids = m.toolCallCancellation?.ids, !ids.isEmpty { out.append(.toolCancelled(ids)) }
        if let g = m.goAway { out.append(.goAway(seconds: g.timeLeft.flatMap(Self.seconds))) }
        if m.voiceActivity?.type == "ACTIVITY_END" { out.append(.userStopped) }
        if let r = m.sessionResumptionUpdate {
            if r.resumable == true, let h = r.newHandle, !h.isEmpty { out.append(.resumable(handle: h)) } else { out.append(.notResumable) }
        }
        return out
    }

    /// Protobuf durations arrive as strings like "4.5s".
    static func seconds(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: CharacterSet(charactersIn: "s ")))
    }

    struct ServerMessage: Decodable {
        struct Empty: Decodable {}
        struct Transcription: Decodable { var text: String? }
        struct Blob: Decodable { var mimeType: String; var data: String }
        struct Part: Decodable { var inlineData: Blob?; var text: String? }
        struct Turn: Decodable { var parts: [Part]? }
        struct Content: Decodable {
            var modelTurn: Turn?
            var inputTranscription: Transcription?
            var outputTranscription: Transcription?
            var interrupted: Bool?
            var generationComplete: Bool?
            var turnComplete: Bool?
        }
        struct Call: Decodable { var id: String?; var name: String; var args: JSONValue? }
        struct Calls: Decodable { var functionCalls: [Call]? }
        struct Cancel: Decodable { var ids: [String]? }
        struct GoAway: Decodable { var timeLeft: String? }
        struct Resumption: Decodable { var newHandle: String?; var resumable: Bool? }

        var setupComplete: Empty?
        var serverContent: Content?
        var toolCall: Calls?
        var toolCallCancellation: Cancel?
        var goAway: GoAway?
        var sessionResumptionUpdate: Resumption?
        struct Activity: Decodable { var type: String? }
        var voiceActivity: Activity?
    }
}
