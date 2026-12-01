import AppKit
import Carbon
import Foundation

// One program, three jobs:
//   JARVIS              the app
//   JARVIS mcp          the tool bridge Claude Code launches (stdin/stdout)
//   JARVIS --selftest   checks every layer and reports (used on GitHub's Macs before each release)
// A closed pipe (a helper process that quit) must never take JARVIS down with it.
signal(SIGPIPE, SIG_IGN)
let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "mcp" { MCPShim.run() }
if arguments.contains("--selftest") { SelfTest.main(arguments) }
if arguments.contains("--version") { print(AppInfo.version); exit(0) }
if arguments.contains("--showcase") { Showcase.main(arguments) }
if let i = arguments.firstIndex(of: "--render-icon"), i + 1 < arguments.count {
    exit(AppIcon.writeIconset(to: URL(fileURLWithPath: arguments[i + 1])) ? 0 : 1)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let conductor = Conductor()
    let hud = HUDModel()
    var window: MainWindow!
    var island: Island!
    var menuBar: MenuBar?
    var settings: SettingsWindow?
    let hotkey = Hotkey()
    let askKey = Hotkey(id: 2, label: "⌥⌘Space")
    var onboarding: Onboarding?
    private var booted = false
    /// Set as JARVIS quits, so nothing starts up on the way out.
    private(set) var terminating = false

    func applicationDidFinishLaunching(_ note: Notification) {
        // only one JARVIS at a time: they'd share the microphone and the tool bridge. A copy that is
        // still quitting (macOS's "Quit & Reopen" after a permission) gets a few seconds to finish first.
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier {
            let others = { NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != me && !$0.isTerminated } }
            let deadline = Date().addingTimeInterval(10)
            while !others().isEmpty && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            if let other = others().first {
                Log.warn("app", "JARVIS is already running; this copy is closing")
                other.activate()
                NSApp.terminate(nil)
                return
            }
        }
        Log.info("app", "JARVIS \(AppInfo.version) (\(AppInfo.build)) starting on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        buildMenu()

        hud.levels = { [weak conductor] in (conductor?.audio.micLevel ?? 0, conductor?.audio.outLevel ?? 0) }
        hud.weatherSource = { [weak conductor] in await conductor?.tools.weatherCompact() }
        hud.timerSource = { [weak conductor] in
            (conductor?.timers.items ?? []).map { HUDModel.TimerLine(id: $0.id, label: $0.label, fireAt: $0.fireAt, isAlarm: $0.isAlarm) }
        }

        settings = SettingsWindow(conductor: conductor, hud: hud) { [weak self] in self?.applyLook() }
        island = Island(hud: hud)
        window = MainWindow(hud: hud, history: conductor.history)
        let setup = Onboarding(conductor: conductor, hud: hud)
        onboarding = setup
        window.setup = setup.model
        window.actions = MainActions(
            talk: { [weak self] in self?.conductor.talk() },
            stop: { [weak self] in self?.conductor.stopAll() },
            send: { [weak self] text in self?.conductor.typed(text) },
            answer: { [weak self] yes in self?.conductor.answerConfirm(yes) },
            settings: { [weak self] in self?.settings?.show() })
        setup.present = { [weak self] in self?.window.show() }
        setup.onEnd = { [weak self] _ in
            guard let self, !self.terminating else { return }
            self.conductor.beginHearing()
            self.bootOnce()
        }

        menuBar = MenuBar(conductor: conductor, hud: hud) { [weak self] in self?.settings?.show() }
        menuBar?.showWindow = { [weak self] in self?.window.show() }
        menuBar?.askInWindow = { [weak self] in self?.window.ask() }
        menuBar?.openSetup = { [weak self] in self?.onboarding?.show() }
        settings?.openSetup = { [weak self] in self?.onboarding?.show() }

        conductor.onChange = { [weak self] in self?.sync() }
        conductor.onAlert = { [weak self] title, message in
            guard let self else { return }
            if !self.window.visible { self.island.notify(title, message) }
        }
        Hotkey.handler = { [weak self] in self?.conductor.hotkey() }
        Hotkey.handlers[2] = { [weak self] in self?.window.ask() }
        applyLook()
        DocumentReader.FrontApp.shared.start()
        let needsSetup = !Settings.shared.onboarded
        conductor.start(hearing: !needsSetup)
        Camera.shared.onPresence = { [weak self] e in self?.conductor.presence(e) }
        Camera.shared.onGesture = { [weak self] g in self?.conductor.gesture(g) }
        if Settings.shared.camera { Camera.shared.start() }
        Companion.shared.answer = { [weak c = conductor] text in await c?.ask(text) ?? "JARVIS isn't ready." }
        Companion.shared.history = { [weak c = conductor] in c?.history.entries ?? [] }
        if Settings.shared.companion { try? Companion.shared.start() }
        sync()

        window.show()
        if needsSetup { setup.show() } else { bootOnce() }
    }

    /// The Dock icon, clicked: bring the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.show()
        return true
    }

    /// The greeting, once per launch (after the first-run setup, if any).
    func bootOnce() {
        guard !booted else { return }
        booted = true
        guard Settings.shared.bootSequence else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.conductor.greet() }
    }

    /// Theme and shortcut settings, applied now.
    func applyLook() {
        hud.theme = Theme.named(Settings.shared.theme)
        if Settings.shared.hotkey {
            hotkey.register()
            askKey.register(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | cmdKey))
        } else { hotkey.unregister(); askKey.unregister() }
    }

    /// The conductor changed: refresh the menu bar, the window and the island.
    func sync() {
        menuBar?.refresh()
        let c = conductor
        hud.state = c.phase == .live ? (c.liveState == "speaking" ? "Speaking" : (c.liveState == "thinking" ? "Thinking" : "In conversation")) : c.phase.rawValue
        if hud.heard != c.lastHeard { hud.heard = c.lastHeard }
        if hud.said != c.lastSaid { hud.said = c.lastSaid }
        if hud.problem != c.problem { hud.problem = c.problem }
        if hud.question != c.pendingQuestion { hud.question = c.pendingQuestion }
        let p: CorePhase
        switch c.phase {
        case .idle, .starting: p = .idle
        case .listening, .confirming: p = .listening
        case .thinking: p = .thinking
        case .speaking: p = .speaking
        case .live: p = c.liveState == "speaking" ? .speaking : (c.liveState == "thinking" ? .thinking : .listening)
        case .paused: p = .off
        case .unavailable: p = .problem
        }
        if hud.phase != p { hud.phase = p }
        // follow him in the island while the window is hidden
        if Settings.shared.popUp, !window.visible { island.follow(active: c.isActive) } else { island.follow(active: false) }
    }

    /// The app's own menu (the menu bar at the top of the screen while JARVIS's window is in front).
    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About JARVIS", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettingsMenu), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide JARVIS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit JARVIS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "JARVIS", action: #selector(showMainWindow), keyEquivalent: "j").target = self
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    @objc private func openSettingsMenu() { settings?.show() }
    @objc private func showMainWindow() { window?.show() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        onboarding?.quitting()
        return .terminateNow
    }

    func applicationWillTerminate(_ note: Notification) {
        terminating = true
        Companion.shared.stop()
        conductor.brain.stop()
        conductor.audio.stop()
        Log.info("app", "JARVIS closed")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
