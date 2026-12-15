#if os(macOS)
import Foundation
import JarvisKit

/// His brain: Claude Code, signed in with the user's own plan, kept running between jobs so each
/// one starts at once. Jobs run one at a time in the order they arrive.
@MainActor
final class Brain {
    /// What the brain is doing for a job.
    var onEvent: ((String, ClaudeStream.Event) -> Void)?
    /// A job that couldn't be done at all (Claude Code missing, crashed, not signed in).
    var onFailed: ((String, String) -> Void)?

    private var process: Process?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var queue: [(id: String, request: String)] = []
    private var current: String?
    private let character: () -> Character
    /// JARVIS's hands (the MCP server inside the app), for Claude Code's `--mcp-config`.
    var mcpConfig: () -> String? = { nil }
    /// Which Claude model (nil: Claude Code's default).
    var model: () -> String? = { nil }
    /// Whether Claude Code connected to each MCP server it was given, from its start-up line.
    private(set) var mcpStatus: [String: String]?

    init(character: @escaping () -> Character) {
        self.character = character
    }

    /// Where Claude Code is installed, if it is.
    static func claudePath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude"]
        if let env = ProcessInfo.processInfo.environment["JARVIS_CLAUDE"], FileManager.default.isExecutableFile(atPath: env) { return env }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The folder Claude Code works in for JARVIS (its own, separate from the user's projects).
    static var workspace: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JARVIS/Brain", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func submit(id: String, request: String) {
        queue.append((id, request))
        next()
    }

    func cancel(id: String) {
        queue.removeAll { $0.id == id }
        if current == id {
            // stop this job's turn; the process stays for the next one
            process?.interrupt()
        }
    }

    func shutdown() {
        process?.terminate()
        process = nil
        stdin = nil
    }

    private func next() {
        guard current == nil, let job = queue.first else { return }
        queue.removeFirst()
        current = job.id
        if process?.isRunning != true {
            if let reason = launch() { finish(job.id, failure: reason); return }
        }
        do {
            let line = try ClaudeStream.userLine(job.request) + "\n"
            try stdin?.write(contentsOf: Data(line.utf8))
        } catch {
            finish(job.id, failure: "Couldn't reach Claude Code.")
        }
    }

    /// Starts Claude Code; returns why it couldn't, if it couldn't.
    private func launch() -> String? {
        guard let path = Self.claudePath() else { return "Claude Code isn't installed on this Mac." }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        let mcp = mcpConfig()
        if mcp == nil { Log.info("brain", "starting without hands (the hands server isn't listening)") }
        p.arguments = ClaudeStream.arguments(systemPrompt: character().instructions(now: Date()), mcpConfig: mcp, model: model())
            + ["--allowedTools", mcp == nil ? "WebSearch,WebFetch" : "WebSearch,WebFetch,Read,mcp__jarvis"]
        p.currentDirectoryURL = Self.workspace
        var env = ProcessInfo.processInfo.environment
        // the plan's sign-in, never an API key that would bill separately
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        p.environment = env
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { @Sendable [weak self] h in
            let d = h.availableData
            Task { @MainActor in self?.read(d) }
        }
        p.terminationHandler = { @Sendable [weak self] proc in
            let status = proc.terminationStatus
            Task { @MainActor in self?.ended(status) }
        }
        do { try p.run() } catch { return "Claude Code wouldn't start: \(error.localizedDescription)" }
        process = p
        stdin = input.fileHandleForWriting
        buffer = Data()
        return nil
    }

    private func read(_ d: Data) {
        guard !d.isEmpty else { return }
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...nl)
            if let servers = ClaudeStream.mcpServers(from: line) {
                mcpStatus = servers
                Log.info("brain", "hands: " + (servers.isEmpty ? "none" : servers.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")))
            }
            guard let id = current, let e = ClaudeStream.event(from: line) else { continue }
            onEvent?(id, e)
            if case .done = e { current = nil; next() }
        }
    }

    private func ended(_ status: Int32) {
        process = nil
        stdin = nil
        if let id = current {
            finish(id, failure: status == 0 ? "Claude Code stopped." : "Claude Code stopped unexpectedly (status \(status)).")
        }
    }

    private func finish(_ id: String, failure: String) {
        if current == id { current = nil }
        onFailed?(id, failure)
        next()
    }
}
#endif
