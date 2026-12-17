import Foundation

public struct SSEParser: Sendable {
    private var currentId: String?
    private var currentEvent: String = "message"
    private var dataLines: [String] = []

    public init() {}

    /// Feeds a single line from an SSE stream. Returns a completed `SSEEvent` on an empty delimiter line.
    public mutating func feedLine(_ rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = "message"
                return nil
            }
            let event = SSEEvent(
                id: currentId,
                event: currentEvent,
                data: dataLines.joined(separator: "\n")
            )
            currentEvent = "message"
            dataLines.removeAll(keepingCapacity: true)
            return event
        }

        if line.hasPrefix(":") {
            // Comment / heartbeat
            return nil
        }

        let field: String
        let value: String
        if let colonIndex = line.firstIndex(of: ":") {
            field = String(line[..<colonIndex])
            var rest = line[line.index(after: colonIndex)...]
            if rest.first == " " {
                rest = rest.dropFirst()
            }
            value = String(rest)
        } else {
            field = line
            value = ""
        }

        switch field {
        case "id":
            if !value.contains("\0") {
                currentId = value
            }
        case "event":
            currentEvent = value.isEmpty ? "message" : value
        case "data":
            dataLines.append(value)
        default:
            break
        }
        return nil
    }
}

public enum SSEStreamMessage: Equatable, Sendable {
    case connected
    case event(SSEEvent)
    case revoked(String)
    case disconnected(String)
}

public actor SSEClient {
    private let customSession: URLSession?
    private var session: URLSession
    private var lastEventIdsByPath: [String: String] = [:]

    public init(session: URLSession? = nil) {
        self.customSession = session
        if let session {
            self.session = session
        } else {
            self.session = URLSession(configuration: Self.makeDefaultConfiguration())
        }
    }

    public static func makeDefaultConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.timeoutIntervalForRequest = 65
        config.timeoutIntervalForResource = 0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return config
    }

    /// Tears down pooled SSE connections (e.g. after Wi-Fi <-> Cellular / VPN switch)
    /// so the next reconnect binds immediately to the active interface.
    public func resetConnections(cancelInFlight: Bool = true) {
        guard customSession == nil else { return }
        let old = session
        session = URLSession(configuration: Self.makeDefaultConfiguration())
        if cancelInFlight {
            old.invalidateAndCancel()
        } else {
            old.finishTasksAndInvalidate()
        }
    }

    public func resetLastEventId(for path: String? = nil) {
        if let path {
            lastEventIdsByPath.removeValue(forKey: path)
        } else {
            lastEventIdsByPath.removeAll()
        }
    }

    public func seedLastEventId(_ id: String?, for path: String = "/api/v1/events") {
        guard let id, !id.isEmpty else {
            lastEventIdsByPath.removeValue(forKey: path)
            return
        }
        // Only advance numeric cursors monotonically so stale responses never rewind Last-Event-ID.
        if let existing = lastEventIdsByPath[path],
           let existingNum = Int(existing),
           let nextNum = Int(id),
           nextNum <= existingNum {
            return
        }
        lastEventIdsByPath[path] = id
    }

    public func currentLastEventId(for path: String = "/api/v1/events") -> String? {
        lastEventIdsByPath[path]
    }

    /// Streams SSE events with exponential backoff reconnection and isolated per-path `Last-Event-ID` resume.
    /// Reads raw bytes (splitting on `\n` and preserving empty-line delimiters) because Foundation's
    /// `AsyncBytes.lines` skips blank lines (`\n\n`) and would otherwise swallow all SSE events.
    /// Stops immediately on `401 Unauthorized` / `DEVICE_TOKEN_REVOKED` or task cancellation.
    public func stream(
        endpoint: ValidatedEndpoint,
        token: String,
        path: String = "/api/v1/events",
        maxBackoffSeconds: Double = 30.0,
        trackLastEventId: Bool = true
    ) -> AsyncStream<SSEStreamMessage> {
        AsyncStream { continuation in
            let task = Task {
                var attempt = 0
                while !Task.isCancelled {
                    do {
                        guard var components = URLComponents(string: endpoint.origin) else {
                            continuation.yield(.disconnected("Invalid endpoint."))
                            break
                        }
                        components.path = path
                        guard let url = components.url else {
                            continuation.yield(.disconnected("Invalid SSE URL."))
                            break
                        }

                        var request = URLRequest(url: url)
                        request.httpMethod = "GET"
                        request.cachePolicy = .reloadIgnoringLocalCacheData
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                        if trackLastEventId, let resumeId = self.lastEventIdsByPath[path], !resumeId.isEmpty {
                            request.setValue(resumeId, forHTTPHeaderField: "Last-Event-ID")
                        }

                        let (bytes, response) = try await self.session.bytes(for: request)
                        guard let http = response as? HTTPURLResponse else {
                            throw ArmilAPIError.networkUnavailable("Non-HTTP SSE response")
                        }

                        if http.statusCode == 401 {
                            continuation.yield(.revoked("Device token revoked or unauthorized."))
                            break
                        }
                        guard (200...299).contains(http.statusCode) else {
                            throw ArmilAPIError.httpError(
                                statusCode: http.statusCode,
                                message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                                code: nil
                            )
                        }

                        attempt = 0
                        continuation.yield(.connected)

                        var parser = SSEParser()
                        var lineBuffer: [UInt8] = []
                        lineBuffer.reserveCapacity(1024)

                        let handleEvent: (SSEEvent) -> Void = { event in
                            if trackLastEventId {
                                if event.event == "reset" {
                                    if let latestSeq = Self.extractResetLatestSeq(from: event.data) {
                                        self.lastEventIdsByPath[path] = String(latestSeq)
                                    } else {
                                        self.lastEventIdsByPath.removeValue(forKey: path)
                                    }
                                } else if let eventId = event.id, !eventId.isEmpty {
                                    self.lastEventIdsByPath[path] = eventId
                                }
                            }
                            continuation.yield(.event(event))
                        }

                        for try await byte in bytes {
                            if Task.isCancelled { break }
                            if byte == 0x0A { // LF '\n'
                                if lineBuffer.last == 0x0D { // strip optional CR '\r'
                                    lineBuffer.removeLast()
                                }
                                let line = String(decoding: lineBuffer, as: UTF8.self)
                                lineBuffer.removeAll(keepingCapacity: true)
                                if let event = parser.feedLine(line) {
                                    handleEvent(event)
                                }
                            } else {
                                lineBuffer.append(byte)
                            }
                        }

                        if !Task.isCancelled, !lineBuffer.isEmpty {
                            if lineBuffer.last == 0x0D {
                                lineBuffer.removeLast()
                            }
                            let trailing = String(decoding: lineBuffer, as: UTF8.self)
                            if let event = parser.feedLine(trailing) {
                                handleEvent(event)
                            }
                            if let flushed = parser.feedLine("") {
                                handleEvent(flushed)
                            }
                        }
                    } catch {
                        if Task.isCancelled { break }
                        if NetworkErrorFormatter.isTransientRetryableTransportError(error) {
                            self.resetConnections(cancelInFlight: false)
                        }
                        continuation.yield(.disconnected(NetworkErrorFormatter.format(error: error, path: path)))
                    }

                    if Task.isCancelled { break }
                    attempt += 1
                    let delay = min(maxBackoffSeconds, pow(2.0, Double(min(attempt, 5))))
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func extractResetLatestSeq(from data: String) -> Int? {
        guard let raw = data.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            return nil
        }
        if let seq = obj["latestSeq"] as? Int {
            return seq
        }
        if let seqNum = obj["latestSeq"] as? NSNumber {
            return seqNum.intValue
        }
        return nil
    }
}
