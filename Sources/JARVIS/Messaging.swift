import AppKit
import ApplicationServices
import Foundation
import JarvisCore
import SQLite3

/// A small read-only SQLite reader for other apps' databases (Messages, WhatsApp, Mailspring).
/// Opened read-only through a URI so it reads alongside the app that owns it (WAL included).
final class ReadOnlyDB {
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init?(path: String) {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db); return nil
        }
        sqlite3_busy_timeout(db, 2000)
        // a failing first query means macOS refused access (the file exists but can't be read)
        guard (try? rows("SELECT name FROM sqlite_master LIMIT 1")) != nil else { sqlite3_close(db); db = nil; return nil }
    }

    deinit { sqlite3_close(db) }

    enum Value { case text(String), int(Int64) }

    /// Each row as column name → text (blobs and nulls become nil).
    func rows(_ sql: String, _ binds: [Value] = []) throws -> [[String: String]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw ToolKit.Problem(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        for (i, b) in binds.enumerated() {
            switch b {
            case .text(let s): sqlite3_bind_text(stmt, Int32(i + 1), s, -1, transient)
            case .int(let n): sqlite3_bind_int64(stmt, Int32(i + 1), n)
            }
        }
        var out: [[String: String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: String] = [:]
            for c in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, c))
                if let t = sqlite3_column_text(stmt, c) { row[name] = String(cString: t) }
            }
            out.append(row)
        }
        return out
    }

    func columns(_ table: String) -> Set<String> {
        Set(((try? rows("PRAGMA table_info(\(table))")) ?? []).compactMap { $0["name"] })
    }
}

/// Whether JARVIS may press keys in other apps (needed to send in WhatsApp).
enum Accessibility {
    static var trusted: Bool { AXIsProcessTrusted() }
    static func ask() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

// MARK: - WhatsApp

final class WhatsApp {
    static var databasePath: String {
        if let p = ProcessInfo.processInfo.environment["JARVIS_WHATSAPP_DB"], !p.isEmpty { return p }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite").path
    }

    static var installed: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") != nil
    }

    static let noAccess = "I can't read WhatsApp without Full Disk Access. Turn it on for JARVIS in System Settings › Privacy & Security › Full Disk Access."

    /// Recent incoming messages, newest first.
    func read(from who: String?, count: Int, unread: Bool, fragments: [String]) throws -> String {
        guard let db = ReadOnlyDB(path: WhatsApp.databasePath) else {
            throw ToolKit.Problem(FileManager.default.fileExists(atPath: WhatsApp.databasePath) || ProcessInfo.processInfo.environment["JARVIS_WHATSAPP_DB"] != nil
                                  ? WhatsApp.noAccess : "WhatsApp for Mac isn't set up on this Mac.")
        }
        var conditions = ["m.ZISFROMME = 0", "m.ZTEXT IS NOT NULL", "m.ZTEXT != ''", "c.ZSESSIONTYPE IN (0, 1)"]
        var binds: [ReadOnlyDB.Value] = []
        if unread { conditions.append("c.ZUNREADCOUNT > 0") }
        if let who, !who.isEmpty {
            var any = ["c.ZPARTNERNAME LIKE ?"]
            binds.append(.text("%\(who)%"))
            for f in fragments where f.allSatisfy(\.isNumber) {
                any.append("c.ZCONTACTJID LIKE ?"); binds.append(.text("%\(f)%"))
                any.append("m.ZFROMJID LIKE ?"); binds.append(.text("%\(f)%"))
            }
            conditions.append("(" + any.joined(separator: " OR ") + ")")
        }
        binds.append(.int(Int64(max(1, min(count, 20)))))
        let hasPush = db.columns("ZWAMESSAGE").contains("ZPUSHNAME")
        let rows = try db.rows("""
            SELECT m.ZTEXT AS text, m.ZMESSAGEDATE AS date, c.ZPARTNERNAME AS chat, c.ZSESSIONTYPE AS kind\(hasPush ? ", m.ZPUSHNAME AS push" : "")
            FROM ZWAMESSAGE m JOIN ZWACHATSESSION c ON c.Z_PK = m.ZCHATSESSION
            WHERE \(conditions.joined(separator: " AND ")) ORDER BY m.ZMESSAGEDATE DESC LIMIT ?
            """, binds)
        if rows.isEmpty { return "No \(unread ? "unread " : "")WhatsApp messages\(who.map { " from \($0)" } ?? "")." }
        return rows.map { r in
            let date = Date(timeIntervalSinceReferenceDate: Double(r["date"] ?? "0") ?? 0)
            let chat = r["chat"] ?? "someone"
            let who = r["kind"] == "1" ? "\(r["push"] ?? "someone") in \(chat)" : chat
            return "\(Clock.day(date)) \(Clock.time(date)) from \(who): \(r["text"] ?? "")"
        }.joined(separator: "\n")
    }

    /// Phone number in the form WhatsApp's link wants: digits with the country code.
    static func international(_ number: String, region: String) -> String {
        var d = number.filter(\.isNumber)
        if number.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return d }
        if d.hasPrefix("00") { return String(d.dropFirst(2)) }
        let codes = ["IN": "91", "GB": "44", "US": "1", "CA": "1", "AU": "61", "AE": "971", "SG": "65", "DE": "49", "FR": "33"]
        if d.hasPrefix("0") { d.removeFirst() }
        if let cc = codes[region], d.count <= 10 { return cc + d }
        return d
    }

    /// Sends a message to a person through the WhatsApp app: open the chat with the text, press
    /// Return, then check WhatsApp's own record that it went.
    func send(phone: String, name: String, text: String) async throws -> String {
        guard WhatsApp.installed else { throw ToolKit.Problem("WhatsApp for Mac isn't installed.") }
        let before = lastSentDate()
        var c = URLComponents()
        c.scheme = "whatsapp"; c.host = "send"
        c.queryItems = [URLQueryItem(name: "phone", value: phone), URLQueryItem(name: "text", value: text)]
        guard let url = c.url else { throw ToolKit.Problem("That number doesn't look right.") }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
        try? await Task.sleep(nanoseconds: 2_200_000_000)
        guard Accessibility.trusted else {
            return "The message to \(name) is ready in WhatsApp; press Return to send it. (To let me send by myself, allow JARVIS under System Settings › Privacy & Security › Accessibility.)"
        }
        let r = appleScript("""
            tell application "System Events" to tell process "WhatsApp"
                set frontmost to true
                delay 0.3
                key code 36
            end tell
            """)
        if !r.ok { throw ToolKit.Problem("I couldn't press send in WhatsApp: \(r.err.prefix(120))") }
        // WhatsApp records what it sent; look for it
        for _ in 0..<16 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let after = lastSentDate(), after > (before ?? 0) { return "Sent to \(name) on WhatsApp." }
        }
        if before == nil && lastSentDate() == nil { return "I've sent it to \(name) on WhatsApp (I couldn't double-check without Full Disk Access)." }
        throw ToolKit.Problem("I pressed send in WhatsApp but can't see the message go out; please check WhatsApp.")
    }

    private func lastSentDate() -> Double? {
        guard let db = ReadOnlyDB(path: WhatsApp.databasePath),
              let r = try? db.rows("SELECT MAX(ZMESSAGEDATE) AS d FROM ZWAMESSAGE WHERE ZISFROMME = 1").first else { return nil }
        return Double(r["d"] ?? "")
    }
}

// MARK: - Mailspring

final class Mailspring {
    static var databasePath: String {
        if let p = ProcessInfo.processInfo.environment["JARVIS_MAILSPRING_DB"], !p.isEmpty { return p }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mailspring/edgehill.db").path
    }

    static var installed: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mailspring.mailspring") != nil || FileManager.default.fileExists(atPath: "/Applications/Mailspring.app") }

    private func open() throws -> ReadOnlyDB {
        guard let db = ReadOnlyDB(path: Mailspring.databasePath) else {
            throw ToolKit.Problem(FileManager.default.fileExists(atPath: Mailspring.databasePath)
                                  ? "I can't read Mailspring's mail. Allow JARVIS under System Settings › Privacy & Security › Full Disk Access."
                                  : "Mailspring isn't set up on this Mac.")
        }
        return db
    }

    static func summary(_ row: [String: String]) -> Mail.Summary {
        let data = JSON.parse(row["data"] ?? "") ?? [:]
        let from = data["from"]?[0]
        let name = from?["name"]?.string ?? ""
        let email = from?["email"]?.string ?? ""
        let fromText = name.isEmpty ? email : "\(name) <\(email)>"
        let date = Date(timeIntervalSince1970: Double(row["date"] ?? "") ?? data["date"]?.double ?? 0)
        return Mail.Summary(id: row["id"] ?? "", threadId: row["threadId"] ?? "", from: fromText,
                            subject: row["subject"] ?? data["subject"]?.string ?? "(no subject)",
                            date: "\(Clock.day(date)) \(Clock.time(date))", snippet: data["snippet"]?.string ?? "",
                            unread: row["unread"] == "1", messageId: row["headerMessageId"] ?? "")
    }

    func list(query: String?, unread: Bool, count: Int) throws -> [Mail.Summary] {
        let db = try open()
        var conditions = ["draft = 0"]
        var binds: [ReadOnlyDB.Value] = []
        if unread { conditions.append("unread = 1") }
        if let q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
            let term = q.replacingOccurrences(of: "from:", with: "").trimmingCharacters(in: .whitespaces)
            conditions.append("(subject LIKE ? OR data LIKE ?)")
            binds += [.text("%\(term)%"), .text("%\(term)%")]
        }
        binds.append(.int(Int64(max(1, min(count, 20)))))
        return try db.rows("SELECT id, data, subject, date, unread, threadId, headerMessageId FROM Message WHERE \(conditions.joined(separator: " AND ")) ORDER BY date DESC LIMIT ?", binds)
            .map(Mailspring.summary)
    }

    func read(id: String) throws -> (Mail.Summary, String) {
        let db = try open()
        guard let row = try db.rows("SELECT id, data, subject, date, unread, threadId, headerMessageId FROM Message WHERE id = ?", [.text(id)]).first else {
            throw ToolKit.Problem("I couldn't find that email.")
        }
        let s = Mailspring.summary(row)
        let body = (try? db.rows("SELECT value FROM MessageBody WHERE id = ?", [.text(id)]).first?["value"]) ?? nil
        let text = body.map { $0.contains("<") ? Mail.stripHTML($0) : $0 } ?? s.snippet
        return (s, text)
    }

    /// Mailspring can't be told to send from outside: open a ready-to-send draft, and press
    /// Send for the user when JARVIS has Accessibility.
    func compose(to: String, subject: String, body: String) async throws -> String {
        var c = URLComponents()
        c.scheme = "mailto"; c.path = to
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        guard let url = c.url else { throw ToolKit.Problem("That address doesn't look right.") }
        let r = shell("/usr/bin/open", ["-a", "Mailspring", url.absoluteString])
        if r.status != 0 { throw ToolKit.Problem("Mailspring didn't open: \(r.err.prefix(120))") }
        guard Accessibility.trusted else {
            return "The email to \(to) is ready in Mailspring; press Send. (Allow JARVIS under Accessibility and I'll press it for you.)"
        }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let k = appleScript("""
            tell application "System Events" to tell process "Mailspring"
                set frontmost to true
                delay 0.3
                keystroke return using {command down}
            end tell
            """)
        guard k.ok else { return "The email is ready in Mailspring; press Send." }
        // Mailspring records what it sent: look for it rather than assume
        let since = Int64(Date().timeIntervalSince1970) - 120
        for _ in 0..<16 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let db = try? open(),
               let found = try? db.rows("SELECT id FROM Message WHERE draft = 0 AND subject = ? AND date >= ? LIMIT 1", [.text(subject), .int(since)]),
               !found.isEmpty {
                return "Sent to \(to) through Mailspring."
            }
        }
        return "I pressed Send in Mailspring but can't see it in the sent mail yet; please check Mailspring."
    }
}
