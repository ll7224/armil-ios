import Foundation

public struct HealthCheckResult: Equatable, Sendable {
    public let response: HealthResponse
    public let latencyMs: Int

    public init(response: HealthResponse, latencyMs: Int) {
        self.response = response
        self.latencyMs = latencyMs
    }
}

public struct DownloadedAttachment: Equatable, Sendable {
    public let data: Data
    public let contentType: String?
    public let suggestedFileName: String?

    public init(data: Data, contentType: String? = nil, suggestedFileName: String? = nil) {
        self.data = data
        self.contentType = contentType
        self.suggestedFileName = suggestedFileName
    }
}

public protocol ArmilAPIClientProtocol: Sendable {
    func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult
    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse
    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse
    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws

    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot
    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession
    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse

    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession
    func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws
    func invokeSlashCommand(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, name: String, args: String?) async throws
    func interruptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws
    func uploadAttachment(endpoint: ValidatedEndpoint, token: String, fileName: String, data: Data) async throws -> AttachmentUploadResponse
    func downloadAttachment(endpoint: ValidatedEndpoint, token: String, attachmentId: String) async throws -> DownloadedAttachment

    func respondToApproval(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        requestId: String,
        attempt: Int,
        decision: String,
        message: String?,
        answers: [String: String]?
    ) async throws

    func switchModel(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, model: String, effort: String?) async throws
    func switchEffort(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, effort: String) async throws
    func requestAgentSwitch(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        requestId: String,
        agentId: String,
        note: String?,
        attachments: [String]?,
        stopActiveDelegations: Bool
    ) async throws -> AgentSwitchResponse
    func cancelAgentSwitch(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        requestId: String?
    ) async throws -> CancelSwitchResponse
    func setPermissionMode(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, mode: PermissionMode) async throws
    func switchAccount(endpoint: ValidatedEndpoint, token: String, stageId: String, account: String) async throws

    func startGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, objective: String, tokenBudget: Int?) async throws
    func pauseGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws
    func resumeGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws
    func clearGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, confirmInterrupt: Bool) async throws
    func setCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, enabled: Bool?, strategy: CollaborationStrategy?) async throws -> CollaborationPatchResponse
    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse?
    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse?
    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws

    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt

    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws

    /// Rebuilds pooled transport connections (e.g. after Wi-Fi <-> Cellular / VPN switch or manual retry).
    func resetConnections(cancelInFlight: Bool)
}

public extension ArmilAPIClientProtocol {
    func resetConnections(cancelInFlight: Bool) {}

    func resetConnections() {
        resetConnections(cancelInFlight: false)
    }
}

public final class URLSessionAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    private let customSession: URLSession?
    private let sessionLock = NSLock()
    private var managedSession: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(session: URLSession? = nil) {
        self.customSession = session
        if let session {
            self.managedSession = session
        } else {
            self.managedSession = URLSession(configuration: Self.makeDefaultConfiguration())
        }
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    public static func makeDefaultConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return config
    }

    public func resetConnections(cancelInFlight: Bool = false) {
        guard customSession == nil else { return }
        sessionLock.lock()
        let oldSession = managedSession
        managedSession = URLSession(configuration: Self.makeDefaultConfiguration())
        sessionLock.unlock()

        if cancelInFlight {
            oldSession.invalidateAndCancel()
        } else {
            oldSession.finishTasksAndInvalidate()
        }
    }

    private func currentSession() -> URLSession {
        if let customSession { return customSession }
        sessionLock.lock()
        defer { sessionLock.unlock() }
        return managedSession
    }

    // MARK: - Pairing & Handshake

    public func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult {
        let start = Date()
        let response: HealthResponse = try await request(
            endpoint: endpoint,
            path: "/api/v1/health",
            method: "GET",
            token: nil,
            timeoutOverride: 12
        )
        let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
        guard response.protocolVersion >= 1 else {
            throw ArmilAPIError.unsupportedProtocolVersion(response.protocolVersion)
        }
        return HealthCheckResult(response: response, latencyMs: latencyMs)
    }

    public func pairDevice(endpoint: ValidatedEndpoint, request body: PairDeviceRequest) async throws -> PairDeviceResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/auth/pair",
            method: "POST",
            token: nil,
            body: body
        )
    }

    public func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/auth/whoami",
            method: "GET",
            token: token,
            timeoutOverride: 12
        )
    }

    public func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/auth/devices/me",
            method: "DELETE",
            token: token
        )
    }

    // MARK: - Cockpit Snapshot & History

    public func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int = 10) async throws -> CockpitSnapshot {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit",
            queryItems: [
                URLQueryItem(name: "history", value: "summary"),
                URLQueryItem(name: "limit", value: String(limit)),
            ],
            method: "GET",
            token: token,
            timeoutOverride: 35
        )
    }

    public func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/sessions/\(encodePathSegment(workItemId))",
            method: "GET",
            token: token
        )
    }

    public func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/session-history",
            queryItems: [URLQueryItem(name: "beforeRound", value: String(beforeRound))],
            method: "GET",
            token: token
        )
    }

    public func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/slash-catalog",
            method: "GET",
            token: token
        )
    }

    // MARK: - Session Control & Chat

    public func createWorkItem(endpoint: ValidatedEndpoint, token: String, request body: CreateWorkItemRequest) async throws -> CockpitSession {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/work-items",
            method: "POST",
            token: token,
            body: body
        )
    }

    public func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws {
        struct Payload: Encodable {
            let body: String
            let attachments: [String]?
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/input",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(body: body, attachments: attachments.isEmpty ? nil : attachments)
        )
    }

    public func invokeSlashCommand(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, name: String, args: String?) async throws {
        struct Payload: Encodable {
            let name: String
            let args: String?
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/command",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(name: name, args: args)
        )
    }

    public func interruptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/interrupt",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token
        )
    }

    public func uploadAttachment(endpoint: ValidatedEndpoint, token: String, fileName: String, data: Data) async throws -> AttachmentUploadResponse {
        let url = try buildURL(endpoint: endpoint, path: "/api/v1/attachments", queryItems: [])
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let encodedName = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        urlRequest.setValue(encodedName, forHTTPHeaderField: "X-Attachment-Name")
        urlRequest.httpBody = data

        let responseData = try await execute(urlRequest, path: "/api/v1/attachments", retryOnTransientFailure: false)
        return try decode(AttachmentUploadResponse.self, from: responseData)
    }

    public func downloadAttachment(endpoint: ValidatedEndpoint, token: String, attachmentId: String) async throws -> DownloadedAttachment {
        let path = "/api/v1/attachments/\(encodePathSegment(attachmentId))"
        let url = try buildURL(
            endpoint: endpoint,
            path: path,
            queryItems: []
        )
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await currentSession().data(for: urlRequest)
        } catch {
            if NetworkErrorFormatter.isTransientRetryableTransportError(error) {
                resetConnections(cancelInFlight: false)
                try? await Task.sleep(nanoseconds: 350_000_000)
                do {
                    (data, response) = try await currentSession().data(for: urlRequest)
                } catch let retryError {
                    throw ArmilAPIError.networkUnavailable(NetworkErrorFormatter.format(error: retryError, path: path))
                }
            } else {
                throw ArmilAPIError.networkUnavailable(NetworkErrorFormatter.format(error: error, path: path))
            }
        }

        guard let http = response as? HTTPURLResponse else {
            throw ArmilAPIError.networkUnavailable("Invalid HTTP response.")
        }

        guard (200...299).contains(http.statusCode) else {
            throw Self.mapHTTPError(statusCode: http.statusCode, data: data)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        let suggested = http.suggestedFilename
        return DownloadedAttachment(data: data, contentType: contentType, suggestedFileName: suggested)
    }

    public func respondToApproval(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        requestId: String,
        attempt: Int,
        decision: String,
        message: String?,
        answers: [String: String]?
    ) async throws {
        struct Payload: Encodable {
            let decision: String
            let message: String?
            let answers: [String: String]?
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/approvals/\(encodePathSegment(requestId))",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(decision: decision, message: message, answers: answers)
        )
    }

    // MARK: - Model, Effort, Handoff & Controls

    public func switchModel(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, model: String, effort: String?) async throws {
        struct Payload: Encodable {
            let model: String
            let effort: String?
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/model",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(model: model, effort: effort)
        )
    }

    public func switchEffort(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, effort: String) async throws {
        struct Payload: Encodable {
            let effort: String
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/effort",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(effort: effort)
        )
    }

    /// Strict payload matching Mac Core `POST /api/v1/stages/:stageId/switch` (`.strict()` schema).
    public struct AgentSwitchRequestBody: Encodable, Equatable, Sendable {
        public let requestId: String
        public let agentId: String
        public let note: String?
        public let attachments: [String]?

        public init(requestId: String, agentId: String, note: String? = nil, attachments: [String]? = nil) {
            self.requestId = requestId
            self.agentId = agentId
            let cleanedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.note = (cleanedNote?.isEmpty == false) ? cleanedNote : nil
            self.attachments = (attachments?.isEmpty == false) ? attachments : nil
        }
    }

    /// Strict payload matching Mac Core `PATCH /api/v1/stages/:stageId/collaboration` (`.strict()` schema).
    public struct CollaborationPatchBody: Encodable, Equatable, Sendable {
        public let enabled: Bool?
        public let strategy: CollaborationStrategy?

        public init(enabled: Bool? = nil, strategy: CollaborationStrategy? = nil) {
            self.enabled = enabled
            self.strategy = strategy
        }
    }

    public struct CollaborationPauseBody: Encodable, Equatable, Sendable {
        public let paused: Bool

        public init(paused: Bool) {
            self.paused = paused
        }
    }

    public struct DelegationDispatchBody: Encodable, Equatable, Sendable {
        public let strategy: CollaborationStrategy?

        public init(strategy: CollaborationStrategy? = nil) {
            self.strategy = strategy
        }
    }

    private struct EmptyJSONBody: Encodable {}

    public func requestAgentSwitch(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        requestId: String,
        agentId: String,
        note: String? = nil,
        attachments: [String]? = nil,
        stopActiveDelegations: Bool = false
    ) async throws -> AgentSwitchResponse {
        var items = [URLQueryItem(name: "attempt", value: String(attempt))]
        if stopActiveDelegations {
            items.append(URLQueryItem(name: "stopActiveDelegations", value: "1"))
        }
        let body = AgentSwitchRequestBody(
            requestId: requestId,
            agentId: agentId,
            note: note,
            attachments: attachments
        )
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/switch",
            queryItems: items,
            method: "POST",
            token: token,
            body: body
        )
        if data.isEmpty {
            return AgentSwitchResponse(accepted: true, pending: false)
        }
        return (try? decoder.decode(AgentSwitchResponse.self, from: data)) ?? AgentSwitchResponse(accepted: true, pending: false)
    }

    public func cancelAgentSwitch(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        requestId: String? = nil
    ) async throws -> CancelSwitchResponse {
        var items = [URLQueryItem(name: "attempt", value: String(attempt))]
        if let requestId, !requestId.isEmpty {
            items.append(URLQueryItem(name: "requestId", value: requestId))
        }
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/switch",
            queryItems: items,
            method: "DELETE",
            token: token
        )
        if data.isEmpty {
            return CancelSwitchResponse(cancelled: true)
        }
        return (try? decoder.decode(CancelSwitchResponse.self, from: data)) ?? CancelSwitchResponse(cancelled: true)
    }

    public func setPermissionMode(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, mode: PermissionMode) async throws {
        struct Payload: Encodable {
            let mode: PermissionMode
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/permission-mode",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(mode: mode)
        )
    }

    public func switchAccount(endpoint: ValidatedEndpoint, token: String, stageId: String, account: String) async throws {
        struct Payload: Encodable {
            let account: String
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/cockpit/sessions/\(encodePathSegment(stageId))/switch-account",
            method: "POST",
            token: token,
            body: Payload(account: account)
        )
    }

    public func startGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, objective: String, tokenBudget: Int?) async throws {
        struct Payload: Encodable {
            let objective: String
            let tokenBudget: Int?
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/goal",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: Payload(objective: objective, tokenBudget: tokenBudget)
        )
    }

    public func pauseGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/goal/pause",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token
        )
    }

    public func resumeGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/goal/resume",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token
        )
    }

    public func clearGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, confirmInterrupt: Bool) async throws {
        var items = [URLQueryItem(name: "attempt", value: String(attempt))]
        if confirmInterrupt {
            items.append(URLQueryItem(name: "confirmInterrupt", value: "true"))
        }
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/goal",
            queryItems: items,
            method: "DELETE",
            token: token
        )
    }

    public func setCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        enabled: Bool? = nil,
        strategy: CollaborationStrategy? = nil
    ) async throws -> CollaborationPatchResponse {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/collaboration",
            method: "PATCH",
            token: token,
            body: CollaborationPatchBody(enabled: enabled, strategy: strategy)
        )
        if data.isEmpty {
            return CollaborationPatchResponse(
                collaboration: SessionCollaborationState(
                    enabled: enabled ?? true,
                    strategy: strategy ?? .auto
                )
            )
        }
        return try decode(CollaborationPatchResponse.self, from: data, path: "/api/v1/stages/\(stageId)/collaboration")
    }

    public func setCollaborationPaused(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        paused: Bool
    ) async throws -> CollaborationPatchResponse? {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/collaboration/pause",
            method: "POST",
            token: token,
            body: CollaborationPauseBody(paused: paused)
        )
        guard !data.isEmpty else { return nil }
        return try? decoder.decode(CollaborationPatchResponse.self, from: data)
    }

    public func extendCollaborationLimit(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String
    ) async throws -> CollaborationPatchResponse? {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/collaboration/extend-limit",
            method: "POST",
            token: token,
            body: EmptyJSONBody()
        )
        guard !data.isEmpty else { return nil }
        return try? decoder.decode(CollaborationPatchResponse.self, from: data)
    }

    public func dispatchDelegation(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        strategy: CollaborationStrategy?
    ) async throws {
        _ = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/delegations/dispatch",
            method: "POST",
            token: token,
            body: DelegationDispatchBody(strategy: strategy)
        )
    }

    public func cancelDelegation(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String
    ) async throws {
        _ = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/delegations/\(encodePathSegment(delegationId))/cancel",
            method: "POST",
            token: token,
            body: EmptyJSONBody()
        )
    }

    // MARK: - Diffs, Accept & Worktree Apply

    public func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/diffs",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "GET",
            token: token
        )
    }

    public func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/accept",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token
        )
    }

    public func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/sessions/\(encodePathSegment(workItemId))/worktree/apply",
            method: "POST",
            token: token
        )
    }

    // MARK: - Host Keep-Awake & Push Relay

    public func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/host/keep-awake",
            method: "GET",
            token: token
        )
    }

    public func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus {
        struct Payload: Encodable { let enabled: Bool }
        return try await request(
            endpoint: endpoint,
            path: "/api/v1/host/keep-awake",
            method: "PATCH",
            token: token,
            body: Payload(enabled: enabled)
        )
    }

    public func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/notifications/push",
            method: "GET",
            token: token
        )
    }

    public func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/notifications/push",
            method: "PATCH",
            token: token,
            body: patch
        )
    }

    public func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/notifications/push/test",
            method: "POST",
            token: token
        )
    }

    // MARK: - Internal Transport Helpers

    private func request<T: Decodable>(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?,
        timeoutOverride: TimeInterval? = nil
    ) async throws -> T {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        if let timeoutOverride {
            urlRequest.timeoutInterval = timeoutOverride
        }
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let data = try await execute(urlRequest, path: path, retryOnTransientFailure: method == "GET")
        return try decode(T.self, from: data, path: path)
    }

    private func request<T: Decodable, B: Encodable>(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?,
        body: B
    ) async throws -> T {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try encoder.encode(body)
        let data = try await execute(urlRequest, path: path, retryOnTransientFailure: false)
        return try decode(T.self, from: data, path: path)
    }

    private func requestRaw(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?
    ) async throws -> Data {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return try await execute(urlRequest, path: path, retryOnTransientFailure: method == "GET")
    }

    private func requestRaw<B: Encodable>(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?,
        body: B
    ) async throws -> Data {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try encoder.encode(body)
        return try await execute(urlRequest, path: path, retryOnTransientFailure: false)
    }

    private func requestVoid(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?
    ) async throws {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        _ = try await execute(urlRequest, path: path, retryOnTransientFailure: method == "GET")
    }

    private func requestVoid<B: Encodable>(
        endpoint: ValidatedEndpoint,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        token: String?,
        body: B
    ) async throws {
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: queryItems)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try encoder.encode(body)
        _ = try await execute(urlRequest, path: path, retryOnTransientFailure: false)
    }

    private func buildURL(endpoint: ValidatedEndpoint, path: String, queryItems: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: endpoint.origin) else {
            throw ArmilAPIError.invalidEndpoint(.malformedURL)
        }
        components.path = path
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw ArmilAPIError.invalidEndpoint(.malformedURL)
        }
        return url
    }

    private func execute(_ request: URLRequest, path: String, retryOnTransientFailure: Bool) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await currentSession().data(for: request)
        } catch {
            if retryOnTransientFailure, NetworkErrorFormatter.isTransientRetryableTransportError(error) {
                // Tear down potentially stale Wi-Fi/VPN sockets and retry once on a fresh URLSession.
                resetConnections(cancelInFlight: false)
                try? await Task.sleep(nanoseconds: 350_000_000)
                do {
                    (data, response) = try await currentSession().data(for: request)
                } catch let retryError {
                    throw ArmilAPIError.networkUnavailable(NetworkErrorFormatter.format(error: retryError, path: path))
                }
            } else {
                throw ArmilAPIError.networkUnavailable(NetworkErrorFormatter.format(error: error, path: path))
            }
        }

        guard let http = response as? HTTPURLResponse else {
            throw ArmilAPIError.networkUnavailable("[\(path)] Invalid HTTP response.")
        }

        if (200...299).contains(http.statusCode) {
            return data
        }

        throw Self.mapHTTPError(statusCode: http.statusCode, data: data)
    }

    public static func mapHTTPError(statusCode: Int, data: Data) -> ArmilAPIError {
        let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
        let message = envelope?.error ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
        let code = envelope?.code

        switch statusCode {
        case 400:
            return .badRequest(message: message, code: code)
        case 401:
            if code == "DEVICE_TOKEN_REVOKED" {
                return .deviceTokenRevoked(message: message)
            }
            return .unauthorized(message: message, code: code)
        case 403:
            return .forbidden(message: message, code: code)
        case 409:
            if code == "ACTIVE_DELEGATIONS" {
                return .activeDelegationsConflict(
                    message: message,
                    delegations: envelope?.activeDelegations ?? []
                )
            }
            return .conflict(message: message, code: code)
        case 429:
            return .rateLimited(message: message, code: code)
        case 503:
            return .serviceUnavailable(message: message, code: code)
        default:
            return .httpError(statusCode: statusCode, message: message, code: code)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, path: String = "") throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let topKeys: String
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                topKeys = " keys=[\(obj.keys.sorted().joined(separator: ","))]"
            } else {
                topKeys = ""
            }
            let prefix = path.isEmpty ? "" : "\(path): "
            throw ArmilAPIError.decodingFailed("\(prefix)\(error)\(topKeys)")
        }
    }

    private func encodePathSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? segment
    }
}
