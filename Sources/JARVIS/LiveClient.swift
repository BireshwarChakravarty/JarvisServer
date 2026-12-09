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

    var isOpen: Bool { task != nil }

    /// Opens a connection and sends the setup; `.ready` arrives when Gemini accepts it.
    func connect(key: String, setup: Live.Setup) {
        disconnect()
        // the build's end-to-end check points this at a stand-in server
        let override = ProcessInfo.processInfo.environment["JARVIS_LIVE_URL"].flatMap(URL.init(string:))
        guard let url = override ?? Live.url(key: key) else { onClosed?("The Gemini address is invalid."); return }
        closing = false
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
                        do { for e in try self.wire.events(from: text) { self.onEvent?(e) } }
                        catch { NSLog("JARVIS: unreadable Gemini message: \(text.prefix(200))") }
                    }
                    self.receive(t)
                case .failure(let error):
                    self.fail(Self.describe(error))
                }
            }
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
        Task { @MainActor in
            guard webSocketTask === self.task else { return }
            self.task = nil
            self.session = nil
            // a normal close (the connection's lifetime ended, or Gemini's goAway) isn't a problem
            let normal = code == .normalClosure || code == .goingAway
            self.onClosed?(normal ? nil : Self.closeReason(code.rawValue, why))
        }
    }

    static func closeReason(_ code: Int, _ why: String) -> String {
        let w = why.lowercased()
        if w.contains("api key") || w.contains("api_key") { return "Gemini didn't accept the key." }
        if w.contains("quota") || w.contains("rate") || w.contains("resource_exhausted") { return "Gemini's free allowance is used up for now." }
        if w.isEmpty { return "The voice disconnected (code \(code))." }
        return "The voice disconnected: \(why.prefix(120))"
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
