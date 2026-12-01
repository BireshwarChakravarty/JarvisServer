import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import JarvisCore
import ScreenCaptureKit
import Vision

/// "Read my screen": a screenshot of the front window (or the whole screen), read with Apple's
/// on-device text recognition. The image is also saved for the brain to look at.
enum ScreenReader {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }
    static func ask() { _ = CGRequestScreenCaptureAccess() }

    struct Reading { let app: String; let title: String; let lines: [String]; let imagePath: String }

    static func read(wholeScreen: Bool) async throws -> Reading {
        guard allowed else {
            ask()
            throw ToolKit.Problem("I need Screen Recording permission to see the screen. Allow JARVIS in System Settings › Privacy & Security › Screen & System Audio Recording.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let me = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID = (front?.processIdentifier == me ? nil : front?.processIdentifier)
        let window = content.windows
            .filter { $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.processID == frontPID && $0.frame.width > 120 && $0.frame.height > 80 }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        if !wholeScreen, let w = window {
            filter = SCContentFilter(desktopIndependentWindow: w)
            config.width = Int(w.frame.width * 2); config.height = Int(w.frame.height * 2)
        } else {
            guard let display = content.displays.first else { throw ToolKit.Problem("There's no display to read.") }
            filter = SCContentFilter(display: display, excludingWindows: [])
            config.width = display.width * 2; config.height = display.height * 2
        }
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let path = AppInfo.support.appendingPathComponent("Brain/screen.png")
        if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: path) }
        return Reading(app: window?.owningApplication?.applicationName ?? front?.localizedName ?? "the screen",
                       title: (wholeScreen ? nil : window?.title) ?? "", lines: try text(in: image), imagePath: path.path)
    }

    /// Text in reading order (top to bottom, left to right).
    static func text(in image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let obs = (request.results ?? []).sorted {
            abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01 ? $0.boundingBox.midY > $1.boundingBox.midY : $0.boundingBox.minX < $1.boundingBox.minX
        }
        return obs.compactMap { $0.topCandidates(1).first?.string }
    }
}

/// "Do it for me": looking at an app's controls through Accessibility, and pressing, typing and
/// choosing menu items like a person would.
final class UIControl {
    static let shared = UIControl()

    struct Element {
        let id: Int
        let role: String
        let label: String
        let value: String
        let enabled: Bool
        let secure: Bool
        let ax: AXUIElement
    }

    private(set) var elements: [Element] = []
    private var appPID: pid_t = 0

    static let risky = ["delete", "remove", "erase", "send", "buy", "pay", "purchase", "order", "checkout", "transfer",
                        "submit", "publish", "post", "empty trash", "format", "unsubscribe", "sign out", "log out", "uninstall", "discard"]

    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func string(_ e: AXUIElement, _ name: String) -> String {
        if let s = attr(e, name) as? String { return s }
        if let n = attr(e, name) as? NSNumber { return n.stringValue }
        return ""
    }

    /// The app to act on: a named one (brought forward), or the frontmost app that isn't JARVIS.
    func target(_ name: String?) throws -> NSRunningApplication {
        let me = ProcessInfo.processInfo.processIdentifier
        if let name, !name.isEmpty {
            let n = name.lowercased()
            if let app = NSWorkspace.shared.runningApplications.first(where: { ($0.localizedName ?? "").lowercased() == n })
                ?? NSWorkspace.shared.runningApplications.first(where: { ($0.localizedName ?? "").lowercased().contains(n) && $0.activationPolicy == .regular }) {
                app.activate()
                return app
            }
            throw ToolKit.Problem("\(name) isn't open.")
        }
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != me { return f }
        if let other = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.processIdentifier != me && $0.isActive }) { return other }
        throw ToolKit.Problem("Which app should I use?")
    }

    static let interesting: Set<String> = ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
                                          "AXMenuButton", "AXLink", "AXComboBox", "AXSlider", "AXSearchField", "AXStaticText",
                                          "AXTab", "AXCell", "AXDisclosureTriangle", "AXSegmentedControl", "AXIncrementor"]

    /// What's in the app's front window, numbered so the brain can say "click #12".
    func look(app name: String?) throws -> String {
        guard Accessibility.trusted else {
            Accessibility.ask()
            throw ToolKit.Problem("I need Accessibility permission to use other apps. Allow JARVIS in System Settings › Privacy & Security › Accessibility.")
        }
        let app = try target(name)
        appPID = app.processIdentifier
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 2)
        let window = UIControl.element(root, kAXFocusedWindowAttribute) ?? UIControl.element(root, kAXMainWindowAttribute)
        var found: [Element] = []
        func walk(_ e: AXUIElement, depth: Int) {
            guard depth < 14, found.count < 220 else { return }
            let role = UIControl.string(e, kAXRoleAttribute)
            if UIControl.interesting.contains(role) {
                let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, "AXPlaceholderValue"]
                    .map { UIControl.string(e, $0) }.first { !$0.isEmpty } ?? ""
                var value = UIControl.string(e, kAXValueAttribute)
                if value.count > 80 { value = String(value.prefix(80)) + "…" }
                let enabled = (UIControl.attr(e, kAXEnabledAttribute) as? Bool) ?? true
                let secure = UIControl.string(e, kAXSubroleAttribute) == "AXSecureTextField"
                if !(role == "AXStaticText" && value.isEmpty && label.isEmpty) {
                    found.append(Element(id: found.count + 1, role: role, label: label, value: secure ? "" : value, enabled: enabled, secure: secure, ax: e))
                }
            }
            for child in (UIControl.attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth: depth + 1) }
        }
        if let window { walk(window, depth: 0) }
        elements = found
        let title = window.map { UIControl.string($0, kAXTitleAttribute) } ?? ""
        let lines = found.map { el -> String in
            let kind = el.role.replacingOccurrences(of: "AX", with: "").lowercased()
            var s = "#\(el.id) \(el.secure ? "password field" : kind)"
            if !el.label.isEmpty { s += " \"\(el.label)\"" }
            if !el.value.isEmpty { s += " = \"\(el.value)\"" }
            if !el.enabled { s += " (disabled)" }
            return s
        }
        return "\(app.localizedName ?? "App")\(title.isEmpty ? "" : " — \(title)"): \(found.count) controls\n" + lines.joined(separator: "\n")
    }

    /// "#12", "12" or words from a control's label.
    func find(_ target: String) throws -> Element {
        if elements.isEmpty { _ = try look(app: nil) }
        let t = target.trimmingCharacters(in: .whitespaces)
        if let n = Int(t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))), let e = elements.first(where: { $0.id == n }) { return e }
        let low = t.lowercased()
        if let e = elements.first(where: { $0.label.lowercased() == low && $0.enabled }) ?? elements.first(where: { $0.label.lowercased().contains(low) && $0.enabled })
            ?? elements.first(where: { $0.value.lowercased().contains(low) && $0.enabled }) { return e }
        throw ToolKit.Problem("I can't find \"\(target)\". Look at the window again (ui_look) for the current controls.")
    }

    static func isRisky(_ label: String) -> Bool {
        let l = label.lowercased()
        return UIControl.risky.contains { l.contains($0) }
    }

    func click(_ e: Element) -> String {
        if AXUIElementPerformAction(e.ax, kAXPressAction as CFString) == .success { return "Pressed \(e.label.isEmpty ? "#\(e.id)" : e.label)." }
        // not pressable through Accessibility: click its middle
        if let p = position(e) {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                usleep(40_000)
            }
            return "Clicked \(e.label.isEmpty ? "#\(e.id)" : e.label)."
        }
        return "I couldn't press that."
    }

    private func position(_ e: Element) -> CGPoint? {
        guard let pv = UIControl.attr(e.ax, kAXPositionAttribute), let sv = UIControl.attr(e.ax, kAXSizeAttribute),
              CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    }

    /// Types text, into a control if given (never into a password field).
    func type(_ text: String, into target: String?) throws -> String {
        if let target, !target.isEmpty {
            let e = try find(target)
            if e.secure { throw ToolKit.Problem("That's a password field; I don't type passwords.") }
            AXUIElementSetAttributeValue(e.ax, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            usleep(150_000)
        } else if let focused = focusedElement(), UIControl.string(focused, kAXSubroleAttribute) == "AXSecureTextField" {
            throw ToolKit.Problem("The cursor is in a password field; I don't type passwords.")
        }
        // insert straight into the focused text (no keystrokes needed); keystrokes only where that isn't possible
        if let f = focusedElement() {
            var settable: DarwinBoolean = false
            if AXUIElementIsAttributeSettable(f, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue,
               AXUIElementSetAttributeValue(f, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
                return "Typed \(text.count) characters."
            }
        }
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        UIControl.typeKeys(text)
        return "Typed \(text.count) characters."
    }

    private func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        return UIControl.element(system, kAXFocusedUIElementAttribute)
    }

    static func typeKeys(_ text: String) {
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(units.count, i + 16)])
            for down in [true, false] {
                let ev = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                chunk.withUnsafeBufferPointer { ev?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                ev?.post(tap: .cghidEventTap)
            }
            usleep(12_000)
            i += 16
        }
    }

    static let keyCodes: [String: Int] = [
        "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "backspace": kVK_Delete,
        "escape": kVK_Escape, "esc": kVK_Escape, "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "forwarddelete": kVK_ForwardDelete,
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
        "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
        "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U,
        "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6,
        "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash,
    ]

    /// "cmd+shift+s", "return", "escape".
    func key(_ combo: String) throws -> String {
        let parts = combo.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map(String.init)
        guard let last = parts.last, let code = UIControl.keyCodes[last] else { throw ToolKit.Problem("I don't know the key \(combo).") }
        var flags: CGEventFlags = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: throw ToolKit.Problem("I don't know the modifier \(m).")
            }
        }
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        for down in [true, false] {
            let ev = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
            ev?.flags = flags
            ev?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        return "Pressed \(combo)."
    }

    /// "File > Export…" in the app's menu bar.
    func menu(_ path: String, app name: String?, allowRisky: Bool = false) throws -> String {
        guard Accessibility.trusted else { Accessibility.ask(); throw ToolKit.Problem("I need Accessibility permission to use menus.") }
        let app = try target(name)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar = UIControl.element(root, kAXMenuBarAttribute) else { throw ToolKit.Problem("\(app.localizedName ?? "That app") has no menu bar.") }
        let names = path.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var current = bar
        for (i, n) in names.enumerated() {
            var items = (UIControl.attr(current, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            // a menu bar item's children are a menu whose children are the items
            if i > 0, items.count == 1, UIControl.string(items[0], kAXRoleAttribute) == "AXMenu" {
                items = (UIControl.attr(items[0], kAXChildrenAttribute) as? [AXUIElement]) ?? []
            }
            func title(_ e: AXUIElement) -> String { UIControl.string(e, kAXTitleAttribute).lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "") }
            let want = n.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
            guard let item = items.first(where: { title($0) == want }) ?? items.first(where: { title($0).hasPrefix(want) }) else {
                throw ToolKit.Problem("There's no \"\(n)\" in that menu. It has: \(items.map { UIControl.string($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.joined(separator: ", ")).")
            }
            if i == names.count - 1 {
                if UIControl.isRisky(title(item)) && !allowRisky { throw ToolKit.Problem("That menu item needs your yes first.") }
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                return "Chose \(path)."
            }
            AXUIElementPerformAction(item, kAXPressAction as CFString)
            usleep(250_000)
            current = item
        }
        return "Chose \(path)."
    }
}
