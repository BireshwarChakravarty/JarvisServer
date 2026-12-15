#if os(macOS)
import AppKit
import CoreText
import JarvisKit
import SwiftUI

/// The current theme, shared by every view (window, island, setup, settings).
@MainActor
@Observable
final class Appearance {
    var theme: Theme {
        didSet { UserDefaults.standard.set(theme.id.rawValue, forKey: "theme") }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "theme").flatMap(Theme.ID.init(rawValue:))
        theme = Theme.of(saved ?? .arc)
    }
}

/// The bundled fonts (SIL Open Font License), registered for this app when it starts.
enum Fonts {
    static func register() {
        let fm = FileManager.default
        var folders: [URL] = []
        if let r = Bundle.main.resourceURL { folders.append(r.appendingPathComponent("Fonts")) }
        // running from a build folder: find App/Fonts beside the sources
        var dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        for _ in 0..<6 {
            folders.append(dir.appendingPathComponent("App/Fonts"))
            dir.deleteLastPathComponent()
        }
        guard let folder = folders.first(where: { fm.fileExists(atPath: $0.path) }),
              let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            NSLog("JARVIS: bundled fonts not found"); return
        }
        // (already registered through the bundle's ATSApplicationFontsPath is fine: that just fails quietly)
        for url in files where url.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// Whether a font is available (for the self-test).
    static func available(_ postScriptName: String) -> Bool {
        NSFont(name: postScriptName, size: 12) != nil
    }
}

extension Theme {
    /// Large type: the clock, his words, titles.
    func display(_ size: CGFloat) -> Font { .custom(fonts.display, fixedSize: size) }
    func body(_ size: CGFloat) -> Font { .custom(fonts.text, fixedSize: size) }
    func medium(_ size: CGFloat) -> Font { .custom(fonts.textMedium, fixedSize: size) }
    func bold(_ size: CGFloat) -> Font { .custom(fonts.textBold, fixedSize: size) }
    func mono(_ size: CGFloat) -> Font { .custom(fonts.mono, fixedSize: size) }

    /// A small label, in this theme's style (capitals with wide spacing for Dot Matrix).
    func label(_ s: String) -> String { fonts.capsLabels ? s.uppercased() : s }
    var labelTracking: CGFloat { fonts.capsLabels ? 1.6 : 0.2 }

    func c(_ x: KeyPath<Theme, Design.RGB>) -> Color { Color(self[keyPath: x]) }
    func color(of p: Phase) -> Color { Color(color(p)) }
}

extension Color {
    init(_ c: Design.RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

extension NSColor {
    convenience init(_ c: Design.RGB) { self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
}
#endif
