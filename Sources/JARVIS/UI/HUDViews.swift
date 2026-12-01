import AppKit
import JarvisCore
import SwiftUI

/// Snapshots (the self-test) can't capture live system materials, so they draw the fallback.
enum HUDRender { static var snapshot = false }

// MARK: - dot-matrix type (Dot Matrix figures only, as an accent)

enum LED {
    static let glyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["#####", "...#.", "..#..", "...#.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
        ":": [".", ".", "#", ".", "#", ".", "."],
        ".": [".", ".", ".", ".", ".", ".", "#"],
        "°": [".#.", "#.#", ".#.", "...", "...", "...", "..."],
        "%": ["##...", "##..#", "...#.", "..#..", ".#...", "#..##", "...##"],
        "-": ["...", "...", "...", "###", "...", "...", "..."],
        " ": ["..", "..", "..", "..", "..", "..", ".."],
    ]
    static func glyph(_ c: Character) -> [String] { glyphs[c] ?? glyphs[" "]! }
    static func columns(_ s: String) -> Int { s.reduce(0) { $0 + glyph($1)[0].count + 1 } - 1 }
}

/// Text in LEDs, lit and unlit, like a dot-matrix display.
struct LEDText: View {
    let text: String
    let pitch: CGFloat
    var on: Color = .white
    var off: Color = Color(white: 1, opacity: 0.09)

    var body: some View {
        Canvas { gc, _ in
            var x: CGFloat = 0
            let d = pitch * 0.76
            for ch in text {
                let g = LED.glyph(ch)
                for (row, line) in g.enumerated() {
                    for (col, cell) in Array(line).enumerated() {
                        let r = CGRect(x: x + CGFloat(col) * pitch + (pitch - d) / 2, y: CGFloat(row) * pitch + (pitch - d) / 2, width: d, height: d)
                        gc.fill(Path(ellipseIn: r), with: .color(cell == "#" ? on : off))
                    }
                }
                x += CGFloat(g[0].count + 1) * pitch
            }
        }
        .frame(width: CGFloat(max(1, LED.columns(text))) * pitch, height: 7 * pitch)
    }
}

/// A big figure in the theme's numerals: LEDs in Dot Matrix, fine type elsewhere.
struct Figure: View {
    let theme: Theme
    let text: String
    let size: CGFloat           // cap height, in points
    var ink: Color? = nil
    var onLight = false

    var body: some View {
        let colour = ink ?? theme.primary
        if theme.style == .dotMatrix {
            let pitch = size / 7
            let faint = pitch < 7
            LEDText(text: text, pitch: pitch, on: colour,
                    off: onLight ? Color(white: 0, opacity: faint ? 0.045 : 0.07) : Color(white: 1, opacity: faint ? 0.05 : 0.085))
        } else {
            Text(text)
                .font(theme.numeral(size * 1.38))
                .monospacedDigit()
                .foregroundStyle(colour)
                .shadow(color: theme.style == .hologram ? colour.opacity(0.55) : .clear, radius: 8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

// MARK: - backdrop

struct Backdrop: View, Equatable {
    let theme: Theme

    var body: some View {
        ZStack {
            theme.background
            switch theme.style {
            case .dotMatrix:
                Canvas { gc, size in
                    let s: CGFloat = 18
                    var y: CGFloat = s / 2
                    while y < size.height {
                        var x: CGFloat = s / 2
                        while x < size.width {
                            gc.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)), with: .color(Color(white: 1, opacity: 0.10)))
                            x += s
                        }
                        y += s
                    }
                }
            case .stark:
                RadialGradient(colors: [theme.primary.opacity(0.20), .clear], center: .top, startRadius: 0, endRadius: 620)
                RadialGradient(colors: [theme.accent.opacity(0.07), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
            case .glass:
                GeometryReader { g in
                    ZStack {
                        Circle().fill(Color(red: 0.24, green: 0.28, blue: 0.90)).frame(width: g.size.width * 0.55).blur(radius: 140)
                            .offset(x: -g.size.width * 0.28, y: -g.size.height * 0.30)
                        Circle().fill(Color(red: 0.58, green: 0.22, blue: 0.80)).frame(width: g.size.width * 0.45).blur(radius: 150)
                            .offset(x: g.size.width * 0.30, y: -g.size.height * 0.10)
                        Circle().fill(Color(red: 0.04, green: 0.58, blue: 0.70)).frame(width: g.size.width * 0.50).blur(radius: 160)
                            .offset(x: -g.size.width * 0.05, y: g.size.height * 0.42)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .opacity(0.62)
                }
            case .hologram:
                RadialGradient(colors: [theme.primary.opacity(0.10), .clear], center: .center, startRadius: 0, endRadius: 650)
                Canvas { gc, size in
                    var x: CGFloat = 0
                    while x < size.width { gc.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(theme.primary.opacity(0.045))); x += 40 }
                    var y: CGFloat = 0
                    while y < size.height { gc.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(theme.primary.opacity(0.045))); y += 40 }
                    var s: CGFloat = 0
                    while s < size.height { gc.fill(Path(CGRect(x: 0, y: s, width: size.width, height: 1)), with: .color(Color.black.opacity(0.22))); s += 3 }
                }
            case .chronograph:
                RadialGradient(colors: [Color(white: 0.075), .clear], center: .center, startRadius: 0, endRadius: 700)
                RadialGradient(colors: [theme.primary.opacity(0.05), .clear], center: .topLeading, startRadius: 0, endRadius: 500)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - tiles

struct TileSurface: ViewModifier {
    let theme: Theme
    var alt = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius, style: .continuous)
        let fill = alt ? theme.tileAlt : theme.tile
        switch theme.style {
        case .dotMatrix:
            content.background(shape.fill(fill))
        case .stark:
            content
                .background(shape.fill(LinearGradient(colors: [fill, fill.opacity(0.55)], startPoint: .top, endPoint: .bottom)))
                .overlay(shape.stroke(theme.line, lineWidth: 0.7))
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(LinearGradient(colors: [theme.accent, theme.accent.opacity(0)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 44, height: 1.2).padding(.leading, theme.radius)
                }
        case .glass:
            if HUDRender.snapshot {
                frosted(content, shape, fill)
            } else if #available(macOS 26.0, *) {
                content.glassEffect(.regular.tint(alt ? theme.accent.opacity(0.10) : nil), in: shape)
            } else {
                frosted(content, shape, fill)
            }
        case .hologram:
            content
                .background(shape.fill(fill))
                .overlay(shape.stroke(theme.line, lineWidth: 0.7))
                .overlay(Brackets(length: 11).stroke(theme.primary.opacity(0.9), lineWidth: 1.4))
        case .chronograph:
            content
                .background(shape.fill(LinearGradient(colors: [fill, fill.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
                .overlay(shape.stroke(theme.line, lineWidth: 0.8))
                .overlay(RoundedRectangle(cornerRadius: max(0, theme.radius - 4), style: .continuous).inset(by: 4).stroke(theme.line.opacity(0.55), lineWidth: 0.5))
        }
    }
}

extension TileSurface {
    /// Glass drawn by hand: before macOS 26, and in snapshots.
    func frosted(_ content: Content, _ shape: RoundedRectangle, _ fill: Color) -> some View {
        content
            .background(shape.fill(fill))
            .background(shape.fill(LinearGradient(colors: [Color.white.opacity(0.08), .clear], startPoint: .top, endPoint: .center)))
            .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0.05), Color.white.opacity(0.14)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }
}

extension View {
    func tile(_ theme: Theme, alt: Bool = false) -> some View { modifier(TileSurface(theme: theme, alt: alt)) }
}

/// Corner marks, for the Hologram tiles.
struct Brackets: Shape {
    var length: CGFloat = 14
    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = min(length, r.width / 3, r.height / 3)
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

/// A tile heading in the theme's voice.
struct TileLabel: View {
    let theme: Theme
    let title: String
    var live = false
    var onLight = false

    var body: some View {
        let ink = onLight ? theme.altInk.opacity(0.55) : theme.dim
        HStack(spacing: 8) {
            switch theme.style {
            case .dotMatrix:
                Circle().fill(theme.accent).frame(width: 5, height: 5).opacity(live || !onLight ? 1 : 0.9)
            case .stark:
                Rectangle().fill(theme.accent).frame(width: 4, height: 4).rotationEffect(.degrees(45))
            case .glass:
                if live { Circle().fill(theme.accent).frame(width: 5, height: 5).shadow(color: theme.accent, radius: 4) }
            case .hologram:
                Text("▸").font(.system(size: 9, design: .monospaced)).foregroundStyle(theme.primary)
            case .chronograph:
                EmptyView()
            }
            Text(theme.label(title))
                .font(theme.style == .glass ? .system(size: 11, weight: .semibold, design: .rounded) : theme.font(10, .medium))
                .tracking(theme.tracking)
                .foregroundStyle(live && theme.style == .hologram ? theme.primary : ink)
                .lineLimit(1)
                .fixedSize()
            if theme.style == .chronograph {
                Rectangle().fill(theme.line).frame(height: 0.5)
            }
        }
    }
}

/// A reading on a scale, 0…1, drawn in the theme's way.
struct Scale: View {
    let theme: Theme
    let value: Double
    var onLight = false

    var body: some View {
        let v = min(1, max(0, value.isFinite ? value : 0))
        let ink = onLight ? theme.altInk : theme.primary
        GeometryReader { g in
            let w = g.size.width
            switch theme.style {
            case .dotMatrix:
                Canvas { gc, size in
                    let n = max(4, Int(size.width / 7))
                    let lit = Int((v * Double(n)).rounded())
                    for i in 0..<n {
                        let x = (CGFloat(i) + 0.5) * size.width / CGFloat(n)
                        let current = i == lit - 1
                        let d: CGFloat = current ? 5 : 3
                        let c: Color = current ? theme.accent : (i < lit ? ink.opacity(0.9) : ink.opacity(0.16))
                        gc.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: size.height / 2 - d / 2, width: d, height: d)), with: .color(c))
                    }
                }
            case .stark:
                ZStack(alignment: .leading) {
                    Rectangle().fill(theme.line).frame(height: 1)
                    Rectangle().fill(LinearGradient(colors: [theme.primary, theme.accent], startPoint: .leading, endPoint: .trailing)).frame(width: w * v, height: 2)
                    Rectangle().fill(theme.accent).frame(width: 6, height: 6).rotationEffect(.degrees(45)).offset(x: w * v - 3)
                }
                .frame(height: g.size.height)
            case .glass:
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(height: 5)
                    Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.95), theme.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(5, w * v), height: 5).shadow(color: theme.accent.opacity(0.6), radius: 6)
                }
                .frame(height: g.size.height)
            case .hologram:
                Canvas { gc, size in
                    let n = max(4, Int(size.width / 5))
                    let lit = Int((v * Double(n)).rounded())
                    for i in 0..<n {
                        let r = CGRect(x: CGFloat(i) * size.width / CGFloat(n), y: 1, width: 2.4, height: size.height - 2)
                        gc.fill(Path(r), with: .color(theme.primary.opacity(i < lit ? 0.9 : 0.14)))
                    }
                }
            case .chronograph:
                Canvas { gc, size in
                    let mid = size.height / 2
                    gc.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(theme.primary.opacity(0.35)))
                    for k in 0...10 {
                        let x = size.width * CGFloat(k) / 10
                        let h: CGFloat = k % 5 == 0 ? 7 : 4
                        gc.fill(Path(CGRect(x: x - 0.25, y: mid - h / 2, width: 0.5, height: h)), with: .color(theme.primary.opacity(0.5)))
                    }
                    gc.fill(Path(CGRect(x: 0, y: mid - 0.8, width: size.width * v, height: 1.6)), with: .color(theme.primary))
                    gc.fill(Path(CGRect(x: size.width * v - 0.6, y: 0, width: 1.2, height: size.height)), with: .color(theme.accent))
                }
            }
        }
        .frame(height: 10)
    }
}

enum HUDText {
    static func clock(_ d: Date) -> String { Clock.time(d) }
    static func seconds(_ d: Date) -> Int { Calendar.current.component(.second, from: d) }
    static func left(_ until: Date, from now: Date) -> String {
        let s = max(0, Int(until.timeIntervalSince(now)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func gigabytes(_ b: Double) -> String { String(format: "%.1f", b / 1_073_741_824) }

    static func weatherSymbol(_ w: Weather.Compact) -> String {
        let s = w.summary.lowercased()
        if s.contains("thunder") { return "cloud.bolt" }
        if s.contains("snow") || s.contains("sleet") { return "snowflake" }
        if s.contains("rain") || s.contains("drizzle") || s.contains("shower") { return "cloud.rain" }
        if s.contains("fog") || s.contains("mist") || s.contains("haze") { return "cloud.fog" }
        if s.contains("partly") || s.contains("mostly clear") { return w.isDay ? "cloud.sun" : "cloud.moon" }
        if s.contains("cloud") || s.contains("overcast") { return "cloud" }
        return w.isDay ? "sun.max" : "moon"
    }

    static func stateWord(_ p: CorePhase, _ state: String) -> String {
        switch p {
        case .idle: return "Standing by"
        case .problem: return "Attention"
        default: return state
        }
    }
}

// MARK: - the full HUD: a bento of tiles around the core

struct HUDView: View {
    @ObservedObject var model: HUDModel
    @State var shown = false

    /// Tiles are in place: after the entrance, at once with Reduce Motion, always in snapshots.
    private var settled: Bool { shown || model.still != nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        let t = model.theme
        ZStack {
            Backdrop(theme: t).equatable()
            AmbientLight(hour: Calendar.current.component(.hour, from: model.now))
            GeometryReader { geo in
                let pad: CGFloat = 22, g: CGFloat = 12
                let W = geo.size.width - pad * 2, H = geo.size.height - pad * 2
                let col = (W - g * 5) / 6
                let header: CGFloat = 24
                let rows = H - header - g * 3
                let h1 = rows * 0.47, h2 = rows * 0.27, h3 = rows - h1 - h2
                let w = { (n: Int) -> CGFloat in col * CGFloat(n) + g * CGFloat(n - 1) }
                VStack(alignment: .leading, spacing: g) {
                    headerBar(t).frame(height: header).entrance(settled, 0)
                    HStack(spacing: g) {
                        clock(t, width: w(2), height: h1).frame(width: w(2), height: h1).entrance(settled, 1)
                        coreTile(t).frame(width: w(2), height: h1).entrance(settled, 0)
                        weatherTile(t).frame(width: w(2), height: h1).entrance(settled, 2)
                    }
                    HStack(spacing: g) {
                        conversation(t).frame(width: w(4), height: h2).entrance(settled, 3)
                        nextUp(t).frame(width: w(2), height: h2).entrance(settled, 4)
                    }
                    HStack(spacing: g) {
                        cpu(t).frame(width: w(1), height: h3).entrance(settled, 5)
                        memory(t).frame(width: w(1), height: h3).entrance(settled, 6)
                        network(t).frame(width: w(1), height: h3).entrance(settled, 7)
                        power(t).frame(width: w(1), height: h3).entrance(settled, 8)
                        timers(t).frame(width: w(2), height: h3).entrance(settled, 9)
                    }
                }
                .padding(pad)
            }
            if model.booting { BootView(model: model) }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.attach(); shown = true }
        .onDisappear { model.detach(); shown = false }
    }

    // MARK: header

    private func headerBar(_ t: Theme) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text("J.A.R.V.I.S.")
                .font(t.style == .chronograph ? .system(size: 14, weight: .regular, design: .serif) : t.font(13, .semibold))
                .tracking(5).foregroundStyle(t.text)
            Text("MARK IV").font(t.font(9.5, .medium)).tracking(2.4).foregroundStyle(t.style == .dotMatrix ? t.accent : t.dim)
            Spacer()
            Text("\(model.place) · \(TimeZone.current.abbreviation() ?? "")".uppercased())
                .font(t.font(10, .medium)).tracking(t.tracking).foregroundStyle(t.dim)
        }
    }

    // MARK: row one

    private func clock(_ t: Theme, width: CGFloat, height: CGFloat) -> some View {
        let s = HUDText.seconds(model.now)
        return VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            if t.style == .dotMatrix {
                LEDText(text: HUDText.clock(model.now), pitch: min((width - 8) / CGFloat(LED.columns("00:00")), height * 0.42 / 7), on: t.primary)
            } else {
                Text(HUDText.clock(model.now))
                    .font(t.numeral(min(width / 2.9, height * 0.52)))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.4), value: HUDText.clock(model.now))
                    .foregroundStyle(t.style == .stark ? AnyShapeStyle(LinearGradient(colors: [t.text, t.accent], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(t.primary))
                    .shadow(color: t.style == .hologram ? t.primary.opacity(0.6) : .clear, radius: 10)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            Text(Clock.day(model.now).uppercased())
                .font(t.style == .chronograph ? .system(size: 13, weight: .regular, design: .serif) : t.font(12, .medium))
                .tracking(t.tracking).foregroundStyle(t.dim)
            Scale(theme: t, value: Double(s) / 59).frame(maxWidth: width * 0.92)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coreTile(_ t: Theme) -> some View {
        let live = [CorePhase.listening, .thinking, .speaking].contains(model.phase)
        return VStack(spacing: 10) {
            CoreView(theme: t, phase: model.phase, levels: model.levels, still: model.still)
                .aspectRatio(1, contentMode: .fit)
                .padding(.top, 6)
            HStack(spacing: 8) {
                Circle().fill(live || model.phase == .problem ? t.accent : t.dim.opacity(0.6)).frame(width: 6, height: 6)
                    .shadow(color: live ? t.accent : .clear, radius: 5)
                Text(t.label(HUDText.stateWord(model.phase, model.state)))
                    .font(t.font(11, .semibold)).tracking(t.tracking).foregroundStyle(t.text).lineLimit(1)
            }
            if let p = model.problem {
                Text(p).font(t.font(11)).foregroundStyle(t.accent).multilineTextAlignment(.center).lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tile(t)
    }

    private func weatherTile(_ t: Theme) -> some View {
        let light = t.hasLightTiles
        let ink = light ? t.altInk : t.text
        return VStack(alignment: .leading, spacing: 0) {
            TileLabel(theme: t, title: "Weather · \(model.place)", onLight: light)
            Spacer(minLength: 8)
            if let w = model.weather {
                HStack(alignment: .center, spacing: 16) {
                    Image(systemName: HUDText.weatherSymbol(w))
                        .font(.system(size: 40, weight: .ultraLight))
                        .foregroundStyle(ink)
                        .frame(width: 50)
                    Figure(theme: t, text: "\(w.temperature)°", size: t.style == .dotMatrix ? 52 : 44, ink: ink, onLight: light)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(w.summary.uppercased()).font(t.font(11.5, .medium)).tracking(1.6).foregroundStyle(ink).lineLimit(2)
                        Text("↓ \(w.low)°   ↑ \(w.high)°").font(t.font(11)).foregroundStyle(ink.opacity(0.6)).monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                reading(t, "Temp", "\(w.low)° – \(w.high)°", w.high > w.low ? Double(w.temperature - w.low) / Double(w.high - w.low) : 0.5, light)
                reading(t, "Rain", "\(w.rainChance)%", Double(w.rainChance) / 100, light)
            } else {
                Text("FETCHING THE FORECAST…").font(t.font(11)).tracking(1.6).foregroundStyle(ink.opacity(0.6))
                Spacer()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tile(t, alt: true)
    }

    private func reading(_ t: Theme, _ name: String, _ value: String, _ v: Double, _ light: Bool) -> some View {
        let ink = light ? t.altInk : t.text
        return VStack(spacing: 6) {
            HStack {
                Text(name.uppercased()).font(t.font(9.5, .medium)).tracking(t.tracking).foregroundStyle(ink.opacity(0.55))
                Spacer()
                Text(value).font(t.font(10, .medium)).foregroundStyle(ink.opacity(0.8)).monospacedDigit()
            }
            Scale(theme: t, value: v, onLight: light)
        }
        .padding(.top, 8)
    }

    // MARK: row two

    private func conversation(_ t: Theme) -> some View {
        let live = model.phase == .speaking || model.phase == .listening
        return VStack(alignment: .leading, spacing: 10) {
            TileLabel(theme: t, title: "Conversation", live: live)
            if model.heard.isEmpty && model.said.isEmpty {
                Spacer(minLength: 0)
                Text("Say “Jarvis” — or press ⌥Space — and ask anything.")
                    .font(t.font(15)).foregroundStyle(t.dim)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("YOU").font(t.font(9.5, .semibold)).tracking(t.tracking).foregroundStyle(t.dim).frame(width: 58, alignment: .leading)
                    Text(model.heard.isEmpty ? "—" : model.heard).font(t.font(13.5)).foregroundStyle(t.text.opacity(0.62)).lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("JARVIS").font(t.font(9.5, .semibold)).tracking(t.tracking)
                        .foregroundStyle(t.style == .dotMatrix ? t.accent : (t.style == .glass ? t.text : t.primary)).frame(width: 58, alignment: .leading)
                    Text(model.said.isEmpty ? "…" : model.said)
                        .font(t.font(t.design == .monospaced ? 14.5 : 16.5, .regular)).foregroundStyle(t.text).lineSpacing(3).lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tile(t)
    }

    private func nextUp(_ t: Theme) -> some View {
        let light = t.hasLightTiles
        let ink = light ? t.altInk : t.text
        return VStack(alignment: .leading, spacing: 0) {
            TileLabel(theme: t, title: "Next up", onLight: light)
            Spacer(minLength: 6)
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "calendar")
                    .font(.system(size: 30, weight: .thin))
                    .foregroundStyle(t.style == .dotMatrix ? t.accent : t.primary)
                if let e = model.nextEvent {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(e.title).font(t.font(15, .semibold)).foregroundStyle(ink).lineLimit(2)
                        let day = Calendar.current.isDate(e.start, inSameDayAs: model.now) ? "TODAY" : "TOMORROW"
                        Text("\(day) · \(Clock.time(e.start))").font(t.font(11, .medium)).tracking(1.4).foregroundStyle(ink.opacity(0.6))
                    }
                } else {
                    Text(model.calendarAllowed ? "NOTHING ELSE TODAY" : "CALENDAR NOT ALLOWED")
                        .font(t.font(11.5, .medium)).tracking(1.6).foregroundStyle(ink.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tile(t, alt: true)
    }

    // MARK: row three

    private func stat<V: View>(_ t: Theme, _ title: String, @ViewBuilder _ body: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TileLabel(theme: t, title: title)
            Spacer(minLength: 6)
            body()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tile(t)
    }

    private func cpu(_ t: Theme) -> some View {
        let s = model.stats
        return stat(t, "Processor") {
            Figure(theme: t, text: "\(Int((s.cpu * 100).rounded()))%", size: t.style == .dotMatrix ? 33 : 26)
            Spacer(minLength: 8)
            Scale(theme: t, value: s.cpu)
        }
    }

    private func memory(_ t: Theme) -> some View {
        let s = model.stats
        return stat(t, "Memory") {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Figure(theme: t, text: HUDText.gigabytes(s.memoryUsed), size: t.style == .dotMatrix ? 33 : 26)
                Text("/ \(Int((s.memoryTotal / 1_073_741_824).rounded())) GB").font(t.font(10.5)).foregroundStyle(t.dim)
            }
            Spacer(minLength: 8)
            Scale(theme: t, value: s.memoryTotal > 0 ? s.memoryUsed / s.memoryTotal : 0)
        }
    }

    private func network(_ t: Theme) -> some View {
        let s = model.stats
        return stat(t, "Network") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down").font(.system(size: 11, weight: .light)).foregroundStyle(t.style == .dotMatrix ? t.accent : t.primary)
                    Text(SystemStats.rate(s.downPerSecond)).font(t.numeral(17)).foregroundStyle(t.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up").font(.system(size: 11, weight: .light)).foregroundStyle(t.dim)
                    Text(SystemStats.rate(s.upPerSecond)).font(t.numeral(17)).foregroundStyle(t.text.opacity(0.7)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
            }
        }
    }

    private func power(_ t: Theme) -> some View {
        let s = model.stats
        return stat(t, "Power") {
            if let b = s.battery {
                Figure(theme: t, text: "\(b)%", size: t.style == .dotMatrix ? 33 : 26)
                Spacer(minLength: 8)
                Scale(theme: t, value: Double(b) / 100)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "bolt").font(.system(size: 24, weight: .ultraLight)).foregroundStyle(t.style == .dotMatrix ? t.accent : t.primary)
                    Text("MAINS").font(t.font(13, .medium)).tracking(t.tracking).foregroundStyle(t.text)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func timers(_ t: Theme) -> some View {
        stat(t, "Timers & alarms") {
            if model.timers.isEmpty {
                Text("NONE RUNNING").font(t.font(11.5, .medium)).tracking(1.6).foregroundStyle(t.dim)
                Text("“Jarvis, set a timer for ten minutes”").font(t.font(12)).foregroundStyle(t.dim.opacity(0.8)).padding(.top, 4)
                Spacer(minLength: 0)
            } else {
                VStack(spacing: 8) {
                    ForEach(model.timers.prefix(3)) { tm in
                        HStack {
                            Image(systemName: tm.isAlarm ? "alarm" : "timer").font(.system(size: 12, weight: .light)).foregroundStyle(t.dim)
                            Text(tm.label.uppercased()).font(t.font(11, .medium)).tracking(1.4).foregroundStyle(t.text).lineLimit(1)
                            Spacer()
                            Text(tm.isAlarm ? Clock.time(tm.fireAt) : HUDText.left(tm.fireAt, from: model.now))
                                .font(t.numeral(18)).foregroundStyle(t.style == .dotMatrix ? t.accent : t.primary).monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - the mini panel and the banner share one floating surface

struct FloatingSurface: ViewModifier {
    let theme: Theme
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, max(6, theme.radius)), style: .continuous)
        if theme.style != .glass || HUDRender.snapshot {
            solid(content, shape)
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            solid(content, shape)
        }
    }

    private func solid(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background(Backdrop(theme: theme).clipShape(shape))
            .overlay(shape.stroke(theme.style == .dotMatrix ? Color(white: 1, opacity: 0.12) : theme.line, lineWidth: 1))
    }
}

struct MiniView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        let t = model.theme
        HStack(spacing: 14) {
            CoreView(theme: t, phase: model.phase, levels: model.levels, still: model.still)
                .frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 5) {
                TileLabel(theme: t, title: model.booting ? "Starting up" : HUDText.stateWord(model.phase, model.state),
                          live: [CorePhase.listening, .thinking, .speaking].contains(model.phase))
                Text(model.booting ? (model.bootLines.last ?? "") : caption)
                    .font(t.font(13, .medium)).foregroundStyle(t.text).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(13)
        .frame(width: 320, height: 88)
        .modifier(FloatingSurface(theme: t))
        .preferredColorScheme(.dark)
        .onAppear { model.attach() }
        .onDisappear { model.detach() }
    }

    private var caption: String {
        if model.phase == .speaking, !model.said.isEmpty { return model.said }
        if !model.heard.isEmpty, model.phase != .idle { return model.heard }
        if let p = model.problem { return p }
        return model.phase == .idle ? "Say “Jarvis”" : (model.said.isEmpty ? model.heard : model.said)
    }
}

struct BannerView: View {
    let theme: Theme
    let title: String
    let message: String

    var body: some View {
        let t = theme
        HStack(spacing: 14) {
            Circle().fill(t.accent).frame(width: 8, height: 8).shadow(color: t.accent, radius: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(t.label(title)).font(t.font(10, .semibold)).tracking(t.tracking).foregroundStyle(t.dim)
                Text(message).font(t.font(14, .medium)).foregroundStyle(t.text).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(width: 440, height: 74)
        .modifier(FloatingSurface(theme: t, radius: 18))
        .preferredColorScheme(.dark)
    }
}

// MARK: - boot sequence

struct BootView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        let t = model.theme
        ZStack {
            Backdrop(theme: t).equatable().opacity(0.97)
            VStack(spacing: 22) {
                CoreView(theme: t, phase: .thinking, levels: model.levels, still: model.still).frame(width: 170, height: 170)
                Text("J.A.R.V.I.S.").font(t.style == .chronograph ? .system(size: 24, weight: .regular, design: .serif) : t.font(22, .semibold))
                    .tracking(9).foregroundStyle(t.text)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(model.bootLines.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 10) {
                            Circle().fill(t.accent).frame(width: 4, height: 4)
                            Text(line.uppercased()).font(t.font(11, .medium)).tracking(1.6).foregroundStyle(t.dim)
                        }
                    }
                }
                .frame(width: 420, alignment: .leading)
            }
        }
    }
}

// MARK: - history: a journal of what was said

struct DayGroup: Identifiable {
    let day: Date
    let entries: [History.Entry]
    var id: Date { day }
}

struct HistoryView: View {
    let history: History
    @ObservedObject var hud: HUDModel
    @State var query = ""
    @State var hover: UUID?

    var body: some View {
        let t = hud.theme
        let groups = history.days(history.search(query)).map { DayGroup(day: $0.day, entries: $0.entries) }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("History").font(Ob.heading(t, 26)).foregroundStyle(J.ink(t))
                    Text("\(history.entries.count) exchange\(history.entries.count == 1 ? "" : "s"), kept on this Mac.").font(.system(size: 12)).foregroundStyle(J.mute(t))
                }
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(J.mute(t))
                    TextField("Search what was said", text: $query).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(J.ink(t))
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(width: 240)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.28)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(J.hairlineStrong, lineWidth: 1))
            }
            .padding(.horizontal, 28).padding(.top, 40).padding(.bottom, 16)
            JDivider()
            if groups.isEmpty {
                VStack(spacing: 14) {
                    CoreView(theme: t, phase: .idle, levels: { (0, 0) }, still: hud.still).frame(width: 90, height: 90)
                    Text(query.isEmpty ? "Nothing here yet." : "Nothing matches “\(query)”.").font(Ob.heading(t, 20)).foregroundStyle(J.ink(t))
                    Text(query.isEmpty ? "Say “Jarvis” and ask me something. I'll keep a record here." : "Try fewer words, or a name.")
                        .font(.system(size: 13)).foregroundStyle(J.mute(t))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { g in
                            Section {
                                ForEach(g.entries.reversed()) { e in entry(t, e) }
                            } header: {
                                Text(dayTitle(g.day).uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(1.6).foregroundStyle(J.mute(t))
                                    .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(t.background.opacity(0.92))
                            }
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 14)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(minWidth: 560, minHeight: 480)
        .background(ZStack { Backdrop(theme: t).equatable(); Color.black.opacity(0.4) }.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return Clock.day(d)
    }

    private func entry(_ t: Theme, _ e: History.Entry) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .trailing, spacing: 4) {
                Text(Clock.time(e.time)).font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(J.body(t))
                Text(e.via == "voice" ? "Gemini" : (e.via == "typed" ? "Typed" : (e.via == "phone" ? "iPhone" : "Voice")))
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(J.mute(t))
            }
            .frame(width: 52, alignment: .trailing)
            VStack(alignment: .leading, spacing: 8) {
                if !e.you.isEmpty { Text(e.you).font(.system(size: 13, weight: .medium)).foregroundStyle(J.body(t)).textSelection(.enabled) }
                if !e.jarvis.isEmpty {
                    Text(e.jarvis).font(.system(size: 13.5)).foregroundStyle(J.ink(t)).lineSpacing(3).textSelection(.enabled)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Rectangle().fill(J.signal(t).opacity(0.7)).frame(width: 2) }
                }
            }
            Spacer(minLength: 0)
            if hover == e.id {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.jarvis, forType: .string) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(J.mute(t))
                }
                .buttonStyle(.plain).help("Copy his answer")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hover == e.id ? J.raise2 : J.raise))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(J.hairline, lineWidth: 1))
        .onHover { hover = $0 ? e.id : (hover == e.id ? nil : hover) }
    }
}

// MARK: - motion and ambient light

/// Each tile settles into place in turn when the HUD opens: a short, choreographed entrance.
struct Entrance: ViewModifier {
    let settled: Bool
    let order: Int
    func body(content: Content) -> some View {
        content
            .opacity(settled ? 1 : 0)
            .offset(y: settled ? 0 : 14)
            .scaleEffect(settled ? 1 : 0.985)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(settled ? Double(order) * 0.045 : 0), value: settled)
    }
}

extension View {
    func entrance(_ settled: Bool, _ order: Int) -> some View { modifier(Entrance(settled: settled, order: order)) }
}

/// A faint wash of light that follows the day: rose at dawn, clear by day, amber at dusk, deep blue at night.
struct AmbientLight: View, Equatable {
    let hour: Int
    var body: some View {
        let (colour, strength): (Color, Double) = {
            switch hour {
            case 5..<8: return (Color(red: 1.0, green: 0.55, blue: 0.40), 0.10)
            case 8..<17: return (.white, 0.0)
            case 17..<20: return (Color(red: 1.0, green: 0.48, blue: 0.16), 0.09)
            default: return (Color(red: 0.18, green: 0.28, blue: 0.80), 0.10)
            }
        }()
        RadialGradient(colors: [colour.opacity(strength), .clear], center: .top, startRadius: 0, endRadius: 760)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 2), value: hour)
    }
}
