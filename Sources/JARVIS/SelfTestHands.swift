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
        appleScript("""
            tell application "TextEdit"
                activate
                make new document
            end tell
            """)
        await sleep(2.5)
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
            if screen.contains("replaced this line") { notes.append("read it back off the screen") }
            else { problems.append("screen reading didn't find the text: \(screen.prefix(200))") }
        } else {
            notes.append("screen reading not permitted here")
        }
        appleScript("""
            tell application "TextEdit"
                close every document saving no
                quit
            end tell
            """)
        record("hands", problems.isEmpty ? .pass : .fail, problems.isEmpty ? notes.joined(separator: "; ") : problems.joined(separator: " | "))
    }
}
