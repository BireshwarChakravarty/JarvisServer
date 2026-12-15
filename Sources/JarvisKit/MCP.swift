import Foundation

/// The Model Context Protocol, server side, as Claude Code speaks it over HTTP ("streamable HTTP"):
/// each JSON-RPC message is POSTed; requests get a JSON reply, notifications get 202 and no body.
/// This is how the brain reaches JARVIS's hands (calendar, music, messages…) inside the app, which
/// holds the Mac's permissions and can show a countdown before anything is sent.
public enum MCP {
    public struct Tool: Sendable, Equatable {
        public var name: String
        public var description: String
        /// JSON Schema for the arguments.
        public var schema: JSONValue
        /// Whether the user gets a few seconds to cancel before it happens (send, delete, pay).
        public var confirm: Bool

        public init(_ name: String, _ description: String, _ properties: [String: JSONValue] = [:],
                    required: [String] = [], confirm: Bool = false) {
            self.name = name
            self.description = description
            self.schema = .object(["type": "object", "properties": .object(properties),
                                   "required": .array(required.map { .string($0) })])
            self.confirm = confirm
        }
    }

    /// What a tool gives back.
    public struct Reply: Sendable, Equatable {
        public var text: String
        public var isError: Bool
        /// A picture (base64), e.g. a screenshot, so the brain can see it.
        public var image: (data: String, mime: String)?

        public init(_ text: String, isError: Bool = false, image: (data: String, mime: String)? = nil) {
            self.text = text
            self.isError = isError
            self.image = image
        }

        public static func error(_ text: String) -> Reply { Reply(text, isError: true) }

        public static func == (a: Reply, b: Reply) -> Bool {
            a.text == b.text && a.isError == b.isError && a.image?.data == b.image?.data && a.image?.mime == b.image?.mime
        }

        var json: JSONValue {
            var content: [JSONValue] = [["type": "text", "text": .string(text)]]
            if let image { content.append(["type": "image", "data": .string(image.data), "mimeType": .string(image.mime)]) }
            return ["content": .array(content), "isError": .bool(isError)]
        }
    }

    public static let serverName = "jarvis"
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// Answers one POSTed body. Returns nil when there's nothing to send back (notifications), which
    /// the HTTP side turns into 202 Accepted.
    public static func respond(to body: Data, tools: [Tool],
                               call: @Sendable (String, JSONValue) async -> Reply) async -> Data? {
        guard let msg = try? JSONDecoder().decode(JSONValue.self, from: body) else {
            return encode(error(id: .null, code: -32700, "Parse error"))
        }
        if case .array(let batch) = msg {
            var out: [JSONValue] = []
            for m in batch { if let r = await handle(m, tools: tools, call: call) { out.append(r) } }
            return out.isEmpty ? nil : encode(.array(out))
        }
        return await handle(msg, tools: tools, call: call).map(encode)
    }

    static func handle(_ m: JSONValue, tools: [Tool], call: @Sendable (String, JSONValue) async -> Reply) async -> JSONValue? {
        guard let method = m["method"]?.string else { return nil }    // a response from the client: nothing to do
        guard let id = m["id"], id != .null else { return nil }          // a notification
        let params = m["params"] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? versions[0]
            return result(id: id, [
                "protocolVersion": .string(versions.contains(asked) ? asked : versions[0]),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .string(serverName), "version": "1"],
                "instructions": "JARVIS's hands on this Mac. Use these tools for the user's calendar, reminders, timers, weather, music, apps, contacts, messages, mail, files, screen and the controls of other apps.",
            ])
        case "ping":
            return result(id: id, [:])
        case "tools/list":
            return result(id: id, ["tools": .array(tools.map {
                ["name": .string($0.name), "description": .string($0.description), "inputSchema": $0.schema]
            })])
        case "tools/call":
            guard let name = params["name"]?.string else { return error(id: id, code: -32602, "Missing tool name") }
            guard tools.contains(where: { $0.name == name }) else { return error(id: id, code: -32602, "Unknown tool: \(name)") }
            let reply = await call(name, params["arguments"] ?? [:])
            return result(id: id, reply.json)
        default:
            return error(id: id, code: -32601, "Method not found: \(method)")
        }
    }

    static func result(id: JSONValue, _ r: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": r]
    }

    static func error(id: JSONValue, code: Int, _ message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    static func encode(_ v: JSONValue) -> Data {
        Data(((try? JSON.encode(v)) ?? "{}").utf8)
    }

    /// The `--mcp-config` Claude Code is started with: JARVIS's hands, reached on this Mac only, with
    /// a secret that changes every launch.
    public static func config(port: UInt16, token: String) -> String {
        let v: JSONValue = ["mcpServers": [serverName: [
            "type": "http",
            "url": .string("http://127.0.0.1:\(port)/mcp"),
            "headers": ["Authorization": .string("Bearer \(token)")],
        ]]]
        return (try? JSON.encode(v)) ?? "{}"
    }
}

/// Just enough HTTP/1.1 to serve MCP to Claude Code on this Mac: requests with a Content-Length
/// body, keep-alive, and plain replies.
public struct HTTPRequestReader: Sendable {
    public struct Request: Sendable, Equatable {
        public var method: String
        public var path: String
        /// Lower-cased names.
        public var headers: [String: String]
        public var body: Data
    }

    private var buffer = Data()
    public static let maxBody = 8 << 20

    public init() {}

    public enum Failure: Error, Equatable { case malformed, tooLarge }

    /// Adds bytes from the connection; returns every request now complete.
    public mutating func feed(_ data: Data) throws -> [Request] {
        buffer.append(data)
        var out: [Request] = []
        while let end = buffer.firstRange(of: Data("\r\n\r\n".utf8)) {
            let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
            var lines = head.components(separatedBy: "\r\n")
            let first = lines.removeFirst().split(separator: " ")
            guard first.count >= 2 else { throw Failure.malformed }
            var headers: [String: String] = [:]
            for l in lines {
                guard let c = l.firstIndex(of: ":") else { continue }
                headers[l[..<c].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
            }
            if headers["transfer-encoding"]?.lowercased().contains("chunked") == true { throw Failure.malformed }
            let length = Int(headers["content-length"] ?? "0") ?? -1
            guard length >= 0 else { throw Failure.malformed }
            guard length <= Self.maxBody else { throw Failure.tooLarge }
            let bodyStart = end.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { break }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            out.append(Request(method: String(first[0]), path: String(first[1]), headers: headers,
                               body: Data(buffer[bodyStart..<bodyEnd])))
            buffer = Data(buffer[bodyEnd...])
        }
        if buffer.count > Self.maxBody + 65536 { throw Failure.tooLarge }
        return out
    }

    public static func response(_ status: Int, _ reason: String, contentType: String? = nil, body: Data = Data(),
                                extra: [String: String] = [:]) -> Data {
        var h = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\n"
        if let contentType { h += "Content-Type: \(contentType)\r\n" }
        for (k, v) in extra.sorted(by: { $0.key < $1.key }) { h += "\(k): \(v)\r\n" }
        h += "\r\n"
        return Data(h.utf8) + body
    }
}
