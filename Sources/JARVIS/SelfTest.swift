#if os(macOS)
import AppKit
import JarvisKit
import UniformTypeIdentifiers

/// `JARVIS --selftest <folder>`: checks the parts of the app that run on any Mac (a real microphone,
/// speaker or camera is checked separately, on the user's Mac) and photographs what it draws.
/// Every check passes or fails; there are no warnings. Exits 1 if anything failed.
@MainActor
enum SelfTest {
    private static var failed = 0
    private static var passed = 0

    static func run(into folder: URL) -> Never {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("JARVIS self-test on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        fonts()
        light(folder)
        print("Self-test: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    static func check(_ name: String, _ ok: Bool, _ detail: String) {
        if ok { passed += 1 } else { failed += 1 }
        print("[\(ok ? "PASS" : "FAIL")] \(name): \(detail)")
    }

    /// Every theme's bundled fonts load.
    static func fonts() {
        Fonts.register()
        let names = Set(Theme.all.flatMap { [$0.fonts.display, $0.fonts.text, $0.fonts.textMedium, $0.fonts.textBold, $0.fonts.mono] })
        let missing = names.filter { !Fonts.available($0) }.sorted()
        check("fonts", missing.isEmpty, missing.isEmpty ? "all \(names.count) bundled fonts load" : "missing: \(missing.joined(separator: ", "))")
    }

    /// His light renders in every state, is actually lit, and each state looks different.
    static func light(_ folder: URL) {
        guard let r = CoreRenderer() else { check("light", false, "Metal or the shader is unavailable"); return }
        let phases: [(String, Phase)] = [("standby", .standby), ("listening", .listening), ("thinking", .thinking),
                                         ("speaking", .speaking), ("off", .off), ("problem", .problem("x"))]
        var hues: [String: SIMD3<Double>] = [:]
        for (name, phase) in phases {
            guard let img = r.image(phase, size: 512) else { check("light \(name)", false, "no image"); continue }
            save(img, folder.appendingPathComponent("core-\(name).png"))
            let s = stats(img)
            hues[name] = s.mean
            // the sphere's middle must be lit; the corners must stay the room's ink
            let lit = name == "off" ? s.centre > 0.15 : s.centre > 0.45
            check("light \(name)", lit && s.corner < 0.12,
                  String(format: "centre %.2f, corner %.2f, %@ on %@", s.centre, s.corner, "\(r.device.name)", "Metal"))
        }
        for theme in Theme.all where theme.id != .arc {
            guard let img = r.image(.speaking, theme: theme, size: 512) else { check("light \(theme.name)", false, "no image"); continue }
            save(img, folder.appendingPathComponent("core-\(theme.id.rawValue)-speaking.png"))
            let st = stats(img)
            let lit = theme.light == .dots ? st.centre > 0.15 : st.centre > 0.4
            check("light \(theme.name)", lit && st.corner < 0.12, String(format: "centre %.2f, corner %.2f", st.centre, st.corner))
        }
        if let a = hues["standby"], let b = hues["listening"], let c = hues["thinking"] {
            // listening is warm (you), thinking leans violet, standby is cool: they must differ visibly
            check("light colours", b.x - b.z > a.x - a.z + 0.05 && c.z > c.y,
                  String(format: "standby r-b %.2f, listening r-b %.2f, thinking b-g %.2f", a.x - a.z, b.x - b.z, c.z - c.y))
        }
    }

    struct Stats { var centre: Double; var corner: Double; var mean: SIMD3<Double> }

    /// Brightness at the centre and corners, and the mean colour of the lit area.
    static func stats(_ img: CGImage) -> Stats {
        let w = img.width, h = img.height
        guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return Stats(centre: 0, corner: 0, mean: .zero) }
        let bpr = img.bytesPerRow
        func px(_ x: Int, _ y: Int) -> SIMD3<Double> {      // BGRA
            let o = y * bpr + x * 4
            return SIMD3(Double(p[o + 2]), Double(p[o + 1]), Double(p[o])) / 255
        }
        func lum(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        var centre = 0.0, n = 0.0
        for y in stride(from: h / 2 - 20, to: h / 2 + 20, by: 2) { for x in stride(from: w / 2 - 20, to: w / 2 + 20, by: 2) { centre += lum(px(x, y)); n += 1 } }
        let corner = [px(4, 4), px(w - 5, 4), px(4, h - 5), px(w - 5, h - 5)].map(lum).max() ?? 0
        var mean = SIMD3<Double>.zero, m = 0.0
        for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) { let c = px(x, y); if lum(c) > 0.2 { mean += c; m += 1 } } }
        return Stats(centre: centre / n, corner: corner, mean: m > 0 ? mean / m : .zero)
    }

    static func save(_ img: CGImage, _ url: URL) {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil)
        CGImageDestinationFinalize(d)
    }
}
#endif
