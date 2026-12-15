#if os(macOS)
import AppKit
import JarvisKit

/// `JARVIS --check-brain`: starts the installed Claude Code exactly as JARVIS does and sends one
/// request. Passes if Claude Code accepts the way it's started and answers in its streaming format,
/// even if the answer is "not signed in" (the build machine has no Claude plan). Fails if Claude Code
/// rejects the arguments, isn't found, or never answers.
@MainActor
enum BrainCheck {
    static func run() async -> Never {
        guard let path = Brain.claudePath() else {
            print("[FAIL] brain: Claude Code isn't installed"); exit(1)
        }
        print("Claude Code at \(path)")
        let brain = Brain { Character() }
        // his hands too: Claude Code must connect to them
        let hands = MacHands(timeZone: { .current }, city: { nil })
        let server = HandsServer { name, args in await hands.run(name, args) }
        server.start()
        let waited = Date()
        while server.port == nil, Date().timeIntervalSince(waited) < 10 { try? await Task.sleep(for: .milliseconds(50)) }
        print("hands \(server.port.map { "listening on port \($0)" } ?? "NOT listening")")
        brain.mcpConfig = { server.mcpConfig }
        var outcome: String?
        var ok = false
        brain.onEvent = { _, e in
            switch e {
            case .started(_, let model): print("started (model \(model ?? "default"))")
            case .done(let result, let fine):
                outcome = result
                let signedOut = result.lowercased().contains("log") || result.lowercased().contains("sign") || result.lowercased().contains("auth")
                ok = fine || signedOut
            default: break
            }
        }
        brain.onFailed = { _, why in outcome = why; ok = false }
        brain.submit(id: "check", request: "Reply with exactly the word: ready")
        let start = Date()
        while outcome == nil, Date().timeIntervalSince(start) < 120 { try? await Task.sleep(for: .milliseconds(200)) }
        brain.shutdown()
        if let status = brain.mcpStatus {
            let connected = status["jarvis"] == "connected"
            print("[\(connected ? "PASS" : "FAIL")] hands: Claude Code \(connected ? "connected to" : "didn't connect to") JARVIS's tools (\(status))")
            if !connected { ok = false }
        } else {
            print("[INFO] hands: Claude Code didn't report its tools before answering")
        }
        print("[\(ok ? "PASS" : "FAIL")] brain: Claude Code \(ok ? "accepted how JARVIS starts it and answered" : "didn't work"): \(outcome ?? "no answer in 2 minutes")")
        exit(ok ? 0 : 1)
    }
}
#endif
