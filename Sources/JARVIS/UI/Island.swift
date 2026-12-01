import AppKit
import SwiftUI

/// The island: a small pill at the top centre of the screen. It shows a notice (a timer, a
/// problem) for a few seconds, and, while JARVIS's window is hidden, what's being said as he
/// listens and speaks, so you can follow him without opening anything.
final class Island {
    private var panel: NSPanel?
    private let model: IslandModel
    private var hideWork: DispatchWorkItem?
    private var generation = 0

    init(hud: HUDModel) { model = IslandModel(hud: hud) }

    /// A notice for a few seconds.
    func notify(_ title: String, _ message: String) {
        model.notice = (title, message)
        present()
        scheduleHide(after: 5)
    }

    /// Follow the conversation while the window is hidden; `active` false lets it go.
    func follow(active: Bool) {
        if active {
            model.notice = nil
            present()
            hideWork?.cancel()
        } else if panel?.isVisible == true, model.notice == nil {
            scheduleHide(after: 2.5)
        }
    }

    private func present() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 76), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.ignoresMouseEvents = true
            p.contentView = NSHostingView(rootView: IslandView(m: model))
            panel = p
        }
        guard let p = panel, let screen = NSScreen.main else { return }
        let f = screen.visibleFrame
        p.setFrameTopLeftPoint(NSPoint(x: f.midX - 230, y: f.maxY - 8))
        hideWork?.cancel()
        generation += 1
        if !p.isVisible { p.alphaValue = 0; p.orderFrontRegardless() }
        // also rescues a fade-out that was under way
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
    }

    private func scheduleHide(after s: Double) {
        hideWork?.cancel()
        generation += 1
        let mine = generation
        let w = DispatchWorkItem { [weak self] in
            guard let p = self?.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }, completionHandler: {
                // shown again while fading: stay
                guard let self, self.generation == mine else { return }
                p.orderOut(nil)
                self.model.notice = nil
            })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
}

final class IslandModel: ObservableObject {
    let hud: HUDModel
    @Published var notice: (String, String)?
    init(hud: HUDModel) { self.hud = hud }
}

struct IslandView: View {
    @ObservedObject var m: IslandModel
    @ObservedObject var hud: HUDModel

    init(m: IslandModel) { self.m = m; self.hud = m.hud }

    var body: some View {
        let t = hud.theme
        HStack(spacing: 14) {
            CoreView(theme: t, phase: hud.phase, levels: hud.levels, still: hud.still, instruments: false).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                if let n = m.notice {
                    Text(n.0).font(Fonts.label(12)).foregroundStyle(t.you)
                    Text(n.1).font(Fonts.body(14)).foregroundStyle(t.text).lineLimit(2)
                } else {
                    Text(Look.stateWord(hud.phase, hud.state)).font(Fonts.label(12)).foregroundStyle(t.soft)
                    Text(caption).font(Fonts.body(14)).foregroundStyle(t.text).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(width: 460, height: 76)
        .background(Capsule().fill(Color.black.opacity(0.88)))
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .preferredColorScheme(.dark)
    }

    private var caption: String {
        if hud.phase == .speaking, !hud.said.isEmpty { return hud.said }
        if !hud.heard.isEmpty { return hud.heard }
        if !hud.said.isEmpty { return hud.said }
        return "I'm listening."
    }
}
