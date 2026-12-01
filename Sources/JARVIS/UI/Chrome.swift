import SwiftUI

/// JARVIS's own controls, so every window speaks the same visual language as the HUD.
/// Principles (from the apps people love most): colour only for meaning, depth from surface steps and
/// 1-pixel hairlines rather than shadows, one bright call to action per view, shortcuts shown inline,
/// hierarchy by weight, and motion that explains what changed.
enum J {
    static let hairline = Color.white.opacity(0.08)
    static let hairlineStrong = Color.white.opacity(0.16)
    static let raise = Color.white.opacity(0.045)        // one step up the surface ladder
    static let raise2 = Color.white.opacity(0.085)       // two steps up (selection, pressed)
    static let good = Color(red: 0.35, green: 0.84, blue: 0.60)
    static let warn = Color(red: 1.0, green: 0.68, blue: 0.30)
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.82)

    static func ink(_ t: Theme) -> Color { t.text }
    static func body(_ t: Theme) -> Color { t.text.opacity(0.78) }
    static func mute(_ t: Theme) -> Color { t.dim }
    /// The single call-to-action colour of a theme.
    static func cta(_ t: Theme) -> Color { Ob.button(t) }
    /// Where colour means "live" or "on".
    static func signal(_ t: Theme) -> Color { t.style == .dotMatrix ? t.accent : (t.style == .glass ? t.accent : (t.style == .stark ? t.accent : t.primary)) }
}

/// A surface one step up, with a hairline: the basic container.
struct JCard<Content: View>: View {
    let theme: Theme
    var padding: CGFloat = 18
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(J.raise))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(J.hairline, lineWidth: 1))
    }
}

/// A row inside a card: what it is, a line on why, and its control.
struct JRow<Trailing: View>: View {
    let theme: Theme
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(J.body(theme)).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(J.ink(theme))
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(J.mute(theme)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

struct JDivider: View {
    var body: some View { Rectangle().fill(J.hairline).frame(height: 1) }
}

/// A switch: the theme's call-to-action colour when on.
struct JToggle: View {
    let theme: Theme
    @Binding var isOn: Bool
    var body: some View {
        Button { withAnimation(J.spring) { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? J.cta(theme) : Color.white.opacity(0.13))
                Circle().fill(isOn ? Color.black.opacity(0.85) : Color.white.opacity(0.85)).padding(3)
            }
            .frame(width: 36, height: 21)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Choose one of a few: a highlight that slides to the choice.
struct JSegment<Value: Hashable>: View {
    let theme: Theme
    let options: [(String, Value)]
    @Binding var selection: Value
    @Namespace var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.1 == selection
                Button { withAnimation(J.spring) { selection = o.1 } } label: {
                    Text(o.0).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? J.ink(theme) : J.mute(theme))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background {
                            if on { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(J.raise2).matchedGeometryEffect(id: "seg", in: ns) }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.25)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(J.hairline, lineWidth: 1))
    }
}

/// A pop-up choice in JARVIS's styling.
struct JSelect<Value: Hashable>: View {
    let theme: Theme
    let options: [(String, Value)]
    @Binding var selection: Value
    var width: CGFloat = 220
    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button { selection = o.1 } label: { if o.1 == selection { Label(o.0, systemImage: "checkmark") } else { Text(o.0) } }
            }
        } label: {
            HStack {
                Text(options.first { $0.1 == selection }?.0 ?? "—").font(.system(size: 12.5)).foregroundStyle(J.ink(theme)).lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(J.mute(theme))
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(J.hairlineStrong, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// A text field in JARVIS's styling.
struct JField: View {
    let theme: Theme
    let placeholder: String
    @Binding var text: String
    var secure = false
    var mono = false
    @FocusState var focused: Bool
    var body: some View {
        Group {
            if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 13, design: mono ? .monospaced : .default))
        .foregroundStyle(J.ink(theme))
        .focused($focused)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.28)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(focused ? J.cta(theme).opacity(0.7) : J.hairlineStrong, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Buttons: one primary per view, the rest quiet.
struct JButton: View {
    enum Kind { case primary, secondary, quiet, danger }
    let theme: Theme
    let title: String
    var symbol: String? = nil
    var kind: Kind = .secondary
    var disabled = false
    let action: () -> Void
    @State var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 12.5, weight: kind == .primary ? .semibold : .medium))
            }
            .foregroundStyle(fg)
            .padding(.horizontal, kind == .quiet ? 4 : 13).padding(.vertical, 7)
            .background(Capsule().fill(bg))
            .overlay(Capsule().stroke(kind == .secondary ? J.hairlineStrong : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
    private var fg: Color {
        switch kind {
        case .primary: return .black.opacity(0.88)
        case .danger: return J.warn
        case .quiet: return hover ? J.ink(theme) : J.mute(theme)
        case .secondary: return J.ink(theme)
        }
    }
    private var bg: Color {
        switch kind {
        case .primary: return J.cta(theme).opacity(hover ? 0.9 : 1)
        case .secondary, .danger: return hover ? J.raise2 : J.raise
        case .quiet: return .clear
        }
    }
}

/// A keyboard key, shown inline where a shortcut exists.
struct Keycap: View {
    let theme: Theme
    let keys: String
    var body: some View {
        Text(keys).font(.system(size: 10.5, weight: .medium, design: .rounded)).foregroundStyle(J.body(theme))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(J.raise2))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(J.hairline, lineWidth: 1))
    }
}

/// "On" / "Needs you": a dot and a word.
struct JStatus: View {
    let theme: Theme
    let ok: Bool
    let text: String
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(ok ? J.good : J.warn).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(ok ? J.body(theme) : J.warn)
        }
    }
}

/// A page heading and its one-line purpose.
struct JPageTitle: View {
    let theme: Theme
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(Ob.heading(theme, 28)).foregroundStyle(J.ink(theme))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(J.mute(theme)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }
}

/// A small heading above a group of cards.
struct JGroupLabel: View {
    let theme: Theme
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(J.mute(theme)).padding(.top, 6)
    }
}

/// A scroll view, except in snapshots (which can't draw scrolling content), where it lays out plainly.
struct MaybeScroll<Content: View>: View {
    let scrolls: Bool
    @ViewBuilder let content: Content
    var body: some View {
        if scrolls { ScrollView { content }.scrollIndicators(.never) }
        else { VStack(spacing: 0) { content; Spacer(minLength: 0) }.frame(maxHeight: .infinity, alignment: .top).clipped() }
    }
}
