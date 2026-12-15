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
            || conductor.jobs.contains { $0.status == .working }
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
#endif
