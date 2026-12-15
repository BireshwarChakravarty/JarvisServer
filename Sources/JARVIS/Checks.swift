#if os(macOS)
import Foundation
import JarvisKit

/// The real-world checks, shared by first-run setup and "Check this Mac": one implementation,
/// tested the same way in both places.
@MainActor
enum Checks {
    /// Connects to his voice with this key and, if asked, has him say hello out loud, so the user
    /// hears the real voice working. If Gemini refuses the setup, finds which optional part it
    /// refuses, saves a setup without it, and says so. Returns whether it worked and what happened.
    static func voice(key: String, settings: Settings, greet: Bool, play: @escaping (Data) -> Void) async -> (ok: Bool, detail: String) {
        var (client, refusal) = await connect(key: key, settings: settings, options: settings.voiceOptions, play: play)
        var note = ""
        if client == nil {
            let why = refusal ?? "No answer from Gemini."
            Log.info("check", "voice: full setup refused: \(why)")
            if isAboutKeyOrAllowance(why) { return (false, why) }
            // which part does Gemini refuse? Start from the bare minimum and add one part at a time.
            let (bare, bareWhy) = await connect(key: key, settings: settings, options: [], play: play)
            guard let bare else { return (false, bareWhy ?? why) }
            bare.disconnect()
            var accepted: Set<Live.Option> = []
            var refused: [(Live.Option, String)] = []
            for o in Live.Option.allCases {
                if o == .nonBlocking, !accepted.contains(.functions) { continue }
                let trial: Set<Live.Option> = o == .nonBlocking ? [.functions, .nonBlocking] : [o]
                let (c, w) = await connect(key: key, settings: settings, options: trial, play: play)
                if let c { c.disconnect(); accepted.insert(o) } else { refused.append((o, w ?? "refused")) }
            }
            Log.info("check", "voice: Gemini accepts \(accepted.map(\.rawValue).sorted()), refuses \(refused.map { "\($0.0.rawValue) (\($0.1))" })")
            settings.voiceOptions = accepted
            note = refused.isEmpty ? "" : " Gemini didn't accept " + refused.map { "\($0.0.label) (\($0.1))" }.joined(separator: "; ")
                + ", so he works without " + (refused.count == 1 ? "it." : "them.")
            (client, refusal) = await connect(key: key, settings: settings, options: accepted, play: play)
            guard client != nil else { return (false, refusal ?? why) }
        }
        guard let client else { return (false, refusal ?? "No answer from Gemini.") }
        guard greet else { client.disconnect(); return (true, "Connected." + note) }
        let greeting = await sayHello(client)
        client.disconnect()
        return greeting ? (true, "Connected, and he said hello." + note)
                        : (false, "Connected, but he didn't speak." + note)
    }

    /// One attempt: connects with these parts of the setup and waits for Gemini to accept or refuse.
    private static func connect(key: String, settings: Settings, options: Set<Live.Option>,
                                play: @escaping (Data) -> Void) async -> (LiveClient?, String?) {
        let client = LiveClient()
        let state = Attempt()
        client.onEvent = { e in
            switch e {
            case .ready: state.ready = true
            case .audio(let pcm): state.spoke = true; play(pcm)
            case .turnComplete: state.done = true
            default: break
            }
        }
        client.onClosed = { state.closed = true; state.why = $0 }
        let instruction = settings.character.voice(now: Date())
            + "\n\nThis is the user's first time setting you up. When asked to say hello, greet them warmly in one short sentence, in character."
        client.connect(key: key, setup: Live.Setup(voice: settings.voice, languageCode: "en-GB", instruction: instruction,
                                                   tools: Conversation.voiceTools, options: options))
        let t = Date()
        while !state.ready, !state.closed, Date().timeIntervalSince(t) < 12 { try? await Task.sleep(for: .milliseconds(100)) }
        if state.ready { client.attempt = state; return (client, nil) }
        client.disconnect()
        return (nil, state.why ?? (state.closed ? "Gemini closed the connection." : "No answer from Gemini in 12 seconds."))
    }

    /// Asks him to say hello and waits for him to finish.
    private static func sayHello(_ client: LiveClient) async -> Bool {
        guard let state = client.attempt else { return false }
        client.send(VoiceCommand.text("Say hello."))
        let t = Date()
        while !state.done, !state.closed, Date().timeIntervalSince(t) < 15 { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        Log.info("check", "voice: connected, \(state.spoke ? "spoke" : "didn't speak")")
        return state.spoke
    }

    static func isAboutKeyOrAllowance(_ why: String) -> Bool {
        let l = why.lowercased()
        return l.contains("key") || l.contains("allowance")
    }

    /// What one connection attempt has seen so far.
    final class Attempt {
        var ready = false, closed = false, spoke = false, done = false
        var why: String?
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
