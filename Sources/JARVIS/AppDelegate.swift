#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private let renderer = CoreRenderer()
    private let settings = Settings()
    private lazy var conductor = Conductor(settings: settings)
    private lazy var check = MacCheck(conductor: conductor)
    private let screen = Screen()
    private let appearance = Appearance()
    private var island: Island?
    private var ink: Ink?
    private var islandTimer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        Fonts.register()
        mainMenu()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "JARVIS"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(appearance.theme.ink)
        w.contentMinSize = NSSize(width: 820, height: 560)
        w.isReleasedWhenClosed = false
        w.delegate = self
        if !settings.onboarded { screen.setup = makeSetup() }
        let host = NSHostingView(rootView: Root(screen: screen, renderer: renderer, conductor: conductor,
                                                openSettings: { [weak self] in self?.showSettings() })
                                            .environment(appearance))
        host.sizingOptions = []          // the window sets the size; the content never resizes the window
        w.contentView = host
        w.setFrameAutosaveName("JARVIS")
        if !w.setFrameUsingName("JARVIS") { w.center() }
        w.makeKeyAndOrderFront(nil)
        window = w
        followTheme()
        NSApp.activate()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--photos") {
            let folder = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "jarvis-photos")
            screen.setup = nil
            Task { await Photos.take(window: w, conductor: conductor, screen: screen, setup: makeSetup(), appearance: appearance, into: folder) }
            return
        }
        // first run: setup starts listening when it asks for the microphone
        if settings.onboarded { Task { await conductor.start() } }
        startIsland()
    }

    /// The island at the top of the screen, for when the window isn't in front.
    private func startIsland() {
        let i = Island(conductor: conductor, appearance: appearance)
        i.mainWindowInFront = { [weak self] in
            guard let w = self?.window else { return false }
            return NSApp.isActive && w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
        }
        i.openMain = { [weak self] in
            NSApp.activate()
            self?.window?.makeKeyAndOrderFront(nil)
        }
        island = i
        let ink = Ink(appearance: appearance)
        self.ink = ink
        conductor.hands.ink = { places, strong, seconds in ink.show(places, strong: strong, seconds: seconds) }
        islandTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.screen.setup == nil else { return }
                self.island?.update()
                self.claimEscape()
            }
        }
        let talk = HotKeys.shared.register(HotKeys.talk, keyCode: HotKeys.spaceKey, modifiers: HotKeys.control) { [weak self] in
            guard let self, self.screen.setup == nil else { return }
            self.conductor.summon()
        }
        Log.info("app", talk ? "⌃Space talks to him" : "⌃Space is taken by another app")
    }

    /// Esc is his only while there's something to stop: his voice, or a countdown.
    private func claimEscape() {
        let needed = conductor.phase == .speaking || conductor.hands.pending != nil
        if needed, !HotKeys.shared.isRegistered(HotKeys.stop) {
            HotKeys.shared.register(HotKeys.stop, keyCode: HotKeys.escapeKey, modifiers: 0) { [weak self] in
                guard let self else { return }
                if self.conductor.hands.pending != nil { self.conductor.hands.decide(false) } else { self.conductor.hush() }
            }
        } else if !needed, HotKeys.shared.isRegistered(HotKeys.stop) {
            HotKeys.shared.unregister(HotKeys.stop)
        }
    }

    /// The window's own background (seen while resizing) follows the theme.
    private func followTheme() {
        withObservationTracking { _ = appearance.theme } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.window?.backgroundColor = NSColor(self.appearance.theme.ink)
                self.followTheme()
            }
        }
    }

    private func makeSetup() -> SetupModel {
        let m = SetupModel(settings: settings, conductor: conductor)
        m.onFinish = { [weak self] in self?.screen.setup = nil }
        return m
    }

    func applicationWillTerminate(_ n: Notification) { conductor.stop() }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    /// Closing the window hides it; he keeps listening. Quit to stop him.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window { sender.orderOut(nil); return false }
        return true
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, conductor: conductor, check: check).environment(appearance)))
            w.title = "JARVIS Settings"
            w.styleMask = [.titled, .closable]
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func mainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu()
        app.addItem(withTitle: "About JARVIS", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let s = app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        s.target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide JARVIS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit JARVIS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        menu.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }
}

/// Which screen the window shows: first-run setup, or the room.
@MainActor
@Observable
final class Screen {
    var setup: SetupModel?
}

struct Root: View {
    var screen: Screen
    let renderer: CoreRenderer?
    let conductor: Conductor
    let openSettings: () -> Void

    var body: some View {
        Group {
            if let setup = screen.setup {
                SetupView(m: setup, renderer: renderer).transition(.opacity)
            } else {
                RoomView(renderer: renderer, conductor: conductor, openSettings: openSettings).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#endif
