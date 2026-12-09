#if os(macOS)
import Foundation
import JarvisKit

/// The real-world checks, shared by first-run setup and "Check this Mac": one implementation,
/// tested the same way in both places.
@MainActor
enum Checks {
    /// Connects to his voice with this key and, if asked, has him say hello out loud, so the user
    /// hears the real voice working. Returns whether it worked and what happened.
    static func voice(key: String, settings: Settings, greet: Bool, play: @escaping (Data) -> Void) async -> (ok: Bool, detail: String) {
        let client = LiveClient()
        var ready = false, closed = false, spoke = false, done = false
        var why: String?
        client.onEvent = { e in
            switch e {
            case .ready: ready = true
            case .audio(let pcm): spoke = true; play(pcm)
            case .turnComplete: done = true
            default: break
            }
        }
        client.onClosed = { closed = true; why = $0 }
        let instruction = settings.character.voice(now: Date())
            + "\n\nThis is the user's first time setting you up. When asked to say hello, greet them warmly in one short sentence, in character."
        client.connect(key: key, setup: Live.Setup(voice: settings.voice, languageCode: "en-GB", instruction: instruction,
                                                   tools: [Conversation.doTask]))
        var t = Date()
        while !ready, !closed, Date().timeIntervalSince(t) < 12 { try? await Task.sleep(for: .milliseconds(100)) }
        guard ready else {
            client.disconnect()
            Log.info("check", "voice: \(why ?? (closed ? "closed" : "no answer"))")
            return (false, why ?? (closed ? "Gemini closed the connection. Check the key." : "No answer from Gemini in 12 seconds."))
        }
        guard greet else { client.disconnect(); return (true, "Connected.") }
        client.send(VoiceCommand.text("Say hello."))
        t = Date()
        while !done, !closed, Date().timeIntervalSince(t) < 15 { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        client.disconnect()
        Log.info("check", "voice: connected, \(spoke ? "spoke" : "didn't speak")")
        return spoke ? (true, "Connected, and he said hello.") : (false, "Connected, but he didn't speak. Try another voice name in Settings.")
    }

    /// Asks Claude Code, as JARVIS runs it, for a one-word reply.
    static func brain(_ conductor: Conductor) async -> (ok: Bool, detail: String) {
        guard Brain.claudePath() != nil else {
            return (false, "Claude Code isn't installed. Install it from claude.com/claude-code, then check again.")
        }
        var answer: (String, Bool)?
        conductor.brainHook = { id, e in
            guard id == "check" else { return false }
            if case .done(let r, let ok) = e { answer = (r, ok) }
            return true
        }
        conductor.brainFailHook = { id, why in
            guard id == "check" else { return false }
            answer = (why, false)
            return true
        }
        defer { conductor.brainHook = nil; conductor.brainFailHook = nil }
        conductor.brain.submit(id: "check", request: "This is a connection check. Reply with exactly the word: ready")
        let t = Date()
        while answer == nil, Date().timeIntervalSince(t) < 90 { try? await Task.sleep(for: .milliseconds(200)) }
        guard let (r, ok) = answer else {
            conductor.brain.cancel(id: "check")
            return (false, "No answer from Claude Code in 90 seconds.")
        }
        Log.info("check", "brain: \(ok ? "ok" : "failed"): \(r.prefix(120))")
        if ok, r.lowercased().contains("ready") { return (true, "Claude Code answered, on your plan.") }
        let l = r.lowercased()
        if l.contains("log") || l.contains("sign") || l.contains("auth") {
            return (false, "Claude Code isn't signed in. Open Terminal, run claude, type /login, then check again.")
        }
        return (false, r.isEmpty ? "Claude Code answered with an error." : String(r.prefix(160)))
    }

    /// Waits for the ears to hear his name.
    static func name(_ conductor: Conductor, seconds: Double) async -> Bool {
        var caught = false
        let previous = conductor.earsHook
        conductor.earsHook = { text in if WakeWord().find(in: text) != nil { caught = true } }
        let t = Date()
        while !caught, Date().timeIntervalSince(t) < seconds { try? await Task.sleep(for: .milliseconds(100)) }
        conductor.earsHook = previous
        await conductor.ears.refresh()
        return caught
    }
}
#endif
