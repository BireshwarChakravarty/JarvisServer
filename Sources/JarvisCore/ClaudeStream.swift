import Foundation

/// Claude Code (JARVIS's brain) run headless: the command line, the messages written to it, and the
/// stream-json events read back.
public enum Claude {
    /// Where the `claude` command is usually installed (a Mac app doesn't get your shell's PATH).
    public static func candidates(home: String) -> [String] {
        [
            "\(home)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.claude/local/claude",
            "\(home)/.npm-global/bin/claude",
            "\(home)/.bun/bin/claude",
            "\(home)/.volta/bin/claude",
        ]
    }

    /// A PATH that finds claude and anything it runs (git, osascript, homebrew tools).
    public static func path(home: String) -> String {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "\(home)/.npm-global/bin",
         "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
    }

    /// Tools the brain may use without asking: its own read-only tools, the web, and JARVIS's tools
    /// (which ask the user themselves when something is risky). Anything else goes through the
    /// `approve` tool, which asks the user out loud.
    public static let allowedTools = [
        "mcp__jarvis", "mcp__jarvis__*", "Read", "Glob", "Grep", "WebSearch", "WebFetch", "TodoWrite", "Task",
        "Bash(ls *)", "Bash(cat *)", "Bash(date *)", "Bash(mdfind *)", "Bash(mdls *)", "Bash(pwd)", "Bash(which *)",
        "Bash(sw_vers *)", "Bash(system_profiler *)", "Bash(pmset -g *)", "Bash(df *)", "Bash(du *)", "Bash(uptime)",
        "Bash(open *)", "Bash(shortcuts list *)", "Bash(defaults read *)", "Bash(curl *)", "Bash(head *)", "Bash(tail *)",
        "Bash(wc *)", "Bash(find *)", "Bash(grep *)", "Bash(sort *)",
    ]

    public static func arguments(model: String?, mcpConfig: String, systemPrompt: String, resume: String?) -> [String] {
        var a = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                 "--include-partial-messages",
                 "--mcp-config", mcpConfig, "--strict-mcp-config",
                 "--permission-mode", "default",
                 "--permission-prompt-tool", "mcp__jarvis__approve",
                 "--append-system-prompt", systemPrompt,
                 "--allowedTools"] + allowedTools
        if let model, !model.isEmpty { a += ["--model", model] }
        if let resume, !resume.isEmpty { a += ["--resume", resume] }
        return a
    }

    public static func mcpConfig(command: String, args: [String], env: [String: String]) -> JSON {
        ["mcpServers": ["jarvis": [
            "type": "stdio",
            "command": .string(command),
            "args": .array(args.map { .string($0) }),
            "env": .object(env.mapValues { .string($0) }),
        ]]]
    }

    /// One request written to the brain's stdin.
    public static func userMessage(_ text: String) -> String {
        JSON.make(["type": "user", "message": ["role": "user", "content": [["type": "text", "text": .string(text)]]],
              "parent_tool_use_id": .null]).text
    }

    public enum Event: Equatable, Sendable {
        case started(sessionID: String, mcpConnected: Bool)
        /// A piece of the answer as it is written.
        case textDelta(String)
        /// A complete block of answer text (sent after its deltas).
        case text(String)
        /// The brain started using a tool: a short description to show or say ("Searching the web").
        case toolUse(name: String, summary: String)
        case result(text: String, isError: Bool, sessionID: String)
        case other
    }

    public static func parse(line: String) -> Event? {
        guard let j = JSON.parse(line), let type = j["type"]?.string else { return nil }
        switch type {
        case "system":
            guard j["subtype"]?.string == "init" else { return .other }
            let servers = j["mcp_servers"]?.array ?? []
            let ok = servers.contains { $0["name"]?.string == "jarvis" && $0["status"]?.string == "connected" }
            return .started(sessionID: j["session_id"]?.string ?? "", mcpConnected: ok)
        case "stream_event":
            let e = j["event"]
            if e?["type"]?.string == "content_block_delta", e?["delta"]?["type"]?.string == "text_delta",
               let t = e?["delta"]?["text"]?.string, j["parent_tool_use_id"]?.string == nil {
                return .textDelta(t)
            }
            return .other
        case "assistant":
            guard j["parent_tool_use_id"]?.string == nil else { return .other }
            for block in j["message"]?["content"]?.array ?? [] {
                if block["type"]?.string == "tool_use" {
                    let name = block["name"]?.string ?? ""
                    return .toolUse(name: name, summary: summary(tool: name, input: block["input"] ?? [:]))
                }
                if block["type"]?.string == "text", let t = block["text"]?.string { return .text(t) }
            }
            return .other
        case "result":
            let isError = j["is_error"]?.bool ?? (j["subtype"]?.string != "success")
            var text = j["result"]?.string ?? ""
            if text.isEmpty, let errs = j["errors"]?.array { text = errs.compactMap(\.string).joined(separator: "; ") }
            return .result(text: text, isError: isError, sessionID: j["session_id"]?.string ?? "")
        default:
            return .other
        }
    }

    /// What the brain is doing, in a few words.
    public static func summary(tool: String, input: JSON) -> String {
        switch tool {
        case "WebSearch": return "Searching the web" + (input["query"]?.string.map { " for \($0)" } ?? "")
        case "WebFetch": return "Reading a web page"
        case "Read", "Glob", "Grep": return "Looking through files"
        case "Bash": return input["description"]?.string ?? "Running a command"
        case "Edit", "Write", "MultiEdit": return "Editing a file"
        case "Task": return "Working on it in the background"
        default:
            if tool.hasPrefix("mcp__jarvis__") { return "Using " + tool.dropFirst("mcp__jarvis__".count).replacingOccurrences(of: "_", with: " ") }
            return "Using \(tool)"
        }
    }

    /// The permission tool's answer, in the format Claude Code expects back.
    public static func permission(allow: Bool, input: JSON, message: String = "") -> String {
        allow ? JSON.make(["behavior": "allow", "updatedInput": input]).text
              : JSON.make(["behavior": "deny", "message": .string(message.isEmpty ? "The user said no." : message)]).text
    }

    /// True when a result says Claude Code isn't signed in.
    public static func isAuthProblem(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("invalid api key") || t.contains("please run /login") || t.contains("not logged in")
            || t.contains("authentication") || t.contains("oauth token") || t.contains("credit balance")
    }
}
