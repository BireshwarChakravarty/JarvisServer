#if os(macOS)
import AppKit
import JarvisKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let renderer = CoreRenderer()

    func applicationDidFinishLaunching(_ n: Notification) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "JARVIS"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(Design.ink)
        w.contentMinSize = NSSize(width: 820, height: 560)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: RoomView(renderer: renderer))
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return true
    }
}

/// The window's content: the room, and his light in it.
struct RoomView: View {
    let renderer: CoreRenderer?

    var body: some View {
        ZStack {
            Color(Design.ink).ignoresSafeArea()
            if let renderer {
                CoreView(renderer: renderer)
                    .frame(width: 420, height: 420)
            }
        }
    }
}

extension Color {
    init(_ c: Design.RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

extension NSColor {
    convenience init(_ c: Design.RGB) { self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
}
#endif
