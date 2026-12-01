import XCTest
@testable import JarvisCore

final class JSONTests: XCTestCase {
    func testRoundTripKeepsTypes() {
        let j = JSON.parse(#"{"a":true,"b":1,"c":1.5,"d":"x","e":[false,null],"f":{"g":0}}"#)!
        XCTAssertEqual(j["a"], .bool(true))
        XCTAssertEqual(j["b"], .number(1))
        XCTAssertEqual(j["c"]?.double, 1.5)
        XCTAssertEqual(j["e"]?[0], .bool(false))
        XCTAssertEqual(j["e"]?[1], .null)
        XCTAssertEqual(j["f"]?["g"], .number(0))
        XCTAssertEqual(JSON.parse(j.text), j)
    }
}

final class WakeWordTests: XCTestCase {
    let w = WakeWord()

    func testFindsNameAndCommand() {
        XCTAssertEqual(w.find(in: "Hey Jarvis, what's the time?")?.command, "what's the time?")
        XCTAssertEqual(w.find(in: "jarvis")?.command, "")
        XCTAssertEqual(w.find(in: "OK Jervis play some music")?.command, "play some music")
        XCTAssertNil(w.find(in: "the service was nervous"))
        XCTAssertTrue(w.isBareCall("Jarvis?"))
        XCTAssertFalse(w.isBareCall("Jarvis open Safari"))
    }

    func testEndOfTurnWaitsLongerWhenUnfinished() {
        let e = EndOfTurn()
        XCTAssertGreaterThan(e.gap(after: "set a timer for"), e.gap(after: "set a timer for ten minutes"))
        XCTAssertFalse(e.isDone(text: "remind me to call", silentFor: 1.2, turnLength: 3))
        XCTAssertTrue(e.isDone(text: "what's the weather", silentFor: 1.4, turnLength: 3))
    }

    func testDoesNotCutOffWhileTheSpeakerIsStillTalking() {
        let e = EndOfTurn()
        // the text paused (the recogniser lagging) but the microphone still hears speech: keep listening
        XCTAssertFalse(e.isDone(text: "tell me something", audioQuiet: 0.1, textQuiet: 1.2, turnLength: 3))
        // the room went quiet but the words only just changed: let the recogniser catch up
        XCTAssertFalse(e.isDone(text: "tell me something interesting", audioQuiet: 1.5, textQuiet: 0.2, turnLength: 4))
        // quiet room, settled words: done
        XCTAssertTrue(e.isDone(text: "tell me something interesting", audioQuiet: 1.5, textQuiet: 1.4, turnLength: 4))
        XCTAssertFalse(e.isDone(text: "tell me something", audioQuiet: 0.9, textQuiet: 1.0, turnLength: 3))
        // the speaker finished a second ago but the recogniser is still between updates ("what time" … "is it")
        XCTAssertFalse(e.isDone(text: "what time", audioQuiet: 1.0, textQuiet: 0.7, turnLength: 2))
        // the recogniser marked the phrase complete: a quicker end
        XCTAssertTrue(e.isDone(text: "what time is it", audioQuiet: 0.6, textQuiet: 0.4, turnLength: 2, finalSeen: true))
        XCTAssertFalse(e.isDone(text: "remind me to", audioQuiet: 0.6, textQuiet: 0.4, turnLength: 2, finalSeen: true))
        // a recogniser running two seconds behind: "tell me something" arrived well after the speaker stopped,
        // so "interesting" may still be coming
        XCTAssertFalse(e.isDone(text: "tell me something", audioQuiet: 3.0, textQuiet: 1.0, turnLength: 4, lag: 2.1))
        XCTAssertFalse(e.isDone(text: "tell me something", audioQuiet: 3.0, textQuiet: 1.0, turnLength: 4, finalSeen: true, lag: 2.1))
        XCTAssertTrue(e.isDone(text: "tell me something interesting", audioQuiet: 4.5, textQuiet: 3.5, turnLength: 6, lag: 2.1))
        // a noisy room that never goes quiet still ends once the words stop for long enough
        XCTAssertTrue(e.isDone(text: "what's the weather", audioQuiet: 0, textQuiet: 3.0, turnLength: 5))
    }

    func testAnswers() {
        XCTAssertEqual(Answer.parse("Yes, go ahead"), .yes)
        XCTAssertEqual(Answer.parse("no, don't"), .no)
        XCTAssertEqual(Answer.parse("send it"), .yes)
        XCTAssertEqual(Answer.parse("hmm what"), .unclear)
        XCTAssertTrue(Answer.isStop("stop"))
        XCTAssertTrue(Answer.isStop("Jarvis"))
        XCTAssertFalse(Answer.isStop("I was telling her about the bus stop near the old market yesterday"))
        XCTAssertTrue(Answer.isGoodbye("thanks, that's all"))
        XCTAssertFalse(Answer.isGoodbye("tell me all about the byelaws"))
    }
}

final class SpeechTextTests: XCTestCase {
    func testCleansMarkdown() {
        let t = SpeechText.clean("## Result\n- **Bold** item\n- see [docs](https://x.y)\n```\ncode\n```")
        XCTAssertFalse(t.contains("#")); XCTAssertFalse(t.contains("*")); XCTAssertFalse(t.contains("https"))
        XCTAssertTrue(t.contains("Bold item")); XCTAssertTrue(t.contains("docs"))
    }

    func testChunkerSpeaksSentencesAsTheyArrive() {
        var c = SentenceChunker()
        var out: [String] = []
        for piece in ["Certainly, sir. ", "The meeting is at 3.30 with Dr. Rao", " and it should run for an hour or so. ", "Shall I"] {
            out += c.add(piece)
        }
        if let rest = c.finish() { out.append(rest) }
        XCTAssertEqual(out.first, "Certainly, sir.")
        XCTAssertEqual(out.last, "Shall I")
        XCTAssertTrue(out.joined(separator: " ").contains("3.30 with Dr. Rao"))
        XCTAssertEqual(out.count, 3)
    }
}

final class ToolTests: XCTestCase {
    func testRiskyToolsNeedConfirmationForVoiceButNotBrain() {
        let send = Tools.named("messages_send")!
        XCTAssertEqual(send.parameters["required"]?.array?.contains(.string("confirmed")), true)
        XCTAssertNil(send.mcp["inputSchema"]?["properties"]?["confirmed"])
        XCTAssertEqual(send.gemini["parameters"]?["type"], .string("OBJECT"))
        XCTAssertEqual(send.gemini["parameters"]?["properties"]?["to"]?["type"], .string("STRING"))
    }

    func testAudiences() {
        XCTAssertTrue(Tools.forVoice.contains { $0.name == "ask_brain" })
        XCTAssertFalse(Tools.forBrain.contains { $0.name == "ask_brain" })
        XCTAssertTrue(Tools.forBrain.contains { $0.name == "approve" })
        XCTAssertEqual(Tools.named("ask_brain")?.gemini["behavior"], .string("NON_BLOCKING"))
        XCTAssertNil(Tools.named("get_time")?.gemini["parameters"])
        XCTAssertEqual(Set(Tools.all.map(\.name)).count, Tools.all.count)
    }
}

final class MCPTests: XCTestCase {
    func testHandshakeListAndCall() async {
        let s = MCPServer(version: "3.0", tools: Tools.forBrain.map(\.mcp)) { name, args in
            ("called \(name) with \(args["fact"]?.string ?? "")", false)
        }
        let initReply = await s.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        XCTAssertEqual(JSON.parse(initReply!)?["result"]?["protocolVersion"], .string("2025-06-18"))
        let none = await s.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(none)
        let list = await s.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        XCTAssertGreaterThan(JSON.parse(list!)?["result"]?["tools"]?.array?.count ?? 0, 10)
        let call = await s.handle(line: #"{"jsonrpc":"2.0","id":"x","method":"tools/call","params":{"name":"remember","arguments":{"fact":"likes tea"}}}"#)
        let r = JSON.parse(call!)!
        XCTAssertEqual(r["id"], .string("x"))
        XCTAssertEqual(r["result"]?["content"]?[0]?["text"], .string("called remember with likes tea"))
        XCTAssertEqual(r["result"]?["isError"], .bool(false))
        let unknown = await s.handle(line: #"{"jsonrpc":"2.0","id":3,"method":"nope"}"#)
        XCTAssertEqual(JSON.parse(unknown!)?["error"]?["code"], .number(-32601))
    }
}

final class LiveTests: XCTestCase {
    func testSetupForNewestModel() {
        let c = Live.Config(model: "gemini-3.8-live", voice: "Charon", instructions: "Be JARVIS", tools: Tools.forVoice)
        let s = Live.setup(c)["setup"]!
        XCTAssertEqual(s["model"], .string("models/gemini-3.8-live"))
        XCTAssertEqual(s["generationConfig"]?["speechConfig"]?["voiceConfig"]?["prebuiltVoiceConfig"]?["voiceName"], .string("Charon"))
        XCTAssertNil(s["generationConfig"]?["thinkingConfig"])
        XCTAssertNil(s["proactivity"]); XCTAssertNil(s["enableAffectiveDialog"])
        let decl = s["tools"]?[0]?["functionDeclarations"]?.array?.first { $0["name"] == .string("ask_brain") }
        XCTAssertEqual(decl?["behavior"], .string("NON_BLOCKING"))
    }

    func testOlderModelHasNoBackgroundTools() {
        let c = Live.Config(model: "gemini-3.1-flash-live-preview", voice: "Orus", instructions: "x", tools: Tools.forVoice, resumeHandle: "h1")
        let s = Live.setup(c)["setup"]!
        let decls = s["tools"]?[0]?["functionDeclarations"]?.array ?? []
        XCTAssertFalse(decls.contains { $0["behavior"] != nil })
        XCTAssertEqual(s["sessionResumption"]?["handle"], .string("h1"))
    }

    func testParsesServerMessages() {
        let audio = Data([1, 2, 3, 4]).base64EncodedString()
        let msg = #"{"serverContent":{"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"\#(audio)"}},{"text":"hi"}]},"outputTranscription":{"text":"Good evening"},"turnComplete":true}}"#
        XCTAssertEqual(Live.events(from: Data(msg.utf8)), [.audio(Data([1, 2, 3, 4]), rate: 24000), .text("hi"), .outputTranscript("Good evening"), .turnComplete])
        let call = #"{"toolCall":{"functionCalls":[{"id":"fc1","name":"get_time","args":{}}]}}"#
        XCTAssertEqual(Live.events(from: Data(call.utf8)), [.toolCall([.init(id: "fc1", name: "get_time", args: [:])])])
        XCTAssertEqual(Live.events(from: Data(#"{"goAway":{"timeLeft":"10s"}}"#.utf8)), [.goAway(secondsLeft: 10)])
        XCTAssertEqual(Live.events(from: Data(#"{"sessionResumptionUpdate":{"newHandle":"abc","resumable":true}}"#.utf8)), [.resumeHandle("abc")])
        XCTAssertEqual(Live.events(from: Data(#"{"setupComplete":{}}"#.utf8)), [.setupComplete])
        XCTAssertEqual(Live.events(from: Data(#"{"serverContent":{"interrupted":true}}"#.utf8)), [.interrupted])
    }

    func testToolResponseShape() {
        let r = Live.toolResponse(id: "fc1", name: "ask_brain", result: "done", scheduling: .whenIdle)
        let f = r["toolResponse"]?["functionResponses"]?[0]
        XCTAssertEqual(f?["response"]?["scheduling"], .string("WHEN_IDLE"))
        XCTAssertEqual(f?["response"]?["result"], .string("done"))
        XCTAssertEqual(Live.audio(Data([0, 1]))["realtimeInput"]?["audio"]?["mimeType"], .string("audio/pcm;rate=16000"))
    }

    func testClassifiesFailures() {
        XCTAssertEqual(Live.classify(code: 1008, reason: "API key not valid. Please pass a valid API key."), .badKey)
        XCTAssertEqual(Live.classify(code: 1011, reason: "You exceeded your current quota"), .quota)
        XCTAssertEqual(Live.classify(code: 1007, reason: "Invalid JSON payload received. Unknown name \"foo\""), .setup)
        XCTAssertEqual(Live.classify(code: 1008, reason: "models/x is not found for API version v1beta"), .model)
        XCTAssertEqual(Live.classify(code: 1006, reason: ""), .network)
    }
}

final class ClaudeTests: XCTestCase {
    func testParsesStream() {
        XCTAssertEqual(Claude.parse(line: #"{"type":"system","subtype":"init","session_id":"s1","mcp_servers":[{"name":"jarvis","status":"connected"}]}"#),
                       .started(sessionID: "s1", mcpConnected: true))
        XCTAssertEqual(Claude.parse(line: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}},"parent_tool_use_id":null}"#),
                       .textDelta("Hel"))
        XCTAssertEqual(Claude.parse(line: #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"WebSearch","input":{"query":"cricket score"}}]},"parent_tool_use_id":null}"#),
                       .toolUse(name: "WebSearch", summary: "Searching the web for cricket score"))
        XCTAssertEqual(Claude.parse(line: #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","session_id":"s1"}"#),
                       .result(text: "Done.", isError: false, sessionID: "s1"))
        XCTAssertEqual(Claude.parse(line: #"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["boom"],"session_id":"s1"}"#),
                       .result(text: "boom", isError: true, sessionID: "s1"))
        XCTAssertNil(Claude.parse(line: "not json"))
    }

    func testArgumentsAndMessages() {
        let a = Claude.arguments(model: "sonnet", mcpConfig: "{}", systemPrompt: "Be JARVIS", resume: "s1")
        XCTAssertTrue(a.contains("--permission-prompt-tool"))
        XCTAssertEqual(a[a.firstIndex(of: "--resume")! + 1], "s1")
        let m = JSON.parse(Claude.userMessage("hi"))!
        XCTAssertEqual(m["message"]?["content"]?[0]?["text"], .string("hi"))
        XCTAssertEqual(JSON.parse(Claude.permission(allow: true, input: ["command": "ls"]))?["behavior"], .string("allow"))
        XCTAssertEqual(JSON.parse(Claude.permission(allow: false, input: [:]))?["behavior"], .string("deny"))
    }
}

final class MemoryTests: XCTestCase {
    func testRememberRecallForget() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-mem-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let m = Memory(url: url)
        m.remember("The user's wife is called Priya")
        m.remember("Prefers tea over coffee in the evening")
        XCTAssertEqual(m.recall("Priya").count, 1)
        XCTAssertEqual(Memory(url: url).facts.count, 2)          // saved to disk
        m.remember("Prefers tea over coffee in the evenings")      // near-duplicate replaces
        XCTAssertEqual(m.facts.count, 2)
        XCTAssertEqual(m.forget("tea coffee"), 1)
        XCTAssertTrue(m.briefing().contains("Priya"))
    }
}

final class InfoTests: XCTestCase {
    func testWeatherReport() {
        let geo = #"{"results":[{"name":"Kolkata","country":"India","latitude":22.57,"longitude":88.36}]}"#
        let p = Weather.place(from: Data(geo.utf8))!
        XCTAssertEqual(p.name, "Kolkata, India")
        let fc = #"{"current":{"temperature_2m":29.4,"apparent_temperature":33.1,"relative_humidity_2m":70,"weather_code":2,"wind_speed_10m":8},"daily":{"time":["2026-11-29","2026-11-30"],"weather_code":[2,61],"temperature_2m_max":[30,28],"temperature_2m_min":[20,19],"precipitation_probability_max":[10,80]}}"#
        let now = Weather.report(from: Data(fc.utf8), place: p.name, when: "now")!
        XCTAssertTrue(now.contains("partly cloudy")); XCTAssertTrue(now.contains("29°C")); XCTAssertTrue(now.contains("feels like 33"))
        XCTAssertTrue(Weather.report(from: Data(fc.utf8), place: p.name, when: "tomorrow")!.contains("light rain"))
        XCTAssertTrue(Weather.report(from: Data(fc.utf8), place: p.name, when: "week")!.contains("Monday"))
    }

    func testNewsHeadlines() {
        let xml = "<rss><channel><title>Top</title><item><title><![CDATA[India win the series &amp; more - BBC]]></title></item><item><title>Second story</title></item></channel></rss>"
        XCTAssertEqual(News.headlines(from: xml, count: 5), ["India win the series & more - BBC", "Second story"])
    }
}

final class QuickIntentTests: XCTestCase {
    func testQuickOnes() {
        XCTAssertEqual(QuickIntent.parse("What's the time?"), .time)
        XCTAssertEqual(QuickIntent.parse("set a timer for 10 minutes"), .timer(seconds: 600, label: nil))
        XCTAssertEqual(QuickIntent.parse("start a five minute timer for pasta"), .timer(seconds: 300, label: "pasta"))
        XCTAssertEqual(QuickIntent.parse("timer for an hour and a half"), .timer(seconds: 5400, label: nil))
        XCTAssertEqual(QuickIntent.parse("set a timer for twenty five minutes"), .timer(seconds: 1500, label: nil))
        XCTAssertEqual(QuickIntent.parse("timer 90 seconds"), .timer(seconds: 90, label: nil))
        XCTAssertEqual(QuickIntent.parse("cancel the timer"), .cancelTimers)
        XCTAssertEqual(QuickIntent.parse("Pause the music."), .music("pause"))
        XCTAssertEqual(QuickIntent.parse("set volume to 40"), .volumeLevel(40))
        XCTAssertNil(QuickIntent.parse("what time is my meeting with Ravi tomorrow and can you move it"))
        XCTAssertNil(QuickIntent.parse("how long is left on the timer"))
        XCTAssertNil(QuickIntent.parse("play something relaxing by Norah Jones"))
        XCTAssertEqual(QuickIntent.parse("Good morning, Jarvis"), .briefing)
        XCTAssertEqual(QuickIntent.parse("brief me"), .briefing)
    }
}

final class HUDDataTests: XCTestCase {
    func testCompactWeather() {
        let fc = #"{"current":{"temperature_2m":29.4,"weather_code":61,"is_day":0},"daily":{"temperature_2m_max":[31.2],"temperature_2m_min":[22.6],"precipitation_probability_max":[70]}}"#
        let c = Weather.compact(from: Data(fc.utf8))!
        XCTAssertEqual(c, Weather.Compact(temperature: 29, summary: "light rain", high: 31, low: 23, rainChance: 70, isDay: false))
    }

    func testHistoryKeepsSearchesAndGroups() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-hist-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date()
        let h = History(url: url)
        h.add(.init(time: now.addingTimeInterval(-86400), you: "What's the weather?", jarvis: "Clear, 25°C.", via: "local"))
        h.add(.init(time: now, you: "Remind me to call the bank", jarvis: "Reminder added.", via: "voice"))
        h.add(.init(time: now, you: "  ", jarvis: "", via: "local"))                 // nothing said: not kept
        XCTAssertEqual(History(url: url).entries.count, 2)                               // saved to disk
        XCTAssertEqual(h.search("bank").map(\.jarvis), ["Reminder added."])
        XCTAssertEqual(h.search("").first?.you, "Remind me to call the bank")           // newest first
        XCTAssertEqual(h.days(h.search("")).count, 2)
        // old entries are dropped on load
        let old = History(url: url, keepDays: 90, now: now.addingTimeInterval(91 * 86400))
        XCTAssertEqual(old.entries.count, 0)
    }
}

final class MailTests: XCTestCase {
    func testBuildsAMessageAnyServerAccepts() {
        let m = Mail.message(to: "Priya <priya@example.com>", subject: "Dinner — Friday?", body: "Shall we say 20:00?\nJ", inReplyTo: "<abc@mail>")
        XCTAssertTrue(m.contains("To: Priya <priya@example.com>\r\n"))
        XCTAssertTrue(m.contains("Subject: =?UTF-8?B?"))                      // the dash isn't ASCII
        XCTAssertTrue(m.contains("In-Reply-To: <abc@mail>\r\nReferences: <abc@mail>"))
        let body = m.components(separatedBy: "\r\n\r\n")[1].replacingOccurrences(of: "\r\n", with: "")
        XCTAssertEqual(String(decoding: Data(base64Encoded: body)!, as: UTF8.self), "Shall we say 20:00?\nJ")
        XCTAssertFalse(Mail.base64url(Data([0xfb, 0xff, 0xfe])).contains("+"))
        XCTAssertEqual(Mail.fromBase64url(Mail.base64url(Data("hello?".utf8))), Data("hello?".utf8))
        XCTAssertEqual(Mail.replySubject("Re: x"), "Re: x")
        XCTAssertEqual(Mail.replySubject("x"), "Re: x")
        XCTAssertEqual(Mail.address("Priya <p@x.com>"), "p@x.com")
        XCTAssertEqual(Mail.address("p@x.com"), "p@x.com")
    }

    func testReadsGmail() {
        let list = #"{"messages":[{"id":"m1","threadId":"t1"},{"id":"m2","threadId":"t2"}],"resultSizeEstimate":2}"#
        XCTAssertEqual(Mail.gmailIds(Data(list.utf8)), ["m1", "m2"])
        let msg = #"{"id":"m1","threadId":"t1","labelIds":["UNREAD","INBOX"],"snippet":"See you at 8 &amp; don&#39;t be late","payload":{"headers":[{"name":"From","value":"\"Priya Sharma\" <priya@example.com>"},{"name":"Subject","value":"Dinner"},{"name":"Message-ID","value":"<x@y>"}]}}"#
        let s = Mail.gmailSummary(Data(msg.utf8))!
        XCTAssertEqual(s.sender, "Priya Sharma")
        XCTAssertEqual(s.snippet, "See you at 8 & don't be late")
        XCTAssertTrue(s.unread)
        XCTAssertEqual(s.messageId, "<x@y>")
        let full = #"{"payload":{"mimeType":"multipart/alternative","parts":[{"mimeType":"text/html","body":{"data":"\#(Mail.base64url(Data("<p>Hi</p>".utf8)))"}},{"mimeType":"text/plain","body":{"data":"\#(Mail.base64url(Data("Hi there".utf8)))"}}]}}"#
        XCTAssertEqual(Mail.gmailBody(Data(full.utf8)), "Hi there")
        XCTAssertTrue(Mail.describe([s], unreadOnly: true).contains("From Priya Sharma: Dinner (unread)"))
    }

    func testOAuthPieces() {
        let u = OAuth.authorizeURL(clientId: "cid", redirect: "http://127.0.0.1:5000", challenge: "abc", state: "s1").absoluteString
        XCTAssertTrue(u.contains("code_challenge_method=S256")); XCTAssertTrue(u.contains("access_type=offline"))
        let r = OAuth.codeFromRedirect("GET /?state=s1&code=4%2F0Ab&scope=x HTTP/1.1")
        XCTAssertEqual(r.code, "4/0Ab"); XCTAssertEqual(r.state, "s1"); XCTAssertNil(r.error)
        XCTAssertEqual(String(decoding: OAuth.form([("a", "x y/z")]), as: UTF8.self), "a=x%20y%2Fz")
        XCTAssertEqual(OAuth.tokens(Data(#"{"access_token":"A","expires_in":3599,"refresh_token":"R"}"#.utf8))?.refresh, "R")
    }
}

/// Synthetic speakers: a glottal pulse train shaped by three formant resonators. Speakers differ in
/// pitch and vocal-tract length (formants scale), like real voices do.
struct SyntheticSpeaker {
    let pitch: Double          // Hz
    let tract: Double          // formant scale (1 = adult male; ~1.18 = adult female)
    var seed: UInt64

    static let vowels: [(Double, Double, Double)] = [(730, 1090, 2440), (270, 2290, 3010), (300, 870, 2240), (530, 1840, 2480), (570, 840, 2410)]

    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }

    /// A "sentence": a run of vowels with small pitch movement and short pauses.
    mutating func sentence(vowels n: Int = 14) -> [Float] {
        let sr = 16000.0
        var out: [Float] = []
        var phase = 0.0
        for _ in 0..<n {
            let v = SyntheticSpeaker.vowels[Int(next() * Double(SyntheticSpeaker.vowels.count)) % SyntheticSpeaker.vowels.count]
            let f0 = pitch * (0.9 + 0.2 * next())
            let len = Int(sr * (0.12 + 0.08 * next()))
            var source = [Double](repeating: 0, count: len)
            for i in 0..<len {
                phase += f0 / sr
                if phase >= 1 { phase -= 1; source[i] = 1 }
                source[i] += 0.02 * (next() - 0.5)
            }
            var y = source
            for (f, bw) in [(v.0, 80.0), (v.1, 100.0), (v.2, 120.0)] {
                let r = exp(-Double.pi * bw / sr), th = 2 * Double.pi * f * tract / sr
                var y1 = 0.0, y2 = 0.0
                for i in 0..<len {
                    let o = y[i] + 2 * r * cos(th) * y1 - r * r * y2
                    y2 = y1; y1 = o; y[i] = o
                }
            }
            let peak = y.map(abs).max() ?? 1
            out += y.map { Float($0 / peak * 0.5) }
            out += [Float](repeating: 0, count: Int(sr * 0.05))
        }
        return out
    }
}

final class VoicePrintTests: XCTestCase {
    func testLearnsTheOwnerAndRejectsOthers() throws {
        var owner = SyntheticSpeaker(pitch: 110, tract: 1.0, seed: 1)
        var woman = SyntheticSpeaker(pitch: 210, tract: 1.18, seed: 2)
        var otherMan = SyntheticSpeaker(pitch: 135, tract: 0.9, seed: 3)
        let enrol = (0..<5).map { _ in owner.sentence() }
        let print = try XCTUnwrap(VoicePrint.learn(enrol))
        XCTAssertEqual(print.ownScores.count, 5)
        XCTAssertEqual(print.accepts(owner.sentence()), true, "owner's new sentence")
        XCTAssertEqual(print.accepts(woman.sentence()), false, "a different (higher, shorter-tract) voice")
        XCTAssertEqual(print.accepts(otherMan.sentence()), false, "another man's voice")
        XCTAssertNil(print.accepts([Float](repeating: 0, count: 16000)), "silence: can't tell")
        // survives saving
        let saved = try JSONEncoder().encode(print)
        XCTAssertEqual(try JSONDecoder().decode(VoicePrint.self, from: saved), print)
    }

    func testFFTMatchesKnownTone() {
        var re = (0..<512).map { cos(2 * Double.pi * 32 * Double($0) / 512) }, im = [Double](repeating: 0, count: 512)
        Features.fft(&re, &im)
        let mags = (0..<256).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
        XCTAssertEqual(mags.firstIndex(of: mags.max()!), 32)
    }
}

final class BriefingTests: XCTestCase {
    func testComposesTheMorning() {
        var b = Briefing()
        let cal = Calendar(identifier: .gregorian)
        b.date = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 7, minute: 40))!
        b.weather = Weather.Compact(temperature: 21, summary: "light rain", high: 27, low: 18, rainChance: 70, isDay: true)
        b.place = "Kolkata"
        b.events = [("Design review", "10:00"), ("Lunch with Ravi", "13:00")]
        b.reminders = ["Call the bank"]
        b.unreadEmail = 3; b.unreadWhatsApp = 2
        b.headlines = ["India win the series - BBC", "Markets steady - Reuters"]
        let t = b.text(calendar: cal)
        XCTAssertTrue(t.hasPrefix("Good morning, sir. It's Monday 30 November."))
        XCTAssertTrue(t.contains("umbrella"))
        XCTAssertTrue(t.contains("2 things today, starting with Design review at 10:00, then one more"))
        XCTAssertTrue(t.contains("Reminders due: Call the bank."))
        XCTAssertTrue(t.contains("Waiting for you: 3 unread emails and 2 on WhatsApp."))
        XCTAssertTrue(t.contains("India win the series; Markets steady"))
        XCTAssertFalse(t.contains("BBC"))
        var empty = Briefing(); empty.date = b.date; empty.name = "Bireshwar"
        XCTAssertTrue(empty.text(calendar: cal).contains("Your calendar is clear today."))
    }

    func testOncePerMorning() {
        let cal = Calendar(identifier: .gregorian)
        let seven = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 7))!
        XCTAssertTrue(Briefing.due(now: seven, lastGiven: nil, calendar: cal))
        XCTAssertFalse(Briefing.due(now: seven, lastGiven: seven.addingTimeInterval(-3600), calendar: cal))
        XCTAssertTrue(Briefing.due(now: seven, lastGiven: seven.addingTimeInterval(-86400), calendar: cal))
        XCTAssertFalse(Briefing.due(now: seven.addingTimeInterval(6 * 3600), lastGiven: nil, calendar: cal))   // 13:00
        XCTAssertFalse(Briefing.due(now: seven.addingTimeInterval(-3 * 3600), lastGiven: nil, calendar: cal))  // 04:00
    }
}

final class CameraLogicTests: XCTestCase {
    /// A right hand facing the camera: wrist at the bottom, fingers up; `curl` folds fingers into the palm.
    func hand(fingersOut: Bool, thumb: String) -> Gesture.Hand {
        var h: Gesture.Hand = ["wrist": .init(0.5, 0.2)]
        let xs = ["index": 0.44, "middle": 0.5, "ring": 0.56, "little": 0.61]
        for (f, x) in xs {
            h["\(f)Mcp"] = .init(x, 0.40)
            h["\(f)Pip"] = .init(x, fingersOut ? 0.50 : 0.46)
            h["\(f)Tip"] = .init(x, fingersOut ? 0.62 : 0.36)
        }
        switch thumb {
        case "out": h["thumbMp"] = .init(0.40, 0.30); h["thumbIp"] = .init(0.34, 0.36); h["thumbTip"] = .init(0.28, 0.42)
        case "up": h["thumbMp"] = .init(0.42, 0.42); h["thumbIp"] = .init(0.42, 0.50); h["thumbTip"] = .init(0.42, 0.60)
        case "down": h["thumbMp"] = .init(0.42, 0.30); h["thumbIp"] = .init(0.42, 0.22); h["thumbTip"] = .init(0.42, 0.12)
        default: h["thumbMp"] = .init(0.45, 0.32); h["thumbIp"] = .init(0.47, 0.34); h["thumbTip"] = .init(0.48, 0.35)
        }
        return h
    }

    func testGestures() {
        XCTAssertEqual(Gesture.classify(hand(fingersOut: true, thumb: "out")), .openPalm)
        XCTAssertEqual(Gesture.classify(hand(fingersOut: false, thumb: "up")), .thumbsUp)
        XCTAssertEqual(Gesture.classify(hand(fingersOut: false, thumb: "down")), .thumbsDown)
        XCTAssertNil(Gesture.classify(hand(fingersOut: false, thumb: "tucked")))     // a fist
        XCTAssertNil(Gesture.classify(["wrist": .init(0, 0)]))                        // not enough joints
    }

    func testGesturesMustBeHeld() {
        var d = GestureDebouncer()
        let t = Date()
        XCTAssertNil(d.feed(.thumbsUp, at: t))
        XCTAssertNil(d.feed(.thumbsUp, at: t.addingTimeInterval(0.2)))
        XCTAssertEqual(d.feed(.thumbsUp, at: t.addingTimeInterval(0.5)), .thumbsUp)
        XCTAssertNil(d.feed(.thumbsUp, at: t.addingTimeInterval(0.9)))                 // once per hold
        XCTAssertNil(d.feed(nil, at: t.addingTimeInterval(1.0)))
        XCTAssertNil(d.feed(.openPalm, at: t.addingTimeInterval(1.1)))
        XCTAssertNil(d.feed(.openPalm, at: t.addingTimeInterval(1.7)))                // still cooling down
        XCTAssertEqual(d.feed(.openPalm, at: t.addingTimeInterval(2.1)), .openPalm)
    }

    func testPresence() {
        var p = PresenceTracker()
        let t = Date()
        XCTAssertNil(p.feed(faceSeen: true, at: t))
        XCTAssertEqual(p.feed(faceSeen: true, at: t.addingTimeInterval(1.2)), .arrived)
        XCTAssertNil(p.feed(faceSeen: false, at: t.addingTimeInterval(20)))            // looked away
        XCTAssertNil(p.feed(faceSeen: true, at: t.addingTimeInterval(25)))
        XCTAssertEqual(p.feed(faceSeen: false, at: t.addingTimeInterval(80)), .left)
        XCTAssertFalse(p.present)
    }

    func testFaceThreshold() {
        let thr = FaceMatch.threshold(selfDistances: [0.30, 0.35, 0.40, 0.32, 0.38])
        XCTAssertTrue(FaceMatch.isOwner(distances: [0.9, 0.41], threshold: thr))
        XCTAssertFalse(FaceMatch.isOwner(distances: [0.9, 0.8], threshold: thr))
    }
}

final class ShortcutMatchTests: XCTestCase {
    let names = ["Living Room Lights Off", "Living Room Lights On", "Good Night", "Bedroom AC On", "Open the Blinds", "Movie Time"]

    func testFindsTheRightShortcut() {
        XCTAssertEqual(ShortcutMatch.best("turn off the living room lights", among: names), "Living Room Lights Off")
        XCTAssertEqual(ShortcutMatch.best("switch the living room lamps on", among: names), "Living Room Lights On")
        XCTAssertEqual(ShortcutMatch.best("goodnight", among: names), "Good Night")
        XCTAssertEqual(ShortcutMatch.best("turn on the bedroom air conditioner", among: ["Bedroom AC On", "Bedroom AC Off"]), "Bedroom AC On")
        XCTAssertEqual(ShortcutMatch.best("open the curtains", among: names), "Open the Blinds")
        XCTAssertEqual(ShortcutMatch.best("movie time", among: names), "Movie Time")
        XCTAssertNil(ShortcutMatch.best("order a pizza", among: names))
    }

    // MARK: persona

    func testGreetingByMoment() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func at(_ h: Int, _ m: Int = 0, day: Int = 1) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
        let first = { (_: Int) in 0 }
        let morning = Persona.greeting(.init(now: at(8), address: "sir", weather: (18, "Clear"), eventsLeftToday: 2,
                                             nextEvent: ("Design review", at(10)), lastSeen: at(23, day: 0), calendar: cal), pick: first)
        XCTAssertEqual(morning, "Good morning, sir. Eighteen degrees and clear, and two things today, the first at 10:00.")
        let back = Persona.greeting(.init(now: at(15), address: "sir", lastSeen: at(9), calendar: cal), pick: first)
        XCTAssertEqual(back, "Welcome back, sir. All systems are ready.")
        let late = Persona.greeting(.init(now: at(1), address: "ma'am", calendar: cal), pick: first)
        XCTAssertEqual(late, "Still up, ma'am? I'm here.")
        let one = Persona.greeting(.init(now: at(9), address: "sir", eventsLeftToday: 1, nextEvent: ("Lunch with Ravi", at(13)), calendar: cal), pick: first)
        XCTAssertEqual(one, "Good morning, sir. Lunch with Ravi at 13:00.")
        let clear = Persona.greeting(.init(now: at(9), address: "sir", eventsLeftToday: 0, calendar: cal), pick: first)
        XCTAssertEqual(clear, "Good morning, sir. A clear calendar.")
    }

    func testPersonaLines() {
        XCTAssertEqual(Persona.timerDone(label: "pasta", minutes: 12, address: "sir"), "Your pasta, sir. Twelve minutes, as requested.")
        XCTAssertEqual(Persona.alarm(label: "alarm", at: "06:30", address: "sir"), "It's 06:30, sir.")
        XCTAssertEqual(Persona.farewell("sir", hour: 23, pick: { _ in 0 }), "Good night, sir.")
        XCTAssertEqual(Persona.numberWord(-3), "Minus three")
        XCTAssertEqual(Persona.numberWord(42), "42")
    }

    // MARK: sounds

    func testEarconsAreShortQuietAndDistinct() {
        for family in [Earcon.Family.dotMatrix, .stark, .glass, .hologram, .chronograph] {
            var seen: [Int] = []
            for e in Earcon.allCases {
                let s = e.render(family)
                let secs = Double(s.count) / 24000
                XCTAssertGreaterThan(s.count, 100, "\(e) \(family)")
                XCTAssertLessThan(secs, e == .timer ? 3.6 : 0.9, "\(e) \(family) too long")
                XCTAssertLessThanOrEqual(s.map(abs).max() ?? 0, 0.5001, "\(e) \(family) too loud")
                seen.append(s.count)
            }
            XCTAssertGreaterThan(Set(seen).count, 3)
        }
        XCTAssertEqual(Earcon.Family(theme: "dotmatrix"), .dotMatrix)
        let wav = Earcon.done.wav(.glass)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
    }

    // MARK: conversation audio (the 5.1.2 crash, and him hearing himself)

    func testChunksOfASliceDontCrash() {
        let big = Data((0..<10_000).map { UInt8($0 % 251) })
        let slice = big.suffix(3_210)                 // indices start at 6790, as the rolling buffer's do
        XCTAssertNotEqual(slice.startIndex, 0)
        let parts = Live.chunks(slice, size: 1_000)
        XCTAssertEqual(parts.map(\.count), [1_000, 1_000, 1_000, 210])
        XCTAssertEqual(parts.reduce(Data(), +), Data(slice))
        var trimmed = big
        trimmed.removeFirst(4_321)                    // removeFirst also leaves non-zero indices
        XCTAssertEqual(Live.chunks(trimmed, size: 4_000).reduce(Data(), +), Data(trimmed))
        XCTAssertTrue(Live.chunks(Data(), size: 100).isEmpty)
    }

    func testEchoGateIgnoresHisOwnVoiceButLetsYouInterrupt() {
        var g = EchoGate()
        var t = 0.0
        func step(_ rms: Double, playing: Bool) -> Bool { t += 0.08; return g.pass(rms: rms, playing: playing, now: t) }
        // nobody speaking, he isn't talking: everything passes
        XCTAssertTrue(step(0.01, playing: false))
        // he speaks; the leftover echo after cancellation never gets through
        for _ in 0..<40 { XCTAssertFalse(step(0.02 + 0.01 * sin(t * 9), playing: true)) }
        // nor straight after he stops, while the room's echo dies away
        XCTAssertFalse(step(0.025, playing: false))
        // a single click isn't a barge-in
        t += 1; for _ in 0..<5 { _ = step(0.02, playing: true) }
        XCTAssertFalse(step(0.3, playing: true))
        XCTAssertFalse(step(0.02, playing: true))
        // you talking over him, clearly louder than his echo: through after two loud chunks
        XCTAssertFalse(step(0.15, playing: true))
        XCTAssertTrue(step(0.16, playing: true))
        XCTAssertTrue(step(0.12, playing: true))
        // short pauses between your words stay open
        XCTAssertTrue(step(0.02, playing: true))
        XCTAssertTrue(step(0.14, playing: true))
        // well after he has finished, you're heard as normal
        t += 2
        XCTAssertTrue(step(0.05, playing: false))
        // loudness of 16-bit audio
        var loud = Data(); for k in 0..<1600 { let v = Int16(16000 * sin(Double(k) / 5)); loud.append(UInt8(truncatingIfNeeded: v)); loud.append(UInt8(truncatingIfNeeded: v >> 8)) }
        XCTAssertEqual(EchoGate.rms(pcm16: loud), 0.345, accuracy: 0.02)
        XCTAssertEqual(EchoGate.rms(pcm16: Data(count: 320)), 0)
    }
}
