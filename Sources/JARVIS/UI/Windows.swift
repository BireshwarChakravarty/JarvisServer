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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "JARVIS History"
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            historyWindow = w
        }
        historyWindow?.contentView = NSHostingView(rootView: HistoryView(history: history))   // fresh each time: newest first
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

/// A global keyboard shortcut (⌥Space by default) to talk to JARVIS. Carbon hot keys need no
/// Accessibility permission.
final class Hotkey {
    nonisolated(unsafe) static var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { Hotkey.handler?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x4A525653), id: 1)       // 'JRVS'
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { Log.warn("app", "the talk shortcut couldn't be registered (\(status)); another app may use ⌥Space") }
        else { Log.info("app", "talk shortcut ⌥Space ready") }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
