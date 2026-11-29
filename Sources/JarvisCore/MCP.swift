import Foundation

/// The Model Context Protocol, server side, over newline-delimited JSON-RPC 2.0.
///
/// Claude Code (JARVIS's brain) starts `JARVIS mcp` as a child process; that process speaks this
/// protocol on stdin/stdout and forwards each tool call to the running app, which carries it out.
/// This type is the protocol only: it turns one incoming line into at most one reply line.
public final class MCPServer: @unchecked Sendable {
    public typealias Call = @Sendable (_ name: String, _ arguments: JSON) async -> (text: String, isError: Bool)

    public static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    let tools: [JSON]
    let call: Call
    let name: String
    let version: String

    public init(name: String = "jarvis", version: String, tools: [JSON], call: @escaping Call) {
        self.name = name
        self.version = version
        self.tools = tools
        self.call = call
    }

    /// Handles one line from the client. Returns the reply line, or nil for notifications.
    public func handle(line: String) async -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let msg = JSON.parse(trimmed), case .object = msg else {
            return MCPServer.error(id: .null, code: -32700, message: "Parse error").text
        }
        let id = msg["id"]
        guard let method = msg["method"]?.string else { return nil }   // a response to us; we never ask anything
        let params = msg["params"] ?? [:]
        let reply: JSON?
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? MCPServer.supportedVersions[1]
            let v = MCPServer.supportedVersions.contains(asked) ? asked : MCPServer.supportedVersions[1]
            reply = MCPServer.result(id: id ?? .null, [
                "protocolVersion": .string(v),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .string(name), "version": .string(version)],
                "instructions": "JARVIS's own tools: the user's calendar, reminders, messages, music, timers, weather, news, memory and Mac controls. Prefer these over shell commands.",
            ])
        case "ping":
            reply = MCPServer.result(id: id ?? .null, [:])
        case "tools/list":
            reply = MCPServer.result(id: id ?? .null, ["tools": .array(tools)])
        case "tools/call":
            let toolName = params["name"]?.string ?? ""
            let args = params["arguments"] ?? [:]
            let (text, isError) = await call(toolName, args)
            reply = MCPServer.result(id: id ?? .null, ["content": [["type": "text", "text": .string(text)]], "isError": .bool(isError)])
        case "resources/list":
            reply = MCPServer.result(id: id ?? .null, ["resources": []])
        case "prompts/list":
            reply = MCPServer.result(id: id ?? .null, ["prompts": []])
        default:
            if id == nil || id == .null { return nil }            // unknown notification: ignore
            reply = MCPServer.error(id: id!, code: -32601, message: "Method not found: \(method)")
        }
        if id == nil { return nil }
        return reply?.text
    }

    static func result(id: JSON, _ result: JSON) -> JSON { ["jsonrpc": "2.0", "id": id, "result": result] }
    static func error(id: JSON, code: Int, message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .num(code), "message": .string(message)]]
    }
}
