#if os(macOS)
import Foundation
import JarvisKit

/// The real-world checks, shared by first-run setup and "Check this Mac": one implementation,
/// tested the same way in both places.
@MainActor
enum Checks {
    /// His voice: downloads Kokoro if it isn't here yet (reporting progress), loads it, and has him
    /// say a line out loud in the chosen voice, so the user hears it working.
    static func voice(_ conductor: Conductor, speak line: String?, progress: @escaping @Sendable (Double) -> Void) async -> (ok: Bool, detail: String) {
        if !Kokoro.Model.installed {
            Log.info("check", "voice: downloading Kokoro")
            if let why = await Kokoro.Model.download(progress: progress) {
                Log.info("check", "voice: \(why)")
                return (false, why)
            }
        }
        await conductor.loadVoice()
        guard conductor.kokoro.ready else { return (false, "His voice downloaded, but couldn't be loaded on this Mac.") }
        guard let line else { return (true, "Ready.") }
        let pcm = await conductor.render(line)
        guard !pcm.isEmpty else { return (false, "His voice didn't produce any sound.") }
        conductor.audio.play(pcm)
        let seconds = Double(pcm.count) / Double(Speech.outputRate * 2)
        try? await Task.sleep(for: .seconds(seconds + 0.2))
        Log.info("check", "voice: spoke \(String(format: "%.1f", seconds)) s")
        return (true, "That's \(conductor.settings.voice). Choose another any time.")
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
