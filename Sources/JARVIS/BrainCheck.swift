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
        print("[\(ok ? "PASS" : "FAIL")] brain: Claude Code \(ok ? "accepted how JARVIS starts it and answered" : "didn't work"): \(outcome ?? "no answer in 2 minutes")")
        exit(ok ? 0 : 1)
    }
}
#endif
