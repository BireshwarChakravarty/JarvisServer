#if os(macOS)
import AppKit
import ApplicationServices
import Contacts
import EventKit
import JarvisKit
import SwiftUI

/// What his hands are allowed to touch on this Mac, each with its state and a button that asks
/// macOS for it (or opens the right page of System Settings if it was turned down before).
enum HandsAccess: String, CaseIterable, Identifiable {
    case calendars, reminders, contacts, accessibility, screen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calendars: return "Calendars"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .accessibility: return "Other apps' controls"
        case .screen: return "Seeing the screen"
        }
    }

    var why: String {
        switch self {
        case .calendars: return "Your day, and adding events."
        case .reminders: return "Reading, adding and ticking off reminders."
        case .contacts: return "Finding who to message or email."
        case .accessibility: return "Pressing buttons and typing in other apps (Accessibility)."
        case .screen: return "Looking at what's on screen when you ask (Screen Recording)."
        }
    }

    var symbol: String {
        switch self {
        case .calendars: return "calendar"
        case .reminders: return "checklist"
        case .contacts: return "person.crop.circle"
        case .accessibility: return "cursorarrow.click.2"
        case .screen: return "rectangle.dashed.badge.record"
        }
    }

    @MainActor var allowed: Bool {
        switch self {
        case .calendars: return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders: return EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .authorized
        case .accessibility: return AXIsProcessTrusted()
        case .screen: return CGPreflightScreenCaptureAccess()
        }
    }

    /// Whether macOS will still show its own question (otherwise: System Settings).
    @MainActor private var canAsk: Bool {
        switch self {
        case .calendars: return EKEventStore.authorizationStatus(for: .event) == .notDetermined
        case .reminders: return EKEventStore.authorizationStatus(for: .reminder) == .notDetermined
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .notDetermined
        case .accessibility, .screen: return false
        }
    }

    private var pane: String {
        switch self {
        case .calendars: return "Privacy_Calendars"
        case .reminders: return "Privacy_Reminders"
        case .contacts: return "Privacy_Contacts"
        case .accessibility: return "Privacy_Accessibility"
        case .screen: return "Privacy_ScreenCapture"
        }
    }

    @MainActor func ask() {
        if canAsk {
            switch self {
            case .calendars: EKEventStore().requestFullAccessToEvents { @Sendable _, _ in }
            case .reminders: EKEventStore().requestFullAccessToReminders { @Sendable _, _ in }
            case .contacts: CNContactStore().requestAccess(for: .contacts) { @Sendable _, _ in }
            default: break
            }
            return
        }
        switch self {
        case .accessibility: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screen: _ = CGRequestScreenCaptureAccess()
        default: break
        }
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
}

/// The list, live: it notices when you turn something on in System Settings.
struct HandsAccessView: View {
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 8) {
                ForEach(HandsAccess.allCases) { a in
                    let on = a.allowed
                    HStack(spacing: 12) {
                        Image(systemName: a.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(on ? t.c(\.him) : t.c(\.dim))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.title).font(t.medium(14)).foregroundStyle(t.c(\.text))
                            Text(a.why).font(t.body(12)).foregroundStyle(t.c(\.dim))
                        }
                        Spacer(minLength: 8)
                        if on {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .font(t.medium(12)).foregroundStyle(t.c(\.him))
                        } else {
                            Button("Allow") { a.ask() }
                                .buttonStyle(PillButton(fill: t.c(\.surface), text: t.c(\.text), line: t.c(\.hairline)))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(t.c(\.surface).opacity(0.6)))
                }
            }
        }
    }
}
#endif
