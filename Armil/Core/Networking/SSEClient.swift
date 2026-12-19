import Foundation

public struct SSEParser: Sendable {
    private var currentId: String?
    private var hasExplicitIdInFrame: Bool = false
    private var currentEvent: String = "message"
    private var dataLines: [String] = []

    public init() {}

    /// Feeds a single line from an SSE stream. Returns a completed `SSEEvent` on an empty delimiter line.
    public mutating func feedLine(_ rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = "message"
                hasExplicitIdInFrame = false
                return nil
            }
            let event = SSEEvent(
                id: currentId,
                event: currentEvent,
                data: dataLines.joined(separator: "\n"),
                hasExplicitId: hasExplicitIdInFrame
            )
            currentEvent = "message"
            hasExplicitIdInFrame = false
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
                hasExplicitIdInFrame = true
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

private final class SSENoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public actor SSEClient {
    private let customSession: URLSession?
    private var session: URLSession
    private let noRedirectDelegate = SSENoRedirectDelegate()
    private var lastEventIdsByKey: [String: String] = [:]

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

    private func cursorKey(hostKey: String, path: String) -> String {
        "\(hostKey)|\(path)"
    }

    /// Tears down pooled SSE connections (e.g. after Wi-Fi <-> Cellular / VPN switch or host switch)
    /// so the next reconnect binds immediately to the active interface/host.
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

    public func resetLastEventId(for path: String? = nil, hostKey: String? = nil) {
        switch (hostKey, path) {
        case (let h?, let p?):
            lastEventIdsByKey.removeValue(forKey: cursorKey(hostKey: h, path: p))
        case (let h?, nil):
            let prefix = "\(h)|"
            lastEventIdsByKey = lastEventIdsByKey.filter { !$0.key.hasPrefix(prefix) }
        case (nil, let p?):
            lastEventIdsByKey.removeValue(forKey: cursorKey(hostKey: "default", path: p))
        case (nil, nil):
            lastEventIdsByKey.removeAll()
        }
    }

    public func seedLastEventId(_ id: String?, for path: String = "/api/v1/events", hostKey: String = "default") {
        let key = cursorKey(hostKey: hostKey, path: path)
        guard let id, !id.isEmpty else {
            lastEventIdsByKey.removeValue(forKey: key)
            return
        }
        // Only advance numeric cursors monotonically so stale responses never rewind Last-Event-ID.
        if let existing = lastEventIdsByKey[key],
           let existingNum = Int(existing),
           let nextNum = Int(id),
           nextNum <= existingNum {
            return
        }
        lastEventIdsByKey[key] = id
    }

    public func currentLastEventId(for path: String = "/api/v1/events", hostKey: String = "default") -> String? {
        lastEventIdsByKey[cursorKey(hostKey: hostKey, path: path)]
    }

    /// Streams SSE events with exponential backoff reconnection and isolated per-(host, path) `Last-Event-ID` resume.
    /// Reads raw bytes (splitting on `\n` and preserving empty-line delimiters) because Foundation's
    /// `AsyncBytes.lines` skips blank lines (`\n\n`) and would otherwise swallow all SSE events.
    /// Stops immediately on confirmed Core `401` (`DEVICE_TOKEN_REVOKED` / `INVALID_TOKEN`) or task cancellation.
    /// Proxy `401` responses lacking those Core machine codes emit `.disconnected` and never wipe saved host tokens.
    public func stream(
        endpoint: ValidatedEndpoint,
        token: String,
        path: String = "/api/v1/events",
        hostKey: String = "default",
        maxBackoffSeconds: Double = 30.0,
        trackLastEventId: Bool = true
    ) -> AsyncStream<SSEStreamMessage> {
        let bucketKey = cursorKey(hostKey: hostKey, path: path)
        return AsyncStream { continuation in
            let task = Task {
                var attempt = 0
                while !Task.isCancelled {
                    do {
                        guard var components = URLComponents(string: endpoint.baseOrigin) else {
                            continuation.yield(.disconnected("Invalid endpoint."))
                            break
                        }
                        components.percentEncodedPath = endpoint.pathPrefix + path
                        guard let url = components.url else {
                            continuation.yield(.disconnected("Invalid SSE URL."))
                            break
                        }

                        var request = URLRequest(url: url)
                        request.httpMethod = "GET"
                        request.cachePolicy = .reloadIgnoringLocalCacheData
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                        if trackLastEventId, let resumeId = self.lastEventIdsByKey[bucketKey], !resumeId.isEmpty {
                            request.setValue(resumeId, forHTTPHeaderField: "Last-Event-ID")
                        }

                        let (bytes, response) = try await self.session.bytes(for: request, delegate: self.noRedirectDelegate)
                        guard let http = response as? HTTPURLResponse else {
                            throw ArmilAPIError.networkUnavailable("Non-HTTP SSE response")
                        }

                        if http.statusCode == 401 {
                            var bodyBytes: [UInt8] = []
                            bodyBytes.reserveCapacity(512)
                            do {
                                for try await byte in bytes {
                                    bodyBytes.append(byte)
                                    if bodyBytes.count >= 4096 { break }
                                }
                            } catch {
                                // Best-effort body read on 401
                            }
                            let mapped = URLSessionAPIClient.mapHTTPError(statusCode: 401, data: Data(bodyBytes))
                            if mapped.isConfirmedTokenInvalidation {
                                continuation.yield(.revoked(mapped.localizedDescription))
                                break
                            }
                            throw mapped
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
                                        self.lastEventIdsByKey[bucketKey] = String(latestSeq)
                                    } else {
                                        self.lastEventIdsByKey.removeValue(forKey: bucketKey)
                                    }
                                } else if event.event == "sync" {
                                    // Prefer an explicit `id:` on this frame, or advance using `data.seq` / `payload.seq`
                                    // so an inherited `currentId` from an earlier frame never blocks a data-only sync watermark.
                                    let explicitFrameId = event.hasExplicitId ? event.id : nil
                                    let dataSeqId = Self.extractSyncSeq(from: event.data).map(String.init)
                                    if let explicitFrameId, !explicitFrameId.isEmpty {
                                        self.advanceCursorMonotonically(explicitFrameId, forKey: bucketKey)
                                    }
                                    if let dataSeqId, !dataSeqId.isEmpty {
                                        self.advanceCursorMonotonically(dataSeqId, forKey: bucketKey)
                                    }
                                } else if let eventId = event.id, !eventId.isEmpty {
                                    self.advanceCursorMonotonically(eventId, forKey: bucketKey)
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

    private func advanceCursorMonotonically(_ id: String, forKey key: String) {
        if let existing = lastEventIdsByKey[key],
           let existingNum = Int(existing),
           let nextNum = Int(id),
           nextNum <= existingNum {
            return
        }
        lastEventIdsByKey[key] = id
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

    private static func extractSyncSeq(from data: String) -> Int? {
        guard let raw = data.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            return nil
        }
        if let seq = obj["seq"] as? Int {
            return seq
        }
        if let seqNum = obj["seq"] as? NSNumber {
            return seqNum.intValue
        }
        if let payload = obj["payload"] as? [String: Any] {
            if let seq = payload["seq"] as? Int {
                return seq
            }
            if let seqNum = payload["seq"] as? NSNumber {
                return seqNum.intValue
            }
        }
        return nil
    }
}
