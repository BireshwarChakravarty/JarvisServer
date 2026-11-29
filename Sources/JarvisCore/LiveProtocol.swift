import Foundation

/// Gemini Live (BidiGenerateContent, API v1beta) over a raw WebSocket: the messages JARVIS sends and
/// the events it gets back. The socket itself lives in the Mac app; this is the wire format only, so
/// it can be unit-tested anywhere.
public enum Live {
    public static let host = "generativelanguage.googleapis.com"
    public static let path = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    public static func url(key: String) -> URL {
        var c = URLComponents()
        c.scheme = "wss"; c.host = host; c.path = path
        c.queryItems = [URLQueryItem(name: "key", value: key)]
        return c.url!
    }

    /// Models in the order JARVIS tries them.
    public static let models = ["gemini-3.8-live", "gemini-3.1-flash-live-preview"]
    public static let voices = ["Charon", "Orus", "Algieba", "Alnilam", "Sulafat", "Algenib"]
    public static let inputRate = 16000
    public static let outputRate = 24000

    public struct Config: Sendable {
        public var model: String
        public var voice: String
        public var instructions: String
        public var tools: [ToolSpec]
        public var resumeHandle: String?
        /// The newest model runs tools in the background (NON_BLOCKING); older ones can't.
        public var asyncTools: Bool
        public init(model: String, voice: String, instructions: String, tools: [ToolSpec], resumeHandle: String? = nil) {
            self.model = model
            self.voice = voice
            self.instructions = instructions
            self.tools = tools
            self.resumeHandle = resumeHandle
            self.asyncTools = model.hasPrefix("gemini-3.8") || model.contains("native-audio")
        }
    }

    public static func setup(_ c: Config) -> JSON {
        var decls: [JSON] = []
        for t in c.tools {
            var d = t.gemini
            if !c.asyncTools, case .object(var o) = d { o["behavior"] = nil; d = .object(o) }
            decls.append(d)
        }
        var s: [String: JSON] = [
            "model": .string("models/" + c.model),
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": .string(c.voice)]]],
            ],
            "systemInstruction": ["parts": [["text": .string(c.instructions)]]],
            "tools": [["functionDeclarations": .array(decls)]],
            "realtimeInputConfig": [
                "automaticActivityDetection": [
                    "disabled": false,
                    // low start sensitivity: a cough or the tail of his own voice shouldn't count as the user talking
                    "startOfSpeechSensitivity": "START_SENSITIVITY_LOW",
                    // low end sensitivity plus a longer silence: people pause mid-thought; don't jump in
                    "endOfSpeechSensitivity": "END_SENSITIVITY_LOW",
                    "prefixPaddingMs": 200,
                    "silenceDurationMs": 800,
                ],
                "activityHandling": "START_OF_ACTIVITY_INTERRUPTS",
            ],
            "inputAudioTranscription": [:],
            "outputAudioTranscription": [:],
            "contextWindowCompression": ["slidingWindow": [:]],
            "sessionResumption": c.resumeHandle.map { ["handle": .string($0)] } ?? [:],
        ]
        if c.model.hasPrefix("gemini-3.1") {
            s["generationConfig"] = [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": .string(c.voice)]]],
                "thinkingConfig": ["thinkingLevel": "minimal"],
            ]
        }
        return ["setup": .object(s)]
    }

    /// One chunk of microphone audio: 16-bit little-endian mono PCM at 16 kHz.
    public static func audio(_ pcm16: Data) -> JSON {
        ["realtimeInput": ["audio": ["data": .string(pcm16.base64EncodedString()), "mimeType": "audio/pcm;rate=16000"]]]
    }

    public static var audioStreamEnd: JSON { ["realtimeInput": ["audioStreamEnd": true]] }

    /// Text into the conversation (a note from JARVIS's brain, or a typed request).
    public static func text(_ t: String) -> JSON {
        ["clientContent": ["turns": [["role": "user", "parts": [["text": .string(t)]]]], "turnComplete": true]]
    }

    public enum Scheduling: String, Sendable { case interrupt = "INTERRUPT", whenIdle = "WHEN_IDLE", silent = "SILENT" }

    public static func toolResponse(id: String, name: String, result: String, scheduling: Scheduling? = nil) -> JSON {
        var response: [String: JSON] = ["result": .string(result)]
        if let s = scheduling { response["scheduling"] = .string(s.rawValue) }
        return ["toolResponse": ["functionResponses": [["id": .string(id), "name": .string(name), "response": .object(response)]]]]
    }

    // MARK: what comes back

    public struct FunctionCall: Equatable, Sendable {
        public let id: String
        public let name: String
        public let args: JSON
    }

    public enum Event: Equatable, Sendable {
        case setupComplete
        case audio(Data, rate: Int)
        case text(String)
        case inputTranscript(String)
        case outputTranscript(String)
        case interrupted
        case turnComplete
        case generationComplete
        case toolCall([FunctionCall])
        case toolCallCancellation([String])
        case goAway(secondsLeft: Double)
        case resumeHandle(String)
        case voiceActivityStart
        case error(String)
    }

    /// Every event in one server message, in order (a 3.x message can carry audio, text and transcripts together).
    public static func events(from data: Data) -> [Event] {
        guard let m = JSON.parse(data) else { return [] }
        var out: [Event] = []
        if m["setupComplete"] != nil { out.append(.setupComplete) }
        if let sc = m["serverContent"] {
            if let parts = sc["modelTurn"]?["parts"]?.array {
                for p in parts {
                    if let inline = p["inlineData"], let b64 = inline["data"]?.string, let d = Data(base64Encoded: b64) {
                        out.append(.audio(d, rate: rate(inline["mimeType"]?.string) ?? outputRate))
                    } else if let t = p["text"]?.string, p["thought"]?.bool != true {
                        out.append(.text(t))
                    }
                }
            }
            if let t = sc["inputTranscription"]?["text"]?.string, !t.isEmpty { out.append(.inputTranscript(t)) }
            if let t = sc["outputTranscription"]?["text"]?.string, !t.isEmpty { out.append(.outputTranscript(t)) }
            if sc["interrupted"]?.bool == true { out.append(.interrupted) }
            if sc["generationComplete"]?.bool == true { out.append(.generationComplete) }
            if sc["turnComplete"]?.bool == true { out.append(.turnComplete) }
        }
        if let calls = m["toolCall"]?["functionCalls"]?.array {
            out.append(.toolCall(calls.map {
                FunctionCall(id: $0["id"]?.string ?? "", name: $0["name"]?.string ?? "", args: $0["args"] ?? [:])
            }))
        }
        if let ids = m["toolCallCancellation"]?["ids"]?.array { out.append(.toolCallCancellation(ids.compactMap(\.string))) }
        if let g = m["goAway"] { out.append(.goAway(secondsLeft: duration(g["timeLeft"]?.string) ?? 0)) }
        if let r = m["sessionResumptionUpdate"], r["resumable"]?.bool != false, let h = r["newHandle"]?.string, !h.isEmpty {
            out.append(.resumeHandle(h))
        }
        if m["voiceActivity"]?["type"]?.string == "ACTIVITY_START" { out.append(.voiceActivityStart) }
        if let e = m["error"] { out.append(.error(e["message"]?.string ?? e.text)) }
        return out
    }

    static func rate(_ mime: String?) -> Int? {
        guard let mime, let r = mime.range(of: "rate=") else { return nil }
        return Int(mime[r.upperBound...].prefix { $0.isNumber })
    }

    /// "10s", "1.5s" → seconds.
    static func duration(_ s: String?) -> Double? {
        guard var s else { return nil }
        if s.hasSuffix("s") { s.removeLast() }
        return Double(s)
    }

    // MARK: what a closed socket means

    public enum Failure: Equatable, Sendable {
        case badKey, quota, model, setup, network, other
    }

    /// Classifies why the server closed the connection, from its close code and reason text.
    public static func classify(code: Int, reason: String) -> Failure {
        let r = reason.lowercased()
        if r.contains("api key") || r.contains("api_key") || r.contains("permission") || r.contains("unauthenticated") { return .badKey }
        if r.contains("quota") || r.contains("rate limit") || r.contains("resource_exhausted") || r.contains("exceeded") { return .quota }
        if r.contains("not found") || r.contains("not supported for") || r.contains("is not supported") && r.contains("model") { return .model }
        if code == 1007 || r.contains("invalid") || r.contains("unknown name") || r.contains("cannot find field") { return .setup }
        if code == 1008 { return .badKey }
        if code == 1006 || code == 0 { return .network }
        return .other
    }

    /// Plain words for the user about a failure.
    public static func explain(_ f: Failure) -> String {
        switch f {
        case .badKey: return "Google didn't accept the Gemini key. Check it in Settings."
        case .quota: return "Gemini's free allowance is used up for now; I'll use my on-device voice until it resets."
        case .model: return "That Gemini voice model isn't available to this key."
        case .setup: return "Gemini refused the session settings."
        case .network: return "I couldn't reach Gemini; is the internet connection working?"
        case .other: return "Gemini closed the connection unexpectedly."
        }
    }
}
