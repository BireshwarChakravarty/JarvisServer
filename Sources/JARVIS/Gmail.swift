import AppKit
import CryptoKit
import Foundation
import JarvisCore
import Network
import Security

/// Gmail through Google's API with the user's own Google Cloud "Desktop app" credentials.
/// Sign-in happens once in the browser; the refresh token lives in the Keychain.
final class Gmail {
    static let shared = Gmail()

    var base = ProcessInfo.processInfo.environment["JARVIS_GMAIL_BASE"] ?? "https://gmail.googleapis.com/gmail/v1/users/me"
    var tokenURL = ProcessInfo.processInfo.environment["JARVIS_GMAIL_TOKEN_URL"] ?? OAuth.googleToken
    var session = URLSession.shared
    private var access: String?
    private var accessExpires = Date.distantPast

    // MARK: stored credentials (Keychain)

    private static let service = "JARVIS Gmail"

    static func keychain(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func setKeychain(_ account: String, _ value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    var clientId: String { ProcessInfo.processInfo.environment["JARVIS_GMAIL_CLIENT_ID"] ?? Gmail.keychain("client-id") ?? "" }
    var clientSecret: String { ProcessInfo.processInfo.environment["JARVIS_GMAIL_CLIENT_SECRET"] ?? Gmail.keychain("client-secret") ?? "" }
    var refreshToken: String? { ProcessInfo.processInfo.environment["JARVIS_GMAIL_REFRESH"] ?? Gmail.keychain("refresh-token") }
    var signedIn: Bool { refreshToken != nil }

    func saveCredentials(id: String, secret: String) {
        Gmail.setKeychain("client-id", id.trimmingCharacters(in: .whitespacesAndNewlines))
        Gmail.setKeychain("client-secret", secret.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func signOut() {
        Gmail.setKeychain("refresh-token", nil)
        access = nil
    }

    // MARK: sign-in (loopback + PKCE)

    private var listener: NWListener?

    /// Opens Google's sign-in page; returns when the browser comes back (or fails).
    func signIn() async throws -> String {
        guard !clientId.isEmpty, !clientSecret.isEmpty else { throw ToolKit.Problem("Add the Gmail client ID and secret first.") }
        let verifier = Gmail.randomString(64)
        let challenge = Mail.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Gmail.randomString(24)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        listener = l
        defer { l.cancel(); listener = nil }

        let code: String = try await withCheckedThrowingContinuation { cont in
            var finished = false
            func finish(_ r: Result<String, Error>) {
                guard !finished else { return }
                finished = true
                cont.resume(with: r)
            }
            l.stateUpdateHandler = { st in
                if case .ready = st, let port = l.port?.rawValue {
                    let redirect = "http://127.0.0.1:\(port)"
                    UserDefaults.standard.set(redirect, forKey: "gmailRedirect")
                    let url = OAuth.authorizeURL(clientId: self.clientId, redirect: redirect, challenge: challenge, state: state)
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                } else if case .failed(let e) = st {
                    finish(.failure(e))
                }
            }
            l.newConnectionHandler = { conn in
                conn.start(queue: .global())
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let first = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                    let r = OAuth.codeFromRedirect(first)
                    let ok = r.code != nil && r.state == state
                    let page = ok ? "<h2>JARVIS is connected to Gmail.</h2><p>You can close this tab.</p>"
                                  : "<h2>Gmail sign-in didn't finish.</h2><p>\(r.error ?? "Please try again from JARVIS Settings.")</p>"
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<html><body style='font-family:-apple-system;background:#111;color:#eee;padding:40px'>\(page)</body></html>"
                    conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
                    if r.code == nil && r.error == nil && first.contains("favicon") { return }
                    if let c = r.code, r.state == state { finish(.success(c)) }
                    else { finish(.failure(ToolKit.Problem("Google said: \(r.error ?? "the sign-in didn't match")."))) }
                }
            }
            l.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 300) { finish(.failure(ToolKit.Problem("The Gmail sign-in timed out."))) }
        }
        let redirect = UserDefaults.standard.string(forKey: "gmailRedirect") ?? ""
        let data = try await post(tokenURL, OAuth.form([("client_id", clientId), ("client_secret", clientSecret), ("code", code),
                                                       ("code_verifier", verifier), ("grant_type", "authorization_code"), ("redirect_uri", redirect)]))
        guard let t = OAuth.tokens(data), let refresh = t.refresh else {
            throw ToolKit.Problem("Google didn't give JARVIS lasting access: \(String(decoding: data, as: UTF8.self).prefix(160))")
        }
        Gmail.setKeychain("refresh-token", refresh)
        access = t.access
        accessExpires = t.expires
        let profile = try? await get("\(base)/profile")
        return JSON.parse(profile ?? Data())?["emailAddress"]?.string ?? "Gmail"
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    // MARK: requests

    private func token() async throws -> String {
        if let a = access, Date() < accessExpires { return a }
        guard let refresh = refreshToken else { throw ToolKit.Problem("JARVIS isn't signed in to Gmail. Sign in under Settings › Messages.") }
        let data = try await post(tokenURL, OAuth.form([("client_id", clientId), ("client_secret", clientSecret),
                                                       ("refresh_token", refresh), ("grant_type", "refresh_token")]))
        guard let t = OAuth.tokens(data) else {
            if String(decoding: data, as: UTF8.self).contains("invalid_grant") {
                Gmail.setKeychain("refresh-token", nil)
                throw ToolKit.Problem("Gmail's sign-in has expired. Sign in again under Settings › Messages (and set your Google app to In production so it lasts).")
            }
            throw ToolKit.Problem("Gmail refused: \(String(decoding: data, as: UTF8.self).prefix(160))")
        }
        access = t.access
        accessExpires = t.expires
        return t.access
    }

    private func post(_ url: String, _ body: Data, json: Bool = false, auth: String? = nil) async throws -> Data {
        guard let u = URL(string: url) else { throw ToolKit.Problem("That isn't a message I can find.") }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(json ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let auth { req.setValue("Bearer \(auth)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400, auth != nil {
            throw ToolKit.Problem("Gmail answered \(h.statusCode): \(String(decoding: data, as: UTF8.self).prefix(160))")
        }
        return data
    }

    private func get(_ url: String) async throws -> Data {
        guard let u = URL(string: url) else { throw ToolKit.Problem("That isn't a message I can find.") }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw ToolKit.Problem("Gmail answered \(h.statusCode): \(String(decoding: data, as: UTF8.self).prefix(160))")
        }
        return data
    }

    private func query(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+:")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    // MARK: mail

    func list(query q: String?, unread: Bool, count: Int) async throws -> [Mail.Summary] {
        var search = (q?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? "in:inbox"
        if unread && !search.contains("is:unread") { search += " is:unread" }
        let ids = Mail.gmailIds(try await get("\(base)/messages?q=\(query(search))&maxResults=\(max(1, min(count, 20)))"))
        var out: [Mail.Summary] = []
        for id in ids {
            let d = try await get("\(base)/messages/\(id)?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date&metadataHeaders=Message-ID")
            if let s = Mail.gmailSummary(d) { out.append(s) }
        }
        return out
    }

    func read(id: String) async throws -> (Mail.Summary, String) {
        let d = try await get("\(base)/messages/\(id)?format=full")
        guard let s = Mail.gmailSummary(d) else { throw ToolKit.Problem("I couldn't find that email.") }
        if s.unread {
            _ = try? await post("\(base)/messages/\(id)/modify", JSON.make(["removeLabelIds": ["UNREAD"]]).data, json: true, auth: try await token())
        }
        return (s, Mail.gmailBody(d))
    }

    func send(to: String, subject: String, body: String, threadId: String? = nil, inReplyTo: String? = nil) async throws {
        let raw = Mail.base64url(Data(Mail.message(to: to, subject: subject, body: body, inReplyTo: inReplyTo).utf8))
        var payload: [String: JSON] = ["raw": .string(raw)]
        if let threadId, !threadId.isEmpty { payload["threadId"] = .string(threadId) }
        let d = try await post("\(base)/messages/send", JSON.object(payload).data, json: true, auth: try await token())
        guard JSON.parse(d)?["id"]?.string != nil else { throw ToolKit.Problem("Gmail didn't confirm the email was sent.") }
    }

    func reply(id: String, body: String) async throws -> String {
        let d = try await get("\(base)/messages/\(id)?format=metadata&metadataHeaders=From&metadataHeaders=Reply-To&metadataHeaders=Subject&metadataHeaders=Message-ID")
        guard let s = Mail.gmailSummary(d) else { throw ToolKit.Problem("I couldn't find that email.") }
        try await send(to: s.from, subject: Mail.replySubject(s.subject), body: body, threadId: s.threadId, inReplyTo: s.messageId)
        return "Replied to \(s.sender)."
    }
}
