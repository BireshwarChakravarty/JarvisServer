import Foundation
import Testing
@testable import JarvisKit

@Suite struct MCPServer {
    let tools = Hands.tools

    func ask(_ json: String) async -> JSONValue? {
        let d = await MCP.respond(to: Data(json.utf8), tools: tools) { name, args in
            name == "now" ? MCP.Reply("12:00") : MCP.Reply("did \(name) with \(args["to"]?.string ?? "-")")
        }
        return d.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }

    @Test func initializeAnswersWithToolsCapability() async throws {
        let r = try #require(await ask(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2"}}}"#))
        #expect(r["id"] == .number(1))
        #expect(r["result"]?["protocolVersion"]?.string == "2025-06-18")
        #expect(r["result"]?["capabilities"]?["tools"] != nil)
        #expect(r["result"]?["serverInfo"]?["name"]?.string == "jarvis")
    }

    @Test func unknownVersionGetsOurNewest() async throws {
        let r = try #require(await ask(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#))
        #expect(r["result"]?["protocolVersion"]?.string == MCP.versions[0])
    }

    @Test func notificationsGetNoReply() async {
        #expect(await ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func listsEveryTool() async throws {
        let r = try #require(await ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        guard case .array(let list)? = r["result"]?["tools"] else { Issue.record("no tools"); return }
        #expect(list.count == Hands.tools.count)
        #expect(list.allSatisfy { $0["inputSchema"]?["type"]?.string == "object" && $0["description"]?.string?.isEmpty == false })
    }

    @Test func callsATool() async throws {
        let r = try #require(await ask(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"send_message","arguments":{"to":"+441234","text":"hi"}}}"#))
        guard case .array(let content)? = r["result"]?["content"] else { Issue.record("no content"); return }
        #expect(content.first?["text"]?.string == "did send_message with +441234")
        #expect(r["result"]?["isError"] == .bool(false))
    }

    @Test func unknownToolAndMethodAreErrors() async throws {
        let a = try #require(await ask(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf"}}"#))
        #expect(a["error"]?["code"] == .number(-32602))
        let b = try #require(await ask(#"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#))
        #expect(b["error"]?["code"] == .number(-32601))
        let c = try #require(await ask("not json"))
        #expect(c["error"]?["code"] == .number(-32700))
    }

    @Test func toolNamesAreValidAndSendingNeedsConfirmation() {
        for t in Hands.tools {
            #expect(t.name.allSatisfy { $0.isLowercase || $0 == "_" }, "\(t.name)")
        }
        #expect(Set(Hands.tools.map(\.name)).count == Hands.tools.count)
        #expect(Hands.tools.filter(\.confirm).map(\.name).sorted() == ["send_mail", "send_message"])
    }

    @Test func configPointsClaudeAtThisMacWithASecret() throws {
        let c = MCP.config(port: 51234, token: "abc")
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(c.utf8))
        let s = v["mcpServers"]?["jarvis"]
        #expect(s?["type"]?.string == "http")
        #expect(s?["url"]?.string == "http://127.0.0.1:51234/mcp")
        #expect(s?["headers"]?["Authorization"]?.string == "Bearer abc")
    }
}

@Suite struct HTTP {
    @Test func readsRequestsSplitAcrossPacketsAndBackToBack() throws {
        var r = HTTPRequestReader()
        let body = #"{"a":1}"#
        let one = "POST /mcp HTTP/1.1\r\nHost: x\r\nContent-Length: \(body.utf8.count)\r\nAuthorization: Bearer t\r\n\r\n\(body)"
        let two = "GET /mcp HTTP/1.1\r\nHost: x\r\n\r\n"
        let all = Data((one + two).utf8)
        #expect(try r.feed(all.prefix(20)).isEmpty)
        let got = try r.feed(all.dropFirst(20))
        #expect(got.count == 2)
        #expect(got[0].method == "POST" && got[0].path == "/mcp")
        #expect(got[0].headers["authorization"] == "Bearer t")
        #expect(String(decoding: got[0].body, as: UTF8.self) == body)
        #expect(got[1].method == "GET" && got[1].body.isEmpty)
    }

    @Test func refusesChunkedAndHuge() {
        var a = HTTPRequestReader()
        #expect(throws: HTTPRequestReader.Failure.malformed) {
            try a.feed(Data("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8))
        }
        var b = HTTPRequestReader()
        #expect(throws: HTTPRequestReader.Failure.tooLarge) {
            try b.feed(Data("POST / HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n".utf8))
        }
    }

    @Test func writesResponses() {
        let d = HTTPRequestReader.response(200, "OK", contentType: "application/json", body: Data("{}".utf8))
        #expect(String(decoding: d, as: UTF8.self) == "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Type: application/json\r\n\r\n{}")
    }
}

@Suite struct HandsHelpers {
    let tz = TimeZone(identifier: "Asia/Kolkata")!

    @Test func readsTheBrainsTimes() throws {
        let a = try #require(Hands.date("2026-03-14T15:30", in: tz))
        #expect(!a.allDay)
        #expect(Hands.spoken(a.date, in: tz) == "Sat 14 Mar 15:30")
        #expect(Hands.date("2026-03-14 15:30:00", in: tz)?.date == a.date)
        #expect(Hands.date("2026-03-14T10:00:00Z", in: tz)?.date == a.date)
        #expect(Hands.date("2026-03-14", in: tz)?.allDay == true)
        #expect(Hands.date("next tuesday", in: tz) == nil)
    }

    @Test func durations() {
        #expect(Hands.duration(42) == "42 s")
        #expect(Hands.duration(240) == "4 min")
        #expect(Hands.duration(270) == "4 min 30 s")
        #expect(Hands.duration(3900) == "1 h 5 min")
    }

    @Test func weatherInWords() throws {
        let geo = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"results":[{"name":"Lisbon","latitude":38.72,"longitude":-9.13,"admin1":"Lisbon","country":"Portugal"}]}"#.utf8))
        let p = try #require(Hands.place(from: geo))
        #expect(p.name == "Lisbon, Portugal")
        #expect(Hands.forecastURL(latitude: p.latitude, longitude: p.longitude)?.absoluteString.contains("latitude=38.72") == true)
        let fc = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"current":{"temperature_2m":18.4,"apparent_temperature":17.2,"relative_humidity_2m":71,"weather_code":2,"wind_speed_10m":14.6},
         "daily":{"weather_code":[61,0],"temperature_2m_max":[19.6,21],"temperature_2m_min":[12.2,13],"precipitation_probability_max":[60,5],
                  "sunrise":["2026-03-14T06:58","2026-03-15T06:56"],"sunset":["2026-03-14T18:51","2026-03-15T18:52"]}}
        """.utf8))
        let r = try #require(Hands.weatherReport(fc, place: p.name))
        #expect(r == "Lisbon, Portugal, now: partly cloudy, 18°C (feels like 17°C), wind 15 km/h, humidity 71%. Today: light rain, 12–20°C, 60% chance of rain, sunrise 06:58, sunset 18:51. Tomorrow: clear, 13–21°C, 5% chance of rain.")
        #expect(Hands.weatherReport(.object([:]), place: "x") == nil)
    }

    @Test func appleScriptStringsCantBreakOut() {
        #expect(Hands.quoted(#"say "hi" \ bye"#) == #""say \"hi\" \\ bye""#)
        let s = Hands.messageScript(to: "+44 20", text: "On my way\" & (do shell script \"rm\") & \"")
        #expect(s.contains(#"send "On my way\" & (do shell script \"rm\") & \"" to participant "+44 20""#))
        #expect(Hands.musicScript(action: "search_and_play", query: "  ") == nil)
        #expect(Hands.musicScript(action: "dance", query: nil) == nil)
        #expect(Hands.musicScript(action: "search_and_play", query: "Miles Davis")?.contains(#"artist contains "Miles Davis""#) == true)
    }

    @Test func shortcuts() {
        #expect(Hands.keys("cmd+s")?.code == 1)
        #expect(Hands.keys("cmd+s")?.modifiers == ["cmd"])
        #expect(Hands.keys("Cmd + Shift + N")?.modifiers == ["cmd", "shift"])
        #expect(Hands.keys("return")?.code == 36)
        #expect(Hands.keys("hyper+q") == nil)
        #expect(Hands.keys("cmd+") == nil)
    }
}
