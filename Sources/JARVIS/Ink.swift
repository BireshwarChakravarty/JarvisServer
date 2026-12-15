#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

/// Ink on the screen: while he works another app, what he's looking at and what he's about to press
/// light up where they are, with their numbers, so you always see what he's touching. The layer
/// lets every click through and fades by itself.
@MainActor
@Observable
final class Ink {
    struct Mark: Identifiable, Equatable {
        let id = UUID()
        /// In the layer's own coordinates (top-left origin).
        let rect: CGRect
        let label: String
        let strong: Bool
        let until: Date
    }

    private(set) var marks: [Mark] = []
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var origin = CGPoint.zero
    @ObservationIgnored private let appearance: Appearance
    @ObservationIgnored private var sweep: Task<Void, Never>?

    init(appearance: Appearance) {
        self.appearance = appearance
    }

    /// Marks places given in screen coordinates as Accessibility reports them (top-left origin of
    /// the main display). Strong marks are actions; light ones are what he's looking at.
    func show(_ places: [(rect: CGRect, label: String)], strong: Bool, seconds: Double) {
        guard !places.isEmpty else { return }
        layout()
        let until = Date().addingTimeInterval(seconds)
        let fresh = places.map { Mark(rect: $0.rect.offsetBy(dx: -origin.x, dy: -origin.y), label: $0.label, strong: strong, until: until) }
        marks = (strong ? marks.filter(\.strong) : []) + fresh
        panel?.orderFrontRegardless()
        sweep?.cancel()
        sweep = Task { @MainActor [weak self] in
            while let self, !self.marks.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                self.marks.removeAll { $0.until < Date() }
            }
            self?.panel?.orderOut(nil)
        }
    }

    /// One layer over every screen.
    private func layout() {
        let screens = NSScreen.screens
        guard let main = screens.first else { return }
        let union = screens.reduce(CGRect.null) { $0.union($1.frame) }
        // Accessibility's coordinates: y grows downward from the top of the main display
        origin = CGPoint(x: union.minX, y: main.frame.maxY - union.maxY)
        if panel == nil {
            let p = NSPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: InkView(ink: self).environment(appearance))
            host.sizingOptions = []
            p.contentView = host
            panel = p
        }
        panel?.setFrame(union, display: false)
    }
}

struct InkView: View {
    var ink: Ink
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(ink.marks) { m in
                let c = m.strong ? t.c(\.you) : t.c(\.him)
                RoundedRectangle(cornerRadius: 7)
                    .stroke(c.opacity(m.strong ? 0.95 : 0.6), lineWidth: m.strong ? 3 : 1.5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(c.opacity(m.strong ? 0.16 : 0.06)))
                    .shadow(color: c.opacity(0.7), radius: m.strong ? 10 : 4)
                    .frame(width: max(m.rect.width + 6, 14), height: max(m.rect.height + 6, 14))
                    .overlay(alignment: .topLeading) {
                        Text(m.label)
                            .font(t.mono(m.strong ? 12 : 10.5))
                            .foregroundStyle(t.c(\.ink))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(c))
                            .offset(x: -6, y: -9)
                    }
                    .offset(x: m.rect.minX - 3, y: m.rect.minY - 3)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: Design.Motion.quick), value: ink.marks)
        .preferredColorScheme(.dark)
    }
}
#endif
