import AppKit
import JarvisCore

import SwiftUI

/// JARVIS lives in the menu bar: a small living core that shows what he's doing. A click opens his
/// panel; a right-click, the classic menu.
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let conductor: Conductor
    private let hud: HUDModel
    private let windows: HUDWindows
    private let openSettings: () -> Void
    /// Runs the first-run setup again.
    var openSetup: (() -> Void)?
    /// Opens the command bar.
    var openCommandBar: (() -> Void)?
    private let menu = NSMenu()
    private let popover = NSPopover()
    private var animation: Timer?
    private var frame = 0

    init(conductor: Conductor, hud: HUDModel, windows: HUDWindows, openSettings: @escaping () -> Void) {
        self.conductor = conductor
        self.hud = hud
        self.windows = windows
        self.openSettings = openSettings
        super.init()
        menu.delegate = self
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.animates = true
        refresh()
    }

    func refresh() {
        let active = [Conductor.Phase.listening, .confirming, .thinking, .speaking, .live].contains(conductor.phase)
        if active && animation == nil {
            animation = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in self?.drawIcon() }
        } else if !active {
            animation?.invalidate(); animation = nil
        }
        drawIcon()
        item.button?.toolTip = "JARVIS — \(conductor.phase.rawValue)"
    }

    /// The menu bar core, drawn by hand: a ring that listens, thinks and speaks.
    private func drawIcon() {
        frame += 1
        let phase = conductor.phase, f = Double(frame)
        let mic = Double(conductor.audio.micLevel), out = Double(conductor.audio.outLevel)
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let c = NSPoint(x: r.midX, y: r.midY)
            NSColor.black.setStroke(); NSColor.black.setFill()
            func ring(_ rad: CGFloat, _ w: CGFloat, alpha: CGFloat = 1) {
                let p = NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
                p.lineWidth = w
                NSColor.black.withAlphaComponent(alpha).setStroke(); p.stroke()
            }
            func dot(_ rad: CGFloat) { NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)).fill() }
            switch phase {
            case .idle, .starting:
                ring(7, 1.5); dot(2.2)
            case .listening, .confirming:
                ring(7, 1.5)
                dot(2.2 + CGFloat(min(1, mic * 2.5)) * 3.2 + CGFloat(sin(f * 0.35)) * 0.4)
            case .thinking:
                ring(7, 1.5, alpha: 0.35)
                let a = CGFloat(f * 22).truncatingRemainder(dividingBy: 360)
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: 7, startAngle: a, endAngle: a + 110)
                arc.lineWidth = 1.9; arc.lineCapStyle = .round; NSColor.black.setStroke(); arc.stroke()
                dot(1.8)
            case .speaking, .live:
                ring(7, 1.5, alpha: 0.4)
                for k in 0..<3 {
                    let h = 2.5 + CGFloat(min(1, out * 2 + 0.25)) * 7 * CGFloat(0.55 + 0.45 * sin(f * 0.6 + Double(k) * 1.9))
                    let x = c.x - 3.2 + CGFloat(k) * 3.2
                    NSBezierPath(roundedRect: NSRect(x: x - 0.9, y: c.y - h / 2, width: 1.8, height: h), xRadius: 0.9, yRadius: 0.9).fill()
                }
            case .paused:
                ring(7, 1.5, alpha: 0.5)
                let s = NSBezierPath(); s.move(to: NSPoint(x: c.x - 5, y: c.y - 5)); s.line(to: NSPoint(x: c.x + 5, y: c.y + 5))
                s.lineWidth = 1.5; s.stroke()
            case .unavailable:
                ring(7, 1.5)
                NSBezierPath(roundedRect: NSRect(x: c.x - 0.9, y: c.y - 0.5, width: 1.8, height: 4.5), xRadius: 0.9, yRadius: 0.9).fill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 1, y: c.y - 3.6, width: 2, height: 2)).fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "JARVIS: \(phase.rawValue)"
        item.button?.image = img
    }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        let actions = MenuPanel.Actions(
            talk: { [weak self] in self?.popover.performClose(nil); self?.conductor.talk() },
            ask: { [weak self] in self?.popover.performClose(nil); self?.openCommandBar?() },
            hud: { [weak self] in self?.popover.performClose(nil); self?.windows.toggleHUD() },
            mini: { [weak self] in self?.popover.performClose(nil); self?.windows.toggleMini() },
            history: { [weak self] in self?.popover.performClose(nil); self?.windows.showHistory() },
            settings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() },
            setup: { [weak self] in self?.popover.performClose(nil); self?.openSetup?() },
            listening: { [weak self] on in self?.conductor.setListening(on) },
            voice: { mode in Settings.shared.voiceMode = mode },
            theme: { [weak self] t in self?.hud.setTheme(t) },
            quit: { NSApp.terminate(nil) })
        popover.contentViewController = NSHostingController(rootView: MenuPanel(hud: hud, actions: actions))
        if let b = item.button { popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
        NSApp.activate(ignoringOtherApps: true)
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
        add(menu, "Ask… (command bar)", #selector(type), "t")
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

    @objc private func type() { openCommandBar?() }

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

/// The panel a click on the menu bar core opens: what he's doing, quick actions, and the essentials.
struct MenuPanel: View {
    struct Actions {
        var talk, ask, hud, mini, history, settings, setup: () -> Void
        var listening: (Bool) -> Void
        var voice: (String) -> Void
        var theme: (Theme) -> Void
        var quit: () -> Void
    }
    @ObservedObject var hud: HUDModel
    let actions: Actions
    @State var listening = Settings.shared.listening
    @State var voice = Settings.shared.voiceMode

    var body: some View {
        let t = hud.theme
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                CoreView(theme: t, phase: hud.phase, levels: hud.levels, still: hud.still).frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(HUDText.stateWord(hud.phase, hud.state)).font(.system(size: 14, weight: .semibold)).foregroundStyle(J.ink(t))
                    Text(caption).font(.system(size: 12)).foregroundStyle(J.mute(t)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            JDivider()
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tile(t, "waveform", "Talk", "⌥ Space", actions.talk)
                tile(t, "command", "Ask", "⌥⌘ Space", actions.ask)
                tile(t, "circle.hexagongrid", "HUD", nil, actions.hud)
                tile(t, "pip", "Mini panel", nil, actions.mini)
                tile(t, "clock.arrow.circlepath", "History", nil, actions.history)
                tile(t, "slider.horizontal.3", "Settings", "⌘ ,", actions.settings)
            }
            .padding(12)
            JDivider()
            VStack(spacing: 12) {
                HStack {
                    Text("Listen for “Jarvis”").font(.system(size: 12.5)).foregroundStyle(J.ink(t))
                    Spacer()
                    JToggle(theme: t, isOn: Binding(get: { listening }, set: { listening = $0; actions.listening($0) }))
                }
                HStack {
                    Text("Voice").font(.system(size: 12.5)).foregroundStyle(J.ink(t))
                    Spacer()
                    JSegment(theme: t, options: [("Natural", "gemini"), ("On-device", "local")], selection: Binding(get: { voice }, set: { voice = $0; actions.voice($0) }))
                }
                HStack {
                    Text("Theme").font(.system(size: 12.5)).foregroundStyle(J.ink(t))
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach(Theme.all) { th in
                            Button { actions.theme(th) } label: {
                                Circle().fill(LinearGradient(colors: [th.primary, th.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(th.id == t.id ? J.ink(t) : Color.clear, lineWidth: 1.5).padding(-3))
                            }
                            .buttonStyle(.plain)
                            .help(th.name)
                        }
                    }
                }
            }
            .padding(16)
            JDivider()
            HStack {
                JButton(theme: t, title: "Set up again", kind: .quiet, action: actions.setup)
                Spacer()
                JButton(theme: t, title: "Quit", kind: .quiet, action: actions.quit)
                Keycap(theme: t, keys: "⌘Q")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(width: 330)
        .background(ZStack { Backdrop(theme: t).equatable(); Color.black.opacity(0.45) })
        .preferredColorScheme(.dark)
    }

    private var caption: String {
        if let p = hud.problem { return p }
        if hud.phase == .speaking, !hud.said.isEmpty { return hud.said }
        if !hud.heard.isEmpty && hud.phase != .idle { return hud.heard }
        return Settings.shared.hotkey ? "Say “Jarvis”, or press ⌥Space." : "Say “Jarvis”."
    }

    private func tile(_ t: Theme, _ symbol: String, _ title: String, _ keys: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(J.cta(t)).frame(width: 18)
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(J.ink(t))
                Spacer(minLength: 2)
                if let keys { Text(keys).font(.system(size: 9.5, weight: .medium, design: .rounded)).foregroundStyle(J.mute(t)) }
            }
            .padding(.horizontal, 11).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(J.raise))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(J.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
