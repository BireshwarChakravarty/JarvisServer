import Foundation
import JarvisCore

/// JARVIS's brain: Claude Code, running headless on this Mac with the user's own Claude sign-in.
///
/// One long-lived `claude -p` process takes requests on stdin and streams answers back as JSON
/// lines, so there is no start-up cost per question. Its tools include JARVIS's own (calendar,
/// messages, timers…) through a small MCP bridge, and anything that needs permission is asked of
/// the user out loud. If the process stops it is restarted on the same conversation.
final class Brain {
    enum Status: Equatable {
        case notInstalled
        case starting
        case ready
        case signedOut(String)
        case failed(String)
    }

    private(set) var status: Status = .starting
    private(set) var claudePath: String?
    var instructions: () -> String = { "" }

    private var process: Process?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var sessionID: String?
    private var lastUsed = Date.distantPast
    private let queue = DispatchQueue(label: "jarvis.brain")

    private struct Request {
        let text: String
        let onDelta: (String) -> Void
        let onTool: (String) -> Void
        let done: (String, Bool) -> Void
    }
    private var waiting: [Request] = []
    private var current: Request?
    private var currentText = ""
    private var streamedBlock = false
    private var lastError = ""
    private var deadline: DispatchWorkItem?

    /// Finds the claude command. `JARVIS_CLAUDE_PATH` overrides it (used by the self-test).
    func locate() -> String? {
        let fm = FileManager.default
        if let p = ProcessInfo.processInfo.environment["JARVIS_CLAUDE_PATH"], fm.isExecutableFile(atPath: p) { return p }
        let custom = Settings.shared.claudePath
        if !custom.isEmpty, fm.isExecutableFile(atPath: custom) { return custom }
        let home = fm.homeDirectoryForCurrentUser.path
        return Claude.candidates(home: home).first { fm.isExecutableFile(atPath: $0) }
    }

    var workspace: URL {
        let u = AppInfo.support.appendingPathComponent("Brain", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// The installed Claude Code version, or nil.
    func version() -> String? {
        guard let p = locate() else { return nil }
        let r = shell(p, ["--version"], timeout: 15)
        return r.status == 0 ? r.out : nil
    }

    // MARK: process

    private func environment() -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env: [String: String] = [
            "HOME": home,
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "PATH": Claude.path(home: home),
            "LANG": "en_US.UTF-8",
            "TERM": "dumb",
            "SHELL": "/bin/zsh",
            "TMPDIR": NSTemporaryDirectory(),
            "MCP_TIMEOUT": "30000",
            "MCP_TOOL_TIMEOUT": "600000",           // "approve" waits for the user's spoken answer
            "JARVIS_SOCKET": ToolBridge.socketPath,
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
        // only pass through what the user deliberately set for Claude Code
        for k in ["CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY"] {
            if let v = ProcessInfo.processInfo.environment[k] { env[k] = v }
        }
        return env
    }

    private func mcpConfigFile() -> String {
        let url = AppInfo.support.appendingPathComponent("brain-mcp.json")
        let cfg = Claude.mcpConfig(command: AppInfo.executable, args: ["mcp"], env: ["JARVIS_SOCKET": ToolBridge.socketPath])
        try? cfg.data.write(to: url, options: .atomic)
        return url.path
    }

    /// Starts the brain process (if it isn't running).
    func start() {
        queue.async { self.startLocked() }
    }

    private func startLocked() {
        if let p = process, p.isRunning { return }
        guard let path = locate() else {
            claudePath = nil
            setStatus(.notInstalled)
            return
        }
        claudePath = path
        // a conversation idle for more than two hours starts afresh
        if Date().timeIntervalSince(lastUsed) > 7200 { sessionID = nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = Claude.arguments(model: Settings.shared.brainModel, mcpConfig: mcpConfigFile(),
                                       systemPrompt: instructions(), resume: sessionID)
        p.currentDirectoryURL = workspace
        p.environment = environment()
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            self?.queue.async { self?.consume(d) }
        }
        lastError = ""
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty {
                Log.warn("brain", "stderr: \(s.prefix(400))")
                self?.queue.async { self?.lastError = String(s.prefix(300)) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            self?.queue.async { self?.ended(proc.terminationStatus) }
        }
        do {
            try p.run()
            process = p
            stdin = inPipe.fileHandleForWriting
            buffer = Data()
            setStatus(.ready)
            Log.info("brain", "Claude Code started (\(path))\(sessionID != nil ? ", continuing the conversation" : "")")
        } catch {
            setStatus(.failed(error.localizedDescription))
            Log.error("brain", "couldn't start Claude Code: \(error.localizedDescription)")
        }
    }

    private func ended(_ code: Int32) {
        Log.warn("brain", "Claude Code exited (\(code))")
        process = nil
        stdin = nil
        if let r = current {
            current = nil
            deadline?.cancel()
            var text = currentText
            if text.isEmpty {
                text = "My brain stopped unexpectedly."
                if Claude.isAuthProblem(lastError) {
                    setStatus(.signedOut("Open Terminal and run: claude, then /login."))
                    text = "Claude Code isn't signed in. Open Terminal, run claude, and sign in; then ask me again."
                } else if !lastError.isEmpty {
                    text += " It said: \(lastError)"
                }
            }
            DispatchQueue.main.async { r.done(text, true) }
        }
        if !waiting.isEmpty { startLocked(); pump() }
    }

    func stop() {
        queue.async {
            self.process?.terminate()
            self.process = nil
        }
    }

    private func setStatus(_ s: Status) {
        DispatchQueue.main.async { self.status = s }
        status = s
    }

    // MARK: requests

    /// Asks the brain something. `onDelta` gets the answer as it is written; `done` gets the whole
    /// answer and whether it is an error message. All callbacks run on the main queue.
    func ask(_ text: String, onDelta: @escaping (String) -> Void = { _ in }, onTool: @escaping (String) -> Void = { _ in },
             done: @escaping (String, Bool) -> Void) {
        queue.async {
            self.waiting.append(Request(text: text, onDelta: onDelta, onTool: onTool, done: done))
            self.startLocked()
            self.pump()
        }
    }

    func ask(_ text: String) async -> (String, Bool) {
        await withCheckedContinuation { c in
            ask(text) { answer, isError in c.resume(returning: (answer, isError)) }
        }
    }

    private func pump() {
        guard current == nil, !waiting.isEmpty else { return }
        guard let stdin, process?.isRunning == true else {
            let r = waiting.removeFirst()
            let why: String
            switch status {
            case .notInstalled: why = "Claude Code isn't installed, so I can't think that through. Install it from claude.com/code, then sign in."
            case .signedOut(let m): why = "Claude Code needs you to sign in again. \(m)"
            case .failed(let m): why = "My brain couldn't start: \(m)"
            default: why = "My brain isn't running."
            }
            DispatchQueue.main.async { r.done(why, true) }
            pump()
            return
        }
        let r = waiting.removeFirst()
        current = r
        currentText = ""
        streamedBlock = false
        lastUsed = Date()
        let line = Claude.userMessage(r.text) + "\n"
        do {
            try stdin.write(contentsOf: Data(line.utf8))
        } catch {
            // Claude Code has gone: put the request back and start it again
            Log.warn("brain", "Claude Code wasn't reading (\(error.localizedDescription)); restarting it")
            current = nil
            waiting.insert(r, at: 0)
            process?.terminate(); process = nil; self.stdin = nil
            queue.asyncAfter(deadline: .now() + 0.5) { self.startLocked(); self.pump() }
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.current != nil else { return }
            Log.warn("brain", "no answer after 5 minutes; restarting Claude Code")
            self.process?.terminate()
        }
        deadline = item
        queue.asyncAfter(deadline: .now() + 300, execute: item)
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            let line = String(decoding: lineData, as: UTF8.self)
            guard let event = Claude.parse(line: line) else { continue }
            handle(event)
        }
    }

    private func handle(_ e: Claude.Event) {
        switch e {
        case .started(let id, let mcp):
            sessionID = id
            if !mcp { Log.warn("brain", "JARVIS's tools didn't connect to Claude Code") }
        case .textDelta(let t):
            streamedBlock = true
            currentText += t
            if let r = current { DispatchQueue.main.async { r.onDelta(t) } }
        case .text(let t):
            // a whole block arrives after its deltas; use it only if it wasn't streamed
            if !streamedBlock {
                currentText += t
                if let r = current { DispatchQueue.main.async { r.onDelta(t) } }
            }
            streamedBlock = false
        case .toolUse(_, let summary):
            streamedBlock = false
            Log.info("brain", summary)
            if let r = current { DispatchQueue.main.async { r.onTool(summary) } }
            // text before a tool call ("Let me check.") and after it are separate paragraphs
            if !currentText.isEmpty, !currentText.hasSuffix(" ") { currentText += " " }
        case .result(let text, let isError, let id):
            if !id.isEmpty { sessionID = id }
            deadline?.cancel()
            guard let r = current else { return }
            current = nil
            var answer = text.isEmpty ? currentText : text
            if isError && Claude.isAuthProblem(answer) {
                setStatus(.signedOut("Open Terminal and run: claude, then /login."))
                answer = "Claude Code isn't signed in. Open Terminal, run claude, and sign in; then ask me again."
            }
            Log.info("brain", "answer (\(isError ? "error" : "ok")): \(answer.prefix(160))")
            DispatchQueue.main.async { r.done(answer, isError) }
            pump()
        case .other:
            break
        }
    }

    /// Starts the next conversation afresh ("new topic").
    func forgetConversation() {
        queue.async {
            self.sessionID = nil
            self.process?.terminate()
        }
    }
}
