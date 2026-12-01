import AppKit
import JarvisCore
import SwiftUI

/// The command bar (⌥⌘Space): type to JARVIS from anywhere. The answer streams in as he writes it;
/// ⌘↵ asks him to say it aloud too.
final class CommandBarModel: ObservableObject {
    struct Suggestion: Identifiable { let id = UUID(); let symbol: String; let text: String }

    @Published var query = ""
    @Published var asked = ""
    @Published var answer = ""
    @Published var working = false
    @Published var selected = 0
    var theme: Theme = .dotMatrix
    var still: Date?
    var levels: () -> (Float, Float) = { (0, 0) }
    var onAsk: (String, Bool) -> Void = { _, _ in }
    var onClose: () -> Void = {}

    let suggestions: [Suggestion] = [
        .init(symbol: "calendar", text: "What's on today?"),
        .init(symbol: "sunrise", text: "Brief me"),
        .init(symbol: "timer", text: "Set a timer for 10 minutes"),
        .init(symbol: "rectangle.dashed", text: "Read my screen"),
        .init(symbol: "envelope", text: "Any unread email?"),
        .init(symbol: "lightbulb", text: "Turn off the lights"),
    ]

    var filtered: [Suggestion] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return suggestions }
        return suggestions.filter { $0.text.lowercased().contains(q) }
    }

    func submit(speak: Bool) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = q.isEmpty ? (filtered.indices.contains(selected) ? filtered[selected].text : "") : q
        guard !text.isEmpty, !working else { return }
        asked = text
        answer = ""
        query = ""
        working = true
        onAsk(text, speak)
    }
}

/// A borderless panel that can take the keyboard.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class CommandBar: NSObject, NSWindowDelegate {
    private var panel: KeyPanel?
    let model = CommandBarModel()
    private let conductor: Conductor
    private let hud: HUDModel

    init(conductor: Conductor, hud: HUDModel) {
        self.conductor = conductor
        self.hud = hud
        super.init()
        model.levels = { [weak conductor] in (conductor?.audio.micLevel ?? 0, conductor?.audio.outLevel ?? 0) }
        model.onClose = { [weak self] in self?.close() }
        model.onAsk = { [weak self] text, speak in self?.ask(text, speak: speak) }
    }

    var visible: Bool { panel?.isVisible ?? false }

    func toggle() { visible ? close() : show() }

    func show() {
        model.theme = hud.theme
        if panel == nil {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .modalPanel
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.delegate = self
            p.contentView = NSHostingView(rootView: CommandBarView(m: model))
            panel = p
        }
        if let screen = NSScreen.main, let p = panel {
            let f = screen.visibleFrame
            p.setFrameTopLeftPoint(NSPoint(x: f.midX - 340, y: f.maxY - f.height * 0.18))
        }
        model.selected = 0
        panel?.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.16; panel?.animator().alphaValue = 1 }
    }

    func close() {
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.12; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    func windowDidResignKey(_ notification: Notification) {
        if !model.working { close() }
    }

    private func ask(_ text: String, speak: Bool) {
        let m = model
        Task {
            let answer = await conductor.answerInText(text, via: "typed") { delta in
                DispatchQueue.main.async { m.answer += delta }
            }
            await MainActor.run {
                m.answer = answer
                m.working = false
                if speak { self.conductor.say(answer, then: .idle) }
                self.conductor.audio.cue(.done)
            }
        }
    }
}

struct CommandBarView: View {
    @ObservedObject var m: CommandBarModel
    @FocusState var focused: Bool

    var body: some View {
        let t = m.theme
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                CoreView(theme: t, phase: m.working ? .thinking : .idle, levels: m.levels, still: m.still).frame(width: 30, height: 30)
                TextField("Ask JARVIS anything…", text: $m.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(J.ink(t))
                    .focused($focused)
                    .onSubmit { m.submit(speak: NSEvent.modifierFlags.contains(.command)) }
                if m.working { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 20).padding(.vertical, 18)
            JDivider()
            Group {
                if m.asked.isEmpty { suggestions(t) } else { answer(t) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            JDivider()
            footer(t)
        }
        .frame(width: 680, height: 420)
        .background(ZStack { Backdrop(theme: t).equatable(); Color.black.opacity(0.42) })
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(J.hairlineStrong, lineWidth: 1))
        .preferredColorScheme(.dark)
        .onAppear { focused = true }
        .onExitCommand { m.onClose() }
        .onKeyPress(.downArrow) { m.selected = min(m.filtered.count - 1, m.selected + 1); return .handled }
        .onKeyPress(.upArrow) { m.selected = max(0, m.selected - 1); return .handled }
        .onChange(of: m.query) { _, _ in m.selected = 0 }
    }

    private func suggestions(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SUGGESTIONS").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(J.mute(t)).padding(.horizontal, 12).padding(.bottom, 4)
            ForEach(Array(m.filtered.enumerated()), id: \.element.id) { i, s in
                let on = i == m.selected
                Button { m.query = s.text; m.submit(speak: false) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: s.symbol).font(.system(size: 13)).frame(width: 20).foregroundStyle(on ? J.cta(t) : J.mute(t))
                        Text(s.text).font(.system(size: 14)).foregroundStyle(on ? J.ink(t) : J.body(t))
                        Spacer()
                        if on { Keycap(theme: t, keys: "↵") }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? J.raise2 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { m.selected = i } }
            }
            if m.filtered.isEmpty {
                Text("Press ↵ to ask.").font(.system(size: 13)).foregroundStyle(J.mute(t)).padding(12)
            }
        }
        .padding(12)
    }

    private func answer(_ t: Theme) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(m.asked).font(.system(size: 13, weight: .medium)).foregroundStyle(J.mute(t))
                if m.answer.isEmpty && m.working {
                    Text(Persona.holding { _ in 0 }).font(Ob.heading(t, 19)).foregroundStyle(J.body(t))
                } else {
                    Text(m.answer).font(Ob.heading(t, 19)).foregroundStyle(J.ink(t)).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
        }
        .scrollIndicators(.never)
    }

    private func footer(_ t: Theme) -> some View {
        HStack(spacing: 14) {
            Text("J.A.R.V.I.S.").font(.system(size: 10.5, weight: .semibold)).tracking(3).foregroundStyle(J.mute(t))
            Spacer()
            HStack(spacing: 6) { Text("Ask").font(.system(size: 11)).foregroundStyle(J.mute(t)); Keycap(theme: t, keys: "↵") }
            HStack(spacing: 6) { Text("Ask and speak").font(.system(size: 11)).foregroundStyle(J.mute(t)); Keycap(theme: t, keys: "⌘ ↵") }
            HStack(spacing: 6) { Text("Close").font(.system(size: 11)).foregroundStyle(J.mute(t)); Keycap(theme: t, keys: "esc") }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
    }
}
