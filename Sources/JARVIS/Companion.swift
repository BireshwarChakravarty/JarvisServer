import AppKit
import CoreImage
import Darwin
import Foundation
import JarvisCore
import Network

/// The iPhone companion: a small web app JARVIS serves to your phone (at home, or anywhere through
/// Tailscale). Type or dictate a request; the answer shows on the phone and can be read aloud there.
/// Every request must carry the private pairing code from the QR code in Settings.
final class Companion {
    static let shared = Companion()
    static let defaultPort: UInt16 = 7700

    /// Answers a request (set by the app): (text) → reply.
    var answer: ((String) async -> String)?
    var history: (() -> [History.Entry])?
    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private var failures: [Date] = []
    private let lock = NSLock()

    var token: String {
        if let t = UserDefaults.standard.string(forKey: "companionToken"), t.count >= 20 { return t }
        let t = Gmail.randomString(28)
        UserDefaults.standard.set(t, forKey: "companionToken")
        return t
    }

    func newToken() {
        UserDefaults.standard.removeObject(forKey: "companionToken")
        _ = token
    }

    var running: Bool { listener != nil }

    func start(port wanted: UInt16 = Companion.defaultPort) throws {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: wanted) ?? .any)
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { st in
            switch st {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        l.start(queue: .global())
        _ = ready.wait(timeout: .now() + 3)
        guard let p = l.port?.rawValue else { l.cancel(); throw ToolKit.Problem("The companion couldn't open port \(wanted).") }
        port = p
        listener = l
        Log.info("companion", "companion ready on port \(p)")
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: addresses and QR code

    /// This Mac's addresses: on the local network, and on Tailscale (100.x) if it's running.
    static func addresses() -> (local: [String], tailscale: [String]) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return ([], []) }
        defer { freeifaddrs(head) }
        var local: [String] = [], tail: [String] = []
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            let ifa = a.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET), (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (ifa.ifa_flags & UInt32(IFF_UP)) != 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                let ip = String(cString: host)
                if ip.hasPrefix("100.") { tail.append(ip) }
                else if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") { local.append(ip) }
            }
            p = ifa.ifa_next
        }
        return (Array(Set(local)).sorted(), Array(Set(tail)).sorted())
    }

    func url(host: String) -> String { "http://\(host):\(port == 0 ? Companion.defaultPort : port)/#t=\(token)" }

    static func qr(_ text: String, size: CGFloat = 220) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: size / out.extent.width, y: size / out.extent.height))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    // MARK: HTTP

    private func serve(_ c: NWConnection) {
        c.start(queue: .global())
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = HTTPRequest(buf) {
                Task { await self.respond(req, on: c) }
            } else if done || error != nil || buf.count > 1_000_000 {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private func send(_ c: NWConnection, status: Int, type: String, body: Data) {
        let reason = [200: "OK", 401: "Unauthorized", 404: "Not Found", 429: "Too Many Requests", 400: "Bad Request"][status] ?? "OK"
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        head += "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    private func json(_ c: NWConnection, _ j: JSON, status: Int = 200) {
        send(c, status: status, type: "application/json", body: j.data)
    }

    private func authorised(_ r: HTTPRequest) -> Bool {
        lock.lock(); defer { lock.unlock() }
        failures.removeAll { Date().timeIntervalSince($0) > 60 }
        if failures.count >= 10 { return false }
        let ok = r.headers["x-jarvis-token"].map { Companion.same($0, token) } ?? false
        if !ok { failures.append(Date()) }
        return ok
    }

    /// Compares without leaking how much matched.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var d: UInt8 = 0
        for i in x.indices { d |= x[i] ^ y[i] }
        return d == 0
    }

    private func respond(_ r: HTTPRequest, on c: NWConnection) async {
        switch (r.method, r.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            send(c, status: 200, type: "text/html; charset=utf-8", body: Data(CompanionPage.html.utf8))
        case ("GET", "/manifest.json"):
            send(c, status: 200, type: "application/manifest+json", body: Data(CompanionPage.manifest.utf8))
        case ("GET", "/api/ping"):
            guard authorised(r) else { return json(c, ["error": "pairing code needed"], status: 401) }
            json(c, ["ok": true, "version": .string(AppInfo.version)])
        case ("POST", "/api/ask"):
            guard authorised(r) else { return json(c, ["error": "pairing code needed"], status: 401) }
            guard let text = JSON.parse(r.body)?["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return json(c, ["error": "nothing to ask"], status: 400)
            }
            Log.info("companion", "asked from the phone: \(text.prefix(120))")
            let reply = await answer?(text) ?? "JARVIS isn't ready."
            json(c, ["answer": .string(reply)])
        case ("GET", "/api/history"):
            guard authorised(r) else { return json(c, ["error": "pairing code needed"], status: 401) }
            let items = (history?() ?? []).suffix(40).map { e -> JSON in
                ["time": .string(Clock.time(e.time)), "you": .string(e.you), "jarvis": .string(e.jarvis)]
            }
            json(c, ["items": .array(Array(items))])
        default:
            send(c, status: 404, type: "text/plain", body: Data("Not here.".utf8))
        }
    }
}

/// Just enough HTTP/1.1 to read one request.
struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        method = String(first[0])
        path = String(first[1].split(separator: "?").first ?? "/")
        var h: [String: String] = [:]
        for l in lines {
            guard let colon = l.firstIndex(of: ":") else { continue }
            h[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        headers = h
        let length = Int(h["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }          // wait for the rest
        body = data[bodyStart..<(bodyStart + length)]
    }
}

/// The phone's page: one file, no outside resources.
enum CompanionPage {
    static let manifest = ##"{"name":"JARVIS","short_name":"JARVIS","display":"standalone","background_color":"#050505","theme_color":"#050505","start_url":"/"}"##

    static let html = #"""
<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="JARVIS">
<link rel="manifest" href="/manifest.json">
<title>JARVIS</title>
<style>
  :root { --bg:#050505; --panel:#111; --line:#2a1214; --red:#ff2b2b; --gold:#f2c14e; --text:#f2f2f2; --dim:#8a8a8a; }
  * { box-sizing:border-box; }
  html,body { margin:0; height:100%; background:var(--bg); color:var(--text); font:16px/1.45 -apple-system, system-ui, sans-serif; }
  body { display:flex; flex-direction:column; padding:env(safe-area-inset-top) 0 env(safe-area-inset-bottom); }
  header { display:flex; align-items:center; gap:10px; padding:14px 16px; border-bottom:1px solid var(--line); }
  header b { letter-spacing:.3em; font-size:15px; color:var(--red); }
  #dot { width:9px; height:9px; border-radius:50%; background:#444; }
  #dot.on { background:var(--red); box-shadow:0 0 10px var(--red); }
  header label { margin-left:auto; font-size:13px; color:var(--dim); display:flex; gap:6px; align-items:center; }
  main { flex:1; overflow-y:auto; padding:14px 16px 4px; }
  .msg { max-width:86%; margin:0 0 10px; padding:10px 13px; border-radius:16px; white-space:pre-wrap; word-wrap:break-word; }
  .you { margin-left:auto; background:#2a0a0c; border:1px solid #5a1a1d; border-bottom-right-radius:5px; }
  .jarvis { background:var(--panel); border:1px solid #222; border-bottom-left-radius:5px; }
  .time { font-size:11px; color:var(--dim); margin:-6px 4px 10px; }
  .time.you { text-align:right; background:none; border:0; }
  form { display:flex; gap:8px; padding:10px 12px calc(10px + env(safe-area-inset-bottom)); border-top:1px solid var(--line); background:var(--bg); }
  input { flex:1; min-width:0; font:inherit; color:var(--text); background:var(--panel); border:1px solid #2a2a2a; border-radius:22px; padding:11px 16px; }
  input:focus { outline:none; border-color:var(--red); }
  button { font:inherit; font-weight:600; color:#fff; background:var(--red); border:0; border-radius:22px; padding:0 18px; }
  button:disabled { opacity:.5; }
  #hint { color:var(--dim); font-size:13px; text-align:center; padding:30px 20px; }
</style></head>
<body>
<header><span id="dot"></span><b>J.A.R.V.I.S.</b><label><input type="checkbox" id="speak" style="width:auto"> Read replies</label></header>
<main id="log"><p id="hint">Ask anything. Tap the microphone on your keyboard to speak.</p></main>
<form id="f"><input id="q" placeholder="Ask JARVIS…" autocomplete="off" enterkeyhint="send"><button id="go">Ask</button></form>
<script>
  const token = (location.hash.match(/t=([^&]+)/) || [])[1] || localStorage.getItem("jarvisToken") || "";
  if (token) { localStorage.setItem("jarvisToken", token); history.replaceState(null, "", "/"); }
  const log = document.getElementById("log"), q = document.getElementById("q"), go = document.getElementById("go"), dot = document.getElementById("dot");
  const speak = document.getElementById("speak");
  speak.checked = localStorage.getItem("jarvisSpeak") === "1";
  speak.onchange = () => localStorage.setItem("jarvisSpeak", speak.checked ? "1" : "0");
  const headers = { "Content-Type": "application/json", "X-Jarvis-Token": token };
  function add(who, text, time) {
    document.getElementById("hint")?.remove();
    const m = document.createElement("div"); m.className = "msg " + who; m.textContent = text; log.appendChild(m);
    if (time) { const t = document.createElement("div"); t.className = "time " + who; t.textContent = time; log.appendChild(t); }
    log.scrollTop = log.scrollHeight;
    return m;
  }
  async function ping() {
    try { const r = await fetch("/api/ping", { headers }); dot.className = r.ok ? "on" : ""; if (r.status === 401) add("jarvis", "This phone isn't paired. Scan the QR code in JARVIS Settings › iPhone."); }
    catch { dot.className = ""; }
  }
  async function load() {
    try { const r = await fetch("/api/history", { headers }); if (!r.ok) return;
      const j = await r.json(); for (const e of j.items) { if (e.you) add("you", e.you); if (e.jarvis) add("jarvis", e.jarvis, e.time); } } catch {}
  }
  document.getElementById("f").onsubmit = async (ev) => {
    ev.preventDefault();
    const text = q.value.trim(); if (!text) return;
    q.value = ""; add("you", text); go.disabled = true;
    const wait = add("jarvis", "…");
    try {
      const r = await fetch("/api/ask", { method: "POST", headers, body: JSON.stringify({ text }) });
      const j = await r.json();
      wait.textContent = j.answer || j.error || "No answer.";
      if (speak.checked && j.answer && "speechSynthesis" in window) {
        const u = new SpeechSynthesisUtterance(j.answer); u.lang = "en-GB"; speechSynthesis.cancel(); speechSynthesis.speak(u);
      }
    } catch { wait.textContent = "I couldn't reach your Mac. Is JARVIS running, and are you on the same network (or Tailscale)?"; }
    go.disabled = false; q.focus();
  };
  ping(); load(); setInterval(ping, 15000);
</script>
</body></html>
"""#
}
