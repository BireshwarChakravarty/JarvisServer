import Foundation

/// Email, independent of where it comes from: building messages to send (RFC 5322 / MIME) and
/// reading what Gmail's API returns. The Mac app does the networking and the sign-in.
public enum Mail {
    public struct Summary: Equatable, Sendable {
        public let id: String
        public let threadId: String
        public let from: String
        public let subject: String
        public let date: String
        public let snippet: String
        public let unread: Bool
        public let messageId: String      // the Message-ID header, for replies

        public init(id: String, threadId: String, from: String, subject: String, date: String, snippet: String, unread: Bool, messageId: String) {
            self.id = id; self.threadId = threadId; self.from = from; self.subject = subject
            self.date = date; self.snippet = snippet; self.unread = unread; self.messageId = messageId
        }

        /// "Priya Sharma" from "Priya Sharma <priya@example.com>".
        public var sender: String { Mail.displayName(from) }
    }

    /// "priya@example.com" from "Priya Sharma <priya@example.com>" (or the text itself).
    public static func address(_ from: String) -> String {
        let f = from.trimmingCharacters(in: .whitespaces)
        if let lt = f.firstIndex(of: "<") { return String(f[f.index(after: lt)...].prefix { $0 != ">" }) }
        return f
    }

    public static func displayName(_ from: String) -> String {
        let f = from.trimmingCharacters(in: .whitespaces)
        if let lt = f.firstIndex(of: "<") {
            let name = f[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !name.isEmpty { return name }
            return String(f[f.index(after: lt)...].prefix { $0 != ">" })
        }
        return f
    }

    /// One header in a form any mail server accepts: plain ASCII stays, anything else is
    /// encoded as a UTF-8 "encoded word".
    public static func header(_ value: String) -> String {
        if value.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 32 }) { return value }
        return "=?UTF-8?B?" + Data(value.utf8).base64EncodedString() + "?="
    }

    /// A complete plain-text email, ready to send. For a reply, pass the original's Message-ID.
    public static func message(to: String, subject: String, body: String, from: String? = nil,
                               inReplyTo: String? = nil, date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        var lines: [String] = []
        if let from { lines.append("From: \(header(from))") }
        lines.append("To: \(header(to))")
        lines.append("Subject: \(header(subject))")
        lines.append("Date: \(f.string(from: date))")
        if let r = inReplyTo, !r.isEmpty {
            lines.append("In-Reply-To: \(r)")
            lines.append("References: \(r)")
        }
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: text/plain; charset=UTF-8")
        lines.append("Content-Transfer-Encoding: base64")
        let encoded = Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + encoded + "\r\n"
    }

    /// URL-safe base64 without padding (what Gmail's "raw" field wants).
    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// "Re: " added once.
    public static func replySubject(_ s: String) -> String {
        s.lowercased().hasPrefix("re:") ? s : "Re: " + s
    }

    // MARK: Gmail API shapes

    /// Message ids from users.messages.list.
    public static func gmailIds(_ data: Data) -> [String] {
        (JSON.parse(data)?["messages"]?.array ?? []).compactMap { $0["id"]?.string }
    }

    /// A message from users.messages.get (format=metadata).
    public static func gmailSummary(_ data: Data) -> Summary? {
        guard let j = JSON.parse(data), let id = j["id"]?.string else { return nil }
        var h: [String: String] = [:]
        for x in j["payload"]?["headers"]?.array ?? [] {
            if let n = x["name"]?.string?.lowercased(), let v = x["value"]?.string { h[n] = v }
        }
        let labels = (j["labelIds"]?.array ?? []).compactMap(\.string)
        return Summary(id: id, threadId: j["threadId"]?.string ?? "", from: h["from"] ?? "", subject: h["subject"] ?? "(no subject)",
                       date: h["date"] ?? "", snippet: decodeEntities(j["snippet"]?.string ?? ""), unread: labels.contains("UNREAD"),
                       messageId: h["message-id"] ?? "")
    }

    /// The plain-text body of a message from users.messages.get (format=full).
    public static func gmailBody(_ data: Data) -> String {
        guard let payload = JSON.parse(data)?["payload"] else { return "" }
        func find(_ part: JSON, _ type: String) -> String? {
            if part["mimeType"]?.string == type, let d = part["body"]?["data"]?.string, let raw = fromBase64url(d) {
                return String(decoding: raw, as: UTF8.self)
            }
            for p in part["parts"]?.array ?? [] { if let t = find(p, type) { return t } }
            return nil
        }
        if let text = find(payload, "text/plain") { return text }
        if let html = find(payload, "text/html") { return stripHTML(html) }
        return ""
    }

    public static func fromBase64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }

    public static func stripHTML(_ html: String) -> String {
        var t = html.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        t = decodeEntities(t).replacingOccurrences(of: "&nbsp;", with: " ")
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How a list of emails is read out: the brain or the voice turns it into speech.
    public static func describe(_ list: [Summary], unreadOnly: Bool) -> String {
        if list.isEmpty { return unreadOnly ? "No unread email." : "No email found." }
        return list.enumerated().map { i, m in
            "\(i + 1). From \(m.sender): \(m.subject)\(m.unread ? " (unread)" : "") — \(m.snippet.prefix(140)) [id \(m.id)]"
        }.joined(separator: "\n")
    }
}

/// OAuth 2.0 for a desktop app (Google): the URLs and the parts of the PKCE exchange that don't need
/// cryptography (the app supplies the SHA-256).
public enum OAuth {
    public static let googleAuth = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let googleToken = "https://oauth2.googleapis.com/token"
    public static let gmailScope = "https://www.googleapis.com/auth/gmail.modify"

    public static func authorizeURL(clientId: String, redirect: String, challenge: String, state: String, scope: String = gmailScope) -> URL {
        var c = URLComponents(string: googleAuth)!
        c.queryItems = [
            .init(name: "client_id", value: clientId), .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: scope),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"), .init(name: "state", value: state),
        ]
        return c.url!
    }

    /// The form body for the token endpoint.
    public static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    public struct Tokens: Equatable, Sendable {
        public let access: String
        public let refresh: String?
        public let expires: Date
    }

    public static func tokens(_ data: Data, now: Date = Date()) -> Tokens? {
        guard let j = JSON.parse(data), let a = j["access_token"]?.string else { return nil }
        return Tokens(access: a, refresh: j["refresh_token"]?.string, expires: now.addingTimeInterval(Double(j["expires_in"]?.int ?? 3600) - 60))
    }

    /// The `code` (and `state`) from the browser's redirect: "GET /?state=…&code=… HTTP/1.1".
    public static func codeFromRedirect(_ requestLine: String) -> (code: String?, state: String?, error: String?) {
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, let c = URLComponents(string: "http://127.0.0.1" + parts[1]) else { return (nil, nil, "bad request") }
        func v(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        return (v("code"), v("state"), v("error"))
    }
}
