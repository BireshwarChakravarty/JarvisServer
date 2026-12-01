import AppKit
import Foundation
import JarvisCore

/// The 3.4 check: JARVIS uses TextEdit like a person — looks, types, presses keys, uses a menu —
/// then reads the screen to see the result.
extension SelfTest {
    static func hands() async {
        guard Accessibility.trusted else {
            record("hands", .warn, "Accessibility isn't granted to this test process, so other apps can't be controlled here")
            return
        }
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m8.json")), timers: Timers())
        kit.confirm = { _ in true }
        var problems: [String] = []
        var notes: [String] = []
        func run(_ name: String, _ args: JSON) async -> String {
            let (t, err) = await kit.run(name, args, caller: .local)
            if err { problems.append("\(name): \(t.prefix(160))") }
            return t
        }
        // open a blank document in TextEdit the way Finder would (no AppleScript, so no
        // "control TextEdit" consent dialog can appear and take the keyboard)
        let doc = tempDir().appendingPathComponent("hands-\(UUID().uuidString.prefix(6)).txt")
        try? Data().write(to: doc)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            _ = try? await NSWorkspace.shared.open([doc], withApplicationAt: editor, configuration: cfg)
        }
        await sleep(2.5)
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first?.activate()
        await sleep(0.5)
        let look = await run("ui_look", ["app": "TextEdit"])
        if !look.contains("textarea") { problems.append("didn't find TextEdit's text area: \(look.prefix(200))") }
        notes.append(look.split(separator: "\n").first.map(String.init) ?? "")
        notes.append("posting keys \(CGPreflightPostEventAccess() ? "allowed" : "not allowed")")
        _ = await run("ui_type", ["text": "Hello from JARVIS"])
        await sleep(0.6)
        // read it back the way JARVIS sees it: the text area's value through Accessibility
        let first = await run("ui_look", ["app": "TextEdit"])
        if !first.contains("Hello from JARVIS") { problems.append("typing: TextEdit shows \(first.prefix(300))") }
        _ = await run("ui_key", ["keys": "cmd+a"])
        _ = await run("ui_type", ["text": "JARVIS replaced this line"])
        await sleep(0.6)
        let second = await run("ui_look", ["app": "TextEdit"])
        if !second.contains("= \"JARVIS replaced this line\"") || second.contains("Hello from JARVIS") {
            problems.append("select all and replace: \(second.prefix(300))")
        }
        _ = await run("ui_menu", ["path": "Edit > Select All", "app": "TextEdit"])
        notes.append("typed, replaced and used a menu")
        if ScreenReader.allowed {
            let screen = await run("read_screen", [:])
            // OCR of small plain text can slip on a letter ("this" → "unis"); the words that matter must be there
            if screen.contains("JARVIS replaced") { notes.append("read it back off the screen") }
            else { problems.append("screen reading didn't find the text: \(screen.prefix(200))") }
        } else {
            notes.append("screen reading not permitted here")
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit") { app.forceTerminate() }
        try? FileManager.default.removeItem(at: doc)
        record("hands", problems.isEmpty ? .pass : .fail, problems.isEmpty ? notes.joined(separator: "; ") : problems.joined(separator: " | "))
    }
}
