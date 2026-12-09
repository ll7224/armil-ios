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
    private var lastEventId: String?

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

    public func resetLastEventId() {
        lastEventId = nil
    }

    public func currentLastEventId() -> String? {
        lastEventId
    }

    /// Streams SSE events with exponential backoff reconnection and `Last-Event-ID` resume.
    /// Stops immediately on `401 Unauthorized` / `DEVICE_TOKEN_REVOKED` or task cancellation.
    public func stream(
        endpoint: ValidatedEndpoint,
        token: String,
        path: String = "/api/v1/events",
        maxBackoffSeconds: Double = 30.0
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
                        if let resumeId = self.lastEventId, !resumeId.isEmpty {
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
                        for try await line in bytes.lines {
                            if Task.isCancelled { break }
                            if let event = parser.feedLine(line) {
                                if let eventId = event.id {
                                    self.lastEventId = eventId
                                }
                                continuation.yield(.event(event))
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
}
