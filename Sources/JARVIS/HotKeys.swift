#if os(macOS)
import AppKit
import Carbon.HIToolbox

/// System-wide shortcuts, without needing Accessibility or Input Monitoring permission:
/// ⌃Space talks to him (pressed again, it ends), and Esc stops him, or cancels a countdown. Esc is
/// claimed only while there's something to stop, so other apps keep it the rest of the time.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    static let talk: UInt32 = 1
    static let stop: UInt32 = 2

    private func install() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr else { return status }
            let n = key.id
            MainActor.assumeIsolated { HotKeys.shared.fire(n) }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// Registers a shortcut; false if another app already has it.
    @discardableResult
    func register(_ n: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> Bool {
        guard refs[n] == nil else { actions[n] = action; return true }
        install()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x4A52_5653, id: n),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[n] = ref
        actions[n] = action
        return true
    }

    func unregister(_ n: UInt32) {
        if let r = refs.removeValue(forKey: n) { UnregisterEventHotKey(r) }
        actions[n] = nil
    }

    func isRegistered(_ n: UInt32) -> Bool { refs[n] != nil }

    private func fire(_ n: UInt32) { actions[n]?() }

    static let spaceKey = kVK_Space
    static let escapeKey = kVK_Escape
    static let control = controlKey
}
#endif
