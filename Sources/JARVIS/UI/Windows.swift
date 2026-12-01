import AppKit
import Carbon.HIToolbox
import JarvisCore
import SwiftUI

/// The HUD's windows: the full HUD, the mini floating panel (which can pop up by itself when you
/// say "Jarvis"), alert banners, and the History window.
final class HUDWindows {
    let model: HUDModel
    let history: History
    private var hud: NSWindow?
    private var mini: NSPanel?
    private var banner: NSPanel?
    private var historyWindow: NSWindow?
    private var miniAutoShown = false
    private var hideWork: DispatchWorkItem?
    private var bannerWork: DispatchWorkItem?

    init(model: HUDModel, history: History) {
        self.model = model
        self.history = history
    }

    // MARK: full HUD

    var hudVisible: Bool { hud?.isVisible == true }

    func showHUD() {
        if hud == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "JARVIS"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentMinSize = NSSize(width: 980, height: 640)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: HUDView(model: model))
            w.setFrameAutosaveName("JARVIS HUD")
            if !w.setFrameUsingName("JARVIS HUD") { w.center() }
            hud = w
        }
        hud?.backgroundColor = NSColor(model.theme.background)
        NSApp.activate(ignoringOtherApps: true)
        hud?.makeKeyAndOrderFront(nil)
    }

    func toggleHUD() { hudVisible ? hud?.orderOut(nil) : showHUD() }

    // MARK: mini panel

    var miniVisible: Bool { mini?.isVisible == true }

    private func makeMini() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 88),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSHostingView(rootView: MiniView(model: model))
        p.setFrameAutosaveName("JARVIS Mini")
        if !p.setFrameUsingName("JARVIS Mini"), let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.maxX - 340, y: f.maxY - 108))
        }
        return p
    }

    func showMini(auto: Bool = false) {
        if mini == nil { mini = makeMini() }
        hideWork?.cancel()
        if !miniVisible { miniAutoShown = auto }
        mini?.orderFrontRegardless()
    }

    func hideMini() {
        mini?.orderOut(nil)
        miniAutoShown = false
    }

    func toggleMini() { miniVisible ? hideMini() : showMini() }

    /// Called whenever JARVIS's phase changes: pop up when spoken to, fade away afterwards.
    func phaseChanged(active: Bool) {
        guard Settings.shared.popUp else { return }
        if active {
            if !miniVisible && !hudVisible { showMini(auto: true) }
            hideWork?.cancel()
        } else if miniAutoShown {
            hideWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.miniAutoShown, !self.model.booting else { return }
                self.hideMini()
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        }
    }

    // MARK: banners

    func showBanner(title: String, message: String) {
        bannerWork?.cancel()
        banner?.orderOut(nil)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 74), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: BannerView(theme: model.theme, title: title, message: message))
        p.contentView = view
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - 220, y: f.maxY - 90))
        }
        let click = NSClickGestureRecognizer(target: self, action: #selector(dismissBanner))
        view.addGestureRecognizer(click)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 1 }
        banner = p
        let work = DispatchWorkItem { [weak self] in self?.dismissBanner() }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 9, execute: work)
    }

    @objc func dismissBanner() {
        guard let p = banner else { return }
        banner = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    // MARK: history

    func showHistory() {
        if historyWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "JARVIS History"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            historyWindow = w
        }
        historyWindow?.contentView = NSHostingView(rootView: HistoryView(history: history, hud: model))   // fresh each time: newest first
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: boot sequence

    /// A short start-up sequence on the mini panel, then a greeting.
    func boot(checks: [(String, () -> String)], greet: @escaping () -> Void) {
        guard Settings.shared.bootSequence else { greet(); return }
        model.bootLines = []
        model.booting = true
        showMini(auto: true)
        var delay = 0.35
        model.bootLines.append("J.A.R.V.I.S. \(AppInfo.version)")
        for (name, status) in checks {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.model.bootLines.append("\(name) … \(status())")
            }
            delay += 0.45
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.4) { [weak self] in
            guard let self else { return }
            self.model.booting = false
            greet()
            self.phaseChanged(active: false)
        }
    }
}

/// Global keyboard shortcuts: ⌥Space to talk, ⌥⌘Space for the command bar. Carbon hot keys need
/// no Accessibility permission.
final class Hotkey {
    /// The talk shortcut's action (kept for the existing caller).
    nonisolated(unsafe) static var handler: (() -> Void)? {
        get { handlers[1] }
        set { handlers[1] = newValue }
    }
    nonisolated(unsafe) static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var installed = false
    private var ref: EventHotKeyRef?
    let id: UInt32
    let label: String

    init(id: UInt32 = 1, label: String = "⌥Space") {
        self.id = id
        self.label = label
    }

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        if !Hotkey.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let which = hk.id
                DispatchQueue.main.async { Hotkey.handlers[which]?() }
                return noErr
            }, 1, &spec, nil, nil)
            Hotkey.installed = true
        }
        let hid = EventHotKeyID(signature: OSType(0x4A525653), id: id)       // 'JRVS'
        let status = RegisterEventHotKey(keyCode, modifiers, hid, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { Log.warn("app", "the \(label) shortcut couldn't be registered (\(status)); another app may use it") }
        else { Log.info("app", "shortcut \(label) ready") }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
