import JarvisCore
import SwiftUI

// MARK: - pieces

/// Gold bracket corners, like a targeting frame.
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

/// Each theme's panel: square LED glass with a red edge (Dot Matrix), or a soft panel inside
/// gold brackets (Stark).
struct HUDFrame: ViewModifier {
    let theme: Theme
    func body(content: Content) -> some View {
        if theme.mono {
            content
                .background(Rectangle().fill(theme.panel))
                .overlay(Rectangle().stroke(theme.line, lineWidth: 1))
                .overlay(alignment: .topLeading) { Rectangle().fill(theme.primary).frame(width: 3, height: 3).offset(x: 6, y: 6) }
        } else {
            content
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.panel))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.line.opacity(0.6), lineWidth: 0.8))
                .overlay(Brackets().stroke(theme.accent.opacity(0.9), lineWidth: 1.6).padding(-3))
        }
    }
}

extension View {
    func hudFrame(_ theme: Theme) -> some View { modifier(HUDFrame(theme: theme)) }
}

/// A framed panel with a small heading.
struct Panel<Content: View>: View {
    let theme: Theme
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(theme.label(title))
                .font(theme.font(10.5, .semibold))
                .tracking(theme.mono ? 2.4 : 1.6)
                .foregroundStyle(theme.dim)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudFrame(theme)
    }
}

/// A thin bar for a reading, 0…1.
struct Meter: View {
    let theme: Theme
    let value: Double

    var body: some View {
        GeometryReader { g in
            if theme.mono {
                // LED segments
                let n = 20
                let lit = Int((value * Double(n)).rounded(.up))
                HStack(spacing: 2) {
                    ForEach(0..<n, id: \.self) { i in
                        // the leading LED burns white
                        Rectangle().fill(i == lit - 1 ? theme.accent : theme.primary.opacity(i < lit ? 0.95 : 0.14))
                    }
                }
            } else {
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.line)
                    Capsule().fill(LinearGradient(colors: [theme.primary, theme.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, g.size.width * min(1, max(0, value))))
                }
            }
        }
        .frame(height: 6)
    }
}

enum HUDText {
    static func clock(_ d: Date) -> String { Clock.time(d) }
    static func seconds(_ d: Date) -> String { String(format: "%02d", Calendar.current.component(.second, from: d)) }
    static func left(_ until: Date, from now: Date) -> String {
        let s = max(0, Int(until.timeIntervalSince(now)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func gigabytes(_ b: Double) -> String { String(format: "%.1f", b / 1_073_741_824) }
}

// MARK: - the full HUD

struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        let t = model.theme
        ZStack {
            t.background.ignoresSafeArea()
            VStack(spacing: 18) {
                header(t)
                HStack(alignment: .top, spacing: 24) {
                    leftColumn(t).frame(width: 240)
                    VStack(spacing: 14) {
                        CoreView(theme: t, phase: model.phase, levels: model.levels, still: model.still)
                            .frame(width: 330, height: 330)
                        Text(t.label(model.state))
                            .font(t.font(13, .semibold))
                            .tracking(t.mono ? 3 : 2)
                            .foregroundStyle(model.phase == .problem ? t.accent : t.text)
                        if let p = model.problem {
                            Text(p).font(t.font(12)).foregroundStyle(t.accent).multilineTextAlignment(.center).frame(maxWidth: 330)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    rightColumn(t).frame(width: 240)
                }
                Spacer(minLength: 0)
                captions(t)
            }
            .padding(24)
            if model.booting { BootView(model: model) }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.attach() }
        .onDisappear { model.detach() }
    }

    private func header(_ t: Theme) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("J.A.R.V.I.S.").font(t.font(20, .bold)).tracking(t.mono ? 6 : 4).foregroundStyle(t.mono ? t.text : t.primary)
            Text(t.mono ? "● V3" : "MARK III").font(t.font(11, .semibold)).tracking(2).foregroundStyle(t.mono ? t.primary : t.accent)
            Spacer()
            Text(Clock.day(model.now)).font(t.font(13)).foregroundStyle(t.dim)
        }
    }

    private func leftColumn(_ t: Theme) -> some View {
        VStack(spacing: 12) {
            Panel(theme: t, title: "Time") {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(HUDText.clock(model.now)).font(t.font(44, .bold)).foregroundStyle(t.primary).monospacedDigit()
                    Text(HUDText.seconds(model.now)).font(t.font(16, .medium)).foregroundStyle(t.dim).monospacedDigit()
                }
                Text(TimeZone.current.identifier.replacingOccurrences(of: "_", with: " ")).font(t.font(11)).foregroundStyle(t.dim)
            }
            Panel(theme: t, title: "Weather · \(model.place)") {
                if let w = model.weather {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(w.temperature)°").font(t.font(34, .bold)).foregroundStyle(t.primary)
                        Text(w.summary).font(t.font(13)).foregroundStyle(t.text)
                    }
                    Text("High \(w.high)° · Low \(w.low)° · Rain \(w.rainChance)%").font(t.font(11.5)).foregroundStyle(t.dim)
                } else {
                    Text("Fetching…").font(t.font(13)).foregroundStyle(t.dim)
                }
            }
            Panel(theme: t, title: "Next up") {
                if let e = model.nextEvent {
                    Text(e.title).font(t.font(14, .semibold)).foregroundStyle(t.text).lineLimit(2)
                    let day = Calendar.current.isDate(e.start, inSameDayAs: model.now) ? "" : "Tomorrow "
                    Text("\(day)\(Clock.time(e.start))").font(t.font(12)).foregroundStyle(t.accent)
                } else {
                    Text(model.calendarAllowed ? "Nothing else today" : "Calendar not allowed").font(t.font(13)).foregroundStyle(t.dim)
                }
            }
            if !model.timers.isEmpty {
                Panel(theme: t, title: "Timers") {
                    ForEach(model.timers.prefix(4)) { tm in
                        HStack {
                            Text(tm.label).font(t.font(13)).foregroundStyle(t.text).lineLimit(1)
                            Spacer()
                            Text(tm.isAlarm ? Clock.time(tm.fireAt) : HUDText.left(tm.fireAt, from: model.now))
                                .font(t.font(13, .semibold)).foregroundStyle(t.primary).monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func rightColumn(_ t: Theme) -> some View {
        let s = model.stats
        return VStack(spacing: 12) {
            Panel(theme: t, title: "Processor") {
                HStack { Text("\(Int((s.cpu * 100).rounded()))%").font(t.font(26, .bold)).foregroundStyle(t.primary).monospacedDigit(); Spacer() }
                Meter(theme: t, value: s.cpu)
            }
            Panel(theme: t, title: "Memory") {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(HUDText.gigabytes(s.memoryUsed)).font(t.font(26, .bold)).foregroundStyle(t.primary).monospacedDigit()
                    Text("/ \(Int((s.memoryTotal / 1_073_741_824).rounded())) GB").font(t.font(12)).foregroundStyle(t.dim)
                }
                Meter(theme: t, value: s.memoryTotal > 0 ? s.memoryUsed / s.memoryTotal : 0)
            }
            Panel(theme: t, title: "Power") {
                if let b = s.battery {
                    HStack { Text("\(b)%").font(t.font(26, .bold)).foregroundStyle(t.primary).monospacedDigit(); Text(s.charging ? "charging" : "battery").font(t.font(12)).foregroundStyle(t.dim) }
                    Meter(theme: t, value: Double(b) / 100)
                } else {
                    Text("Mains power").font(t.font(16, .semibold)).foregroundStyle(t.text)
                }
            }
            Panel(theme: t, title: "Network") {
                HStack {
                    Text("↓ \(SystemStats.rate(s.downPerSecond))").font(t.font(13, .semibold)).foregroundStyle(t.primary).monospacedDigit()
                    Spacer()
                    Text("↑ \(SystemStats.rate(s.upPerSecond))").font(t.font(13)).foregroundStyle(t.text).monospacedDigit()
                }
            }
        }
    }

    private func captions(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            captionLine(t, who: "You", text: model.heard, strong: false)
            captionLine(t, who: "Jarvis", text: model.said, strong: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudFrame(t)
    }

    private func captionLine(_ t: Theme, who: String, text: String, strong: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(t.label(who)).font(t.font(10.5, .semibold)).tracking(2).foregroundStyle(t.dim).frame(width: 64, alignment: .leading)
            Text(text.isEmpty ? "—" : text)
                .font(t.font(strong ? 17 : 15, strong ? .medium : .regular))
                .foregroundStyle(strong ? t.text : t.text.opacity(0.75))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - the mini panel

struct MiniView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        let t = model.theme
        HStack(spacing: 12) {
            CoreView(theme: t, phase: model.phase, levels: model.levels, still: model.still)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(t.label(model.booting ? "Starting up" : model.state)).font(t.font(10.5, .semibold)).tracking(2).foregroundStyle(t.dim).lineLimit(1)
                Text(model.booting ? (model.bootLines.last ?? "") : caption)
                    .font(t.font(13, .medium)).foregroundStyle(t.text).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(width: 320, height: 88)
        .background(RoundedRectangle(cornerRadius: t.mono ? 6 : 18).fill(t.background.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: t.mono ? 6 : 18).stroke(t.line, lineWidth: 1))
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

// MARK: - boot sequence

struct BootView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        let t = model.theme
        ZStack {
            t.background.opacity(0.92).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                Text("J.A.R.V.I.S.").font(t.font(30, .bold)).tracking(8).foregroundStyle(t.primary)
                ForEach(Array(model.bootLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(t.font(14)).foregroundStyle(t.text)
                }
            }
            .frame(width: 420, alignment: .leading)
        }
    }
}

// MARK: - banner

struct BannerView: View {
    let theme: Theme
    let title: String
    let message: String

    var body: some View {
        let t = theme
        HStack(spacing: 14) {
            Circle().fill(t.primary).frame(width: 10, height: 10).shadow(color: t.primary, radius: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.label(title)).font(t.font(11, .semibold)).tracking(2).foregroundStyle(t.accent)
                Text(message).font(t.font(14, .medium)).foregroundStyle(t.text).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(width: 440, height: 74)
        .background(RoundedRectangle(cornerRadius: t.mono ? 6 : 16).fill(t.background.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: t.mono ? 6 : 16).stroke(t.primary.opacity(0.6), lineWidth: 1))
        .preferredColorScheme(.dark)
    }
}

// MARK: - history

struct DayGroup: Identifiable {
    let day: Date
    let entries: [History.Entry]
    var id: Date { day }
}

struct HistoryView: View {
    let history: History
    @State private var query = ""
    @State private var tick = 0

    var body: some View {
        let groups = history.days(history.search(query)).map { DayGroup(day: $0.day, entries: $0.entries) }
        VStack(spacing: 0) {
            HStack {
                TextField("Search what was said", text: $query).textFieldStyle(.roundedBorder)
                Button("Refresh") { tick += 1 }
            }
            .padding(12)
            if groups.isEmpty {
                Spacer()
                Text(query.isEmpty ? "Nothing yet. Say “Jarvis” and ask something." : "No conversations match.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List {
                    ForEach(groups) { g in
                        Section(Calendar.current.isDateInToday(g.day) ? "Today" : Clock.day(g.day)) {
                            ForEach(g.entries) { e in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(Clock.time(e.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        Text(e.via == "voice" ? "Gemini" : (e.via == "typed" ? "typed" : (e.via == "phone" ? "iPhone" : "on-device"))).font(.caption).foregroundStyle(.tertiary)
                                    }
                                    if !e.you.isEmpty { Text(e.you).fontWeight(.medium).textSelection(.enabled) }
                                    if !e.jarvis.isEmpty { Text(e.jarvis).foregroundStyle(.secondary).textSelection(.enabled) }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
                .id(tick)
            }
        }
        .frame(minWidth: 520, minHeight: 480)
        .preferredColorScheme(.dark)
    }
}
