import Foundation
import Testing
@testable import JarvisKit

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
        let v = c.instructions(now: Date(timeIntervalSince1970: 1_796_740_000))
        #expect(v.contains("Europe/Lisbon"))
        #expect(v.contains("24-hour"))
        #expect(v.contains("Lisbon"))
        #expect(v.contains("spoken aloud"))
        #expect(v.contains("ui_look"))
        #expect(!v.contains("Iron Man"))                     // an original character, not a film's
    }
}

@Suite struct Speaking {
    @Test func sentencesAreSpokenAsSoonAsTheyreWhole() {
        var b = "One moment, sir. Your next meeting is at 14:30 with Dr. Patel"
        #expect(Speech.sentences(from: &b) == ["One moment, sir."])
        #expect(b == " Your next meeting is at 14:30 with Dr. Patel")
        b += ", about 3.5 miles away. Shall I"
        #expect(Speech.sentences(from: &b) == ["Your next meeting is at 14:30 with Dr. Patel, about 3.5 miles away."])
        #expect(b == " Shall I")
        var c = "Done!\nAnything else?"
        #expect(Speech.sentences(from: &c) == ["Done!"])
        #expect(c == "Anything else?")
    }

    @Test func markdownIsNeverReadOut() {
        #expect(Speech.clean("**Two** meetings: see [the agenda](https://x.y/z) 🙂") == "Two meetings: see the agenda")
        #expect(Speech.clean("- `ls` the folder") == "ls the folder")
        #expect(Speech.clean("## Summary") == "Summary")
        #expect(Speech.clean("1. First thing") == "First thing")
    }

    @Test func hisOwnVoiceIsNotARequest() {
        #expect(Speech.isEcho("take an umbrella", of: "Light rain from about five, so take an umbrella."))
        #expect(!Speech.isEcho("what about tomorrow", of: "Light rain from about five, so take an umbrella."))
        #expect(Speech.isStop("Never mind."))
        #expect(Speech.isStop("stop"))
        #expect(!Speech.isStop("stop the music"))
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
