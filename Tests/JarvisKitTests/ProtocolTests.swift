import Foundation
import Testing
@testable import JarvisKit

@Suite struct GeminiLiveWire {
    func object(_ s: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    @Test func setupMatchesTheDocumentedShape() throws {
        let m = try object(Live.Setup(voice: "Puck", languageCode: "en-GB", instruction: "Be brief.",
                                      tools: [Conversation.doTask], resumeHandle: nil).message())
        let s = try #require(m["setup"])
        #expect(s["model"] == "models/gemini-4-live")
        #expect(s["generationConfig"]?["responseModalities"] == ["AUDIO"])
        #expect(s["generationConfig"]?["speechConfig"]?["voiceConfig"]?["prebuiltVoiceConfig"]?["voiceName"] == "Puck")
        #expect(s["generationConfig"]?["speechConfig"]?["languageCode"] == "en-GB")
        // fast mode: no thinking level, so tool results can be scheduled
        #expect(s["generationConfig"]?["thinkingConfig"] == nil)
        #expect(s["systemInstruction"]?["parts"] == [["text": "Be brief."]])
        #expect(s["sessionResumption"] == [:])
        #expect(s["contextWindowCompression"] == ["slidingWindow": [:]])
        #expect(s["inputAudioTranscription"] == [:])
        #expect(s["outputAudioTranscription"] == [:])
        guard case .array(let tools)? = s["tools"] else { Issue.record("no tools"); return }
        #expect(tools.count == 2)
        let decl = tools[0]["functionDeclarations"]
        guard case .array(let fns)? = decl else { Issue.record("no declarations"); return }
        #expect(fns[0]["name"] == "do_task")
        #expect(fns[0]["behavior"] == "NON_BLOCKING")
        #expect(fns[0]["parameters"]?["required"] == ["request"])
        #expect(tools[1] == ["googleSearch": [:]])
        // never send settings the model rejects
        #expect(s["proactivity"] == nil)
        #expect(s["generationConfig"]?["enableAffectiveDialog"] == nil)
    }

    @Test func resumingCarriesTheHandle() throws {
        let m = try object(Live.Setup(voice: "Puck", instruction: "x", resumeHandle: "abc").message())
        #expect(m["setup"]?["sessionResumption"] == ["handle": "abc"])
    }

    @Test func audioIsBase64PCMAt16kHz() throws {
        let pcm = Data([1, 0, 255, 127])
        let m = try object(Live.audio(pcm))
        #expect(m["realtimeInput"]?["audio"]?["mimeType"] == "audio/pcm;rate=16000")
        #expect(m["realtimeInput"]?["audio"]?["data"]?.string.flatMap { Data(base64Encoded: $0) } == pcm)
    }

    @Test func toolResponseCarriesSchedulingInsideResponse() throws {
        let m = try object(Live.toolResponse(id: "c1", name: "do_task", result: "done", scheduling: .whenIdle))
        let r = m["toolResponse"]?["functionResponses"]
        #expect(r == [["id": "c1", "name": "do_task", "response": ["result": "done", "scheduling": "WHEN_IDLE"]]])
    }

    @Test func contextUpdateUsesTheWireName() throws {
        let m = try object(Live.contextUpdate(instruction: "New."))
        #expect(m["contextUpdate"]?["systemInstruction"]?["parts"] == [["text": "New."]])
    }

    @Test func readsEveryServerEventInOrder() throws {
        let audio = Data([0, 1, 2, 3]).base64EncodedString()
        let msg = """
        {"serverContent":{"inputTranscription":{"text":"what time"},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"\(audio)"}}]},"outputTranscription":{"text":"It's"},"generationComplete":true,"turnComplete":true}}
        """
        #expect(try Live.events(from: msg) == [.heard("what time"), .audio(Data([0, 1, 2, 3])), .said("It's"), .generationComplete, .turnComplete])
        #expect(try Live.events(from: #"{"setupComplete":{}}"#) == [.ready])
        #expect(try Live.events(from: #"{"serverContent":{"interrupted":true}}"#) == [.interrupted])
        #expect(try Live.events(from: #"{"toolCall":{"functionCalls":[{"id":"c1","name":"do_task","args":{"request":"x"}}]}}"#)
                == [.toolCall(.init(id: "c1", name: "do_task", args: ["request": "x"]))])
        #expect(try Live.events(from: #"{"toolCallCancellation":{"ids":["c1"]}}"#) == [.toolCancelled(["c1"])])
        #expect(try Live.events(from: #"{"goAway":{"timeLeft":"5s"}}"#) == [.goAway(seconds: 5)])
        #expect(try Live.events(from: #"{"sessionResumptionUpdate":{"newHandle":"h2","resumable":true}}"#) == [.resumable(handle: "h2")])
        #expect(try Live.events(from: #"{"sessionResumptionUpdate":{"newHandle":"","resumable":false}}"#) == [.notResumable])
        #expect(try Live.events(from: #"{"voiceActivity":{"type":"ACTIVITY_END"}}"#) == [.userStopped])
        #expect(try Live.events(from: #"{"usageMetadata":{"totalTokenCount":5}}"#) == [])
    }
}

@Suite struct ClaudeStreamWire {
    @Test func argumentsUseThePlanNotAnAPIKey() {
        let a = ClaudeStream.arguments(systemPrompt: "p", mcpConfig: nil, model: nil)
        #expect(!a.contains("--bare"))
        #expect(a.contains("stream-json"))
        #expect(a.contains("--include-partial-messages"))
    }

    @Test func userLine() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(try ClaudeStream.userLine("hi \"there\"").utf8))
        #expect(v == ["type": "user", "message": ["role": "user", "content": "hi \"there\""]])
    }

    @Test func readsTheLinesThatMatter() {
        #expect(ClaudeStream.event(from: #"{"type":"system","subtype":"init","session_id":"s1","model":"claude-opus-5-5"}"#) == .started(session: "s1", model: "claude-opus-5-5"))
        #expect(ClaudeStream.event(from: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Done"}},"parent_tool_use_id":null}"#) == .text("Done"))
        // a subagent's words are not the answer
        #expect(ClaudeStream.event(from: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"x"}},"parent_tool_use_id":"t1"}"#) == nil)
        #expect(ClaudeStream.event(from: #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"mcp__jarvis__calendar"}},"parent_tool_use_id":null}"#) == .tool(name: "mcp__jarvis__calendar"))
        #expect(ClaudeStream.event(from: #"{"type":"result","subtype":"success","is_error":false,"result":"Moved it."}"#) == .done(result: "Moved it.", ok: true))
        #expect(ClaudeStream.event(from: #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Not signed in"}"#) == .done(result: "Not signed in", ok: false))
        #expect(ClaudeStream.event(from: #"{"type":"system","subtype":"api_retry","attempt":2,"error":"overloaded"}"#) == .retrying(reason: "overloaded", attempt: 2))
        #expect(ClaudeStream.event(from: "not json") == nil)
        #expect(ClaudeStream.event(from: #"{"type":"user"}"#) == nil)
    }
}

@Suite struct Ears {
    @Test func findsTheNameAndTheRequest() {
        let w = WakeWord()
        #expect(w.find(in: "Jarvis, what time is it?") == .init(command: "what time is it"))
        #expect(w.find(in: "hey Jarvis um could you open mail") == .init(command: "could you open mail"))
        #expect(w.find(in: "Jervis") == .init(command: ""))
        #expect(w.find(in: "the service was nice") == nil)
        #expect(w.find(in: "Jarvis stop. Jarvis play music") == .init(command: "play music"))
    }

    @Test func pcmRoundTripsAndClips() {
        let f: [Float] = [0, 0.5, -0.5, 1, -1, 2]
        let back = PCM.floats(PCM.int16(f))
        #expect(back.count == 6)
        #expect(abs(back[1] - 0.5) < 0.001)
        #expect(abs(back[5] - 1) < 0.001)             // clipped, not wrapped
        #expect(PCM.rms([]) == 0)
        #expect(PCM.meter(0) == 0)
        #expect(PCM.meter(1) == 1)
        #expect(PCM.meter(0.01) > 0 && PCM.meter(0.01) < 0.5)
    }

    @Test func characterStaysInCharacter() {
        let c = Character(address: "sir", city: "Lisbon", timeZone: TimeZone(identifier: "Europe/Lisbon")!)
        let v = c.voice(now: Date(timeIntervalSince1970: 1_796_740_000))
        #expect(v.contains("do_task"))
        #expect(v.contains("Europe/Lisbon"))
        #expect(v.contains("24-hour"))
        #expect(v.contains("Lisbon"))
        #expect(!v.contains("Iron Man"))                     // an original character, not a film's
        #expect(c.brain().contains("one to three short plain sentences"))
    }
}

@Suite struct VoicePlugin {
    @Test func geminiEncodesEveryCommandAsItsDocumentedMessage() throws {
        let w = GeminiWire()
        #expect(try w.encode(.text("hi")) == Live.text("hi"))
        #expect(try w.encode(.audioStreamEnd) == Live.audioStreamEnd())
        #expect(try w.encode(.toolResult(id: "c", name: "do_task", result: "x", scheduling: .silent))
                == Live.toolResponse(id: "c", name: "do_task", result: "x", scheduling: .silent))
        #expect(try w.events(from: #"{"setupComplete":{}}"#) == [.ready])
    }
}

@Suite struct SetupOptions {
    func object(_ s: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    @Test func theBareMinimumIsModelAudioAndInstructions() throws {
        let m = try object(Live.Setup(voice: "Puck", languageCode: "en-GB", instruction: "x",
                                      tools: [Conversation.doTask], options: []).message())
        #expect(m == ["setup": ["model": "models/gemini-4-live",
                                "generationConfig": ["responseModalities": ["AUDIO"]],
                                "systemInstruction": ["parts": [["text": "x"]]]]])
    }

    @Test func eachOptionAddsOnlyItsOwnPart() throws {
        func setup(_ o: Live.Option) throws -> JSONValue {
            try object(Live.Setup(voice: "Puck", languageCode: "en-GB", instruction: "x", tools: [Conversation.doTask], options: [o]).message())["setup"]!
        }
        #expect(try setup(.voice)["generationConfig"]?["speechConfig"] == ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": "Puck"]]])
        #expect(try setup(.language)["generationConfig"]?["speechConfig"] == ["languageCode": "en-GB"])
        #expect(try setup(.search)["tools"] == [["googleSearch": [:]]])
        guard case .array(let tl)? = try setup(.functions)["tools"], case .array(let fns)? = tl.first?["functionDeclarations"] else { Issue.record("no functions"); return }
        #expect(fns[0]["behavior"] == nil)                  // blocking unless nonBlocking is on too
        #expect(try setup(.compression)["contextWindowCompression"] == ["slidingWindow": [:]])
        #expect(try setup(.resumption)["sessionResumption"] == [:])
        #expect(try setup(.interruptions)["realtimeInputConfig"] != nil)
        #expect(try setup(.transcripts)["outputAudioTranscription"] == [:])
    }

    @Test func refusalsAreExplainedPlainly() {
        #expect(Live.explain(closeCode: 1008, reason: "API key not valid. Please pass a valid API key.", httpStatus: nil).contains("didn't accept the key"))
        #expect(Live.explain(closeCode: nil, reason: nil, httpStatus: 403).contains("didn't accept the key"))
        #expect(Live.explain(closeCode: 1011, reason: "RESOURCE_EXHAUSTED", httpStatus: nil).contains("allowance"))
        #expect(Live.explain(closeCode: 1007, reason: "Invalid voice name: Charon", httpStatus: nil) == "Gemini closed the connection: Invalid voice name: Charon")
        #expect(Live.explain(closeCode: nil, reason: nil, httpStatus: 404).contains("isn't available"))
        #expect(Live.explain(closeCode: 1006, reason: "", httpStatus: nil).contains("code 1006"))
    }
}


@Suite struct Themes {
    func luminance(_ c: Design.RGB) -> Double {
        func ch(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
    }
    func contrast(_ a: Design.RGB, _ b: Design.RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func everyThemeIsDarkAndReadable() {
        for t in Theme.all {
            #expect(luminance(t.ink) < 0.02, "\(t.name) room isn't dark")
            #expect(contrast(t.text, t.ink) >= 12, "\(t.name) text contrast")
            #expect(contrast(t.dim, t.ink) >= 4.5, "\(t.name) secondary text contrast")
            for c in [t.him, t.you, t.work, t.problem] { #expect(contrast(c, t.ink) >= 4.5, "\(t.name) accent contrast") }
            #expect(contrast(t.text, t.surface) >= 10, "\(t.name) text on surfaces")
        }
    }

    @Test func youAndHimAreTellApart() {
        for t in Theme.all { #expect(t.you != t.him, "\(t.name): you and him share a colour") }
    }

    @Test func eachThemeHasItsOwnFonts() {
        #expect(Set(Theme.all.map(\.fonts.display)).count == Theme.all.count)
        #expect(Theme.of(.dotMatrix).light == .dots)
        #expect(Theme.of(.arc).color(.listening) == Theme.arc.you)
    }
}
