import Foundation

/// Claude Code's streaming JSON protocol (`claude -p --input-format stream-json --output-format
/// stream-json`). One long-running process answers request after request, so there is no start-up
/// wait per request. Signed in with the user's own plan, it draws from that plan's limits.
public enum ClaudeStream {
    /// The arguments for the long-running process. Not `--bare`: bare mode ignores the plan's
    /// sign-in and would need an API key.
    public static func arguments(systemPrompt: String, mcpConfig: String?, model: String?) -> [String] {
        var a = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                 "--verbose", "--include-partial-messages",
                 "--append-system-prompt", systemPrompt,
                 "--permission-mode", "dontAsk"]
        if let mcpConfig { a += ["--mcp-config", mcpConfig, "--strict-mcp-config"] }
        if let model { a += ["--model", model] }
        return a
    }

    /// One request, as a line on the process's standard input.
    public static func userLine(_ text: String) throws -> String {
        try JSON.encode(JSONValue.object(["type": "user", "message": ["role": "user", "content": .string(text)]]))
    }

    public enum Event: Sendable, Equatable {
        case started(session: String, model: String?)
        /// A piece of the answer as it's written.
        case text(String)
        /// Claude is using a tool (shown as work in progress).
        case tool(name: String)
        /// The request is finished.
        case done(result: String, ok: Bool)
        /// Claude Code is retrying after an error (overloaded, rate limit, sign-in).
        case retrying(reason: String, attempt: Int)
    }

    /// From the start-up line: each MCP server Claude Code was given, and whether it connected.
    public static func mcpServers(from line: String) -> [String: String]? {
        guard line.contains("\"init\""), let data = line.data(using: .utf8),
              let v = try? JSONDecoder().decode(JSONValue.self, from: data),
              v["type"]?.string == "system", v["subtype"]?.string == "init",
              case .array(let list)? = v["mcp_servers"] else { return nil }
        var out: [String: String] = [:]
        for s in list { if let n = s["name"]?.string { out[n] = s["status"]?.string ?? "unknown" } }
        return out
    }

    /// Reads one line of output. Lines that aren't relevant (hooks, usage, subagents) give nil.
    public static func event(from line: String) -> Event? {
        guard let data = line.data(using: .utf8),
              let v = try? JSONDecoder().decode(JSONValue.self, from: data),
              let type = v["type"]?.string else { return nil }
        switch type {
        case "system":
            switch v["subtype"]?.string {
            case "init":
                return .started(session: v["session_id"]?.string ?? "", model: v["model"]?.string)
            case "api_retry":
                return .retrying(reason: v["error"]?.string ?? "unknown", attempt: Int(v["attempt"]?.number ?? 0))
            default:
                return nil
            }
        case "stream_event":
            // only the main conversation's words, not a subagent's
            if let parent = v["parent_tool_use_id"], parent != .null { return nil }
            let e = v["event"]
            if e?["type"]?.string == "content_block_delta", e?["delta"]?["type"]?.string == "text_delta",
               let t = e?["delta"]?["text"]?.string {
                return .text(t)
            }
            if e?["type"]?.string == "content_block_start", e?["content_block"]?["type"]?.string == "tool_use",
               let name = e?["content_block"]?["name"]?.string {
                return .tool(name: name)
            }
            return nil
        case "result":
            let isError = v["is_error"] == .bool(true) || v["subtype"]?.string != "success"
            return .done(result: v["result"]?.string ?? "", ok: !isError)
        default:
            return nil
        }
    }
}
