#if os(macOS)
import Foundation

/// A plain log at ~/Library/Logs/JARVIS/jarvis.log: what he heard, decided and did, for diagnosing
/// problems on a real Mac and for the build's end-to-end checks. Never audio, never keys.
enum Log {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/JARVIS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("jarvis.log")
    }()
    private static let queue = DispatchQueue(label: "jarvis.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func info(_ area: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(area)] \(message)\n"
        queue.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
#endif
