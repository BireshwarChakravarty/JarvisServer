#if os(macOS)
import Foundation
import JarvisKit

/// One WebSocket to his voice. Sends what the conversation decides, in the voice's own wire format
/// (Gemini Live today), and hands back every event.
@MainActor
final class LiveClient: NSObject, URLSessionWebSocketDelegate {
    /// The voice provider's wire format: the plugin point for other voices.
    let wire: any VoiceWire = GeminiWire()
    var onEvent: ((Live.Event) -> Void)?
    var onClosed: ((String?) -> Void)?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var closing = false
    /// The setup check's record of this connection.
    var attempt: Checks.Attempt?
    /// Gemini accepted the setup on this connection.
    private(set) var accepted = false

    var isOpen: Bool { task != nil }

    /// Opens a connection and sends the setup; `.ready` arrives when Gemini accepts it.
    func connect(key: String, setup: Live.Setup) {
        disconnect()
        // the build's end-to-end check points this at a stand-in server
        let override = ProcessInfo.processInfo.environment["JARVIS_LIVE_URL"].flatMap(URL.init(string:))
        guard let url = override ?? Live.url(key: key) else { onClosed?("The Gemini address is invalid."); return }
        closing = false
        accepted = false
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        let t = s.webSocketTask(with: url)
        t.maximumMessageSize = 16 * 1024 * 1024
        session = s
        task = t
        t.resume()
        do { send(try wire.setup(setup)) } catch { fail("Couldn't prepare the setup: \(error.localizedDescription)") }
        receive(t)
    }

    func send(_ c: VoiceCommand) {
        do { send(try wire.encode(c)) } catch { NSLog("JARVIS: couldn't encode \(c)") }
    }

    func sendAudio(_ pcm16: Data) {
        if let m = try? wire.audio(pcm16) { send(m) }
    }

    func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.fail(Self.describe(error)) }
        }
    }

    func disconnect() {
        guard let t = task else { return }
        closing = true
        task = nil
        t.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        session = nil
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, t === self.task else { return }
                switch result {
                case .success(let message):
                    let text: String?
                    switch message {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text {
                        do {
                            for e in try self.wire.events(from: text) {
                                if e == .ready { self.accepted = true }
                                self.onEvent?(e)
                            }
                        }
                        catch { NSLog("JARVIS: unreadable Gemini message: \(text.prefix(200))") }
                    }
                    self.receive(t)
                case .failure(let error):
                    await self.failed(t, error)
                }
            }
        }
    }

    /// The connection broke. Gemini's own reason (its close message, or an HTTP refusal) is far more
    /// useful than the socket error macOS reports, and can arrive a moment after it: wait for it.
    private func failed(_ t: URLSessionWebSocketTask, _ error: Error) async {
        try? await Task.sleep(for: .milliseconds(400))
        guard t === task else { return }
        let code = t.closeCode == .invalid ? nil : t.closeCode.rawValue
        let reason = t.closeReason.flatMap { String(data: $0, encoding: .utf8) }
        let http = (t.response as? HTTPURLResponse)?.statusCode
        let status = http == 101 ? nil : http
        Log.info("voice", "connection ended: close \(code.map(String.init) ?? "none"), reason \"\(reason ?? "")\", HTTP \(http.map(String.init) ?? "none"), \(accepted ? "after" : "before") setup was accepted; \((error as NSError).domain) \((error as NSError).code)")
        if code == nil, (reason ?? "").isEmpty, status == nil {
            fail(Self.describe(error))
        } else {
            fail(Live.explain(closeCode: code, reason: reason, httpStatus: status))
        }
    }

    private func fail(_ reason: String) {
        guard task != nil else { return }
        let wasClosing = closing
        disconnect()
        onClosed?(wasClosing ? nil : reason)
    }

    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                                didCloseWith code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let why = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let http = (webSocketTask.response as? HTTPURLResponse)?.statusCode
        Task { @MainActor in
            guard webSocketTask === self.task else { return }
            self.task = nil
            self.session = nil
            Log.info("voice", "closed by Gemini: code \(code.rawValue), reason \"\(why)\", \(self.accepted ? "after" : "before") setup was accepted")
            // a normal close after a conversation (the connection's lifetime ended, or Gemini's goAway)
            // isn't a problem; any close before Gemini accepted the setup is
            let normal = (code == .normalClosure || code == .goingAway) && self.accepted
            self.onClosed?(normal ? nil : Live.explain(closeCode: code.rawValue, reason: why, httpStatus: http == 101 ? nil : http))
        }
    }

    static func describe(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: return "No internet connection."
            case NSURLErrorTimedOut: return "Gemini didn't answer in time."
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Can't reach Gemini."
            default: break
            }
        }
        return e.localizedDescription
    }
}
#endif
