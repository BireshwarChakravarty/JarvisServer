import AppKit
import ApplicationServices
import Foundation
import JarvisCore
import PDFKit
import Vision

/// "Read the whole document": finds the file behind the window in front of you (Preview, Pages,
/// Word, TextEdit and most document apps say which file they show) and reads all of it, not just
/// what's on screen. PDFs, Word, RTF, text, web pages and images (by text recognition); Pages,
/// Numbers and Keynote by exporting a PDF copy first.
enum DocumentReader {
    struct Result { let name: String; let path: String; let kind: String; let pages: Int?; let text: String }

    /// The app you were last using (not JARVIS itself, even with his command bar open).
    final class FrontApp {
        static let shared = FrontApp()
        private(set) var last: NSRunningApplication?
        private var observer: Any?
        func start() {
            let me = ProcessInfo.processInfo.processIdentifier
            if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != me { last = f }
            observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != me { self?.last = app }
            }
        }
        var current: NSRunningApplication? {
            let me = ProcessInfo.processInfo.processIdentifier
            if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != me { return f }
            return last
        }
    }

    static let browsers = ["com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome", "company.thebrowser.Browser": "Arc",
                           "com.microsoft.edgemac": "Microsoft Edge", "com.brave.Browser": "Brave Browser"]

    /// What the front window shows: a file, or a web page.
    enum Source { case file(URL), web(String, String), none(String) }

    static func frontSource() -> Source {
        guard let app = FrontApp.shared.current else { return .none("I can't tell which app you're using.") }
        let name = app.localizedName ?? "that app"
        if let id = app.bundleIdentifier, let browser = browsers[id] {
            let script = id == "com.apple.Safari"
                ? "tell application \"Safari\" to return (URL of front document) & \"\\n\" & (name of front document)"
                : "tell application \"\(browser)\" to return (URL of active tab of front window) & \"\\n\" & (title of active tab of front window)"
            let r = appleScript(script)
            let parts = r.out.components(separatedBy: "\n")
            if r.ok, let u = parts.first, !u.isEmpty { return .web(u, parts.dropFirst().joined(separator: " ")) }
        }
        // most document apps publish their file through Accessibility
        if Accessibility.trusted {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            var win: CFTypeRef?
            if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &win) == .success, let w = win,
               CFGetTypeID(w) == AXUIElementGetTypeID() {
                var doc: CFTypeRef?
                if AXUIElementCopyAttributeValue(w as! AXUIElement, kAXDocumentAttribute as CFString, &doc) == .success,
                   let s = doc as? String, let url = URL(string: s), url.isFileURL {
                    return .file(url)
                }
            }
        }
        // AppleScript, for apps that say it there
        for (bundle, appName) in ["com.apple.Preview": "Preview", "com.apple.TextEdit": "TextEdit", "com.microsoft.Word": "Microsoft Word",
                                  "com.apple.iWork.Pages": "Pages", "com.apple.iWork.Numbers": "Numbers", "com.apple.iWork.Keynote": "Keynote"]
            where app.bundleIdentifier == bundle {
            let r = appleScript(appName == "Microsoft Word"
                                ? "tell application \"Microsoft Word\" to return POSIX path of (full name of active document)"
                                : "tell application \"\(appName)\" to return POSIX path of (file of front document as alias)")
            if r.ok, !r.out.isEmpty { return .file(URL(fileURLWithPath: r.out)) }
        }
        return .none("\(name) doesn't say which file it's showing. Tell me its name, or use “read my screen” for what's visible.")
    }

    /// Reads a whole file.
    static func read(_ url: URL, maxPages: Int = 60) throws -> Result {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: url.path) else {
            throw ToolKit.Problem("I can't open \(url.lastPathComponent). If it's in a protected folder, JARVIS needs Full Disk Access (Settings › Permissions).")
        }
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        switch ext {
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { throw ToolKit.Problem("\(name) isn't a PDF I can open.") }
            if pdf.isLocked { throw ToolKit.Problem("\(name) is password-protected. Unlock it in Preview first.") }
            var text = pdf.string ?? ""
            var kind = "PDF"
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 * min(pdf.pageCount, 3) {
                // a scan: recognise the text page by page
                text = (0..<min(pdf.pageCount, maxPages)).compactMap { i -> String? in
                    guard let page = pdf.page(at: i) else { return nil }
                    let box = page.bounds(for: .mediaBox)
                    let scale = 2200 / max(box.width, box.height)
                    let img = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                    return "— Page \(i + 1) —\n" + ((try? ScreenReader.text(in: cg))?.joined(separator: "\n") ?? "")
                }.joined(separator: "\n\n")
                kind = "scanned PDF (text recognised on this Mac)"
            }
            return Result(name: name, path: url.path, kind: kind, pages: pdf.pageCount, text: text)
        case "pages", "numbers", "key":
            let app = ext == "pages" ? "Pages" : (ext == "numbers" ? "Numbers" : "Keynote")
            let out = AppInfo.support.appendingPathComponent("Brain/\(url.deletingPathExtension().lastPathComponent).pdf")
            try? fm.removeItem(at: out)
            let esc = { (p: String) in p.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
            let r = appleScript("""
                tell application "\(app)"
                    set d to open POSIX file "\(esc(url.path))"
                    export d to POSIX file "\(esc(out.path))" as PDF
                end tell
                """, timeout: 60)
            guard r.ok, fm.fileExists(atPath: out.path) else { throw ToolKit.Problem("\(app) didn't let me export \(name): \(r.err.prefix(120))") }
            let pdf = try read(out, maxPages: maxPages)
            return Result(name: name, path: url.path, kind: "\(app) document", pages: pdf.pages, text: pdf.text)
        case "png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "webp", "bmp":
            guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw ToolKit.Problem("\(name) isn't an image I can open.")
            }
            return Result(name: name, path: url.path, kind: "image (text recognised on this Mac)", pages: nil, text: try ScreenReader.text(in: cg).joined(separator: "\n"))
        case "txt", "md", "markdown", "csv", "tsv", "json", "xml", "log", "swift", "py", "js", "ts", "yaml", "yml", "ini", "conf", "sh":
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) ?? ""
            return Result(name: name, path: url.path, kind: "text", pages: nil, text: text)
        default:
            // Word, RTF, HTML, OpenDocument…: AppKit reads them all
            if let s = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                return Result(name: name, path: url.path, kind: ext.isEmpty ? "document" : ext.uppercased(), pages: nil, text: s.string)
            }
            throw ToolKit.Problem("I can't read \(ext.isEmpty ? "that kind of file" : ".\(ext) files") directly; the brain can still open \(url.path).")
        }
    }

    /// The tool's answer: what it is, then the text (long documents are saved in full for the brain).
    static func describe(_ r: Result, limit: Int = 60000) -> String {
        let words = r.text.split { $0 == " " || $0 == "\n" }.count
        var head = "\(r.name): \(r.kind)"
        if let p = r.pages { head += ", \(p) page\(p == 1 ? "" : "s")" }
        head += ", about \(words) words. File: \(r.path)"
        guard words > 0 else { return head + "\nIt has no readable text." }
        if r.text.count <= limit { return head + "\n\n" + r.text }
        let full = AppInfo.support.appendingPathComponent("Brain/document.txt")
        try? r.text.write(to: full, atomically: true, encoding: .utf8)
        return head + "\n\n" + r.text.prefix(limit) + "\n\n[The document continues; the full text is saved at \(full.path). Read it to go further.]"
    }
}
