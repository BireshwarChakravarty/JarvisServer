import AppKit
import Foundation

// One program, three jobs:
//   JARVIS              the menu-bar app
//   JARVIS mcp          the tool bridge Claude Code launches (stdin/stdout)
//   JARVIS --selftest   checks every layer and reports (used on GitHub's Macs before each release)
let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "mcp" { MCPShim.run() }
if arguments.contains("--selftest") { SelfTest.main(arguments) }
if arguments.contains("--version") { print(AppInfo.version); exit(0) }

final class AppDelegate: NSObject, NSApplicationDelegate {
    let conductor = Conductor()
    var menuBar: MenuBar?
    var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        // only one JARVIS at a time: they'd share the microphone and the tool bridge
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            Log.warn("app", "JARVIS is already running; this copy is closing")
            NSApp.terminate(nil)
            return
        }
        Log.info("app", "JARVIS \(AppInfo.version) (\(AppInfo.build)) starting on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        settings = SettingsWindow(conductor: conductor)
        menuBar = MenuBar(conductor: conductor) { [weak self] in self?.settings?.show() }
        conductor.onChange = { [weak self] in self?.menuBar?.refresh() }
        conductor.start()
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            settings?.show()
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        conductor.brain.stop()
        conductor.audio.stop()
        Log.info("app", "JARVIS closed")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
