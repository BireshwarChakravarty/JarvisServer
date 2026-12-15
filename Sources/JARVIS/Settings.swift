#if os(macOS)
import Foundation
import JarvisKit
import Security

/// What the user chooses. Plain preferences in UserDefaults; the Gemini key in the keychain.
@MainActor
@Observable
final class Settings {
    private let d = UserDefaults.standard

    var address: String { didSet { d.set(address, forKey: "address") } }
    var city: String { didSet { d.set(city, forKey: "city") } }
    var voice: String { didSet { d.set(voice, forKey: "voice") } }
    var muted: Bool { didSet { d.set(muted, forKey: "muted") } }
    /// The optional parts of his voice's setup that Gemini accepts on this key (all, unless a check
    /// found one it refuses).
    var voiceOptions: Set<Live.Option> {
        didSet {
            let off = Live.Option.allCases.filter { !voiceOptions.contains($0) }.map(\.rawValue)
            d.set(off, forKey: "voiceOptionsOff")
        }
    }
    /// First-run setup is done.
    var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    init() {
        address = d.string(forKey: "address") ?? "sir"
        city = d.string(forKey: "city") ?? ""
        voice = d.string(forKey: "voice") ?? "Charon"
        muted = d.bool(forKey: "muted")
        onboarded = d.bool(forKey: "onboarded")
        let off = Set((d.stringArray(forKey: "voiceOptionsOff") ?? []).compactMap(Live.Option.init(rawValue:)))
        voiceOptions = Set(Live.Option.allCases).subtracting(off)
    }

    var character: Character {
        Character(address: address.isEmpty ? "sir" : address, city: city.isEmpty ? nil : city, timeZone: .current)
    }

    // MARK: Gemini key

    private static let service = "JARVIS Gemini key"

    var geminiKey: String? {
        get {
            if let env = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !env.isEmpty { return env }
            if ProcessInfo.processInfo.environment["JARVIS_LIVE_URL"] != nil { return "stand-in" }
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service]
            SecItemDelete(base as CFDictionary)
            guard let v = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(v.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
#endif
