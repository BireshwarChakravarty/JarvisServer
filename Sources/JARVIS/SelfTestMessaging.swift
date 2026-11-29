import Foundation
import JarvisCore
import SQLite3

/// The 3.2 checks: iMessage, WhatsApp and Mailspring read from databases built with the real apps'
/// layouts, and Gmail driven against a stand-in server that records every request.
extension SelfTest {
    static func exec(_ path: String, _ sql: [String]) {
        var db: OpaquePointer?
        try? FileManager.default.removeItem(atPath: path)
        guard sqlite3_open(path, &db) == SQLITE_OK else { return }
        for s in sql { sqlite3_exec(db, s, nil, nil, nil) }
        sqlite3_close(db)
    }

    static func messaging() async {
        let dir = tempDir()
        let apple = Date().timeIntervalSinceReferenceDate              // seconds since 2001
        var problems: [String] = []
        let kit = ToolKit(memory: Memory(url: dir.appendingPathComponent("m6.json")), timers: Timers())
        kit.confirm = { _ in true }
        func check(_ name: String, _ args: JSON, has: [String], lacks: [String] = []) async {
            let (t, err) = await kit.run(name, args, caller: .local)
            for h in has where err || !t.contains(h) { problems.append("\(name) \(args.text): expected \"\(h)\" in \"\(t.prefix(200))\"") }
            for l in lacks where t.contains(l) { problems.append("\(name) \(args.text): didn't expect \"\(l)\"") }
        }

        // iMessage (chat.db layout)
        let chat = dir.appendingPathComponent("chat.db").path
        let ns = Int64(apple * 1e9)
        exec(chat, [
            "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT)",
            "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, text TEXT, attributedBody BLOB, handle_id INTEGER, date INTEGER, is_from_me INTEGER, is_read INTEGER, associated_message_type INTEGER)",
            "CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, display_name TEXT)",
            "CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER)",
            "INSERT INTO handle VALUES (1, '+919876543210'), (2, 'priya@example.com'), (3, '+447700900123')",
            "INSERT INTO message VALUES (1, 'Running ten minutes late', NULL, 1, \(ns - 60_000_000_000), 0, 0, 0)",
            "INSERT INTO message VALUES (2, 'Dinner at eight?', NULL, 2, \(ns - 120_000_000_000), 0, 1, 0)",
            "INSERT INTO message VALUES (3, 'Who is bringing dessert', NULL, 3, \(ns - 30_000_000_000), 0, 1, 0)",
            "INSERT INTO message VALUES (4, 'my own message', NULL, 1, \(ns), 1, 1, 0)",
            "INSERT INTO chat VALUES (1, ''), (2, 'Family')",
            "INSERT INTO chat_message_join VALUES (1, 1), (1, 2), (2, 3)",
        ])
        setenv("JARVIS_MESSAGES_DB", chat, 1)
        await check("messages_read", ["unread": true], has: ["Running ten minutes late"], lacks: ["Dinner", "my own"])
        await check("messages_read", ["from": "+91 98765 43210"], has: ["Running ten minutes late"], lacks: ["Dinner"])
        await check("messages_read", ["from": "Family"], has: ["in Family", "dessert"])

        // WhatsApp (ChatStorage.sqlite layout)
        let wa = dir.appendingPathComponent("ChatStorage.sqlite").path
        exec(wa, [
            "CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZCONTACTJID TEXT, ZPARTNERNAME TEXT, ZSESSIONTYPE INTEGER, ZUNREADCOUNT INTEGER, ZLASTMESSAGEDATE REAL)",
            "CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZCHATSESSION INTEGER, ZTEXT TEXT, ZMESSAGEDATE REAL, ZISFROMME INTEGER, ZFROMJID TEXT, ZPUSHNAME TEXT, ZMESSAGETYPE INTEGER)",
            "INSERT INTO ZWACHATSESSION VALUES (1, '919812345678@s.whatsapp.net', 'Ravi', 0, 2, \(apple))",
            "INSERT INTO ZWACHATSESSION VALUES (2, '1203630@g.us', 'Cricket Club', 1, 0, \(apple))",
            "INSERT INTO ZWAMESSAGE VALUES (1, 1, 'Are we still on for Sunday?', \(apple - 50), 0, '919812345678@s.whatsapp.net', NULL, 0)",
            "INSERT INTO ZWAMESSAGE VALUES (2, 2, 'Nets at 7 tomorrow', \(apple - 20), 0, '1203630@g.us', 'Arjun', 0)",
            "INSERT INTO ZWAMESSAGE VALUES (3, 1, 'Yes, see you', \(apple - 10), 1, NULL, NULL, 0)",
        ])
        setenv("JARVIS_WHATSAPP_DB", wa, 1)
        await check("whatsapp_read", ["unread": true], has: ["from Ravi: Are we still on"], lacks: ["Nets", "see you"])
        await check("whatsapp_read", [:], has: ["Arjun in Cricket Club: Nets at 7"])
        await check("whatsapp_read", ["from": "+91 98123 45678"], has: ["Sunday"], lacks: ["Nets"])
        if WhatsApp.international("98765 43210", region: "IN") != "919876543210" { problems.append("international number for India") }
        if WhatsApp.international("+44 7700 900123", region: "IN") != "447700900123" { problems.append("international number with +") }

        // Mailspring (edgehill.db layout)
        let ms = dir.appendingPathComponent("edgehill.db").path
        let unix = Int64(Date().timeIntervalSince1970)
        exec(ms, [
            "CREATE TABLE Message (id VARCHAR(40) PRIMARY KEY, accountId, version, data TEXT, headerMessageId, gMsgId, gThrId, subject, date DATETIME, draft, unread, starred, replyToHeaderMessageId, threadId)",
            "CREATE TABLE MessageBody (id VARCHAR(40) PRIMARY KEY, value TEXT, fetchedAt DATETIME)",
            #"INSERT INTO Message VALUES ('ms1', 'a', 1, '{"from":[{"name":"Anita Rao","email":"anita@example.com"}],"subject":"Invoice 2231","snippet":"Please find the invoice attached"}', '<inv@x>', NULL, NULL, 'Invoice 2231', \#(unix - 100), 0, 1, 0, NULL, 't1')"#,
            #"INSERT INTO Message VALUES ('ms2', 'a', 1, '{"from":[{"name":"Newsletter","email":"news@example.com"}],"subject":"Weekly digest","snippet":"Top stories"}', '<n@x>', NULL, NULL, 'Weekly digest', \#(unix - 50), 0, 0, 0, NULL, 't2')"#,
            #"INSERT INTO MessageBody VALUES ('ms1', '<p>Hello,</p><p>Please find invoice <b>2231</b> attached.</p>', 0)"#,
        ])
        setenv("JARVIS_MAILSPRING_DB", ms, 1)
        let provider = Settings.shared.emailProvider
        Settings.shared.emailProvider = "mailspring"
        await check("email_list", [:], has: ["From Anita Rao: Invoice 2231 (unread)", "[id ms1]"], lacks: ["Weekly digest"])
        await check("email_list", ["query": "digest", "unread": false], has: ["Weekly digest"])
        await check("email_read", ["id": "ms1"], has: ["Please find invoice 2231 attached", "Anita Rao"], lacks: ["<p>"])

        // Gmail, against the stand-in server
        setenv("JARVIS_GMAIL_CLIENT_ID", "cid", 1); setenv("JARVIS_GMAIL_CLIENT_SECRET", "secret", 1); setenv("JARVIS_GMAIL_REFRESH", "r1", 1)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockGmail.self]
        Gmail.shared.session = URLSession(configuration: cfg)
        Gmail.shared.base = "https://gmail.test/gmail/v1/users/me"
        Gmail.shared.tokenURL = "https://gmail.test/token"
        Settings.shared.emailProvider = "gmail"
        await check("email_list", [:], has: ["From Priya Sharma: Dinner on Friday (unread)", "[id m1]"])
        await check("email_read", ["id": "m1"], has: ["Shall we say 20:00 at the usual place?"])
        await check("email_send", ["to": "ravi@example.com", "subject": "Hello", "body": "Testing JARVIS."], has: ["Sent to ravi@example.com"])
        await check("email_reply", ["id": "m1", "body": "Friday works."], has: ["Replied to Priya Sharma"])
        let reqs = MockGmail.log()
        if !reqs.contains(where: { $0.url.contains("/token") && String(decoding: $0.body, as: UTF8.self).contains("grant_type=refresh_token") }) { problems.append("no token refresh") }
        if !reqs.contains(where: { $0.url.contains("q=in%3Ainbox%20is%3Aunread") }) { problems.append("unread inbox query: \(reqs.map(\.url))") }
        if !reqs.contains(where: { $0.url.hasSuffix("/messages/m1/modify") }) { problems.append("didn't mark the email read") }
        let sends = reqs.filter { $0.url.hasSuffix("/messages/send") }.compactMap { JSON.parse($0.body) }
        let mails = sends.compactMap { $0["raw"]?.string.flatMap(Mail.fromBase64url).map { String(decoding: $0, as: UTF8.self) } }
        if !(mails.first?.contains("To: ravi@example.com") ?? false) { problems.append("sent email: \(mails.first?.prefix(120) ?? "none")") }
        if !(sends.last?["threadId"]?.string == "t1" && (mails.last?.contains("In-Reply-To: <dinner@mail>") ?? false) && (mails.last?.contains("Subject: Re: Dinner on Friday") ?? false)) {
            problems.append("reply not threaded: \(mails.last?.prefix(300) ?? "none")")
        }
        Settings.shared.emailProvider = provider
        for k in ["JARVIS_MESSAGES_DB", "JARVIS_WHATSAPP_DB", "JARVIS_MAILSPRING_DB", "JARVIS_GMAIL_CLIENT_ID", "JARVIS_GMAIL_CLIENT_SECRET", "JARVIS_GMAIL_REFRESH"] { unsetenv(k) }
        record("messaging", problems.isEmpty ? .pass : .fail,
               problems.isEmpty ? "iMessage (unread, by number, groups), WhatsApp (unread, groups, by number), Mailspring (list, search, read), Gmail (list, read, send, threaded reply)" : problems.joined(separator: " | "))
    }
}

/// A stand-in for Google's servers in the self-test.
final class MockGmail: URLProtocol {
    struct Request { let method: String; let url: String; let body: Data }
    nonisolated(unsafe) private static var requests: [Request] = []
    private static let lock = NSLock()
    static func log() -> [Request] { lock.lock(); defer { lock.unlock() }; return requests }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "gmail.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!.absoluteString
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(contentsOf: buf[0..<n]) }
            stream.close()
        }
        MockGmail.lock.lock(); MockGmail.requests.append(Request(method: request.httpMethod ?? "GET", url: url, body: body)); MockGmail.lock.unlock()
        let full = Mail.base64url(Data("Hi,\nShall we say 20:00 at the usual place?\nPriya".utf8))
        let json: String
        if url.hasSuffix("/token") { json = #"{"access_token":"A1","expires_in":3600,"token_type":"Bearer"}"# }
        else if url.hasSuffix("/messages/send") { json = #"{"id":"sent1","threadId":"t1","labelIds":["SENT"]}"# }
        else if url.hasSuffix("/modify") { json = #"{"id":"m1"}"# }
        else if url.contains("/messages/m1?format=full") {
            json = #"{"id":"m1","threadId":"t1","labelIds":["UNREAD","INBOX"],"snippet":"Shall we say 20:00","payload":{"mimeType":"text/plain","headers":[{"name":"From","value":"Priya Sharma <priya@example.com>"},{"name":"Subject","value":"Dinner on Friday"}],"body":{"data":"\#(full)"}}}"#
        } else if url.contains("/messages/m1?") {
            json = #"{"id":"m1","threadId":"t1","labelIds":["UNREAD","INBOX"],"snippet":"Shall we say 20:00","payload":{"headers":[{"name":"From","value":"Priya Sharma <priya@example.com>"},{"name":"Subject","value":"Dinner on Friday"},{"name":"Message-ID","value":"<dinner@mail>"}]}}"#
        } else if url.contains("/messages?") { json = #"{"messages":[{"id":"m1","threadId":"t1"}],"resultSizeEstimate":1}"# }
        else { json = "{}" }
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
