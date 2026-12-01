import AppKit
import JarvisCore
import ScreenCaptureKit
import SwiftUI

/// `JARVIS --showcase <folder>`: opens JARVIS's real windows (every light, every state, each settings
/// page, each setup step and the island) and photographs each one as macOS draws it, native controls
/// and glass included. GitHub's Mac runs this for every build so the look is reviewed at real size.
enum Showcase {
    static func main(_ args: [String]) -> Never {
        guard let i = args.firstIndex(of: "--showcase"), i + 1 < args.count else { print("usage: JARVIS --showcase <folder>"); exit(2) }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            let n = await run(dir)
            print("showcase: \(n) screenshots in \(dir.path)")
            exit(n > 0 ? 0 : 1)
        }
        app.run()
        exit(0)
    }

    @MainActor
    static func run(_ dir: URL) async -> Int {
        var count = 0
        func shot(_ w: NSWindow, _ name: String) async {
            w.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(nanoseconds: 900_000_000)
            if await capture(w, to: dir.appendingPathComponent(name + ".png")) { count += 1 } else { print("showcase: couldn't capture \(name)") }
        }
        let history = History(url: FileManager.default.temporaryDirectory.appendingPathComponent("showcase-history.jsonl"))
        history.add(.init(time: Date().addingTimeInterval(-7200), you: "What's on my calendar tomorrow?", jarvis: "Two meetings, sir: the design review at 10:00 and lunch with Ravi at 13:00.", via: "voice"))
        history.add(.init(time: Date().addingTimeInterval(-600), you: "Set a timer for 12 minutes", jarvis: "Twelve minutes. I'll tell you when.", via: "typed"))

        // the window, in every light and state
        for theme in Theme.all {
            for (phase, tag) in [(CorePhase.idle, "idle"), (.listening, "listening"), (.thinking, "thinking"), (.speaking, "speaking")] {
                if theme.id != "arc" && (phase == .listening || phase == .thinking) { continue }
                let mw = MainWindow(hud: HUDModel.sample(theme: theme, phase: phase), history: history)
                mw.show()
                if let w = mw.nsWindow { await shot(w, "real-main-\(theme.id)-\(tag)") }
                mw.hide()
            }
        }
        // a question waiting for an answer, and history open
        do {
            let hud = HUDModel.sample(theme: .arc, phase: .listening)
            hud.question = "Shall I send “On my way” to Priya on WhatsApp?"
            let mw = MainWindow(hud: hud, history: history)
            mw.show()
            if let w = mw.nsWindow { await shot(w, "real-main-question") }
            mw.ui.historyOpen = true
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let w = mw.nsWindow { await shot(w, "real-main-history") }
            mw.hide()
        }
        // the first-run setup, over the window
        for step in OnboardingModel.Step.allCases {
            let mw = MainWindow(hud: HUDModel.sample(theme: .arc, phase: .idle), history: history)
            let m = OnboardingModel.sample(step, theme: .arc)
            mw.setup = m
            mw.show()
            if let w = mw.nsWindow { await shot(w, "real-setup-\(step.rawValue + 1)-\(step.name.lowercased().replacingOccurrences(of: " ", with: "-"))") }
            mw.hide()
        }
        // settings, every page
        let settings = SettingsWindow(conductor: Conductor(), hud: HUDModel.sample(theme: .arc, phase: .idle), onLook: {})
        for pane in SettingsModel.Pane.allCases {
            settings.show(pane)
            try? await Task.sleep(nanoseconds: 300_000_000)
            if let w = settings.nsWindow { await shot(w, "real-settings-\(pane.rawValue)") } else { print("showcase: no settings window for \(pane.rawValue)") }
        }
        // the island
        let hud = HUDModel.sample(theme: .arc, phase: .speaking)
        let island = Island(hud: hud)
        island.notify("Timer", "Your pasta, sir. Twelve minutes, as requested.")
        try? await Task.sleep(nanoseconds: 400_000_000)
        if let p = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }) { await shot(p, "real-island") }
        return count
    }

    /// Photographs one window with ScreenCaptureKit.
    @MainActor
    static func capture(_ w: NSWindow, to url: URL) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let sc = content.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { return false }
            let cfg = SCStreamConfiguration()
            let scale = w.backingScaleFactor
            cfg.width = Int(sc.frame.width * scale); cfg.height = Int(sc.frame.height * scale)
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            let img = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sc), configuration: cfg)
            guard let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return false }
            try png.write(to: url)
            return true
        } catch {
            print("showcase: \(error.localizedDescription)")
            return false
        }
    }
}
