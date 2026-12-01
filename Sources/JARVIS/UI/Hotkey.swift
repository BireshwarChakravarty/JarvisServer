import AppKit
import Carbon.HIToolbox

/// Global keyboard shortcuts: ⌥Space to talk, ⌥⌘Space for the command bar. Carbon hot keys need
/// no Accessibility permission.
final class Hotkey {
    /// The talk shortcut's action (kept for the existing caller).
    nonisolated(unsafe) static var handler: (() -> Void)? {
        get { handlers[1] }
        set { handlers[1] = newValue }
    }
    nonisolated(unsafe) static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var installed = false
    private var ref: EventHotKeyRef?
    let id: UInt32
    let label: String

    init(id: UInt32 = 1, label: String = "⌥Space") {
        self.id = id
        self.label = label
    }

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        if !Hotkey.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let which = hk.id
                DispatchQueue.main.async { Hotkey.handlers[which]?() }
                return noErr
            }, 1, &spec, nil, nil)
            Hotkey.installed = true
        }
        let hid = EventHotKeyID(signature: OSType(0x4A525653), id: id)       // 'JRVS'
        let status = RegisterEventHotKey(keyCode, modifiers, hid, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { Log.warn("app", "the \(label) shortcut couldn't be registered (\(status)); another app may use it") }
        else { Log.info("app", "shortcut \(label) ready") }
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
