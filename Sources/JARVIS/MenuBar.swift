import AppKit
import JarvisCore

/// JARVIS lives in the menu bar: an icon that shows what he's doing, and a menu.
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let conductor: Conductor
    private let hud: HUDModel
    private let windows: HUDWindows
    private let openSettings: () -> Void
    /// Runs the first-run setup again.
    var openSetup: (() -> Void)?

    init(conductor: Conductor, hud: HUDModel, windows: HUDWindows, openSettings: @escaping () -> Void) {
        self.conductor = conductor
        self.hud = hud
        self.windows = windows
        self.openSettings = openSettings
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    func refresh() {
        let symbol: String
        switch conductor.phase {
        case .idle: symbol = "waveform.circle"
        case .listening, .confirming: symbol = "ear.fill"
        case .thinking: symbol = "ellipsis.circle.fill"
        case .speaking, .live: symbol = "waveform.circle.fill"
        case .paused: symbol = "mic.slash.circle"
        case .unavailable: symbol = "exclamationmark.circle"
        case .starting: symbol = "circle.dotted"
        }
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "JARVIS: \(conductor.phase.rawValue)")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = "JARVIS — \(conductor.phase.rawValue)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: "JARVIS \(AppInfo.version)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let state = NSMenuItem(title: conductor.phase.rawValue, action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        if let p = conductor.problem { addNote(menu, "⚠︎ " + p) }
        if !conductor.lastHeard.isEmpty { addNote(menu, "You: " + conductor.lastHeard) }
        if !conductor.lastSaid.isEmpty { addNote(menu, "JARVIS: " + conductor.lastSaid) }
        menu.addItem(.separator())
        add(menu, "Talk to JARVIS" + (Settings.shared.hotkey ? "   ⌥Space" : ""), #selector(talk), "j")
        add(menu, "Type a Request…", #selector(type), "t")
        let listening = add(menu, "Listen for “Jarvis”", #selector(toggleListening), "")
        listening.state = Settings.shared.listening ? .on : .off

        let voiceMenu = NSMenu()
        let natural = NSMenuItem(title: "Natural voice (Gemini Live)", action: #selector(setNatural), keyEquivalent: "")
        natural.target = self
        natural.state = Settings.shared.voiceMode == "gemini" ? .on : .off
        if Settings.shared.geminiKey == nil { natural.title += " — add a key in Settings" }
        let local = NSMenuItem(title: "On-device voice", action: #selector(setLocal), keyEquivalent: "")
        local.target = self
        local.state = Settings.shared.voiceMode == "local" ? .on : .off
        voiceMenu.addItem(natural); voiceMenu.addItem(local)
        let voice = NSMenuItem(title: "Voice", action: nil, keyEquivalent: "")
        voice.submenu = voiceMenu
        menu.addItem(voice)

        menu.addItem(.separator())
        add(menu, windows.hudVisible ? "Hide HUD" : "Open HUD", #selector(toggleHUD), "d")
        let mini = add(menu, "Mini Panel", #selector(toggleMini), "")
        mini.state = windows.miniVisible ? .on : .off
        let themeMenu = NSMenu()
        for t in Theme.all {
            let i = NSMenuItem(title: t.name, action: #selector(pickTheme(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = t.id
            i.state = hud.theme.id == t.id ? .on : .off
            themeMenu.addItem(i)
        }
        let theme = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        theme.submenu = themeMenu
        menu.addItem(theme)
        add(menu, "History…", #selector(showHistory), "y")

        menu.addItem(.separator())
        add(menu, "Settings…", #selector(settings), ",")
        add(menu, "Set Up JARVIS…", #selector(setup), "")
        add(menu, "Show Log", #selector(showLog), "")
        menu.addItem(.separator())
        add(menu, "Quit JARVIS", #selector(quit), "q")
    }

    private func addNote(_ menu: NSMenu, _ text: String) {
        let t = text.count > 90 ? String(text.prefix(88)) + "…" : text
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.isEnabled = false
        i.toolTip = text
        menu.addItem(i)
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ sel: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        menu.addItem(i)
        return i
    }

    @objc private func talk() { conductor.talk() }
    @objc private func setup() { openSetup?() }
    @objc private func toggleHUD() { windows.toggleHUD() }
    @objc private func toggleMini() { windows.toggleMini() }
    @objc private func showHistory() { windows.showHistory() }
    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        hud.setTheme(Theme.named(id))
    }

    @objc private func type() {
        let alert = NSAlert()
        alert.messageText = "Ask JARVIS"
        alert.informativeText = "Type a request; he'll answer out loud."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "What's on my calendar tomorrow?"
        alert.accessoryView = field
        alert.addButton(withTitle: "Ask")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { conductor.typed(text) }
        }
    }

    @objc private func toggleListening() { conductor.setListening(!Settings.shared.listening) }
    @objc private func setNatural() {
        Settings.shared.voiceMode = "gemini"
        if Settings.shared.geminiKey == nil { openSettings() }
    }
    @objc private func setLocal() { Settings.shared.voiceMode = "local" }
    @objc private func settings() { openSettings() }
    @objc private func showLog() { NSWorkspace.shared.open(Log.file) }
    @objc private func quit() { NSApp.terminate(nil) }
}
