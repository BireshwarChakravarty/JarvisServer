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
