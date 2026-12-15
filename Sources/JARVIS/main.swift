#if os(macOS)
import AppKit

let args = CommandLine.arguments
let app = NSApplication.shared

if let i = args.firstIndex(of: "--selftest") {
    let folder = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "jarvis-selftest")
    app.setActivationPolicy(.accessory)
    MainActor.assumeIsolated { SelfTest.run(into: folder) }
}

if let i = args.firstIndex(of: "--check-voice") {
    let folder = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "jarvis-voice")
    app.setActivationPolicy(.accessory)
    Task { @MainActor in await VoiceCheck.run(into: folder) }
    app.run()
}

if args.contains("--check-brain") {
    app.setActivationPolicy(.accessory)
    Task { @MainActor in await BrainCheck.run() }
    app.run()
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
#else
print("JARVIS runs on macOS.")
#endif
