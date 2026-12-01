import AppKit
import JarvisCore

/// JARVIS in the menu bar: a small core that shows what he's doing, and a plain menu.
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let conductor: Conductor
    private let hud: HUDModel
    private let openSettings: () -> Void
    var showWindow: (() -> Void)?
    var askInWindow: (() -> Void)?
    var openSetup: (() -> Void)?
    private var lastPhase: Conductor.Phase?

    init(conductor: Conductor, hud: HUDModel, openSettings: @escaping () -> Void) {
        self.conductor = conductor
        self.hud = hud
        self.openSettings = openSettings
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    /// The icon follows his state (redrawn only when it changes).
    func refresh() {
        let phase = conductor.phase
        guard phase != lastPhase else { return }
        lastPhase = phase
        item.button?.image = MenuBar.icon(phase)
        item.button?.toolTip = "JARVIS: \(phase.rawValue)"
    }

    /// A ring with a heart: hollow while waiting, full while listening, three bars while speaking,
    /// an arc while thinking, struck through when not listening.
    static func icon(_ phase: Conductor.Phase) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let c = NSPoint(x: r.midX, y: r.midY)
            NSColor.black.set()
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
            ring.lineWidth = 1.5
            func dot(_ rad: CGFloat) { NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)).fill() }
            switch phase {
            case .idle, .starting:
                ring.stroke(); dot(2.2)
            case .listening, .confirming:
                ring.stroke(); dot(4.2)
            case .thinking:
                NSColor.black.withAlphaComponent(0.4).set(); ring.stroke()
                NSColor.black.set()
                let arc = NSBezierPath(); arc.appendArc(withCenter: c, radius: 7, startAngle: 40, endAngle: 170)
                arc.lineWidth = 1.9; arc.lineCapStyle = .round; arc.stroke(); dot(1.8)
            case .speaking, .live:
                NSColor.black.withAlphaComponent(0.45).set(); ring.stroke()
                NSColor.black.set()
                for (k, h) in [5.0, 8.0, 5.0].enumerated() {
                    let x = c.x - 3.2 + CGFloat(k) * 3.2
                    NSBezierPath(roundedRect: NSRect(x: x - 0.9, y: c.y - h / 2, width: 1.8, height: h), xRadius: 0.9, yRadius: 0.9).fill()
                }
            case .paused:
                NSColor.black.withAlphaComponent(0.5).set(); ring.stroke()
                NSColor.black.set()
                let s = NSBezierPath(); s.move(to: NSPoint(x: c.x - 5, y: c.y - 5)); s.line(to: NSPoint(x: c.x + 5, y: c.y + 5)); s.lineWidth = 1.5; s.stroke()
            case .unavailable:
                ring.stroke()
                NSBezierPath(roundedRect: NSRect(x: c.x - 0.9, y: c.y - 0.5, width: 1.8, height: 4.5), xRadius: 0.9, yRadius: 0.9).fill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 1, y: c.y - 3.6, width: 2, height: 2)).fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "JARVIS: \(phase.rawValue)"
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        note(menu, "JARVIS \(AppInfo.version)")
        note(menu, conductor.phase.rawValue)
        if let p = conductor.problem { note(menu, "⚠︎ " + p) }
        menu.addItem(.separator())
        add(menu, "Show JARVIS", #selector(show), "j")
        add(menu, "Talk to JARVIS" + (Settings.shared.hotkey ? "   ⌥Space" : ""), #selector(talk), "")
        add(menu, "Ask JARVIS…" + (Settings.shared.hotkey ? "   ⌥⌘Space" : ""), #selector(ask), "")
        let listening = add(menu, "Listen for “Jarvis”", #selector(toggleListening), "")
        listening.state = Settings.shared.listening ? .on : .off
        menu.addItem(.separator())

        let voiceMenu = NSMenu()
        let natural = NSMenuItem(title: Settings.shared.geminiKey == nil ? "Natural (add a key in Settings)" : "Natural", action: #selector(setNatural), keyEquivalent: "")
        natural.target = self
        natural.state = Settings.shared.voiceMode == "gemini" ? .on : .off
        let local = NSMenuItem(title: "On-device", action: #selector(setLocal), keyEquivalent: "")
        local.target = self
        local.state = Settings.shared.voiceMode == "local" ? .on : .off
        voiceMenu.addItem(natural); voiceMenu.addItem(local)
        let voice = NSMenuItem(title: "Voice", action: nil, keyEquivalent: "")
        voice.submenu = voiceMenu
        menu.addItem(voice)

        let themeMenu = NSMenu()
        for t in Theme.all {
            let i = NSMenuItem(title: t.name, action: #selector(pickTheme(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = t.id
            i.state = hud.theme.id == t.id ? .on : .off
            themeMenu.addItem(i)
        }
        let theme = NSMenuItem(title: "Light", action: nil, keyEquivalent: "")
        theme.submenu = themeMenu
        menu.addItem(theme)
        menu.addItem(.separator())
        add(menu, "Settings…", #selector(settings), ",")
        add(menu, "Set Up JARVIS…", #selector(setup), "")
        menu.addItem(.separator())
        add(menu, "Quit JARVIS", #selector(quit), "q")
    }

    private func note(_ menu: NSMenu, _ text: String) {
        let t = text.count > 80 ? String(text.prefix(78)) + "…" : text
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

    @objc private func show() { showWindow?() }
    @objc private func talk() { conductor.talk() }
    @objc private func ask() { askInWindow?() }
    @objc private func setup() { openSetup?() }
    @objc private func toggleListening() { conductor.setListening(!Settings.shared.listening) }
    @objc private func setNatural() {
        Settings.shared.voiceMode = "gemini"
        if Settings.shared.geminiKey == nil { openSettings() }
    }
    @objc private func setLocal() { Settings.shared.voiceMode = "local" }
    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        hud.setTheme(Theme.named(id))
    }
    @objc private func settings() { openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
