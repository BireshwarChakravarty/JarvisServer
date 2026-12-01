import AppKit
import Carbon
import Foundation

// One program, three jobs:
//   JARVIS              the menu-bar app
//   JARVIS mcp          the tool bridge Claude Code launches (stdin/stdout)
//   JARVIS --selftest   checks every layer and reports (used on GitHub's Macs before each release)
// A closed pipe (a helper process that quit) must never take JARVIS down with it.
signal(SIGPIPE, SIG_IGN)
let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "mcp" { MCPShim.run() }
if arguments.contains("--selftest") { SelfTest.main(arguments) }
if arguments.contains("--version") { print(AppInfo.version); exit(0) }
if let i = arguments.firstIndex(of: "--render-icon"), i + 1 < arguments.count {
    exit(AppIcon.writeIconset(to: URL(fileURLWithPath: arguments[i + 1])) ? 0 : 1)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let conductor = Conductor()
    let hud = HUDModel()
    var windows: HUDWindows!
    var menuBar: MenuBar?
    var settings: SettingsWindow?
    let hotkey = Hotkey()
    let askKey = Hotkey(id: 2, label: "⌥⌘Space")
    var commandBar: CommandBar?
    var onboarding: Onboarding?
    private var wasActive = false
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
            if !others().isEmpty {
                Log.warn("app", "JARVIS is already running; this copy is closing")
                NSApp.terminate(nil)
                return
            }
        }
        Log.info("app", "JARVIS \(AppInfo.version) (\(AppInfo.build)) starting on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        windows = HUDWindows(model: hud, history: conductor.history)
        settings = SettingsWindow(conductor: conductor, hud: hud) { [weak self] in self?.applyLook() }
        menuBar = MenuBar(conductor: conductor, hud: hud, windows: windows) { [weak self] in self?.settings?.show() }

        hud.levels = { [weak conductor] in (conductor?.audio.micLevel ?? 0, conductor?.audio.outLevel ?? 0) }
        hud.weatherSource = { [weak conductor] in await conductor?.tools.weatherCompact() }
        hud.timerSource = { [weak conductor] in
            (conductor?.timers.items ?? []).map { HUDModel.TimerLine(id: $0.id, label: $0.label, fireAt: $0.fireAt, isAlarm: $0.isAlarm) }
        }
        conductor.onChange = { [weak self] in self?.sync() }
        conductor.onAlert = { [weak self] title, message in self?.windows.showBanner(title: title, message: message) }
        Hotkey.handler = { [weak self] in self?.conductor.hotkey() }
        let bar = CommandBar(conductor: conductor, hud: hud)
        commandBar = bar
        Hotkey.handlers[2] = { [weak bar] in bar?.toggle() }
        menuBar?.openCommandBar = { [weak bar] in bar?.show() }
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

        if CommandLine.arguments.contains("--show-hud") { windows.showHUD() }
        let setup = Onboarding(conductor: conductor, hud: hud)
        setup.onEnd = { [weak self] _, openHUD in
            guard let self, !self.terminating else { return }
            self.conductor.beginHearing()
            if openHUD { self.windows.showHUD() }
            self.bootOnce()
        }
        onboarding = setup
        menuBar?.openSetup = { [weak self] in self?.onboarding?.show() }
        settings?.openSetup = { [weak self] in self?.onboarding?.show() }
        if needsSetup { setup.show() } else { bootOnce() }
    }

    /// The start-up sequence and greeting, once per launch (after the first-run setup, if any).
    func bootOnce() {
        guard !booted else { return }
        booted = true
        let c = conductor
        windows.boot(checks: [
            ("Audio", { c.audio.running ? (c.audio.echoCancelling ? "online, echo cancellation on" : "online") : "waiting for the microphone" }),
            ("Hearing", { c.hearingReady ? "online" : "starting" }),
            ("Brain", {
                switch c.brain.status {
                case .ready: return "Claude Code ready"
                case .notInstalled: return "Claude Code not installed"
                case .signedOut: return "Claude Code needs signing in"
                case .failed: return "Claude Code didn't start"
                case .starting: return "starting"
                }
            }),
            ("Voice", { c.voiceName }),
        ], greet: { [weak c] in c?.greet() })
    }

    /// Theme, shortcut and other look settings, applied now.
    func applyLook() {
        hud.theme = Theme.named(Settings.shared.theme)
        if Settings.shared.hotkey {
            hotkey.register()
            askKey.register(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | cmdKey))
        } else { hotkey.unregister(); askKey.unregister() }
    }

    /// The conductor changed: refresh the menu bar and the HUD.
    func sync() {
        menuBar?.refresh()
        let c = conductor
        hud.state = c.phase == .live ? (c.liveState == "speaking" ? "Speaking" : (c.liveState == "thinking" ? "Thinking" : "In conversation")) : c.phase.rawValue
        hud.heard = c.lastHeard
        hud.said = c.lastSaid
        hud.problem = c.problem
        switch c.phase {
        case .idle, .starting: hud.phase = .idle
        case .listening, .confirming: hud.phase = .listening
        case .thinking: hud.phase = .thinking
        case .speaking: hud.phase = .speaking
        case .live: hud.phase = c.liveState == "speaking" ? .speaking : (c.liveState == "thinking" ? .thinking : .listening)
        case .paused: hud.phase = .off
        case .unavailable: hud.phase = .problem
        }
        let active = c.isActive
        if active != wasActive { wasActive = active; windows.phaseChanged(active: active) }
    }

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
app.setActivationPolicy(.accessory)
app.run()
