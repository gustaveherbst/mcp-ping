import Foundation
import Darwin

@MainActor
public protocol AlertDispatcher: AnyObject {
    func dispatchAlert(
        agent: String,
        task: String,
        neededFromUser: String?,
        informationalOnly: Bool?
    ) -> (item: AlertItem, activeCount: Int)

    func currentAlertCount() -> Int
}

public final class AlertHTTPServer: @unchecked Sendable {
    public private(set) var port: UInt16 = 0
    public private(set) var isRunning: Bool = false

    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "com.mcpping.server.accept", qos: .userInteractive)
    private let clientQueue = DispatchQueue(label: "com.mcpping.server.clients", qos: .userInitiated, attributes: .concurrent)
    private let stateLock = NSLock()
    private var sseClients: [String: Int32] = [:]
    private var validSessions: Set<String> = []
    private var keepAliveTimer: DispatchSourceTimer?

    private weak var dispatcher: AlertDispatcher?

    public init(dispatcher: AlertDispatcher) {
        self.dispatcher = dispatcher
        signal(SIGPIPE, SIG_IGN)
    }

    deinit {
        stop()
    }

    /// Starts the dual MCP + REST HTTP server immediately on an available port (tries preferred port first,
    /// then falls back to OS-assigned ephemeral port). Binds all interfaces (`::` / `0.0.0.0`) for remote hosts.
    @discardableResult
    public func start(preferredPort: UInt16 = 7464) throws -> UInt16 {
        if isRunning { return port }

        let envPort: UInt16? = {
            if let raw = ProcessInfo.processInfo.environment["MCPPING_PORT"],
               let parsed = UInt16(raw), parsed > 0 {
                return parsed
            }
            return nil
        }()

        let candidates: [UInt16] = if let envPort {
            [envPort, 0]
        } else if preferredPort > 0 {
            [preferredPort, 0]
        } else {
            [0]
        }

        var boundFD: Int32 = -1
        var boundPort: UInt16 = 0

        for candidate in candidates {
            if let (fd, actualPort) = Self.bindSocket(port: candidate) {
                boundFD = fd
                boundPort = actualPort
                break
            }
        }

        guard boundFD >= 0, boundPort > 0 else {
            throw NSError(
                domain: "MCPPingServer",
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "Unable to bind an available TCP port for MCP/REST server."]
            )
        }

        self.listenFD = boundFD
        self.port = boundPort
        self.isRunning = true

        startKeepAliveTimer()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(serverFD: boundFD)
        }

        return boundPort
    }

    public func stop() {
        stateLock.lock()
        let wasRunning = isRunning
        isRunning = false
        let fdToClose = listenFD
        listenFD = -1
        let activeSSE = Array(sseClients.values)
        sseClients.removeAll()
        validSessions.removeAll()
        stateLock.unlock()

        keepAliveTimer?.cancel()
        keepAliveTimer = nil

        if fdToClose >= 0 {
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
        for fd in activeSSE where fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        if wasRunning {
            port = 0
        }
    }

    // MARK: - Socket Binding & Accept Loop

    private static func bindSocket(port: UInt16) -> (Int32, UInt16)? {
        // First try IPv6 dual-stack (accepts both IPv4 0.0.0.0 and IPv6 :: remote hosts)
        let fd6 = Darwin.socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        if fd6 >= 0 {
            var yes: Int32 = 1
            var no: Int32 = 0
            setsockopt(fd6, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd6, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, &no, socklen_t(MemoryLayout<Int32>.size))

            var addr6 = sockaddr_in6()
            addr6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr6.sin6_family = sa_family_t(AF_INET6)
            addr6.sin6_port = port.bigEndian
            addr6.sin6_addr = in6addr_any

            let bindRes = withUnsafePointer(to: &addr6) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd6, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }

            if bindRes == 0 && Darwin.listen(fd6, 128) == 0 {
                var assigned = sockaddr_in6()
                var len = socklen_t(MemoryLayout<sockaddr_in6>.size)
                let nameRes = withUnsafeMutablePointer(to: &assigned) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.getsockname(fd6, $0, &len)
                    }
                }
                if nameRes == 0 {
                    return (fd6, UInt16(bigEndian: assigned.sin6_port))
                }
            }
            Darwin.close(fd6)
        }

        // Fallback to IPv4 0.0.0.0
        let fd4 = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd4 >= 0 else { return nil }

        var yes: Int32 = 1
        setsockopt(fd4, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd4, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr4 = sockaddr_in()
        addr4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr4.sin_family = sa_family_t(AF_INET)
        addr4.sin_port = port.bigEndian
        addr4.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindRes = withUnsafePointer(to: &addr4) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd4, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindRes == 0 && Darwin.listen(fd4, 128) == 0 {
            var assigned = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameRes = withUnsafeMutablePointer(to: &assigned) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.getsockname(fd4, $0, &len)
                }
            }
            if nameRes == 0 {
                return (fd4, UInt16(bigEndian: assigned.sin_port))
            }
        }
        Darwin.close(fd4)
        return nil
    }

    private func acceptLoop(serverFD: Int32) {
        while true {
            var clientAddr = sockaddr_storage()
            var addrLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(serverFD, $0, &addrLen)
                }
            }

            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            var yes: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

            clientQueue.async { [weak self] in
                self?.handleConnection(clientFD: clientFD)
            }
        }
    }

    // MARK: - HTTP Connection Handling

    private struct HTTPRequest {
        let method: String
        let rawTarget: String
        let path: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private func handleConnection(clientFD: Int32) {
        // Set a generous read timeout (60s) for normal HTTP keep-alive connections
        var tv = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buffer = Data()
        var keepOpenAsSSE = false

        defer {
            if !keepOpenAsSSE {
                Darwin.close(clientFD)
            }
        }

        while isRunning {
            guard let request = readNextHTTPRequest(fd: clientFD, buffer: &buffer) else {
                break
            }

            let connectionHeader = request.headers["connection"]?.lowercased() ?? ""
            let shouldCloseAfter = connectionHeader.contains("close")

            let outcome = route(request: request, clientFD: clientFD)
            switch outcome {
            case .responded(let close):
                if close || shouldCloseAfter {
                    return
                }
            case .upgradedToSSE:
                keepOpenAsSSE = true
                return
            }
        }
    }

    private enum RouteOutcome {
        case responded(closeConnection: Bool)
        case upgradedToSSE
    }

    private func readNextHTTPRequest(fd: Int32, buffer: inout Data) -> HTTPRequest? {
        let headerDelimiter = Data([13, 10, 13, 10]) // \r\n\r\n
        var chunk = [UInt8](repeating: 0, count: 16_384)

        while buffer.range(of: headerDelimiter) == nil {
            if buffer.count > 131_072 { return nil }
            let n = Darwin.recv(fd, &chunk, chunk.count, 0)
            if n <= 0 { return nil }
            buffer.append(chunk, count: n)
        }

        guard let delimiterRange = buffer.range(of: headerDelimiter) else { return nil }
        let headerData = buffer.subdata(in: 0..<delimiterRange.lowerBound)
        buffer.removeSubrange(0..<delimiterRange.upperBound)

        guard let headerString = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .isoLatin1) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        var body = Data()
        if let te = headers["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            guard let decoded = readChunkedBody(fd: fd, buffer: &buffer) else { return nil }
            body = decoded
        } else if let clStr = headers["content-length"], let contentLength = Int(clStr), contentLength > 0 {
            if contentLength > 10_485_760 { return nil } // 10MB sanity cap
            while buffer.count < contentLength {
                let n = Darwin.recv(fd, &chunk, chunk.count, 0)
                if n <= 0 { return nil }
                buffer.append(chunk, count: n)
            }
            body = buffer.subdata(in: 0..<contentLength)
            buffer.removeSubrange(0..<contentLength)
        }

        let (path, queryItems) = Self.parseTarget(rawTarget)
        return HTTPRequest(
            method: method,
            rawTarget: rawTarget,
            path: path,
            queryItems: queryItems,
            headers: headers,
            body: body
        )
    }

    private func readChunkedBody(fd: Int32, buffer: inout Data) -> Data? {
        let crlf = Data([13, 10])
        var result = Data()
        var temp = [UInt8](repeating: 0, count: 8_192)

        while true {
            while buffer.range(of: crlf) == nil {
                let n = Darwin.recv(fd, &temp, temp.count, 0)
                if n <= 0 { return nil }
                buffer.append(temp, count: n)
            }
            guard let lineEnd = buffer.range(of: crlf) else { return nil }
            let sizeData = buffer.subdata(in: 0..<lineEnd.lowerBound)
            buffer.removeSubrange(0..<lineEnd.upperBound)

            guard let sizeLine = String(data: sizeData, encoding: .utf8) else { return nil }
            let hexPart = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else { return nil }

            if chunkSize == 0 {
                // Consume trailing \r\n
                while buffer.count < 2 {
                    let n = Darwin.recv(fd, &temp, temp.count, 0)
                    if n <= 0 { break }
                    buffer.append(temp, count: n)
                }
                if buffer.count >= 2 {
                    buffer.removeSubrange(0..<2)
                }
                return result
            }

            let needed = chunkSize + 2
            while buffer.count < needed {
                let n = Darwin.recv(fd, &temp, temp.count, 0)
                if n <= 0 { return nil }
                buffer.append(temp, count: n)
            }
            result.append(buffer.subdata(in: 0..<chunkSize))
            buffer.removeSubrange(0..<needed)
        }
    }

    private static func parseTarget(_ target: String) -> (String, [String: String]) {
        guard let comps = URLComponents(string: target) else {
            return (target, [:])
        }
        let path = comps.path.isEmpty ? "/" : comps.path
        var items: [String: String] = [:]
        for qi in comps.queryItems ?? [] {
            items[qi.name] = qi.value ?? ""
        }
        return (path, items)
    }

    // MARK: - Routing (MCP + REST)

    private func route(request: HTTPRequest, clientFD: Int32) -> RouteOutcome {
        if request.method == "OPTIONS" {
            sendHTTPResponse(
                fd: clientFD,
                status: "204 No Content",
                contentType: "text/plain",
                extraHeaders: [:],
                body: Data()
            )
            return .responded(closeConnection: false)
        }

        let normalizedPath: String = {
            if request.path.count > 1 && request.path.hasSuffix("/") {
                return String(request.path.dropLast())
            }
            return request.path
        }()

        switch (request.method, normalizedPath) {
        // 1. Health & Discovery
        case ("GET", "/"), ("GET", "/health"):
            let host = NetworkUtils.primaryHostAddress()
            let info: [String: Any] = [
                "name": "MCPPing",
                "version": "1.0.0",
                "status": "running",
                "mcp_endpoint": "http://\(host):\(port)/mcp",
                "rest_endpoint": "http://\(host):\(port)/api/alert"
            ]
            sendJSON(fd: clientFD, status: "200 OK", object: info)
            return .responded(closeConnection: false)

        // 2. MCP Streamable HTTP & Dual SSE Auto-Negotiation on /mcp
        case ("POST", "/mcp"):
            return handleMCPStreamablePost(request: request, clientFD: clientFD)

        case ("GET", "/mcp"):
            let accept = request.headers["accept"]?.lowercased() ?? ""
            if accept.contains("text/event-stream") {
                let existingSession = request.headers["mcp-session-id"]
                return openSSEStream(
                    clientFD: clientFD,
                    sessionId: existingSession,
                    sendLegacyEndpointEvent: existingSession == nil
                )
            } else {
                let host = NetworkUtils.primaryHostAddress()
                let info: [String: Any] = [
                    "protocol": "Model Context Protocol (MCP)",
                    "server": "MCPPing",
                    "version": "1.0.0",
                    "transports": ["streamable-http", "sse"],
                    "endpoint": "http://\(host):\(port)/mcp",
                    "tools": ["send_alert"]
                ]
                sendJSON(fd: clientFD, status: "200 OK", object: info)
                return .responded(closeConnection: false)
            }

        case ("DELETE", "/mcp"):
            if let sid = request.headers["mcp-session-id"] {
                removeSession(sid)
            }
            sendHTTPResponse(
                fd: clientFD,
                status: "200 OK",
                contentType: "application/json",
                extraHeaders: [:],
                body: Data("{\"ok\":true}".utf8)
            )
            return .responded(closeConnection: false)

        // 3. Legacy MCP HTTP+SSE Transport (/sse + /messages)
        case ("GET", "/sse"), ("GET", "/mcp/sse"):
            return openSSEStream(clientFD: clientFD, sessionId: nil, sendLegacyEndpointEvent: true)

        case ("POST", "/messages"), ("POST", "/mcp/messages"):
            return handleLegacySSEPost(request: request, clientFD: clientFD)

        // 4. REST Alert Endpoint (/api/alert and /alert)
        case ("POST", "/api/alert"), ("POST", "/alert"), ("POST", "/api/alerts"):
            return handleRESTAlertPost(request: request, clientFD: clientFD)

        case ("GET", "/api/alert"), ("GET", "/alert"):
            let host = NetworkUtils.primaryHostAddress()
            let usage: [String: Any] = [
                "endpoint": "http://\(host):\(port)/api/alert",
                "method": "POST",
                "content_type": "application/json",
                "schema": [
                    "agent": "Name of calling application or AI agent (required)",
                    "task": "Task being performed (required)",
                    "needed_from_user": "What is needed from the user (optional if informational_only is true)",
                    "informational_only": "Boolean (optional, defaults to true when needed_from_user is omitted)"
                ]
            ]
            sendJSON(fd: clientFD, status: "200 OK", object: usage)
            return .responded(closeConnection: false)

        default:
            sendJSON(
                fd: clientFD,
                status: "404 Not Found",
                object: ["error": "Not found", "path": normalizedPath]
            )
            return .responded(closeConnection: false)
        }
    }

    // MARK: - MCP Protocol Implementation

    private func handleMCPStreamablePost(request: HTTPRequest, clientFD: Int32) -> RouteOutcome {
        guard let parsed = try? JSONSerialization.jsonObject(with: request.body, options: []) else {
            let err = jsonRPCError(id: NSNull(), code: -32700, message: "Parse error: invalid JSON")
            sendJSON(fd: clientFD, status: "400 Bad Request", object: err)
            return .responded(closeConnection: false)
        }

        var responseSessionId = request.headers["mcp-session-id"]

        if let single = parsed as? [String: Any] {
            let (reply, newSessionId) = processJSONRPCMessage(single, currentSessionId: responseSessionId)
            if let newSessionId { responseSessionId = newSessionId }

            var extraHeaders: [String: String] = [:]
            if let sid = responseSessionId {
                extraHeaders["Mcp-Session-Id"] = sid
            }

            if let reply {
                sendJSON(fd: clientFD, status: "200 OK", extraHeaders: extraHeaders, object: reply)
            } else {
                // JSON-RPC notification -> 202 Accepted with empty body per MCP Streamable HTTP spec
                sendHTTPResponse(
                    fd: clientFD,
                    status: "202 Accepted",
                    contentType: "application/json",
                    extraHeaders: extraHeaders,
                    body: Data()
                )
            }
            return .responded(closeConnection: false)
        } else if let batch = parsed as? [[String: Any]] {
            var replies: [[String: Any]] = []
            for msg in batch {
                let (reply, newSessionId) = processJSONRPCMessage(msg, currentSessionId: responseSessionId)
                if let newSessionId { responseSessionId = newSessionId }
                if let reply { replies.append(reply) }
            }
            var extraHeaders: [String: String] = [:]
            if let sid = responseSessionId {
                extraHeaders["Mcp-Session-Id"] = sid
            }
            if replies.isEmpty {
                sendHTTPResponse(
                    fd: clientFD,
                    status: "202 Accepted",
                    contentType: "application/json",
                    extraHeaders: extraHeaders,
                    body: Data()
                )
            } else {
                sendJSON(fd: clientFD, status: "200 OK", extraHeaders: extraHeaders, object: replies)
            }
            return .responded(closeConnection: false)
        } else {
            let err = jsonRPCError(id: NSNull(), code: -32600, message: "Invalid Request")
            sendJSON(fd: clientFD, status: "400 Bad Request", object: err)
            return .responded(closeConnection: false)
        }
    }

    private func openSSEStream(
        clientFD: Int32,
        sessionId: String?,
        sendLegacyEndpointEvent: Bool
    ) -> RouteOutcome {
        // Disable socket receive timeout on long-lived SSE connections
        var tv = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let sid = sessionId ?? UUID().uuidString
        stateLock.lock()
        if let oldFD = sseClients[sid], oldFD != clientFD {
            Darwin.close(oldFD)
        }
        sseClients[sid] = clientFD
        validSessions.insert(sid)
        stateLock.unlock()

        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/event-stream",
            "Cache-Control: no-cache",
            "Connection: keep-alive",
            "Mcp-Session-Id: \(sid)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Expose-Headers: Mcp-Session-Id",
            "\r\n"
        ].joined(separator: "\r\n")

        guard writeAll(fd: clientFD, data: Data(headers.utf8)) else {
            removeSession(sid)
            return .responded(closeConnection: true)
        }

        if sendLegacyEndpointEvent {
            let endpointEvent = "event: endpoint\ndata: /messages?sessionId=\(sid)\n\n"
            if !writeAll(fd: clientFD, data: Data(endpointEvent.utf8)) {
                removeSession(sid)
                return .responded(closeConnection: true)
            }
        } else {
            let comment = ": connected\n\n"
            _ = writeAll(fd: clientFD, data: Data(comment.utf8))
        }

        // Watch for client disconnect in background
        clientQueue.async { [weak self] in
            var buf = [UInt8](repeating: 0, count: 256)
            while true {
                let n = Darwin.recv(clientFD, &buf, buf.count, 0)
                if n <= 0 { break }
            }
            self?.removeSSEClientIfMatches(sessionId: sid, fd: clientFD)
            Darwin.close(clientFD)
        }

        return .upgradedToSSE
    }

    private func handleLegacySSEPost(request: HTTPRequest, clientFD: Int32) -> RouteOutcome {
        let sid = request.queryItems["sessionId"] ?? request.headers["mcp-session-id"] ?? ""
        guard let parsed = try? JSONSerialization.jsonObject(with: request.body, options: []),
              let message = parsed as? [String: Any] else {
            let err = jsonRPCError(id: NSNull(), code: -32700, message: "Parse error")
            sendJSON(fd: clientFD, status: "400 Bad Request", object: err)
            return .responded(closeConnection: false)
        }

        let (reply, _) = processJSONRPCMessage(message, currentSessionId: sid)

        if let reply,
           let jsonData = try? JSONSerialization.data(withJSONObject: reply, options: []),
           let jsonStr = String(data: jsonData, encoding: .utf8) {
            stateLock.lock()
            let sseFD = sseClients[sid]
            stateLock.unlock()

            if let sseFD {
                let event = "event: message\ndata: \(jsonStr)\n\n"
                _ = writeAll(fd: sseFD, data: Data(event.utf8))
                sendHTTPResponse(
                    fd: clientFD,
                    status: "202 Accepted",
                    contentType: "text/plain",
                    extraHeaders: [:],
                    body: Data("Accepted".utf8)
                )
                return .responded(closeConnection: false)
            } else {
                // If no SSE stream attached, return reply directly over HTTP
                sendJSON(fd: clientFD, status: "200 OK", object: reply)
                return .responded(closeConnection: false)
            }
        }

        sendHTTPResponse(
            fd: clientFD,
            status: "202 Accepted",
            contentType: "text/plain",
            extraHeaders: [:],
            body: Data("Accepted".utf8)
        )
        return .responded(closeConnection: false)
    }

    private func processJSONRPCMessage(
        _ msg: [String: Any],
        currentSessionId: String?
    ) -> (reply: [String: Any]?, newSessionId: String?) {
        let hasId = msg.keys.contains("id")
        let rpcId: Any = msg["id"] ?? NSNull()
        guard let method = msg["method"] as? String else {
            if !hasId { return (nil, nil) }
            return (jsonRPCError(id: rpcId, code: -32600, message: "Missing method"), nil)
        }

        let params = msg["params"] as? [String: Any] ?? [:]

        // Notifications do not have an `id` and expect no JSON-RPC response object
        if !hasId || method.hasPrefix("notifications/") {
            return (nil, nil)
        }

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String ?? "2025-03-26"
            let supportedVersions: Set<String> = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
            let negotiatedVersion = supportedVersions.contains(requestedVersion) ? requestedVersion : "2025-03-26"

            let sid = currentSessionId ?? UUID().uuidString
            stateLock.lock()
            validSessions.insert(sid)
            stateLock.unlock()

            let result: [String: Any] = [
                "protocolVersion": negotiatedVersion,
                "capabilities": [
                    "tools": [
                        "listChanged": false
                    ]
                ],
                "serverInfo": [
                    "name": "MCPPing",
                    "version": "1.0.0"
                ],
                "instructions": "MCPPing displays persistent native macOS alert cards with sound on the user's screen. Call send_alert whenever you need user attention, approval, input, or want to notify the user of task progress or completion."
            ]
            return (jsonRPCResult(id: rpcId, result: result), sid)

        case "ping":
            return (jsonRPCResult(id: rpcId, result: [String: Any]()), nil)

        case "tools/list":
            let tools: [[String: Any]] = [
                [
                    "name": "send_alert",
                    "description": "Slide out an audible, persistent alert card on the user's macOS screen. Multiple alerts stack like a navigable deck of cards and remain visible until dismissed by the user.",
                    "inputSchema": [
                        "type": "object",
                        "properties": [
                            "agent": [
                                "type": "string",
                                "description": "Name of the application or AI agent sending the alert (e.g. 'Claude Code', 'Antigravity', 'Deploy Agent')."
                            ],
                            "task": [
                                "type": "string",
                                "description": "Concise summary of the task being worked on."
                            ],
                            "needed_from_user": [
                                "type": "string",
                                "description": "What action, decision, or input is needed from the user. Omit if informational_only is true."
                            ],
                            "informational_only": [
                                "type": "boolean",
                                "description": "Set true when the alert is purely informational and requires no action from the user."
                            ]
                        ],
                        "required": ["agent", "task"]
                    ]
                ]
            ]
            return (jsonRPCResult(id: rpcId, result: ["tools": tools]), nil)

        case "tools/call":
            let toolName = params["name"] as? String ?? ""
            guard toolName == "send_alert" || toolName == "alert" || toolName == "ping" else {
                return (jsonRPCError(id: rpcId, code: -32602, message: "Unknown tool '\(toolName)'. Available tool: send_alert"), nil)
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            switch extractAndDispatchAlert(from: args) {
            case .success(let dispatched):
                let summary = dispatched.item.informationalOnly
                    ? "Informational alert displayed on user's macOS screen for [\(dispatched.item.agent)] — Task: \(dispatched.item.task). Active stacked alerts: \(dispatched.activeCount)."
                    : "Action alert displayed on user's macOS screen for [\(dispatched.item.agent)] — Task: \(dispatched.item.task) — Needed: \(dispatched.item.neededFromUser ?? ""). Active stacked alerts: \(dispatched.activeCount)."
                let toolResult: [String: Any] = [
                    "content": [
                        [
                            "type": "text",
                            "text": summary
                        ]
                    ],
                    "isError": false
                ]
                return (jsonRPCResult(id: rpcId, result: toolResult), nil)

            case .failure(let errorMsg):
                let toolResult: [String: Any] = [
                    "content": [
                        [
                            "type": "text",
                            "text": "Error sending alert: \(errorMsg)"
                        ]
                    ],
                    "isError": true
                ]
                return (jsonRPCResult(id: rpcId, result: toolResult), nil)
            }

        case "resources/list":
            return (jsonRPCResult(id: rpcId, result: ["resources": [[String: Any]]()]), nil)

        case "prompts/list":
            return (jsonRPCResult(id: rpcId, result: ["prompts": [[String: Any]]()]), nil)

        default:
            return (jsonRPCError(id: rpcId, code: -32601, message: "Method not found: \(method)"), nil)
        }
    }

    // MARK: - REST Alert Implementation

    private func handleRESTAlertPost(request: HTTPRequest, clientFD: Int32) -> RouteOutcome {
        var payload: [String: Any] = [:]

        if !request.body.isEmpty {
            if let json = try? JSONSerialization.jsonObject(with: request.body, options: []) as? [String: Any] {
                payload = json
            } else if let formStr = String(data: request.body, encoding: .utf8),
                      let comps = URLComponents(string: "http://localhost?\(formStr)") {
                for qi in comps.queryItems ?? [] {
                    payload[qi.name] = qi.value ?? ""
                }
            }
        }

        // Allow query items as fallback overrides if body omitted fields
        for (k, v) in request.queryItems where payload[k] == nil {
            payload[k] = v
        }

        switch extractAndDispatchAlert(from: payload) {
        case .success(let dispatched):
            let iso = ISO8601DateFormatter().string(from: dispatched.item.createdAt)
            var alertDict: [String: Any] = [
                "id": dispatched.item.id.uuidString,
                "agent": dispatched.item.agent,
                "task": dispatched.item.task,
                "informational_only": dispatched.item.informationalOnly,
                "created_at": iso
            ]
            if let needed = dispatched.item.neededFromUser {
                alertDict["needed_from_user"] = needed
            }
            sendJSON(
                fd: clientFD,
                status: "200 OK",
                object: [
                    "ok": true,
                    "active_alerts": dispatched.activeCount,
                    "alert": alertDict
                ]
            )
        case .failure(let message):
            sendJSON(
                fd: clientFD,
                status: "400 Bad Request",
                object: [
                    "ok": false,
                    "error": message
                ]
            )
        }

        return .responded(closeConnection: false)
    }

    // MARK: - Shared Payload Extraction & MainActor Dispatch

    private struct DispatchedResult: Sendable {
        let item: AlertItem
        let activeCount: Int
    }

    private enum AlertDispatchOutcome {
        case success(DispatchedResult)
        case failure(String)
    }

    private func extractAndDispatchAlert(from dict: [String: Any]) -> AlertDispatchOutcome {
        let agent = Self.firstString(in: dict, keys: ["agent", "application", "app", "caller", "source"]) ?? "Remote Agent"
        guard let task = Self.firstString(in: dict, keys: ["task", "title", "subject", "message"]),
              !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure("Missing required field 'task' (e.g. {\"agent\": \"Claude\", \"task\": \"Build finished\", \"needed_from_user\": \"Approve deploy\"}).")
        }

        let needed = Self.firstString(
            in: dict,
            keys: ["needed_from_user", "neededFromUser", "action_needed", "actionNeeded", "needed", "action", "prompt"]
        )
        let infoOnly = Self.firstBool(
            in: dict,
            keys: ["informational_only", "informationalOnly", "info_only", "informational"]
        )

        var dispatched: DispatchedResult?
        let sem = DispatchSemaphore(value: 0)

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                if let dispatcher = self?.dispatcher {
                    let res = dispatcher.dispatchAlert(
                        agent: agent,
                        task: task,
                        neededFromUser: needed,
                        informationalOnly: infoOnly
                    )
                    dispatched = DispatchedResult(item: res.item, activeCount: res.activeCount)
                }
            }
            sem.signal()
        }

        _ = sem.wait(timeout: .now() + 5.0)
        guard let dispatched else {
            return .failure("Internal timeout dispatching alert to UI.")
        }
        return .success(dispatched)
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let str = dict[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func firstBool(in dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let b = dict[key] as? Bool {
                return b
            }
            if let num = dict[key] as? NSNumber {
                return num.boolValue
            }
            if let str = (dict[key] as? String)?.lowercased() {
                if str == "true" || str == "1" || str == "yes" { return true }
                if str == "false" || str == "0" || str == "no" { return false }
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func jsonRPCResult(id: Any, result: Any) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
    }

    private func jsonRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    private func sendJSON(
        fd: Int32,
        status: String,
        extraHeaders: [String: String] = [:],
        object: Any
    ) {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        sendHTTPResponse(
            fd: fd,
            status: status,
            contentType: "application/json; charset=utf-8",
            extraHeaders: extraHeaders,
            body: data
        )
    }

    private func sendHTTPResponse(
        fd: Int32,
        status: String,
        contentType: String,
        extraHeaders: [String: String],
        body: Data
    ) {
        var lines: [String] = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, Accept, Authorization, Mcp-Session-Id, MCP-Protocol-Version",
            "Access-Control-Expose-Headers: Mcp-Session-Id"
        ]
        for (k, v) in extraHeaders {
            lines.append("\(k): \(v)")
        }
        lines.append("\r\n")

        var payload = Data(lines.joined(separator: "\r\n").utf8)
        payload.append(body)
        _ = writeAll(fd: fd, data: payload)
    }

    @discardableResult
    private func writeAll(fd: Int32, data: Data) -> Bool {
        if data.isEmpty { return true }
        return data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var sent = 0
            while sent < rawBuf.count {
                let n = Darwin.send(fd, base.advanced(by: sent), rawBuf.count - sent, 0)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                sent += n
            }
            return true
        }
    }

    private func startKeepAliveTimer() {
        let timer = DispatchSource.makeTimerSource(queue: clientQueue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            self?.broadcastSSEKeepAlive()
        }
        timer.resume()
        keepAliveTimer = timer
    }

    private func broadcastSSEKeepAlive() {
        stateLock.lock()
        let snapshot = sseClients
        stateLock.unlock()

        guard !snapshot.isEmpty else { return }
        let pingData = Data(": keepalive\n\n".utf8)
        for (sid, fd) in snapshot {
            if !writeAll(fd: fd, data: pingData) {
                removeSSEClientIfMatches(sessionId: sid, fd: fd)
                Darwin.close(fd)
            }
        }
    }

    private func removeSession(_ sid: String) {
        stateLock.lock()
        let fd = sseClients.removeValue(forKey: sid)
        validSessions.remove(sid)
        stateLock.unlock()
        if let fd {
            Darwin.close(fd)
        }
    }

    private func removeSSEClientIfMatches(sessionId: String, fd: Int32) {
        stateLock.lock()
        if sseClients[sessionId] == fd {
            sseClients.removeValue(forKey: sessionId)
        }
        stateLock.unlock()
    }
}
