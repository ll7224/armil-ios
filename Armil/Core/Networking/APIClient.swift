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
    func checkHealth(endpoint: ValidatedEndpoint, timeoutSeconds: TimeInterval) async throws -> HealthCheckResult
    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse
    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse
    func fetchHostIdentity(endpoint: ValidatedEndpoint, token: String) async throws -> HostIdentityResponse
    func fetchHostSummary(endpoint: ValidatedEndpoint, token: String, timeoutSeconds: TimeInterval) async throws -> HostSummaryResponse
    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws
    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String, timeoutSeconds: TimeInterval) async throws

    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot
    func fetchEngines(endpoint: ValidatedEndpoint, token: String) async throws -> CockpitEnginesResponse
    func fetchCollaborationPresets(endpoint: ValidatedEndpoint, token: String) async throws -> CollaborationPresetsResponse
    func fetchCollaborationRoutes(endpoint: ValidatedEndpoint, token: String, stageId: String?, projectId: String?) async throws -> CollaborationRoutesResponse
    func fetchDelegationDetail(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws -> DelegationDetailResponse
    func fetchHandoffPreflight(endpoint: ValidatedEndpoint, token: String, stageId: String, agentId: String, mode: String) async throws -> HandoffPreflightResponse
    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession
    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse

    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession
    func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws
    func sendVersionedInput(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        body: String,
        attachments: [String],
        clientMessageId: String?,
        delegation: StageInputDelegationVersion?
    ) async throws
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
    func switchServiceTier(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, serviceTier: String) async throws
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
    func setCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        enabled: Bool?,
        strategy: CollaborationStrategy?,
        strategyScope: String?,
        reviewers: [CollaborationReviewerSpec]?
    ) async throws -> CollaborationPatchResponse
    func patchCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        patch: URLSessionAPIClient.CollaborationPatchBody
    ) async throws -> CollaborationPatchResponse
    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse?
    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse?
    func dismissCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, request: CollaborationDismissRequest) async throws -> CollaborationPatchResponse
    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws
    func controlDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String, command: TaskCommand) async throws -> DelegationActionResponse
    func resolveLegacyStartApproval(endpoint: ValidatedEndpoint, token: String, delegationId: String, allow: Bool, reason: String?) async throws -> DelegationActionResponse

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

    func dismissCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        request: CollaborationDismissRequest
    ) async throws -> CollaborationPatchResponse {
        CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: true))
    }

    func resetConnections() {
        resetConnections(cancelInFlight: false)
    }

    func checkHealth(endpoint: ValidatedEndpoint, timeoutSeconds: TimeInterval) async throws -> HealthCheckResult {
        try await checkHealth(endpoint: endpoint)
    }

    func fetchHostIdentity(endpoint: ValidatedEndpoint, token: String) async throws -> HostIdentityResponse {
        let identity = try await whoAmI(endpoint: endpoint, token: token)
        return HostIdentityResponse(
            hostId: identity.hostId ?? "",
            hostName: identity.hostName,
            customName: nil,
            osHostname: nil
        )
    }

    func fetchHostSummary(
        endpoint: ValidatedEndpoint,
        token: String,
        timeoutSeconds: TimeInterval = 2.0
    ) async throws -> HostSummaryResponse {
        throw ArmilAPIError.forbidden(message: "Host summary unsupported", code: "DESKTOP_ONLY")
    }

    func unpairCurrentDevice(
        endpoint: ValidatedEndpoint,
        token: String,
        timeoutSeconds: TimeInterval
    ) async throws {
        try await unpairCurrentDevice(endpoint: endpoint, token: token)
    }

    func fetchEngines(endpoint: ValidatedEndpoint, token: String) async throws -> CockpitEnginesResponse {
        CockpitEnginesResponse(engines: [])
    }

    func fetchCollaborationPresets(endpoint: ValidatedEndpoint, token: String) async throws -> CollaborationPresetsResponse {
        CollaborationPresetsResponse(presets: [])
    }

    func fetchCollaborationRoutes(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String? = nil,
        projectId: String? = nil
    ) async throws -> CollaborationRoutesResponse {
        CollaborationRoutesResponse(routes: [])
    }

    func fetchDelegationDetail(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String
    ) async throws -> DelegationDetailResponse {
        DelegationDetailResponse(
            delegation: CollaborationDelegation(id: delegationId, title: delegationId, status: "running")
        )
    }

    func sendVersionedInput(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        body: String,
        attachments: [String],
        clientMessageId: String?,
        delegation: StageInputDelegationVersion?
    ) async throws {
        try await sendInput(endpoint: endpoint, token: token, stageId: stageId, attempt: attempt, body: body, attachments: attachments)
    }

    func patchCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        patch: URLSessionAPIClient.CollaborationPatchBody
    ) async throws -> CollaborationPatchResponse {
        try await setCollaboration(
            endpoint: endpoint,
            token: token,
            stageId: stageId,
            enabled: patch.enabled,
            strategy: patch.strategy,
            strategyScope: patch.strategyScope,
            reviewers: patch.reviewers
        )
    }

    func controlDelegation(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String,
        command: TaskCommand
    ) async throws -> DelegationActionResponse {
        DelegationActionResponse()
    }

    func resolveLegacyStartApproval(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String,
        allow: Bool,
        reason: String? = nil
    ) async throws -> DelegationActionResponse {
        DelegationActionResponse()
    }

    func fetchHandoffPreflight(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        agentId: String,
        mode: String = "inplace"
    ) async throws -> HandoffPreflightResponse {
        HandoffPreflightResponse()
    }

    func switchServiceTier(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        serviceTier: String
    ) async throws {}

    func setCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        enabled: Bool?,
        strategy: CollaborationStrategy?
    ) async throws -> CollaborationPatchResponse {
        try await setCollaboration(
            endpoint: endpoint,
            token: token,
            stageId: stageId,
            enabled: enabled,
            strategy: strategy,
            strategyScope: nil,
            reviewers: nil
        )
    }
}

/// Task delegate that strictly disables automatic HTTP 3xx redirections
/// (required for `POST /api/v1/auth/pair` and trust-anchor enforcement).
private final class NoRedirectTaskDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

public final class URLSessionAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    private let customSession: URLSession?
    private let sessionLock = NSLock()
    private var managedSession: URLSession
    private let pairingSession: URLSession?
    private let noRedirectDelegate = NoRedirectTaskDelegate()
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(session: URLSession? = nil) {
        self.customSession = session
        if let session {
            self.managedSession = session
            self.pairingSession = nil
        } else {
            self.managedSession = URLSession(configuration: Self.makeDefaultConfiguration())
            self.pairingSession = URLSession(configuration: Self.makePairingConfiguration())
        }
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    public static func makePairingConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return config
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
        try await checkHealth(endpoint: endpoint, timeoutSeconds: 12)
    }

    public func checkHealth(endpoint: ValidatedEndpoint, timeoutSeconds: TimeInterval) async throws -> HealthCheckResult {
        let start = Date()
        let response: HealthResponse = try await request(
            endpoint: endpoint,
            path: "/api/v1/health",
            method: "GET",
            token: nil,
            timeoutOverride: timeoutSeconds,
            retryOnTransientFailure: timeoutSeconds > 3.0
        )
        let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
        try HealthValidationPolicy.validate(response)
        return HealthCheckResult(response: response, latencyMs: latencyMs)
    }

    /// Independent unauthenticated pairing request (`POST /api/v1/auth/pair`).
    /// Never attaches `Authorization` and strictly disables automatic 3xx redirects.
    public func pairDevice(endpoint: ValidatedEndpoint, request body: PairDeviceRequest) async throws -> PairDeviceResponse {
        let path = "/api/v1/auth/pair"
        let url = try buildURL(endpoint: endpoint, path: path, queryItems: [])
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.timeoutInterval = 20
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(nil, forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try encoder.encode(body)

        let sessionToUse = customSession ?? pairingSession ?? currentSession()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await sessionToUse.data(for: urlRequest, delegate: noRedirectDelegate)
        } catch {
            throw ArmilAPIError.networkUnavailable(NetworkErrorFormatter.format(error: error, path: path))
        }

        guard let http = response as? HTTPURLResponse else {
            throw ArmilAPIError.networkUnavailable("[\(path)] Invalid HTTP response.")
        }

        if (300...399).contains(http.statusCode) {
            throw ArmilAPIError.httpError(
                statusCode: http.statusCode,
                message: "Pairing endpoint attempted an HTTP redirect (HTTP \(http.statusCode)), which is not allowed.",
                code: "REDIRECT_NOT_ALLOWED"
            )
        }

        guard (200...299).contains(http.statusCode) else {
            throw Self.mapHTTPError(statusCode: http.statusCode, data: data)
        }

        return try decode(PairDeviceResponse.self, from: data, path: path)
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

    public func fetchHostIdentity(endpoint: ValidatedEndpoint, token: String) async throws -> HostIdentityResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/host/identity",
            method: "GET",
            token: token,
            timeoutOverride: 10
        )
    }

    /// Lightweight multi-host summary probe (`GET /api/v1/host/summary`, default 2s timeout).
    /// Callers MUST ONLY invoke this when `capabilities.multiHost == true`.
    public func fetchHostSummary(
        endpoint: ValidatedEndpoint,
        token: String,
        timeoutSeconds: TimeInterval = 2.0
    ) async throws -> HostSummaryResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/host/summary",
            method: "GET",
            token: token,
            timeoutOverride: timeoutSeconds,
            retryOnTransientFailure: false
        )
    }

    public func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {
        try await unpairCurrentDevice(endpoint: endpoint, token: token, timeoutSeconds: 10)
    }

    public func unpairCurrentDevice(
        endpoint: ValidatedEndpoint,
        token: String,
        timeoutSeconds: TimeInterval
    ) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/auth/devices/me",
            method: "DELETE",
            token: token,
            timeoutOverride: timeoutSeconds
        )
    }

    // MARK: - Cockpit Snapshot & History

    public func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int = 10) async throws -> CockpitSnapshot {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit",
            queryItems: [
                URLQueryItem(name: "view", value: "mobile"),
                URLQueryItem(name: "history", value: "summary"),
                URLQueryItem(name: "limit", value: String(limit)),
            ],
            method: "GET",
            token: token,
            timeoutOverride: 35
        )
    }

    public func fetchEngines(endpoint: ValidatedEndpoint, token: String) async throws -> CockpitEnginesResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/engines",
            method: "GET",
            token: token,
            timeoutOverride: 20
        )
    }

    public func fetchCollaborationPresets(endpoint: ValidatedEndpoint, token: String) async throws -> CollaborationPresetsResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/collaboration-presets",
            method: "GET",
            token: token,
            timeoutOverride: 15
        )
    }

    public func fetchCollaborationRoutes(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String? = nil,
        projectId: String? = nil
    ) async throws -> CollaborationRoutesResponse {
        var items: [URLQueryItem] = []
        if let stageId, !stageId.isEmpty {
            items.append(URLQueryItem(name: "stageId", value: stageId))
        } else if let projectId, !projectId.isEmpty {
            items.append(URLQueryItem(name: "projectId", value: projectId))
        }
        return try await request(
            endpoint: endpoint,
            path: "/api/v1/collaboration/routes",
            queryItems: items,
            method: "GET",
            token: token,
            timeoutOverride: 15
        )
    }

    public func fetchDelegationDetail(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String
    ) async throws -> DelegationDetailResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/delegations/\(encodePathSegment(delegationId))",
            method: "GET",
            token: token,
            timeoutOverride: 20
        )
    }

    public func fetchHandoffPreflight(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        agentId: String,
        mode: String = "inplace"
    ) async throws -> HandoffPreflightResponse {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/handoff-preflight",
            queryItems: [
                URLQueryItem(name: "agentId", value: agentId),
                URLQueryItem(name: "mode", value: mode),
            ],
            method: "GET",
            token: token,
            timeoutOverride: 12
        )
    }

    public func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        try await request(
            endpoint: endpoint,
            path: "/api/v1/cockpit/sessions/\(encodePathSegment(workItemId))",
            queryItems: [
                URLQueryItem(name: "history", value: "summary"),
                URLQueryItem(name: "limit", value: "10"),
            ],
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

    /// Strict payload matching Mac Core `POST /api/v1/stages/:stageId/input` (`StageInputSchema.strict()`).
    public struct StageInputRequestBody: Encodable, Equatable, Sendable {
        public let body: String
        public let attachments: [String]?
        public let clientMessageId: String?
        public let delegation: StageInputDelegationVersion?

        public init(
            body: String,
            attachments: [String] = [],
            clientMessageId: String? = nil,
            delegation: StageInputDelegationVersion? = nil
        ) {
            self.body = body
            self.attachments = attachments.isEmpty ? nil : attachments
            let cleanedId = clientMessageId?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.clientMessageId = (cleanedId?.isEmpty == false) ? cleanedId : nil
            self.delegation = delegation
        }
    }

    public func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws {
        try await sendVersionedInput(
            endpoint: endpoint,
            token: token,
            stageId: stageId,
            attempt: attempt,
            body: body,
            attachments: attachments,
            clientMessageId: nil,
            delegation: nil
        )
    }

    public func sendVersionedInput(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        body: String,
        attachments: [String] = [],
        clientMessageId: String? = nil,
        delegation: StageInputDelegationVersion? = nil
    ) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/input",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: StageInputRequestBody(
                body: body,
                attachments: attachments,
                clientMessageId: clientMessageId,
                delegation: delegation
            )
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
            (data, response) = try await currentSession().data(for: urlRequest, delegate: noRedirectDelegate)
        } catch {
            if NetworkErrorFormatter.isTransientRetryableTransportError(error) {
                resetConnections(cancelInFlight: false)
                try? await Task.sleep(nanoseconds: 350_000_000)
                do {
                    (data, response) = try await currentSession().data(for: urlRequest, delegate: noRedirectDelegate)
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

        if (300...399).contains(http.statusCode) {
            throw ArmilAPIError.httpError(
                statusCode: http.statusCode,
                message: "Unexpected HTTP redirect (\(http.statusCode)) refused.",
                code: "REDIRECT_NOT_ALLOWED"
            )
        }

        guard (200...299).contains(http.statusCode) else {
            throw Self.mapHTTPError(statusCode: http.statusCode, data: data)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        let suggested = http.suggestedFilename
        return DownloadedAttachment(data: data, contentType: contentType, suggestedFileName: suggested)
    }

    /// Strict payload matching Mac Core `POST /api/v1/stages/:stageId/approvals/:requestId` (`StageApprovalDecisionSchema`).
    /// Core requires `answers` to be `Record<string, string[]>` (array of answers per question id).
    public struct ApprovalDecisionRequestBody: Encodable, Equatable, Sendable {
        public let decision: String
        public let message: String?
        public let answers: [String: [String]]?

        public init(decision: String, message: String? = nil, answers: [String: String]? = nil) {
            self.decision = decision
            let cleanedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.message = (cleanedMessage?.isEmpty == false) ? cleanedMessage : nil
            if let answers, !answers.isEmpty {
                self.answers = answers.mapValues { [$0] }
            } else {
                self.answers = nil
            }
        }

        public init(decision: String, message: String? = nil, multiAnswers: [String: [String]]?) {
            self.decision = decision
            let cleanedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.message = (cleanedMessage?.isEmpty == false) ? cleanedMessage : nil
            if let multiAnswers, !multiAnswers.isEmpty {
                self.answers = multiAnswers
            } else {
                self.answers = nil
            }
        }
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
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/approvals/\(encodePathSegment(requestId))",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: ApprovalDecisionRequestBody(decision: decision, message: message, answers: answers)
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

    public struct ServiceTierChangeBody: Encodable, Equatable, Sendable {
        public let serviceTier: String

        public init(serviceTier: String) {
            self.serviceTier = serviceTier
        }
    }

    public func switchServiceTier(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, serviceTier: String) async throws {
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/service-tier",
            queryItems: [URLQueryItem(name: "attempt", value: String(attempt))],
            method: "POST",
            token: token,
            body: ServiceTierChangeBody(serviceTier: serviceTier)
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

    /// Strict payload matching Mac Core `PATCH /api/v1/stages/:stageId/collaboration` (`StageCollaborationPatchSchema.strict()`).
    public struct CollaborationPatchBody: Encodable, Equatable, Sendable {
        public let version: Int?
        public let revision: Int?
        public let processEnabled: Bool?
        public let enabled: Bool?
        public let strategy: CollaborationStrategy?
        public let strategyScope: String?
        public let reviewers: [CollaborationReviewerSpec]?
        public let confirmation: CollaborationConfirmationMode?
        public let confirmModels: [String]?
        public let relayLimit: Int?
        public let maxRecoveries: Int?
        public let allowedAgentIds: [String]?
        public let excludedAgentIds: [String]?

        public init(
            version: Int? = nil,
            revision: Int? = nil,
            processEnabled: Bool? = nil,
            enabled: Bool? = nil,
            strategy: CollaborationStrategy? = nil,
            strategyScope: String? = nil,
            reviewers: [CollaborationReviewerSpec]? = nil,
            confirmation: CollaborationConfirmationMode? = nil,
            confirmModels: [String]? = nil,
            relayLimit: Int? = nil,
            maxRecoveries: Int? = nil,
            allowedAgentIds: [String]? = nil,
            excludedAgentIds: [String]? = nil
        ) {
            self.version = version
            self.revision = revision
            self.processEnabled = processEnabled
            self.enabled = enabled
            self.strategy = strategy
            self.strategyScope = strategyScope
            self.reviewers = reviewers
            self.confirmation = confirmation
            self.confirmModels = confirmModels
            self.relayLimit = relayLimit
            self.maxRecoveries = maxRecoveries
            self.allowedAgentIds = allowedAgentIds
            self.excludedAgentIds = excludedAgentIds
        }
    }

    public struct DelegationStartApprovalBody: Encodable, Equatable, Sendable {
        public let allow: Bool
        public let reason: String?

        public init(allow: Bool, reason: String? = nil) {
            self.allow = allow
            let cleaned = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.reason = (cleaned?.isEmpty == false) ? cleaned : nil
        }
    }

    public struct CollaborationPauseBody: Encodable, Equatable, Sendable {
        public let paused: Bool

        public init(paused: Bool) {
            self.paused = paused
        }
    }

    /// Strict payload matching Mac Core `POST /api/v1/stages/:stageId/delegations/dispatch` (`StageDelegationDispatchSchema`).
    public struct DelegationDispatchBody: Encodable, Equatable, Sendable {
        public let preset: String?

        public init(strategy: CollaborationStrategy? = nil) {
            switch strategy {
            case .verify: self.preset = "verify"
            case .dualReview: self.preset = "dual_review"
            default: self.preset = nil
            }
        }
    }

    /// Strict payload matching Mac Core `POST /api/v1/cockpit/sessions/:stageId/switch-account`.
    public struct SwitchAccountRequestBody: Encodable, Equatable, Sendable {
        public let accountId: String
        public let pinToSession: Bool

        public init(accountId: String, pinToSession: Bool = true) {
            self.accountId = accountId
            self.pinToSession = pinToSession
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
        try await requestVoid(
            endpoint: endpoint,
            path: "/api/v1/cockpit/sessions/\(encodePathSegment(stageId))/switch-account",
            method: "POST",
            token: token,
            body: SwitchAccountRequestBody(accountId: account, pinToSession: true)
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
        strategy: CollaborationStrategy? = nil,
        strategyScope: String? = nil,
        reviewers: [CollaborationReviewerSpec]? = nil
    ) async throws -> CollaborationPatchResponse {
        try await patchCollaboration(
            endpoint: endpoint,
            token: token,
            stageId: stageId,
            patch: CollaborationPatchBody(
                enabled: enabled,
                strategy: strategy,
                strategyScope: strategyScope,
                reviewers: reviewers
            )
        )
    }

    public func patchCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        patch: CollaborationPatchBody
    ) async throws -> CollaborationPatchResponse {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/collaboration",
            method: "PATCH",
            token: token,
            body: patch
        )
        if data.isEmpty {
            return CollaborationPatchResponse(
                collaboration: SessionCollaborationState(
                    enabled: patch.enabled ?? patch.processEnabled ?? true,
                    strategy: patch.strategy ?? .auto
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

    public func dismissCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        request body: CollaborationDismissRequest
    ) async throws -> CollaborationPatchResponse {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/stages/\(encodePathSegment(stageId))/collaboration/dismiss",
            method: "POST",
            token: token,
            body: body
        )
        return try decode(
            CollaborationPatchResponse.self,
            from: data,
            path: "/api/v1/stages/\(stageId)/collaboration/dismiss"
        )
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

    public func controlDelegation(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String,
        command: TaskCommand
    ) async throws -> DelegationActionResponse {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/delegations/\(encodePathSegment(delegationId))/control",
            method: "POST",
            token: token,
            body: command
        )
        guard !data.isEmpty else { return DelegationActionResponse() }
        return try decode(DelegationActionResponse.self, from: data, path: "/api/v1/delegations/\(delegationId)/control")
    }

    public func resolveLegacyStartApproval(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String,
        allow: Bool,
        reason: String? = nil
    ) async throws -> DelegationActionResponse {
        let data = try await requestRaw(
            endpoint: endpoint,
            path: "/api/v1/delegations/\(encodePathSegment(delegationId))/start-approval",
            method: "POST",
            token: token,
            body: DelegationStartApprovalBody(allow: allow, reason: reason)
        )
        guard !data.isEmpty else { return DelegationActionResponse() }
        return try decode(DelegationActionResponse.self, from: data, path: "/api/v1/delegations/\(delegationId)/start-approval")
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
        timeoutOverride: TimeInterval? = nil,
        retryOnTransientFailure: Bool? = nil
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
        let shouldRetry = retryOnTransientFailure ?? (method == "GET")
        let data = try await execute(urlRequest, path: path, retryOnTransientFailure: shouldRetry)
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
        token: String?,
        timeoutOverride: TimeInterval? = nil
    ) async throws {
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
        guard var components = URLComponents(string: endpoint.baseOrigin) else {
            throw ArmilAPIError.invalidEndpoint(.malformedURL)
        }
        // Both `endpoint.pathPrefix` and `path` (which already percent-encodes dynamic segments)
        // are canonical percent-encoded path strings; assigning `percentEncodedPath` avoids double-encoding `%20` -> `%2520`.
        components.percentEncodedPath = endpoint.pathPrefix + path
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
            (data, response) = try await currentSession().data(for: request, delegate: noRedirectDelegate)
        } catch {
            if retryOnTransientFailure, NetworkErrorFormatter.isTransientRetryableTransportError(error) {
                // Tear down potentially stale Wi-Fi/VPN sockets and retry once on a fresh URLSession.
                resetConnections(cancelInFlight: false)
                try? await Task.sleep(nanoseconds: 350_000_000)
                do {
                    (data, response) = try await currentSession().data(for: request, delegate: noRedirectDelegate)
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

        if (300...399).contains(http.statusCode) {
            throw ArmilAPIError.httpError(
                statusCode: http.statusCode,
                message: "Unexpected HTTP redirect (\(http.statusCode)) refused.",
                code: "REDIRECT_NOT_ALLOWED"
            )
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
