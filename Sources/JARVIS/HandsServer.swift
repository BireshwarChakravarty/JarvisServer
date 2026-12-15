#if os(macOS)
import Foundation
import JarvisKit
import Network

/// Serves JARVIS's hands to the brain: an MCP server on this Mac only (127.0.0.1), on a port and
/// with a secret chosen at each launch. Claude Code is started pointing at it, so every tool runs
/// here, inside the app, with the app's permissions and its countdown before anything is sent.
final class HandsServer: @unchecked Sendable {
    let token: String
    private let queue = DispatchQueue(label: "jarvis.hands")
    private var listener: NWListener?
    private let lock = NSLock()
    private var portValue: UInt16?
    private let call: @Sendable (String, JSONValue) async -> MCP.Reply

    /// The port, once listening.
    var port: UInt16? { lock.withLock { portValue } }

    init(call: @escaping @Sendable (String, JSONValue) async -> MCP.Reply) {
        self.call = call
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        token = bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Claude Code's `--mcp-config`, once the server is listening.
    var mcpConfig: String? { port.map { MCP.config(port: $0, token: token) } }

    func start() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { @Sendable [weak self, weak l] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let p = l?.port?.rawValue
                    self.lock.withLock { self.portValue = p }
                    Log.info("hands", "ready on this Mac, port \(p.map(String.init) ?? "?")")
                    self.writeTestAddress()
                case .failed(let e):
                    Log.info("hands", "server failed: \(e)")
                default:
                    break
                }
            }
            l.newConnectionHandler = { @Sendable [weak self] c in self?.accept(c) }
            l.start(queue: queue)
            listener = l
        } catch {
            Log.info("hands", "couldn't start: \(error)")
        }
    }

    /// For the build's end-to-end check only: where to reach the hands.
    private func writeTestAddress() {
        guard let path = ProcessInfo.processInfo.environment["JARVIS_HANDS_ADDRESS_FILE"], let port else { return }
        try? "\(port) \(token)\n".write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func accept(_ c: NWConnection) {
        let s = Session(connection: c, server: self)
        c.start(queue: queue)
        s.receive()
    }

    /// One connection from Claude Code: requests one after another, answered in order.
    private final class Session: @unchecked Sendable {
        let connection: NWConnection
        let server: HandsServer
        var reader = HTTPRequestReader()
        var last: Task<Void, Never>?

        init(connection: NWConnection, server: HandsServer) {
            self.connection = connection
            self.server = server
        }

        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { @Sendable [self] data, _, done, error in
                if let data, !data.isEmpty {
                    do {
                        for r in try self.reader.feed(data) { self.answer(r) }
                    } catch {
                        self.send(HTTPRequestReader.response(400, "Bad Request"), close: true)
                        return
                    }
                }
                if done || error != nil { self.connection.cancel(); return }
                self.receive()
            }
        }

        func answer(_ r: HTTPRequestReader.Request) {
            let previous = last
            let server = self.server
            last = Task {
                await previous?.value
                let reply = await server.reply(to: r)
                self.send(reply, close: false)
            }
        }

        func send(_ d: Data, close: Bool) {
            connection.send(content: d, completion: .contentProcessed { @Sendable [connection] _ in
                if close { connection.cancel() }
            })
        }
    }

    func reply(to r: HTTPRequestReader.Request) async -> Data {
        // only Claude Code, started by JARVIS with the secret; never a web page
        guard r.headers["origin"] == nil, r.headers["authorization"] == "Bearer \(token)" else {
            return HTTPRequestReader.response(401, "Unauthorized")
        }
        guard r.path.hasPrefix("/mcp") else { return HTTPRequestReader.response(404, "Not Found") }
        switch r.method {
        case "POST":
            guard let body = await MCP.respond(to: r.body, tools: Hands.tools, call: call) else {
                return HTTPRequestReader.response(202, "Accepted")
            }
            return HTTPRequestReader.response(200, "OK", contentType: "application/json", body: body)
        case "DELETE":
            return HTTPRequestReader.response(200, "OK")
        default:
            // no server-to-client stream: everything is answered in the reply
            return HTTPRequestReader.response(405, "Method Not Allowed", extra: ["Allow": "POST, DELETE"])
        }
    }
}
#endif
