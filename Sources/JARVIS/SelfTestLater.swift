import AppKit
import AVFoundation
import Foundation
import JarvisCore

/// The 3.5 and 3.6 checks that can run without a camera or a home.
extension SelfTest {
    static func camera() async {
        let hand: Gesture.Hand = ["wrist": .init(0.5, 0.2),
            "indexMcp": .init(0.44, 0.4), "indexPip": .init(0.44, 0.5), "indexTip": .init(0.44, 0.62),
            "middleMcp": .init(0.5, 0.4), "middlePip": .init(0.5, 0.5), "middleTip": .init(0.5, 0.62),
            "ringMcp": .init(0.56, 0.4), "ringPip": .init(0.56, 0.5), "ringTip": .init(0.56, 0.62),
            "littleMcp": .init(0.61, 0.4), "littlePip": .init(0.61, 0.5), "littleTip": .init(0.61, 0.62),
            "thumbMp": .init(0.4, 0.3), "thumbIp": .init(0.34, 0.36), "thumbTip": .init(0.28, 0.42)]
        let logic = Gesture.classify(hand) == .openPalm
        if Camera.available {
            record("camera", logic ? .pass : .fail, "a camera is present; gesture logic \(logic ? "ok" : "wrong")")
        } else {
            record("camera", logic ? .skip : .fail, "no camera on this Mac (gesture, presence and face-match logic are unit-tested)")
        }
    }

    static func home() async {
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m9.json")), timers: Timers())
        let (t, err) = await kit.run("home", ["list": true], caller: .local)
        let ok = !err && (t.contains("Home shortcuts") || t.contains("no home shortcuts"))
        let match = ShortcutMatch.best("turn off the living room lights", among: ["Living Room Lights On", "Living Room Lights Off"]) == "Living Room Lights Off"
        record("home", ok && match ? .pass : .fail, "\(t.prefix(200)); matching \(match ? "ok" : "wrong")")
    }
}

/// 3.7: the iPhone companion's web server, end to end over the network stack.
extension SelfTest {
    static func companion() async {
        let c = Companion.shared
        c.answer = { text in "Answer to: \(text)" }
        c.history = { [History.Entry(you: "earlier question", jarvis: "earlier answer", via: "local")] }
        do { try c.start(port: 0) } catch { record("companion", .fail, "server didn't start: \(error.localizedDescription)"); return }
        defer { c.stop() }
        let base = "http://127.0.0.1:\(c.port)"
        func call(_ path: String, method: String = "GET", token: String? = nil, body: JSON? = nil) async -> (Int, String) {
            var r = URLRequest(url: URL(string: base + path)!)
            r.httpMethod = method
            r.timeoutInterval = 10
            if let token { r.setValue(token, forHTTPHeaderField: "X-Jarvis-Token") }
            if let body { r.httpBody = body.data; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return (0, "") }
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: d, as: UTF8.self))
        }
        var problems: [String] = []
        let page = await call("/")
        if page.0 != 200 || !page.1.contains("J.A.R.V.I.S.") { problems.append("page \(page.0)") }
        let noToken = await call("/api/ask", method: "POST", body: ["text": "hello"])
        if noToken.0 != 401 { problems.append("unpaired request got \(noToken.0)") }
        let wrong = await call("/api/ping", token: "not-the-code")
        if wrong.0 != 401 { problems.append("wrong code got \(wrong.0)") }
        let ping = await call("/api/ping", token: c.token)
        if ping.0 != 200 { problems.append("ping \(ping.0)") }
        let ask = await call("/api/ask", method: "POST", token: c.token, body: ["text": "what's the time"])
        let answer = JSON.parse(ask.1)?["answer"]?.string ?? ""
        if ask.0 != 200 || answer != "Answer to: what's the time" { problems.append("ask \(ask.0): \(ask.1.prefix(120))") }
        let hist = await call("/api/history", token: c.token)
        if hist.0 != 200 || !hist.1.contains("earlier answer") { problems.append("history \(hist.0)") }
        let missing = await call("/nothing")
        if missing.0 != 404 { problems.append("missing page got \(missing.0)") }
        let qr = Companion.qr(c.url(host: "192.168.1.2")) != nil
        if !qr { problems.append("no QR code") }
        let (local, tail) = Companion.addresses()
        record("companion", problems.isEmpty ? .pass : .fail,
               problems.isEmpty ? "page, pairing (401 without the code), ask → \"\(answer)\", history, QR; addresses: \(local.count) local, \(tail.count) Tailscale"
                                : problems.joined(separator: "; "))
    }
}

/// "Read the whole document": files by path (PDF, scanned PDF, RTF) and the document behind Preview's window.
extension SelfTest {
    static func documents() async {
        let dir = tempDir()
        var problems: [String] = [], notes: [String] = []
        let kit = ToolKit(memory: Memory(url: dir.appendingPathComponent("m10.json")), timers: Timers())
        // a PDF wraps its lines, so compare with the line breaks folded into spaces
        func flat(_ t: String) -> String { t.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" }).joined(separator: " ") }

        // a two-page PDF with real text
        let pdfURL = dir.appendingPathComponent("Lease agreement.pdf")
        makePDF(pdfURL, pages: ["Clause 1. The tenant pays rent of 42000 rupees on the first of each month.",
                                "Clause 2. Either party may end this lease with sixty days notice in writing."], asImages: false)
        let (oneRaw, e1) = await kit.run("read_document", ["path": .string(pdfURL.path)], caller: .local)
        let one = flat(oneRaw)
        if e1 || !one.contains("42000 rupees") || !one.contains("sixty days notice") || !one.contains("2 pages") { problems.append("PDF: \(one.prefix(200))") }
        else { notes.append("PDF (2 pages, both read)") }

        // a scanned PDF: text only as pictures, so it must be recognised
        let scanURL = dir.appendingPathComponent("Scanned letter.pdf")
        makePDF(scanURL, pages: ["INVOICE NUMBER 7731 TOTAL DUE 1250"], asImages: true)
        let (scanRaw, e2) = await kit.run("read_document", ["path": .string(scanURL.path)], caller: .local)
        let scan = flat(scanRaw)
        if e2 || !scan.contains("7731") { problems.append("scanned PDF: \(scan.prefix(200))") } else { notes.append("scanned PDF (recognised)") }

        // RTF, as Word and TextEdit save
        let rtfURL = dir.appendingPathComponent("Notes.rtf")
        let rtf = NSAttributedString(string: "Meeting notes: launch moves to Thursday at 15:00.")
        if let d = try? rtf.data(from: NSRange(location: 0, length: rtf.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            try? d.write(to: rtfURL)
        }
        let (r3Raw, e3) = await kit.run("read_document", ["path": .string(rtfURL.path)], caller: .local)
        let r3 = flat(r3Raw)
        if e3 || !r3.contains("Thursday at 15:00") { problems.append("RTF: \(r3.prefix(200))") } else { notes.append("RTF") }

        // the real thing: the document open in the front window
        if Accessibility.trusted {
            DocumentReader.FrontApp.shared.start()
            _ = try? await NSWorkspace.shared.open([pdfURL], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"), configuration: NSWorkspace.OpenConfiguration())
            await sleep(4)
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Preview").first?.activate()
            await sleep(1.5)
            let (frontRaw, e4) = await kit.run("read_document", [:], caller: .local)
            let front = flat(frontRaw)
            if e4 || !front.contains("sixty days notice") { problems.append("front window (Preview): \(front.prefix(200))") }
            else { notes.append("the document open in Preview") }
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Preview").first?.terminate()
        } else {
            notes.append("front window not checked (no Accessibility for this test process)")
        }
        record("documents", problems.isEmpty ? .pass : .fail, problems.isEmpty ? notes.joined(separator: "; ") : problems.joined(separator: "; "))
    }

    /// A PDF with one page per string: as real text, or as pictures of text (like a scan).
    static func makePDF(_ url: URL, pages: [String], asImages: Bool) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        for text in pages {
            ctx.beginPDFPage(nil)
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black]
            if asImages {
                let img = NSImage(size: NSSize(width: 1224, height: 300), flipped: false) { r in
                    NSColor.white.setFill(); r.fill()
                    NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
                        .draw(in: r.insetBy(dx: 40, dy: 60))
                    return true
                }
                img.draw(in: NSRect(x: 0, y: 600, width: 612, height: 150))
            } else {
                NSAttributedString(string: text, attributes: attrs).draw(in: NSRect(x: 60, y: 560, width: 492, height: 160))
            }
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
