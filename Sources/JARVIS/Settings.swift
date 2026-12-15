#if os(macOS)
import Foundation
import JarvisKit
import Security

/// What the user chooses. Plain preferences in UserDefaults.
@MainActor
@Observable
final class Settings {
    private let d = UserDefaults.standard

    var address: String { didSet { d.set(address, forKey: "address") } }
    var city: String { didSet { d.set(city, forKey: "city") } }
    /// His voice: one of Kokoro's British voices (George, Lewis, Daniel, Fable).
    var voice: String { didSet { d.set(voice, forKey: "kokoroVoice") } }
    /// How fast he speaks (1 is natural).
    var speed: Double { didSet { d.set(speed, forKey: "voiceSpeed") } }
    /// Which Claude model is his mind: "sonnet" (quick) or "opus" (deepest).
    var model: String { didSet { d.set(model, forKey: "brainModel") } }
    var muted: Bool { didSet { d.set(muted, forKey: "muted") } }
    /// First-run setup is done.
    var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    init() {
        address = d.string(forKey: "address") ?? "sir"
        city = d.string(forKey: "city") ?? ""
        voice = Kokoro.voice(named: d.string(forKey: "kokoroVoice") ?? "George").name
        speed = d.object(forKey: "voiceSpeed") as? Double ?? 1.0
        model = d.string(forKey: "brainModel") ?? "sonnet"
        muted = d.bool(forKey: "muted")
        onboarded = d.bool(forKey: "onboarded")
        Self.forgetGeminiKey()
    }

    var character: Character {
        Character(address: address.isEmpty ? "sir" : address, city: city.isEmpty ? nil : city, timeZone: .current)
    }

    /// Earlier versions kept a Gemini key in the keychain; it's no longer used, so it's removed.
    private static func forgetGeminiKey() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "JARVIS Gemini key"]
        SecItemDelete(q as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "voiceOptionsOff")
        UserDefaults.standard.removeObject(forKey: "voice")
    }
}
#endif
