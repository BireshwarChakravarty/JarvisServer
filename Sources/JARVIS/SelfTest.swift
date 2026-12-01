import AppKit
import AVFoundation
import Foundation
import JarvisCore
import Speech
import SwiftUI

/// `JARVIS --selftest [--report file.json] [--only name,name]`
///
/// Exercises every layer of the real app on a real Mac: the bundle, tools, the brain bridge, audio,
/// the on-device voice, speech recognition (fed with JARVIS's own synthesised speech), and, when a
/// Gemini key is present, a spoken request to Gemini Live answered with a tool call and a voice.
/// GitHub's Macs run this before a release is published.
enum SelfTest {
    enum Status: String { case pass = "PASS", warn = "WARN", fail = "FAIL", skip = "SKIP" }
    struct Result { let name: String; let status: Status; let detail: String }

    nonisolated(unsafe) static var results: [Result] = []

    static func record(_ name: String, _ status: Status, _ detail: String) {
        results.append(Result(name: name, status: status, detail: detail))
        print("[\(status.rawValue)] \(name): \(detail)")
        fflush(stdout)
    }

    static func main(_ args: [String]) -> Never {
        Log.echo = ProcessInfo.processInfo.environment["JARVIS_SELFTEST_VERBOSE"] != nil
        let report = value(after: "--report", in: args)
        snapshots = value(after: "--snapshots", in: args)
        let only = value(after: "--only", in: args).map { Set($0.split(separator: ",").map(String.init)) }
        print("JARVIS \(AppInfo.version) (\(AppInfo.build)) self-test on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        Task {
            let checks: [(String, () async -> Void)] = [
                ("bundle", bundle), ("tools", tools), ("weather", weather), ("news", news), ("bridge", bridge),
                ("brain", brain), ("brain-real", realBrain), ("audio", audio), ("voice", voice), ("ears", ears), ("hud", hud), ("messaging", messaging), ("voiceid", voiceID), ("briefing", briefing), ("hands", hands), ("documents", documents), ("camera", camera), ("home", home), ("companion", companion), ("gemini", gemini), ("mic-loop", micLoop),
            ]
            for (name, check) in checks where only == nil || only!.contains(name) {
                print("… \(name)"); fflush(stdout)
                await timed(name, name == "gemini" ? 150 : 90, check)
            }
            finish(report)
        }
        RunLoop.main.run()
        exit(0)
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }

    /// Runs a check, but never lets it hang the self-test.
    static func timed(_ name: String, _ seconds: Double, _ check: @escaping () async -> Void) async {
        let done = Flag()
        let task = Task { await check(); done.set() }
        let end = Date().addingTimeInterval(seconds)
        while !done.value && Date() < end { await sleep(0.2) }
        if !done.value {
            task.cancel()
            record(name, .fail, "timed out after \(Int(seconds)) s")
        }
    }

    static func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func finish(_ report: String?) -> Never {
        let fails = results.filter { $0.status == .fail }
        let summary = "\(results.filter { $0.status == .pass }.count) passed, \(results.filter { $0.status == .warn }.count) warnings, \(fails.count) failed, \(results.filter { $0.status == .skip }.count) skipped"
        print("Self-test: \(summary)")
        if let report {
            let j: JSON = ["version": .string(AppInfo.version), "summary": .string(summary),
                           "results": .array(results.map { ["name": .string($0.name), "status": .string($0.status.rawValue), "detail": .string($0.detail)] })]
            try? j.data.write(to: URL(fileURLWithPath: report))
        }
        exit(fails.isEmpty ? 0 : 1)
    }

    static func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-selftest-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// Waits until `cond` is true or the time runs out; returns whether it came true.
    static func wait(_ seconds: Double, _ cond: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let ok = await MainActor.run { cond() }
            if ok { return true }
            await sleep(0.1)
        }
        return await MainActor.run { cond() }
    }

    // MARK: checks

    static func bundle() async {
        let info = Bundle.main.infoDictionary ?? [:]
        let keys = ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSCalendarsFullAccessUsageDescription",
                    "NSRemindersFullAccessUsageDescription", "NSContactsUsageDescription", "NSAppleEventsUsageDescription"]
        let missing = keys.filter { (info[$0] as? String)?.isEmpty != false }
        if Bundle.main.bundleIdentifier == nil { record("bundle", .fail, "not running from JARVIS.app"); return }
        record("bundle", missing.isEmpty ? .pass : .fail,
               missing.isEmpty ? "\(Bundle.main.bundleIdentifier!) \(AppInfo.version), all permission descriptions present" : "missing: \(missing.joined(separator: ", "))")
    }

    static func tools() async {
        let mem = Memory(url: tempDir().appendingPathComponent("memory.json"))
        let kit = ToolKit(memory: mem, timers: Timers())
        var problems: [String] = []
        func check(_ name: String, _ args: JSON, _ expect: String) async {
            let (text, err) = await kit.run(name, args, caller: .local)
            if err || !text.lowercased().contains(expect.lowercased()) { problems.append("\(name): \(text)") }
        }
        await check("get_time", [:], "it is")
        await check("set_timer", ["seconds": 600, "label": "tea"], "10 minutes")
        await check("list_timers", [:], "tea")
        await check("cancel_timer", ["label": "tea"], "cancelled")
        await check("set_alarm", ["time": "06:30"], "06:30")
        await check("cancel_timer", [:], "cancel")
        await check("remember", ["fact": "The user takes their tea with honey"], "noted")
        await check("recall", ["about": "tea"], "honey")
        await check("forget", ["about": "tea honey"], "forgotten")
        await check("mac", ["action": "status"], "memory")
        // risky tools from the voice need the user's yes first
        let (t, err) = await kit.run("messages_send", ["to": "+10000000000", "text": "hi"], caller: .voice)
        if !err || !t.contains("confirm") { problems.append("messages_send didn't ask for confirmation: \(t)") }
        record("tools", problems.isEmpty ? .pass : .fail, problems.isEmpty ? "time, timers, alarms, memory, Mac status, confirmation rule" : problems.joined(separator: " | "))
    }

    static func weather() async {
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m2.json")), timers: Timers())
        for attempt in 0..<3 {
            let (text, err) = await kit.run("get_weather", ["place": "Kolkata", "when": "now"], caller: .local)
            if !err && text.contains("°C") { record("weather", .pass, text); return }
            if attempt == 2 {
                // the free service being unreachable isn't JARVIS's fault; a reply he can't read is
                let outage = ["timed out", "offline", "network", "answered 5", "answered 429", "could not connect"].contains { text.lowercased().contains($0) }
                record("weather", outage ? .warn : .fail, outage ? "the weather service didn't answer: \(text)" : text)
            }
            await sleep(3)
        }
    }

    static func news() async {
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m3.json")), timers: Timers())
        for attempt in 0..<2 {
            let (text, err) = await kit.run("get_news", ["count": 3], caller: .local)
            if !err && text.contains("1.") { record("news", .pass, text.replacingOccurrences(of: "\n", with: " / ")); return }
            if attempt == 1 { record("news", .warn, text) }
            await sleep(2)
        }
    }

    static func bridge() async {
        let sock = tempDir().appendingPathComponent("t.sock").path
        setenv("JARVIS_SOCKET", sock, 1)
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m4.json")), timers: Timers())
        let server = ToolServer { name, args in await kit.run(name, args, caller: .brain) }
        do { try server.start() } catch { record("bridge", .fail, "socket: \(error)"); return }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: AppInfo.executable)
        p.arguments = ["mcp"]
        var env = ProcessInfo.processInfo.environment
        env["JARVIS_SOCKET"] = sock
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe
        do { try p.run() } catch { record("bridge", .fail, "couldn't start JARVIS mcp: \(error)"); return }
        let lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"selftest","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_time","arguments":{}}}"#,
        ]
        for l in lines { inPipe.fileHandleForWriting.write(Data((l + "\n").utf8)) }
        var got = Data()
        let reader = outPipe.fileHandleForReading
        let deadline = Date().addingTimeInterval(15)
        var replies: [Int: JSON] = [:]
        while Date() < deadline && replies.count < 3 {
            let d = await withCheckedContinuation { (c: CheckedContinuation<Data, Never>) in
                DispatchQueue.global().async { c.resume(returning: reader.availableData) }
            }
            if d.isEmpty { break }
            got.append(d)
            for line in String(decoding: got, as: UTF8.self).split(separator: "\n") {
                if let j = JSON.parse(String(line)), let id = j["id"]?.int { replies[id] = j }
            }
        }
        try? inPipe.fileHandleForWriting.close()
        p.terminate()
        let tools = replies[2]?["result"]?["tools"]?.array ?? []
        let time = replies[3]?["result"]?["content"]?[0]?["text"]?.string ?? ""
        let ok = replies[1]?["result"]?["serverInfo"]?["name"] == .string("jarvis") && tools.contains { $0["name"] == .string("approve") } && time.contains("It is")
        record("bridge", ok ? .pass : .fail, ok ? "Claude Code ↔ JARVIS tools: \(tools.count) tools, get_time → \(time)" : "replies: \(replies.mapValues { $0.text.prefix(200) })")
    }

    static func brain() async {
        let dir = tempDir()
        let fake = dir.appendingPathComponent("claude")
        let script = """
        #!/bin/bash
        printf '%s\\n' "$@" > "\(dir.path)/args.txt"
        n=0
        while IFS= read -r line; do
          n=$((n+1))
          echo '{"type":"system","subtype":"init","session_id":"selftest","mcp_servers":[{"name":"jarvis","status":"connected"}]}'
          echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello from "}},"parent_tool_use_id":null}'
          echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"the test brain, answer '$n'."}},"parent_tool_use_id":null}'
          echo '{"type":"result","subtype":"success","is_error":false,"result":"Hello from the test brain, answer '$n'.","session_id":"selftest"}'
        done
        """
        try? script.write(to: fake, atomically: true, encoding: .utf8)
        chmod(fake.path, 0o755)
        setenv("JARVIS_CLAUDE_PATH", fake.path, 1)
        let b = Brain()
        b.instructions = { "Test instructions" }
        var streamed = ""
        let (a1, e1) = await withCheckedContinuation { (c: CheckedContinuation<(String, Bool), Never>) in
            b.ask("hello", onDelta: { streamed += $0 }) { a, e in c.resume(returning: (a, e)) }
        }
        let (a2, e2) = await b.ask("again")
        b.stop()
        unsetenv("JARVIS_CLAUDE_PATH")
        let args = (try? String(contentsOf: dir.appendingPathComponent("args.txt"), encoding: .utf8)) ?? ""
        var problems: [String] = []
        if e1 || !a1.contains("answer 1") { problems.append("first answer: \(a1)") }
        if !streamed.contains("test brain") { problems.append("nothing streamed") }
        if e2 || !a2.contains("answer 2") { problems.append("second answer (same process): \(a2)") }
        for flag in ["--input-format", "stream-json", "--permission-prompt-tool", "mcp__jarvis__approve", "--mcp-config", "--append-system-prompt"] where !args.contains(flag) {
            problems.append("missing \(flag)")
        }
        record("brain", problems.isEmpty ? .pass : .fail, problems.isEmpty ? "streamed answers over one long-lived process: \(a1) / \(a2)" : problems.joined(separator: " | "))
    }

    /// With JARVIS_REAL_CLAUDE set (CI installs Claude Code without signing in): the real CLI must
    /// accept JARVIS's command line and report that it isn't signed in.
    static func realBrain() async {
        guard let path = ProcessInfo.processInfo.environment["JARVIS_REAL_CLAUDE"], FileManager.default.isExecutableFile(atPath: path) else {
            record("brain-real", .skip, "Claude Code not installed here")
            return
        }
        setenv("JARVIS_CLAUDE_PATH", path, 1)
        let b = Brain()
        b.instructions = { "Test" }
        let (answer, isError) = await b.ask("hello")
        b.stop()
        unsetenv("JARVIS_CLAUDE_PATH")
        let flagProblem = answer.lowercased().contains("unknown option") || answer.lowercased().contains("error: option")
        if flagProblem { record("brain-real", .fail, "Claude Code rejected the command line: \(answer)"); return }
        if isError { record("brain-real", .pass, "Claude Code accepted JARVIS's command line; unsigned answer: \(answer.prefix(160))"); return }
        record("brain-real", .pass, "answered: \(answer.prefix(160))")
    }

    nonisolated(unsafe) static var sharedAudio: AudioEngine?
    nonisolated(unsafe) static var snapshots: String?

    @MainActor
    static func renderAll(to dir: URL) -> [String] {
        var out: [String] = []
        HUDRender.snapshot = true
        func save<V: View>(_ view: V, _ name: String, _ size: CGSize) {
            let r = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            r.scale = 1
            guard let cg = r.cgImage, cg.width > 10 else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(name + ".png"))
                out.append(name)
            }
        }
        for theme in Theme.all {
            for (phase, tag) in [(CorePhase.idle, "idle"), (.listening, "listening"), (.thinking, "thinking"), (.speaking, "speaking")] {
                save(HUDView(model: HUDModel.sample(theme: theme, phase: phase)), "hud-\(theme.id)-\(tag)", CGSize(width: 1120, height: 700))
            }
            save(MiniView(model: HUDModel.sample(theme: theme, phase: .speaking)), "mini-\(theme.id)", CGSize(width: 320, height: 88))
            save(BannerView(theme: theme, title: "Timer", message: "Sir, your pasta timer is done."), "banner-\(theme.id)", CGSize(width: 440, height: 74))
        }
        for step in OnboardingModel.Step.allCases {
            save(OnboardingView(m: .sample(step)), "onboard-\(step.rawValue + 1)-\(step.name.lowercased().replacingOccurrences(of: " ", with: "-"))", CGSize(width: 920, height: 660))
        }
        save(OnboardingView(m: .sample(.look, theme: .glass)), "onboard-look-glass", CGSize(width: 920, height: 660))
        save(OnboardingView(m: .sample(.permissions, theme: .chronograph)), "onboard-permissions-chronograph", CGSize(width: 920, height: 660))
        let conductor = Conductor()
        for (pane, theme) in [(SettingsModel.Pane.general, Theme.dotMatrix), (.voice, .stark), (.permissions, .dotMatrix), (.look, .glass), (.iphone, .chronograph)] {
            let m = SettingsModel()
            m.live = false
            m.pane = pane
            m.companion = true
            m.name = "Tony"; m.address = "sir"; m.city = "Kolkata"
            m.brainStatus = "Version 2.1.4, installed."; m.brainOK = true
            m.granted = [.microphone: true, .speech: true, .calendars: true, .reminders: false, .contacts: false,
                         .accessibility: true, .screen: false, .files: false, .camera: false]
            let hud = HUDModel.sample(theme: theme, phase: .idle)
            save(SettingsView(conductor: conductor, hud: hud, m: m, onLook: {}), "settings-\(pane.rawValue)-\(theme.id)", CGSize(width: 900, height: 640))
        }
        // the command bar, the menu bar panel and the history journal
        for (theme, answered) in [(Theme.dotMatrix, false), (.glass, true)] {
            let cb = CommandBarModel()
            cb.theme = theme
            let at = Calendar.current.date(bySettingHour: 18, minute: 42, second: 7, of: Date())!
            cb.still = at
            if answered { cb.asked = "What's on tomorrow?"; cb.answer = "Two things, sir: the design review at 10:00 and lunch with Ravi at 13:00. Light rain after four." }
            save(CommandBarView(m: cb), "commandbar-\(theme.id)", CGSize(width: 680, height: 420))
        }
        for theme in [Theme.dotMatrix, .chronograph] {
            let h = HUDModel.sample(theme: theme, phase: .speaking)
            let none: () -> Void = {}
            save(MenuPanel(hud: h, actions: .init(talk: none, ask: none, hud: none, mini: none, history: none, settings: none, setup: none,
                                                  listening: { _ in }, voice: { _ in }, theme: { _ in }, quit: none)),
                 "menupanel-\(theme.id)", CGSize(width: 330, height: 430))
        }
        let journal = History(url: tempDir().appendingPathComponent("h.jsonl"))
        let now = Date()
        journal.add(.init(time: now.addingTimeInterval(-86400 - 3600), you: "Remind me to call the bank tomorrow morning", jarvis: "Done. I'll remind you at 09:00.", via: "local"))
        journal.add(.init(time: now.addingTimeInterval(-7200), you: "What's on my calendar tomorrow, and will it rain?", jarvis: "Two meetings, sir: the design review at 10:00 and lunch with Ravi at 13:00. Light rain after four.", via: "voice"))
        journal.add(.init(time: now.addingTimeInterval(-600), you: "Set a timer for 12 minutes for the pasta", jarvis: "Twelve minutes. I'll tell you when.", via: "typed"))
        save(HistoryView(history: journal, hud: HUDModel.sample(theme: .stark, phase: .idle)), "history-stark", CGSize(width: 680, height: 680))
        if let icon = AppIcon.image(pixels: 1024), AppIcon.writePNG(icon, to: dir.appendingPathComponent("app-icon.png")) { out.append("app-icon") }
        return out
    }

    /// Renders the HUD, mini panel and a banner in every theme to PNGs (CI uploads them for review).
    static func hud() async {
        let dir = URL(fileURLWithPath: snapshots ?? tempDir().appendingPathComponent("snapshots").path)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let made: [String] = await MainActor.run { renderAll(to: dir) }
        let expected = Theme.all.count * 6 + OnboardingModel.Step.allCases.count + 2 + 5 + 5 + 1
        record("hud", made.count == expected ? .pass : .fail, "\(made.count) of \(expected) views rendered to \(dir.path)")
    }

    static func audio() async {
        let a = AudioEngine()
        do {
            try a.start(echoCancellation: true)
            a.chime()
            await sleep(0.6)
            record("audio", .pass, "engine running, echo cancellation \(a.echoCancelling ? "on" : "off (no microphone here)")")
            sharedAudio = a
        } catch {
            do {
                try a.start(echoCancellation: false)
                sharedAudio = a
                record("audio", .warn, "engine runs without voice processing: \(error.localizedDescription)")
            } catch {
                record("audio", .warn, "no audio devices on this machine: \(error.localizedDescription)")
            }
        }
    }

    static func render(_ text: String) async -> [AVAudioPCMBuffer] {
        var keep: AVSpeechSynthesizer?
        let bufs = await withCheckedContinuation { (c: CheckedContinuation<[AVAudioPCMBuffer], Never>) in
            DispatchQueue.main.async {
                var done = false
                keep = LocalVoice.render(text) { b in if !done { done = true; c.resume(returning: b) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { if !done { done = true; c.resume(returning: []) } }
            }
        }
        _ = keep
        return bufs
    }

    static func voice() async {
        let bufs = await render("Good evening, sir. All systems are ready.")
        let frames = bufs.reduce(0) { $0 + Int($1.frameLength) }
        let rate = bufs.first?.format.sampleRate ?? 22050
        var peak: Float = 0
        for b in bufs { if let m = AudioEngine.firstChannel(b), let p = m.floatChannelData?[0] { for i in 0..<Int(m.frameLength) { peak = max(peak, abs(p[i])) } } }
        let secs = Double(frames) / rate
        let name = LocalVoice.bestVoice()?.name ?? "?"
        if secs > 0.8 && peak > 0.01 {
            record("voice", .pass, String(format: "on-device voice %@ spoke %.1f s (peak %.2f)", name, secs, peak))
            sharedAudio?.play(buffer: bufs[0])
        } else {
            record("voice", .fail, "no speech came out (\(frames) frames, peak \(peak))")
        }
    }

    /// Speech as the microphone would deliver it: 16 kHz mono float, with silence after.
    static func asMic(_ bufs: [AVAudioPCMBuffer], silence: Double) -> [AVAudioPCMBuffer] {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        var out: [AVAudioPCMBuffer] = []
        var conv: AVAudioConverter?
        for b in bufs {
            guard let mono = AudioEngine.firstChannel(b) else { continue }
            if conv == nil { conv = AVAudioConverter(from: mono.format, to: fmt) }
            if let c = conv, let x = AudioEngine.convert(mono, with: c, to: fmt) { out.append(x) }
        }
        let n = AVAudioFrameCount(16000 * silence)
        if let s = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n) { s.frameLength = n; out.append(s) }
        // split into ~100 ms pieces like the microphone tap
        var pieces: [AVAudioPCMBuffer] = []
        for b in out {
            var i: AVAudioFrameCount = 0
            while i < b.frameLength {
                let len = min(1600, b.frameLength - i)
                guard let p = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: len) else { break }
                p.frameLength = len
                p.floatChannelData![0].update(from: b.floatChannelData![0] + Int(i), count: Int(len))
                pieces.append(p)
                i += len
            }
        }
        return pieces
    }

    /// Asks for speech-recognition permission, but gives up after a few seconds (nobody can click
    /// Allow on a test machine; if CI pre-approved it, the answer comes straight back).
    static func speechAllowed() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        let done = Flag(), ok = Flag()
        SFSpeechRecognizer.requestAuthorization { s in if s == .authorized { ok.set() }; done.set() }
        let end = Date().addingTimeInterval(8)
        while !done.value && Date() < end { await sleep(0.2) }
        return ok.value
    }

    static func ears() async {
        let speech = await render("Jarvis, what time is it?")
        guard !speech.isEmpty else { record("ears", .fail, "couldn't synthesise test speech"); return }
        let pieces = asMic(speech, silence: 2.5)
        let t = Ears.make()
        if t is LegacyTranscriber, !(await speechAllowed()) {
            // the permission prompt can't be answered on a headless test machine
            record("ears", .warn, "this Mac has no SpeechAnalyzer and speech recognition isn't permitted for a test process (\(SFSpeechRecognizer.authorizationStatus().rawValue))")
            return
        }
        print("  recogniser: \(t.name)"); fflush(stdout)
        var heard = ""
        t.onText = { text, _ in heard = text }
        do {
            try await t.start()
        } catch {
            record("ears", .warn, "\(t.name) couldn't start here: \(error.localizedDescription)")
            return
        }
        for p in pieces {
            t.feed(p)
            await sleep(0.02)
        }
        let wake = WakeWord()
        let ok = await wait(25) { wake.find(in: heard)?.command.lowercased().contains("time") == true }
        t.stop()
        record("ears", ok ? .pass : .fail, "\(t.name) heard: \"\(heard)\"\(ok ? " → wake word and request found" : "")")
    }

    /// With JARVIS_LOOPBACK=1 (CI routes the speakers into the microphone through a virtual device):
    /// the real capture path. A person says "Jarvis, what time is it?" out loud; JARVIS's own voice
    /// plays at the same time and must not be heard back (echo cancellation).
    static func micLoop() async {
        guard ProcessInfo.processInfo.environment["JARVIS_LOOPBACK"] == "1" else {
            record("mic-loop", .skip, "needs a loopback audio device (CI sets JARVIS_LOOPBACK=1)")
            return
        }
        let a = AudioEngine()
        var vpError = ""
        do { try a.start(echoCancellation: true) } catch {
            vpError = error.localizedDescription
            do { try a.start(echoCancellation: false) } catch {
                record("mic-loop", .fail, "audio engine: \(error.localizedDescription)"); return
            }
        }
        if !vpError.isEmpty { print("  voice processing unavailable here (\(vpError)); testing capture without it") }
        let t = Ears.make()
        if t is LegacyTranscriber, !(await speechAllowed()) {
            record("mic-loop", .warn, "no SpeechAnalyzer and no speech permission for a test process"); a.stop(); return
        }
        var heard = ""
        var all = ""
        t.onText = { text, final in heard = text; if final { all += " " + text } }
        do { try await t.start() } catch { record("mic-loop", .fail, "recogniser: \(error.localizedDescription)"); a.stop(); return }
        var level: Float = 0
        a.onMic = { b in t.feed(b); level = max(level, a.micLevel) }
        await sleep(2)                                   // echo cancellation settles

        // 1. his own voice must not come back through the microphone
        let voice = LocalVoice(audio: a)
        await MainActor.run { voice.speak("The weather in Lisbon is cloudy, with heavy rain this evening.") }
        _ = await wait(15) { !voice.isSpeaking }
        await sleep(1.5)
        let echo = (all + " " + heard).lowercased()
        let leaked = ["lisbon", "cloudy", "rain"].filter { echo.contains($0) }
        all = ""; heard = ""

        // 2. a person speaking is heard
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Daniel", "Jarvis, what time is it?"]
        try? say.run()
        let wake = WakeWord()
        let ok = await wait(25) { wake.find(in: all + " " + heard)?.command.lowercased().contains("time") == true }
        t.stop(); a.stop()
        let detail = "echo cancellation \(a.echoCancelling ? "on" : "off"), mic peak \(String(format: "%.2f", level)); heard \"\((all + " " + heard).trimmingCharacters(in: .whitespaces))\"; own voice leaked: \(leaked.isEmpty ? "no" : leaked.joined(separator: ", "))"
        if !ok { record("mic-loop", .fail, detail) }
        else { record("mic-loop", leaked.isEmpty ? .pass : .warn, detail) }
    }

    static func gemini() async {
        guard let key = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !key.isEmpty else {
            record("gemini", .skip, "no GEMINI_API_KEY here")
            return
        }
        // 1. which models accept JARVIS's setup
        var working: [String] = []
        var notes: [String] = []
        for m in Live.models {
            let s = GeminiSocket()
            let cfg = Live.Config(model: m, voice: "Charon", instructions: "You are JARVIS, a British butler.", tools: Tools.forVoice)
            do {
                try await s.connect(key: key, config: cfg)
                working.append(m)
                s.close()
            } catch let f as GeminiSocket.Failure {
                notes.append("\(m): \(f.description.prefix(160))")
            } catch {
                notes.append("\(m): \(error.localizedDescription)")
            }
        }
        record("gemini-setup", working.isEmpty ? .fail : .pass, working.isEmpty ? notes.joined(separator: " | ") : "accepted by \(working.joined(separator: ", "))\(notes.isEmpty ? "" : "; " + notes.joined(separator: " | "))")
        guard let model = working.first else { return }
        LiveConversation.preferredModel = model

        // 2. a spoken request, end to end: speech in → tool call → spoken answer
        let audio = sharedAudio ?? AudioEngine()
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m5.json")), timers: Timers())
        let brain = Brain()
        let c = LiveConversation(audio: audio, tools: kit, brain: brain,
                                 instructions: "You are J.A.R.V.I.S., a British butler. Keep replies to one sentence. Always use your tools for the time.")
        var calls: [String] = []
        var said = ""
        var heardText = ""
        var ended: LiveConversation.End?
        await MainActor.run {
            c.onToolCall = { calls.append($0) }
            c.onSaid = { said += $0 + " " }
            c.onHeard = { heardText = $0 }
            c.onEnd = { ended = $0 }
            c.start(prebuffer: Data())
        }
        let speech = asMic(await render("Jarvis, what time is it right now?"), silence: 0.2)
        let connected = await wait(15) { c.ready || ended != nil }
        guard connected, c.ready else { record("gemini-voice", .fail, "conversation didn't connect: \(String(describing: ended))"); return }
        for p in speech { c.feed(Conductor.int16(p)); await sleep(0.1) }       // real time, like a microphone
        // then silence, so Gemini notices the request has ended
        let silence = Data(count: 16000 * 2 / 10)
        for _ in 0..<40 { c.feed(silence); await sleep(0.1) }
        let answered = await wait(25) { !said.isEmpty || ended != nil }
        await MainActor.run { c.finish(.finished) }
        let usedTool = calls.contains("get_time")
        let detail = "heard \"\(heardText)\"; tools \(calls); said \"\(said.trimmingCharacters(in: .whitespaces))\""
        record("gemini-voice", answered && !said.isEmpty ? (usedTool ? .pass : .warn) : .fail, detail)
    }
}
