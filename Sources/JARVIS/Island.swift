#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

/// The island: a small, always-on-top presence at the top centre of the screen, like the iPhone's
/// Dynamic Island. On a Mac with a notch it grows out of the notch in black; elsewhere it floats
/// just below the menu bar. It appears only while something is happening and the main window
/// isn't in front: listening, thinking, speaking, working, or a problem.
@MainActor
final class Island {
    private let panel: NSPanel
    private let conductor: Conductor
    private let appearance: Appearance
    private var visible = false
    var mainWindowInFront: () -> Bool = { false }
    var openMain: () -> Void = {}

    init(conductor: Conductor, appearance: Appearance) {
        self.conductor = conductor
        self.appearance = appearance
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 96),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: IslandView(conductor: conductor, notch: Self.hasNotch,
                                                      open: { [weak self] in self?.openMain() })
            .environment(appearance))
        host.sizingOptions = []
        panel.contentView = host
        place()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { @Sendable [weak self] _ in MainActor.assumeIsolated { self?.place() } }
    }

    /// For photographs: shows it whatever is happening.
    func showForPhoto() -> NSWindow {
        visible = true
        panel.orderFrontRegardless()
        return panel
    }

    func hide() {
        visible = false
        panel.orderOut(nil)
    }

    static var hasNotch: Bool { (NSScreen.main?.safeAreaInsets.top ?? 0) > 0 }

    private func place() {
        guard let s = NSScreen.main else { return }
        let w: CGFloat = 460, h: CGFloat = 96
        let top = Self.hasNotch ? s.frame.maxY : s.visibleFrame.maxY - 8
        panel.setFrame(NSRect(x: s.frame.midX - w / 2, y: top - h, width: w, height: h), display: true)
    }

    /// Called a few times a second: shows or hides the island to match what's happening.
    func update() {
        let busy = conductor.phase != .standby && conductor.phase != .off
            || conductor.jobs.contains { $0.status == .working } || conductor.hands.pending != nil
        let show = busy && !mainWindowInFront()
        guard show != visible else { return }
        visible = show
        if show { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }
}

struct IslandView: View {
    var conductor: Conductor
    let notch: Bool
    let open: () -> Void
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        let line = conductor.said.isEmpty ? conductor.heard : conductor.said
        let working = conductor.jobs.last { $0.status == .working }
        VStack {
            if let p = conductor.hands.pending {
                Countdown(pending: p, hands: conductor.hands, compact: true)
                    .padding(.top, notch ? 30 : 0)
                    .frame(width: 440)
                    .background(shape.fill(notch ? Color.black : .clear))
            } else {
            HStack(spacing: 12) {
                Orb(phase: conductor.phase, level: max(conductor.micLevel, conductor.voiceLevel))
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label(working.map { "Working · \(WorkList.friendly($0.step ?? "on it"))" } ?? Look.word(conductor.phase)))
                        .font(t.mono(10.5)).tracking(t.labelTracking)
                        .foregroundStyle(t.color(of: conductor.phase))
                        .lineLimit(1)
                    if !line.isEmpty {
                        Text(Words.latest(line))
                            .font(t.body(13))
                            .foregroundStyle(conductor.said.isEmpty ? t.c(\.you) : t.c(\.text))
                            .lineLimit(2)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                if conductor.phase == .speaking {
                    Button { conductor.hush() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(t.c(\.ink))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(t.c(\.him)))
                    }
                    .buttonStyle(.plain)
                    .help("Stop")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, notch ? 34 : 12)

            .padding(.bottom, 12)
            .frame(width: 440)
            .background(shape.fill(notch ? Color.black : t.c(\.surface)))
            .overlay(shape.stroke(notch ? .clear : t.c(\.hairline)))
            .shadow(color: .black.opacity(notch ? 0 : 0.45), radius: 16, y: 6)
            .contentShape(shape)
            .onTapGesture(perform: open)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 460, height: 96, alignment: .top)
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: Design.Motion.quick), value: conductor.phase)
    }

    private var shape: some Shape {
        UnevenRoundedRectangle(topLeadingRadius: notch ? 0 : 22, bottomLeadingRadius: 22,
                               bottomTrailingRadius: 22, topTrailingRadius: notch ? 0 : 22)
    }
}

/// His light, small: a soft orb in the colour of what's happening, breathing with the voice.
struct Orb: View {
    let phase: Phase
    let level: Float
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        let c = t.color(of: phase)
        TimelineView(.animation) { ctx in
            let breathe = 0.5 + 0.5 * sin(ctx.date.timeIntervalSinceReferenceDate * 2.2)
            let s = 0.82 + 0.1 * breathe + 0.25 * Double(level)
            ZStack {
                Circle().fill(c.opacity(0.25)).blur(radius: 6).scaleEffect(s * 1.25)
                Circle().fill(RadialGradient(colors: [.white.opacity(0.95), c, c.opacity(0.35)],
                                             center: UnitPoint(x: 0.4, y: 0.38), startRadius: 0, endRadius: 15))
                    .scaleEffect(s)
            }
        }
    }
}

/// Something about to be sent, with a countdown ring: it goes when the ring closes, unless you press
/// Cancel (or Now to send at once).
struct Countdown: View {
    let pending: MacHands.Pending
    let hands: MacHands
    var compact = false
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        TimelineView(.animation) { ctx in
            let left = max(0, pending.deadline.timeIntervalSince(ctx.date))
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(t.c(\.hairline), lineWidth: 3)
                    Circle().trim(from: 0, to: left / pending.seconds)
                        .stroke(t.c(\.you), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(left.rounded(.up)))").font(t.mono(12)).foregroundStyle(t.c(\.text))
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label("Sending · \(pending.what)")).font(t.mono(10.5)).tracking(t.labelTracking)
                        .foregroundStyle(t.c(\.you)).lineLimit(1)
                    Text(pending.detail).font(t.body(compact ? 12 : 14)).foregroundStyle(t.c(\.text)).lineLimit(compact ? 1 : 2)
                }
                Spacer(minLength: 8)
                Button("Cancel") { hands.decide(false) }
                    .buttonStyle(PillButton(fill: t.c(\.surface), text: t.c(\.text), line: t.c(\.hairline)))
                    .keyboardShortcut(.cancelAction)
                Button("Now") { hands.decide(true) }
                    .buttonStyle(PillButton(fill: t.c(\.you), text: t.c(\.ink), line: .clear))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18).fill(compact ? t.c(\.ink) : t.c(\.surface).opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(t.c(\.you).opacity(0.5)))
        }
    }
}

struct PillButton: ButtonStyle {
    let fill: Color
    let text: Color
    let line: Color
    @Environment(Appearance.self) private var look

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(look.theme.medium(13))
            .foregroundStyle(text)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(fill))
            .overlay(Capsule().stroke(line))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
#endif
