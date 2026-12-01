import Foundation
import Security
import os

/// Version and build, baked in by the bundle script (Info.plist).
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.0-dev" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "JARVISCommit") as? String ?? "dev" }

    static var support: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JARVIS", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static var logs: URL {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/JARVIS", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// The app's own executable, for launching itself as the brain's tool bridge.
    static var executable: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }
}

/// One log for everything, in ~/Library/Logs/JARVIS/jarvis.log, rotated at 5 MB. Never logs keys.
enum Log {
    private static let queue = DispatchQueue(label: "jarvis.log")
    private static let logger = Logger(subsystem: "com.jarvisassistant.jarvis", category: "app")
    nonisolated(unsafe) static var echo = false          // self-test prints to stdout too
    nonisolated(unsafe) private static var recent: [String] = []

    static var file: URL { AppInfo.logs.appendingPathComponent("jarvis.log") }

    static func info(_ area: String, _ message: String) { write("INFO", area, message) }
    static func warn(_ area: String, _ message: String) { write("WARN", area, message) }
    static func error(_ area: String, _ message: String) { write("ERROR", area, message) }

    static func lines() -> [String] { queue.sync { recent } }

    private static func write(_ level: String, _ area: String, _ message: String) {
        let stamp = Clock.logStamp(Date())
        let line = "\(stamp) \(level) [\(area)] \(message)"
        logger.log("\(line, privacy: .public)")
        if echo { print(line); fflush(stdout) }
        queue.async {
            recent.append(line)
            if recent.count > 400 { recent.removeFirst(recent.count - 400) }
            let url = file
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attrs[.size] as? Int, size > 5_000_000 {
                let old = url.deletingLastPathComponent().appendingPathComponent("jarvis.1.log")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: url, to: old)
            }
            let data = Data((line + "\n").utf8)
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(data); try? h.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}

/// Times shown to the user: 24-hour clock in the Mac's own time zone.
enum Clock {
    static func logStamp(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }
    static func spoken(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEEE d MMMM yyyy, HH:mm"; f.locale = Locale(identifier: "en_GB")
        return f.string(from: d)
    }
    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; f.locale = Locale(identifier: "en_GB")
        return f.string(from: d)
    }
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEEE d MMMM"; f.locale = Locale(identifier: "en_GB")
        return f.string(from: d)
    }
    /// Parses "YYYY-MM-DDTHH:mm" (or with seconds / a space) as local time.
    static func parseLocal(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        for fmt in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mmZ", "yyyy-MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }
}

/// Settings kept in UserDefaults; the Gemini key lives in the Keychain.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    var voice: String { get { d.string(forKey: "voice") ?? "Charon" } set { d.set(newValue, forKey: "voice") } }
    var accent: String { get { d.string(forKey: "accent") ?? "British" } set { d.set(newValue, forKey: "accent") } }
    /// "gemini" (natural voice, needs a key and internet) or "local" (on-device voice and Claude brain).
    var voiceMode: String { get { d.string(forKey: "voiceMode") ?? "gemini" } set { d.set(newValue, forKey: "voiceMode") } }
    var homeCity: String {
        get { d.string(forKey: "homeCity") ?? Settings.cityFromTimeZone() }
        set { d.set(newValue, forKey: "homeCity") }
    }
    var newsRegion: String { get { d.string(forKey: "newsRegion") ?? (Locale.current.region?.identifier ?? "IN") } set { d.set(newValue, forKey: "newsRegion") } }
    var userName: String { get { d.string(forKey: "userName") ?? "" } set { d.set(newValue, forKey: "userName") } }
    var address: String { get { d.string(forKey: "address") ?? "sir" } set { d.set(newValue, forKey: "address") } }
    var brainModel: String { get { d.string(forKey: "brainModel") ?? "" } set { d.set(newValue, forKey: "brainModel") } }
    var localVoiceID: String { get { d.string(forKey: "localVoiceID") ?? "" } set { d.set(newValue, forKey: "localVoiceID") } }
    var listening: Bool { get { d.object(forKey: "listening") as? Bool ?? true } set { d.set(newValue, forKey: "listening") } }
    var claudePath: String { get { d.string(forKey: "claudePath") ?? "" } set { d.set(newValue, forKey: "claudePath") } }
    /// "gmail", "mailspring" or "" (not set up).
    var emailProvider: String { get { d.string(forKey: "emailProvider") ?? "" } set { d.set(newValue, forKey: "emailProvider") } }

    // 3.3
    var voiceID: Bool { get { d.bool(forKey: "voiceID") } set { d.set(newValue, forKey: "voiceID") } }
    var voiceIDStrictness: String { get { d.string(forKey: "voiceIDStrictness") ?? "normal" } set { d.set(newValue, forKey: "voiceIDStrictness") } }
    var briefing: Bool { get { d.object(forKey: "briefing") as? Bool ?? true } set { d.set(newValue, forKey: "briefing") } }
    var lastBriefing: Date? { get { d.object(forKey: "lastBriefing") as? Date } set { d.set(newValue, forKey: "lastBriefing") } }

    // 3.5 camera (all off until switched on)
    var camera: Bool { get { d.bool(forKey: "camera") } set { d.set(newValue, forKey: "camera") } }
    var cameraGestures: Bool { get { d.object(forKey: "cameraGestures") as? Bool ?? true } set { d.set(newValue, forKey: "cameraGestures") } }
    var cameraOnlyOwner: Bool { get { d.bool(forKey: "cameraOnlyOwner") } set { d.set(newValue, forKey: "cameraOnlyOwner") } }

    // 3.6 home
    var homeFolder: String { get { d.string(forKey: "homeFolder") ?? "Home" } set { d.set(newValue, forKey: "homeFolder") } }

    /// The first-run setup has been completed.
    var onboarded: Bool { get { d.bool(forKey: "onboarded") } set { d.set(newValue, forKey: "onboarded") } }

    // 3.7 iPhone companion (off until switched on)
    var companion: Bool { get { d.bool(forKey: "companion") } set { d.set(newValue, forKey: "companion") } }

    // the look (3.1)
    var theme: String { get { d.string(forKey: "theme") ?? "dotmatrix" } set { d.set(newValue, forKey: "theme") } }
    var popUp: Bool { get { d.object(forKey: "popUp") as? Bool ?? true } set { d.set(newValue, forKey: "popUp") } }
    var hotkey: Bool { get { d.object(forKey: "hotkey") as? Bool ?? true } set { d.set(newValue, forKey: "hotkey") } }
    var sounds: Bool { get { d.object(forKey: "sounds") as? Bool ?? true } set { d.set(newValue, forKey: "sounds") } }
    var bootSequence: Bool { get { d.object(forKey: "bootSequence") as? Bool ?? true } set { d.set(newValue, forKey: "bootSequence") } }

    static func cityFromTimeZone() -> String {
        let id = TimeZone.current.identifier
        if id == "Asia/Calcutta" || id == "Asia/Kolkata" { return "Kolkata" }
        // "Europe/London" → London; zones that aren't places ("GMT", "Etc/UTC") → London
        guard id.contains("/"), !id.hasPrefix("Etc/") else { return "London" }
        return id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "London"
    }

    // MARK: Gemini key (Keychain)

    private static let service = "JARVIS Gemini API Key"

    var geminiKey: String? {
        if let env = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !env.isEmpty { return env }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Settings.service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        let k = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }

    func setGeminiKey(_ key: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Settings.service]
        SecItemDelete(base as CFDictionary)
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccount as String] = "gemini"
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Runs a command and returns its output (for osascript, open, pmset, shortcuts…).
@discardableResult
func shell(_ path: String, _ args: [String], input: String? = nil, timeout: TimeInterval = 20) -> (status: Int32, out: String, err: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe(), err = Pipe()
    p.standardOutput = out; p.standardError = err
    let inPipe = Pipe()
    p.standardInput = inPipe
    do { try p.run() } catch { return (-1, "", error.localizedDescription) }
    if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)) }
    try? inPipe.fileHandleForWriting.close()
    let deadline = Date().addingTimeInterval(timeout)
    var outData = Data(), errData = Data()
    let group = DispatchGroup()
    group.enter(); DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    group.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    while p.isRunning && Date() < deadline { usleep(20_000) }
    if p.isRunning { p.terminate() }
    _ = group.wait(timeout: .now() + 2)
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

/// Runs AppleScript through osascript (so a slow app can't freeze JARVIS).
@discardableResult
func appleScript(_ source: String, timeout: TimeInterval = 15) -> (ok: Bool, out: String, err: String) {
    let r = shell("/usr/bin/osascript", ["-e", source], timeout: timeout)
    return (r.status == 0, r.out, r.err)
}

extension String {
    /// Safe inside an AppleScript string literal.
    var appleScriptQuoted: String {
        "\"" + replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
