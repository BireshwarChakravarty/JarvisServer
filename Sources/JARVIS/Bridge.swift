import Darwin
import Foundation
import JarvisCore

/// The private line between the running app and the brain's tool bridge.
///
/// Claude Code starts `JARVIS mcp` (this same program) as its MCP server. That small process holds
/// no state; it passes each tool call over a Unix socket (readable only by this user) to the app,
/// which does the work with its permissions, timers, voice and memory, and sends the answer back.
enum ToolBridge {
    static var socketPath: String {
        if let p = ProcessInfo.processInfo.environment["JARVIS_SOCKET"], !p.isEmpty { return p }
        return AppInfo.support.appendingPathComponent("tools.sock").path
    }

    static func address(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8.prefix(103))
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return addr
    }

    /// Reads one newline-terminated line from a socket.
    static func readLine(_ fd: Int32, carry: inout Data) -> String? {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            if let nl = carry.firstIndex(of: 0x0A) {
                let line = String(decoding: carry[carry.startIndex..<nl], as: UTF8.self)
                carry.removeSubrange(carry.startIndex...nl)
                return line
            }
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { return nil }
            carry.append(contentsOf: chunk[0..<n])
        }
    }

    static func writeLine(_ fd: Int32, _ text: String) {
        let data = Array((text + "\n").utf8)
        var sent = 0
        while sent < data.count {
            let n = data[sent...].withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            sent += n
        }
    }
}

/// The app side: listens on the socket and runs each tool call.
final class ToolServer {
    typealias Handler = (_ name: String, _ args: JSON) async -> (String, Bool)
    let handler: Handler
    private var fd: Int32 = -1

    init(handler: @escaping Handler) { self.handler = handler }

    func start() throws {
        let path = ToolBridge.socketPath
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "JARVIS.bridge", code: Int(errno)) }
        var addr = ToolBridge.address(path)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { throw NSError(domain: "JARVIS.bridge", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "bind failed"]) }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { throw NSError(domain: "JARVIS.bridge", code: Int(errno)) }
        let listener = fd
        let t = Thread { [weak self] in
            while true {
                let c = accept(listener, nil, nil)
                if c < 0 { if errno == EINTR { continue }; break }
                self?.serve(c)
            }
        }
        t.name = "jarvis.tools"
        t.start()
        Log.info("bridge", "tool bridge listening")
    }

    private func serve(_ c: Int32) {
        let handler = self.handler
        Thread {
            var carry = Data()
            while let line = ToolBridge.readLine(c, carry: &carry) {
                guard let req = JSON.parse(line), let name = req["tool"]?.string else { continue }
                let args = req["args"] ?? [:]
                let sem = DispatchSemaphore(value: 0)
                var reply: JSON = [:]
                Task {
                    let (text, isError) = await handler(name, args)
                    reply = ["text": .string(text), "error": .bool(isError)]
                    sem.signal()
                }
                sem.wait()
                ToolBridge.writeLine(c, reply.text)
            }
            close(c)
        }.start()
    }
}

/// `JARVIS mcp`: the MCP server Claude Code launches. Speaks MCP on stdin/stdout and forwards
/// tool calls to the app.
enum MCPShim {
    static func call(_ name: String, _ args: JSON) -> (String, Bool) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return ("JARVIS couldn't open its tool connection.", true) }
        defer { close(fd) }
        var addr = ToolBridge.address(ToolBridge.socketPath)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { return ("The JARVIS app isn't running, so this tool isn't available.", true) }
        ToolBridge.writeLine(fd, JSON.make(["tool": .string(name), "args": args]).text)
        var carry = Data()
        guard let line = ToolBridge.readLine(fd, carry: &carry), let r = JSON.parse(line) else {
            return ("JARVIS didn't answer.", true)
        }
        return (r["text"]?.string ?? "", r["error"]?.bool ?? false)
    }

    static func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        let out = FileHandle.standardOutput
        let writeLock = NSLock()
        let server = MCPServer(version: AppInfo.version, tools: Tools.forBrain.map(\.mcp)) { name, args in
            await withCheckedContinuation { c in
                DispatchQueue.global().async { c.resume(returning: MCPShim.call(name, args)) }
            }
        }
        let group = DispatchGroup()
        while let line = readLine(strippingNewline: true) {
            group.enter()
            Task {
                if let reply = await server.handle(line: line) {
                    writeLock.lock()
                    out.write(Data((reply + "\n").utf8))
                    writeLock.unlock()
                }
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 5)
        exit(0)
    }
}
