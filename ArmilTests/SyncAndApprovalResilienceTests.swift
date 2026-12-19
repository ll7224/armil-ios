import Foundation
import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

private final class SyncTestURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let currentHandler = Self.lock.withLock { Self.handler }
        guard let currentHandler else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let (response, data) = currentHandler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class ControllableMockAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    var onHealth: (@Sendable () async throws -> HealthCheckResult)?
    var onWhoAmI: (@Sendable () async throws -> WhoAmIResponse)?
    var onFetchCockpit: (@Sendable (Int) async throws -> CockpitSnapshot)?
    var onFetchSession: (@Sendable (String) async throws -> CockpitSession)?
    var onCreateWorkItem: (@Sendable (CreateWorkItemRequest) async throws -> CockpitSession)?
    var onRespondToApproval: (@Sendable (String, String, Int, String) async throws -> Void)?
    var onResolveLegacyStartApproval: (@Sendable (String, Bool, String?) async throws -> DelegationActionResponse)?
    var onFetchDelegationDetail: (@Sendable (String) async throws -> DelegationDetailResponse)?
    var onControlDelegation: (@Sendable (String, TaskCommand) async throws -> DelegationActionResponse)?

    func resetConnections(cancelInFlight: Bool) {}

    func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult {
        if let onHealth { return try await onHealth() }
        return HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 12)
    }

    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse {
        PairDeviceResponse(deviceId: "dev_1", deviceName: request.deviceName, actor: "mobile:dev_1", token: "aos_dev_test", protocolVersion: 1)
    }

    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse {
        if let onWhoAmI { return try await onWhoAmI() }
        return WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac-studio")
    }

    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {}

    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot {
        if let onFetchCockpit { return try await onFetchCockpit(limit) }
        return CockpitSnapshot()
    }

    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        if let onFetchSession { return try await onFetchSession(workItemId) }
        return CockpitSession(
            workItemId: workItemId,
            stageId: "st_\(workItemId)",
            callsign: "MOCK",
            title: "Mock Session",
            projectId: "proj_1",
            projectName: "armil",
            status: .running
        )
    }

    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        SessionHistoryResponse(turns: [], hasMore: false)
    }

    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse {
        SlashCatalogResponse()
    }

    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession {
        if let onCreateWorkItem { return try await onCreateWorkItem(request) }
        fatalError("Unused in mock")
    }

    func fetchDelegationDetail(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws -> DelegationDetailResponse {
        if let onFetchDelegationDetail { return try await onFetchDelegationDetail(delegationId) }
        return DelegationDetailResponse(delegation: CollaborationDelegation(id: delegationId, title: delegationId, status: "running"))
    }

    func resolveLegacyStartApproval(endpoint: ValidatedEndpoint, token: String, delegationId: String, allow: Bool, reason: String?) async throws -> DelegationActionResponse {
        if let onResolveLegacyStartApproval { return try await onResolveLegacyStartApproval(delegationId, allow, reason) }
        return DelegationActionResponse()
    }

    func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws {}
    func invokeSlashCommand(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, name: String, args: String?) async throws {}
    func interruptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}

    func uploadAttachment(endpoint: ValidatedEndpoint, token: String, fileName: String, data: Data) async throws -> AttachmentUploadResponse {
        AttachmentUploadResponse(id: "att_1", name: fileName, sizeBytes: data.count)
    }

    func downloadAttachment(endpoint: ValidatedEndpoint, token: String, attachmentId: String) async throws -> DownloadedAttachment {
        DownloadedAttachment(data: Data("mock".utf8), contentType: "text/plain", suggestedFileName: "\(attachmentId).txt")
    }

    func respondToApproval(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        requestId: String,
        attempt: Int,
        decision: String,
        message: String?,
        answers: [String: String]?
    ) async throws {
        if let onRespondToApproval {
            try await onRespondToApproval(stageId, requestId, attempt, decision)
        }
    }

    func controlDelegation(
        endpoint: ValidatedEndpoint,
        token: String,
        delegationId: String,
        command: TaskCommand
    ) async throws -> DelegationActionResponse {
        if let onControlDelegation {
            return try await onControlDelegation(delegationId, command)
        }
        return DelegationActionResponse()
    }

    func switchModel(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, model: String, effort: String?) async throws {}
    func switchEffort(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, effort: String) async throws {}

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
    ) async throws -> AgentSwitchResponse {
        AgentSwitchResponse(accepted: true, pending: false)
    }

    func cancelAgentSwitch(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        attempt: Int,
        requestId: String?
    ) async throws -> CancelSwitchResponse {
        CancelSwitchResponse(cancelled: true)
    }

    func setPermissionMode(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, mode: PermissionMode) async throws {}
    func switchAccount(endpoint: ValidatedEndpoint, token: String, stageId: String, account: String) async throws {}
    func startGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, objective: String, tokenBudget: Int?) async throws {}
    func pauseGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func resumeGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func clearGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, confirmInterrupt: Bool) async throws {}

    func setCollaboration(
        endpoint: ValidatedEndpoint,
        token: String,
        stageId: String,
        enabled: Bool?,
        strategy: CollaborationStrategy?,
        strategyScope: String?,
        reviewers: [CollaborationReviewerSpec]?
    ) async throws -> CollaborationPatchResponse {
        CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: enabled ?? true, strategy: strategy ?? .auto))
    }

    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse? {
        CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: true, paused: paused))
    }

    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse? {
        CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: true, limitReached: false))
    }

    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws {}
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws {}
    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse { StageDiffsResponse() }
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt { WorktreeApplyReceipt(applied: true) }
    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus { HostKeepAwakeStatus(supported: true, enabled: true, active: true, acPower: true) }
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus { HostKeepAwakeStatus(supported: true, enabled: enabled, active: enabled, acPower: true) }
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings { PushRelaySettings() }
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings { PushRelaySettings(redacted: patch.redacted ?? true) }
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {}
}

final class SyncAndApprovalResilienceTests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SyncTestURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. SSEClient preserves blank-line delimiters & isolates Last-Event-ID per stream

    func testSSEClientDeliversEventsSeparatedByBlankLinesAndIsolatesLastEventId() async throws {
        let endpoint = try EndpointValidator.validate("https://mac.tail1234.ts.net")
        let lock = NSLock()
        var eventsConnectCount = 0
        var recordedEventsLastEventIds: [String?] = []
        var recordedSessionLastEventIds: [String?] = []

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let url = req.url!
                let lastId = req.value(forHTTPHeaderField: "Last-Event-ID")
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                if url.path == "/api/v1/events" {
                    let count: Int = lock.withLock {
                        eventsConnectCount += 1
                        recordedEventsLastEventIds.append(lastId)
                        return eventsConnectCount
                    }
                    if count == 1 {
                        let body = "id: 5857\nevent: work_item.updated\ndata: {\"seq\":5857}\n\nid: 5858\r\nevent: stage_task.approval\r\ndata: {\"seq\":5858}\r\n\r\n"
                        return (resp, Data(body.utf8))
                    }
                    let resetBody = "event: reset\ndata: {\"reason\":\"gap\",\"latestSeq\":6000}\n\n"
                    return (resp, Data(resetBody.utf8))
                } else {
                    lock.withLock { recordedSessionLastEventIds.append(lastId) }
                    let body = "id: 1\nevent: session.snapshot\ndata: {\"revision\":1}\n\nid: 2\nevent: session.patch\ndata: {\"revision\":2}\n\n"
                    return (resp, Data(body.utf8))
                }
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let client = SSEClient(session: makeMockSession())

        // 1. Consume two events from /api/v1/events (LF and CRLF delimiters) with bounded timeout
        let globalTask = Task<[SSEEvent], Never> {
            var received: [SSEEvent] = []
            let globalStream = await client.stream(endpoint: endpoint, token: "tok", path: "/api/v1/events", maxBackoffSeconds: 5, trackLastEventId: true)
            for await msg in globalStream {
                if case .event(let ev) = msg {
                    received.append(ev)
                    if received.count == 2 { break }
                }
            }
            return received
        }
        let receivedGlobal = await globalTask.value
        XCTAssertEqual(receivedGlobal.map(\.id), ["5857", "5858"])
        XCTAssertEqual(receivedGlobal.map(\.event), ["work_item.updated", "stage_task.approval"])
        let cursorAfterGlobal = await client.currentLastEventId(for: "/api/v1/events")
        XCTAssertEqual(cursorAfterGlobal, "5858")

        // 2. Consume session stream with trackLastEventId: false (emits id: 1 & 2)
        let sessionTask = Task<[SSEEvent], Never> {
            var received: [SSEEvent] = []
            let sessionStream = await client.stream(endpoint: endpoint, token: "tok", path: "/api/v1/cockpit/sessions/wi-1/stream", maxBackoffSeconds: 5, trackLastEventId: false)
            for await msg in sessionStream {
                if case .event(let ev) = msg {
                    received.append(ev)
                    if received.count == 2 { break }
                }
            }
            return received
        }
        let receivedSession = await sessionTask.value
        XCTAssertEqual(receivedSession.map(\.event), ["session.snapshot", "session.patch"])
        XCTAssertEqual(lock.withLock { recordedSessionLastEventIds }, [nil])
        let cursorAfterSession = await client.currentLastEventId(for: "/api/v1/events")
        XCTAssertEqual(cursorAfterSession, "5858")

        // 3. Reconnect /api/v1/events -> must send Last-Event-ID: 5858 and advance to 6000 on event: reset
        let resetTask = Task<Bool, Never> {
            let reconnectStream = await client.stream(endpoint: endpoint, token: "tok", path: "/api/v1/events", maxBackoffSeconds: 5, trackLastEventId: true)
            for await msg in reconnectStream {
                if case .event(let ev) = msg, ev.event == "reset" {
                    return true
                }
            }
            return false
        }
        let gotReset = await resetTask.value
        XCTAssertTrue(gotReset)
        XCTAssertEqual(lock.withLock { recordedEventsLastEventIds }, [nil, "5858"])
        let cursorAfterReset = await client.currentLastEventId(for: "/api/v1/events")
        XCTAssertEqual(cursorAfterReset, "6000")
    }

    // MARK: - 2. P1-01: ColdLaunchHandshakeMachine terminates immediately on fast failure or 401

    func testColdLaunchHandshakeExitsEarlyOnFastHealthFailureWithoutWaitingForSlowCockpit() async {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_tok",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = ControllableMockAPIClient()
        api.onHealth = {
            throw URLError(.cannotConnectToHost)
        }
        api.onWhoAmI = {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac")
        }
        api.onFetchCockpit = { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CockpitSnapshot()
        }

        let start = Date()
        let outcome = await ColdLaunchHandshakeMachine(api: api, keychain: keychain).run()
        let elapsed = Date().timeIntervalSince(start)

        guard case .offline = outcome else {
            return XCTFail("Expected .offline, got \(outcome)")
        }
        XCTAssertLessThan(elapsed, 1.0, "Handshake must cancel slow cockpit/whoami immediately when health fails")
    }

    func testColdLaunchHandshakeExitsEarlyOnFastWhoAmI401AndWipesKeychain() async throws {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_revoked",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = ControllableMockAPIClient()
        api.onHealth = {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 10)
        }
        api.onWhoAmI = {
            throw ArmilAPIError.deviceTokenRevoked(message: "Token revoked")
        }
        api.onFetchCockpit = { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CockpitSnapshot()
        }

        let start = Date()
        let outcome = await ColdLaunchHandshakeMachine(api: api, keychain: keychain).run()
        let elapsed = Date().timeIntervalSince(start)

        guard case .revoked = outcome else {
            return XCTFail("Expected .revoked, got \(outcome)")
        }
        XCTAssertLessThan(elapsed, 1.0, "401 revocation must terminate immediately without waiting for slow cockpit")
        XCTAssertNil(try keychain.loadCredentials())
    }

    // MARK: - 3. P1-02 & P1-05: Scoped ApprovalResolutionGuard prevents cross-session numeric ID collisions & in-flight TTL expiry

    func testApprovalResolutionGuardIsScopedAndInFlightNeverExpiresByTTL() {
        let now = Date()
        var guardState = ApprovalResolutionGuard(ttlSeconds: 30)

        let keyA = ApprovalTombstoneKey.toolApproval(workItemId: "wi-A", stageId: "st-A", attempt: 1, requestId: "2")
        guardState.beginResolution(keyA)

        let sessionA = CockpitSession(
            workItemId: "wi-A",
            stageId: "st-A",
            callsign: "AAA1",
            title: "Session A",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            attempts: 1,
            pendingApproval: PendingApproval(requestId: "2", toolName: "Bash", command: "rm -rf build")
        )
        let sessionB = CockpitSession(
            workItemId: "wi-B",
            stageId: "st-B",
            callsign: "BBB2",
            title: "Session B",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            attempts: 1,
            pendingApproval: PendingApproval(requestId: "2", toolName: "Bash", command: "git status")
        )

        // Even 120s later while still `.inFlight`, session A's tombstone remains active
        let sanitizedAInFlight = guardState.sanitizing(sessionA, now: now.addingTimeInterval(120))
        XCTAssertNil(sanitizedAInFlight.pendingApproval)
        XCTAssertEqual(sanitizedAInFlight.status, .running)

        // Session B has identical numeric requestId "2" and MUST NOT be stripped!
        let sanitizedB = guardState.sanitizing(sessionB, now: now.addingTimeInterval(5))
        XCTAssertEqual(sanitizedB.pendingApproval?.requestId, "2")
        XCTAssertEqual(sanitizedB.status, .waitingApproval)

        // Confirm at T+120s: TTL starts from confirmation time, NOT start time
        let confirmTime = now.addingTimeInterval(120)
        guardState.confirmResolution(keyA, now: confirmTime)
        XCTAssertNil(guardState.sanitizing(sessionA, now: confirmTime.addingTimeInterval(15)).pendingApproval)
        XCTAssertEqual(guardState.sanitizing(sessionA, now: confirmTime.addingTimeInterval(35)).pendingApproval?.requestId, "2")

        // Idempotent 409 detection
        XCTAssertTrue(ApprovalResolutionGuard.isAlreadyResolvedConflict(.conflict(message: "这个请求已经允许过了", code: nil)))
        XCTAssertTrue(ApprovalResolutionGuard.isAlreadyResolvedConflict(.conflict(message: "这个请求已经拒绝过了", code: nil)))
        XCTAssertTrue(ApprovalResolutionGuard.isAlreadyResolvedConflict(.conflict(message: "这个请求已经作废：Agent 那边已不再等它", code: nil)))
        XCTAssertFalse(ApprovalResolutionGuard.isAlreadyResolvedConflict(.conflict(message: "执行尝试已变化，请刷新后操作", code: nil)))
        XCTAssertFalse(ApprovalResolutionGuard.isAlreadyResolvedConflict(.badRequest(message: "bad", code: nil)))
    }

    // MARK: - 4. P1-03: V3 delegationStart tombstone suppresses delegationStart card WITHOUT swallowing subsequent tool approvals

    func testV3DelegationStartTombstoneClearsStartAttentionWithoutSwallowingSubsequentToolApprovals() {
        let now = Date()
        var guardState = ApprovalResolutionGuard(ttlSeconds: 30)
        let startKey = ApprovalTombstoneKey.delegationStart(
            workItemId: "wi-v3",
            delegationId: "del-1",
            revision: 2,
            runNo: 1,
            attemptNo: 1
        )
        guardState.confirmResolution(startKey, now: now)

        let v3Task = CollaborationTask(revision: 2, runNo: 1, attemptNo: 1, hold: "需确认后启动")
        let pendingStartDelegation = CollaborationDelegation(
            id: "del-1",
            childStageId: "child-st-1",
            title: "Write Patch",
            status: "queued",
            startApprovalStatus: "pending",
            task: v3Task
        )
        let startApprovalItem = DelegationPendingApproval(
            approvalId: "start-1",
            childStageId: "child-st-1",
            attempt: 1,
            delegationId: "del-1",
            toolName: "Start Delegation",
            kind: "delegation_start"
        )
        let staleSession = CockpitSession(
            workItemId: "wi-v3",
            stageId: "st-v3",
            callsign: "V301",
            title: "V3 Session",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(
                policy: SessionCollaborationPolicy(enabled: true, version: 3, revision: 1, processEnabled: true, strategy: .auto),
                delegations: [pendingStartDelegation],
                pendingApprovals: [startApprovalItem]
            )
        )

        let sanitizedStart = guardState.sanitizing(staleSession, now: now.addingTimeInterval(2))
        XCTAssertTrue(sanitizedStart.collaboration?.pendingApprovals.isEmpty == true)
        XCTAssertNil(sanitizedStart.collaboration?.delegations.first?.startApprovalStatus)
        // Must NOT resurrect as `.delegationStart` or `.heldTask` through CollaborationV3Policy!
        XCTAssertNil(CollaborationV3Policy.primaryAttention(for: sanitizedStart))
        XCTAssertNil(SessionPolicy.focusCardKind(for: sanitizedStart))

        // 5 seconds later, the approved delegation produces a brand new Bash tool approval under the same delegationId:
        let newToolApproval = DelegationPendingApproval(
            approvalId: "tool-99",
            childStageId: "child-st-1",
            attempt: 1,
            delegationId: "del-1",
            toolName: "Bash",
            command: "swift test",
            kind: nil
        )
        let runningDelegation = CollaborationDelegation(
            id: "del-1",
            childStageId: "child-st-1",
            title: "Write Patch",
            status: "waiting_approval",
            startApprovalStatus: nil,
            task: CollaborationTask(revision: 3, runNo: 1, attemptNo: 1, hold: nil)
        )
        let sessionWithNewToolApproval = CockpitSession(
            workItemId: "wi-v3",
            stageId: "st-v3",
            callsign: "V301",
            title: "V3 Session",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(
                policy: SessionCollaborationPolicy(enabled: true, version: 3, revision: 1, processEnabled: true, strategy: .auto),
                delegations: [runningDelegation],
                pendingApprovals: [newToolApproval]
            )
        )

        let sanitizedTool = guardState.sanitizing(sessionWithNewToolApproval, now: now.addingTimeInterval(5))
        XCTAssertEqual(sanitizedTool.collaboration?.pendingApprovals.map(\.approvalId), ["tool-99"])
        XCTAssertEqual(SessionPolicy.focusCardKind(for: sanitizedTool), .delegationApproval(newToolApproval))
    }

    // MARK: - 5. P1-06 & P1-07: Strict session.snapshot decoding, safe patch decoding & no fake stageId approval

    func testStrictSessionSnapshotPayloadRejectsIdentitylessJSONAndAcceptsValidEnvelope() throws {
        // Partial `{"revision":1}` MUST fail strict decoding instead of inventing a random UUID workItemId
        XCTAssertThrowsError(
            try JSONDecoder().decode(SessionSnapshotEventPayload.self, from: Data(#"{"revision":1}"#.utf8))
        )

        let validEnvelope = """
        {
          "revision": 4,
          "item": {
            "workItem": { "id": "wi-real", "title": "Real Session", "projectId": "proj_1" },
            "stage": { "id": "st-real", "workItemId": "wi-real", "attempts": 2, "status": "claimed" },
            "session": { "stageId": "st-real", "attempt": 2, "state": "running", "rounds": [] }
          }
        }
        """
        let decoded = try JSONDecoder().decode(SessionSnapshotEventPayload.self, from: Data(validEnvelope.utf8))
        XCTAssertEqual(decoded.revision, 4)
        XCTAssertEqual(decoded.session.workItemId, "wi-real")
        XCTAssertEqual(decoded.session.stageId, "st-real")
        XCTAssertEqual(decoded.session.attempts, 2)
    }

    func testWaitingApprovalWithoutRealRequestIdNeverSynthesizesStageIdApprovalCard() throws {
        let stranded = CockpitSession(
            workItemId: "wi-wait",
            stageId: "st-wait-secret-id",
            callsign: "WAIT",
            title: "Stranded Waiting Approval",
            projectId: "proj_1",
            projectName: "armil",
            status: .waitingApproval,
            pendingApproval: nil
        )
        let cardKind = SessionPolicy.focusCardKind(for: stranded)
        XCTAssertEqual(cardKind, .syncingApproval)
        if case .approval(let fake) = cardKind {
            XCTFail("Must never synthesize an actionable approval card with stageId \(fake.requestId)")
        }

        // Malformed approvals in patch must flag needsAuthoritativeResync instead of wiping existing approvals
        let malformedPatch = try JSONDecoder().decode(
            SessionPatchEventPayload.self,
            from: Data(#"{"revision":9,"approvals":"unexpected-type"}"#.utf8)
        )
        XCTAssertFalse(malformedPatch.hasApprovalsPatch)
        XCTAssertTrue(malformedPatch.needsAuthoritativeResync)
    }

    // MARK: - 6. P1-08: SessionTurnMerger preserves continuous history across sliding windows & detects gaps

    func testSessionTurnMergerPreservesSlidingWindowHistoryAndDetectsMiddleGap() {
        let turns1to20 = (1...20).map { r in
            SessionTurn(round: r, summary: "R\(r)", events: [TurnEventItem(id: "e\(r)", kind: "assistant", text: "Full round \(r)")])
        }
        let cached = CockpitSession(
            workItemId: "wi-hist",
            stageId: "st-hist",
            callsign: "HIST",
            title: "Long Chat",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 1,
            turns: turns1to20,
            hasMoreHistory: false
        )
        let turns12to21 = (12...21).map { r in
            SessionTurn(round: r, summary: "R\(r)", events: [TurnEventItem(id: "e\(r)", kind: "assistant", text: "Summary \(r)")])
        }
        let incomingSummary = CockpitSession(
            workItemId: "wi-hist",
            stageId: "st-hist",
            callsign: "HIST",
            title: "Long Chat",
            projectId: "p1",
            projectName: "armil",
            status: .readyReview,
            attempts: 1,
            turns: turns12to21,
            hasMoreHistory: true
        )

        let merged = SessionTurnMerger.mergeSummary(incomingSummary, preservingRicher: cached)
        XCTAssertEqual(merged.turns.map(\.round), Array(1...21))
        XCTAssertFalse(merged.hasMoreHistory)

        // Different attempt must NOT pollute fresh attempt history
        let newAttempt = CockpitSession(
            workItemId: "wi-hist",
            stageId: "st-hist",
            callsign: "HIST",
            title: "Long Chat",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 2,
            turns: [SessionTurn(round: 1, summary: "Fresh", events: [])],
            hasMoreHistory: false
        )
        let mergedNewAttempt = SessionTurnMerger.mergeSummary(newAttempt, preservingRicher: cached)
        XCTAssertEqual(mergedNewAttempt.turns.map(\.round), [1])

        // Gap detection helper catches missing round 11 in [1..10, 12..21]
        let gapped = (1...10).map { SessionTurn(round: $0, summary: "R\($0)", events: []) }
            + (12...21).map { SessionTurn(round: $0, summary: "R\($0)", events: []) }
        XCTAssertEqual(SessionTurnMerger.nextBeforeRoundForGapOrEarlier(turns: gapped, hasMoreHistory: false), 12)
    }

    // MARK: - 7. P0-01: Disk caches serialize clear() strictly after any queued save()

    func testDiskCachesNeverResurrectAfterClear() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-clear-race-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotURL = dir.appendingPathComponent("snap.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let snapCache = SnapshotCacheStore(fileURL: snapshotURL)
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))

        let session = CockpitSession(
            workItemId: "wi-sec",
            stageId: "st-sec",
            callsign: "SEC1",
            title: "Secret Session",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            turns: [SessionTurn(round: 1, summary: "R1", events: [TurnEventItem(kind: "assistant", text: "sensitive")])]
        )
        let snap = CockpitSnapshot(sessions: [session], latestEventSeq: 42)
        XCTAssertEqual(snap.replacingSessions([]).latestEventSeq, 42)

        for _ in 0..<25 {
            snapCache.save(snap)
            detailCache.save(session)
            snapCache.clear()
            detailCache.clearAll()
        }

        XCTAssertNil(snapCache.load())
        XCTAssertNil(detailCache.load(for: "wi-sec"))
    }

    // MARK: - 8. GlobalSSEEventPolicy & SessionPatchEventPayload & URLSessionAPIClient query contract

    func testGlobalSSEEventPolicyFiltersNoiseAndRoutesActionableEvents() {
        let engineEv = SSEEvent(id: "100", event: "cockpit.engines.updated", data: #"{"type":"cockpit.engines.updated","payload":{"engines":["omp"]}}"#)
        let accountEv = SSEEvent(id: "101", event: "cockpit.accounts.updated", data: #"{"type":"cockpit.accounts.updated","payload":{"accountIds":["host-omp"]}}"#)
        let auditEv = SSEEvent(id: "102", event: "intervention.recorded", data: #"{"type":"intervention.recorded"}"#)
        let resetEv = SSEEvent(id: nil, event: "reset", data: #"{"reason":"gap","latestSeq":500}"#)
        let approvalEv = SSEEvent(id: "103", event: "stage_task.approval", data: #"{"type":"stage_task.approval","payload":{"workItemId":"wi-42","stageId":"st-42"}}"#)

        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: engineEv), .ignore)
        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: accountEv), .ignore)
        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: auditEv), .ignore)
        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: resetEv), .immediateFullResync)
        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: approvalEv), .resyncCockpit(hintWorkItemId: "wi-42"))
    }

    func testSessionPatchEventPayloadDecodesLiveApprovalsAndState() throws {
        let json = """
        {
          "revision": 7,
          "attempt": 2,
          "state": "question",
          "approvals": [
            {
              "id": "req-99",
              "tool": "Bash",
              "detail": "git status",
              "status": "pending"
            }
          ],
          "round": { "number": 3, "steps": [] }
        }
        """
        let patch = try JSONDecoder().decode(SessionPatchEventPayload.self, from: Data(json.utf8))
        XCTAssertEqual(patch.revision, 7)
        XCTAssertEqual(patch.attempt, 2)
        XCTAssertEqual(patch.status, .waitingQuestion)
        XCTAssertTrue(patch.hasApprovalsPatch)
        XCTAssertEqual(patch.pendingApproval?.requestId, "req-99")
        XCTAssertEqual(patch.pendingApproval?.toolName, "Bash")
        XCTAssertNil(patch.pendingQuestion)
        XCTAssertTrue(patch.hasRoundPatch)
        XCTAssertFalse(patch.needsAuthoritativeResync)
    }

    // MARK: - 8b. P1-07: Missing server approval/question/child IDs NEVER synthesize random UUIDs

    func testPendingApprovalsAndQuestionsWithoutRealServerIdNeverFabricateRandomUUID() throws {
        // 1. Core nested session with missing `id` on pending approval -> pendingApproval MUST be nil & card -> .syncingApproval
        let nestedJSON = """
        {
          "workItem": { "id": "wi-noid", "title": "No ID Approval", "projectId": "p1", "status": "running" },
          "stage": { "id": "st-noid", "workItemId": "wi-noid", "agentId": "local-claude", "attempts": 1 },
          "session": {
            "stageId": "st-noid",
            "attempt": 1,
            "state": "approval",
            "approvals": [
              { "status": "pending", "tool": "Bash", "detail": "rm -rf /tmp/foo" }
            ]
          }
        }
        """
        let session = try JSONDecoder().decode(CockpitSession.self, from: Data(nestedJSON.utf8))
        XCTAssertEqual(session.status, .waitingApproval)
        XCTAssertNil(session.pendingApproval, "P1-07: Missing server id must NEVER fabricate a random UUID requestId")
        XCTAssertNil(session.pendingQuestion)
        XCTAssertEqual(SessionPolicy.focusCardKind(for: session), .syncingApproval)

        // 2. SSE session.patch with missing `id` -> pendingApproval nil & needsAuthoritativeResync == true
        let patchJSON = """
        {
          "revision": 3,
          "state": "approval",
          "approvals": [
            { "status": "pending", "tool": "Bash", "detail": "echo hi" }
          ]
        }
        """
        let patch = try JSONDecoder().decode(SessionPatchEventPayload.self, from: Data(patchJSON.utf8))
        XCTAssertEqual(patch.status, .waitingApproval)
        XCTAssertNil(patch.pendingApproval)
        XCTAssertNil(patch.pendingQuestion)
        XCTAssertTrue(patch.needsAuthoritativeResync, "P1-07: Patch missing approval id must request authoritative resync")

        // 3. Flat PendingApproval / PendingQuestion without id/requestId MUST fail decoding (never fabricate UUID)
        XCTAssertThrowsError(try JSONDecoder().decode(PendingApproval.self, from: Data(#"{"toolName":"Bash","command":"ls"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(PendingApproval.self, from: Data(#"{"requestId":"   ","toolName":"Bash"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(PendingQuestion.self, from: Data(#"{"title":"Pick one","questions":[]}"#.utf8)))

        // 4. Child pending approval missing id/approvalId is skipped cleanly instead of given a random UUID
        let collabJSON = """
        {
          "enabled": true,
          "pendingApprovals": [
            { "childStageId": "st-c1", "tool": "Bash", "status": "pending" },
            { "approvalId": "real-child-7", "childStageId": "st-c2", "tool": "Bash", "status": "pending" }
          ]
        }
        """
        let collab = try JSONDecoder().decode(SessionCollaborationState.self, from: Data(collabJSON.utf8))
        XCTAssertEqual(collab.pendingApprovals.map(\.approvalId), ["real-child-7"])
        XCTAssertTrue(collab.hasUnidentifiedPendingItem)

        // 5. P1-07: V3 pending delegation missing real id/delegationId NEVER fabricates a random UUID
        let missingDelIdSessionJSON = """
        {
          "workItem": { "id": "wi-v3-noid", "title": "V3 Missing Del ID", "projectId": "p1", "status": "running" },
          "stage": { "id": "st-v3-noid", "workItemId": "wi-v3-noid", "agentId": "local-claude", "attempts": 1 },
          "session": {
            "stageId": "st-v3-noid",
            "attempt": 1,
            "state": "running",
            "collaboration": {
              "enabled": true,
              "delegations": [
                {
                  "title": "Subtask Without ID",
                  "startApprovalStatus": "pending",
                  "task": { "revision": 1, "runNo": 1, "attemptNo": 1 }
                }
              ]
            }
          }
        }
        """
        let missingDelSession = try JSONDecoder().decode(CockpitSession.self, from: Data(missingDelIdSessionJSON.utf8))
        XCTAssertTrue(missingDelSession.collaboration?.delegations.isEmpty ?? false, "P1-07: Delegation missing id/delegationId must NEVER get a random UUID")
        XCTAssertTrue(missingDelSession.collaboration?.hasUnidentifiedPendingItem ?? false)
        XCTAssertNil(CollaborationV3Policy.primaryAttention(for: missingDelSession))
        XCTAssertEqual(SessionPolicy.focusCardKind(for: missingDelSession), .syncingApproval)
        XCTAssertThrowsError(try JSONDecoder().decode(CollaborationDelegation.self, from: Data(#"{"title":"NoID","startApprovalStatus":"pending"}"#.utf8)))

        // 6. P1-07 numeric requestId compatibility in both nested CoreApprovalDTO & SessionPatchEventPayload
        let numericReqPatch = try JSONDecoder().decode(
            SessionPatchEventPayload.self,
            from: Data(#"{"revision":4,"state":"approval","approvals":[{"requestId":42,"status":"pending","tool":"Bash"}]}"#.utf8)
        )
        XCTAssertEqual(numericReqPatch.pendingApproval?.requestId, "42")
        let numericReqSession = try JSONDecoder().decode(
            CockpitSession.self,
            from: Data(#"{"workItem":{"id":"wi-n42","title":"Num","projectId":"p1","status":"running"},"stage":{"id":"st-n42","workItemId":"wi-n42"},"session":{"state":"approval","approvals":[{"requestId":42,"status":"pending","tool":"Bash"}]}}"#.utf8)
        )
        XCTAssertEqual(numericReqSession.pendingApproval?.requestId, "42")
    }

    func testLiveChatPaginationStateResetsAcrossTemporarySessionDisappearanceAndAttemptSwitch() {
        var pagination = LiveChatPaginationState()
        let att1OldTurn = SessionTurn(round: 1, summary: "Att1 R1", events: [TurnEventItem(id: "a1-1", kind: "assistant", text: "Att1 R1")])
        let att1LatestTurn = SessionTurn(round: 2, summary: "Att1 R2", events: [TurnEventItem(id: "a1-2", kind: "assistant", text: "Att1 R2")])
        let att2Turn = SessionTurn(round: 1, summary: "Att2 R1", events: [TurnEventItem(id: "a2-1", kind: "assistant", text: "Att2 R1")])

        pagination.reconcile(executionKey: "st-1:1")
        pagination.extraEarlierTurns = [att1OldTurn]
        pagination.hasMoreEarlierOverride = true
        pagination.visibleTurnLimit = 18

        // Step 1: Cockpit snapshot transiently drops this session -> empty execution key
        pagination.reconcile(executionKey: "")
        XCTAssertEqual(pagination.executionKey, "st-1:1")

        // Step 2: Authoritative GET restores session on attempt 2 -> MUST wipe attempt 1 pagination state
        pagination.reconcile(executionKey: "st-1:2")
        XCTAssertEqual(pagination.executionKey, "st-1:2")
        XCTAssertTrue(pagination.extraEarlierTurns.isEmpty, "P1-08: Temporary disappearance before attempt 2 must still clear attempt 1 paginated turns")
        XCTAssertNil(pagination.hasMoreEarlierOverride)
        XCTAssertEqual(pagination.visibleTurnLimit, 8)

        let att2Session = CockpitSession(
            workItemId: "wi-1",
            stageId: "st-1",
            callsign: "ATT2",
            title: "Attempt 2",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 2,
            turns: [att2Turn]
        )
        let merged = pagination.mergedTurns(for: att2Session)
        XCTAssertEqual(merged.map(\.summary), ["Att2 R1"])
        XCTAssertFalse(merged.contains(where: { $0.summary == att1LatestTurn.summary || $0.summary == att1OldTurn.summary }))
    }

    func testColdLaunchHandshakeMachineRejectsHealthHttp200WithOkFalse() async {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_tok",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = ControllableMockAPIClient()
        api.onHealth = {
            HealthCheckResult(response: HealthResponse(ok: false, protocolVersion: 1), latencyMs: 8)
        }
        api.onWhoAmI = {
            WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac")
        }
        api.onFetchCockpit = { _ in
            CockpitSnapshot(projects: [ProjectSummary(id: "p1", name: "armil")])
        }

        let outcome = await ColdLaunchHandshakeMachine(api: api, keychain: keychain).run(persistKeychainChanges: false)
        guard case .offline = outcome else {
            return XCTFail("P1-01: Cold launch must reject health HTTP 200 ok=false, got \(outcome)")
        }
    }

    func testColdLaunchInvalidEndpointWithPersistFalseDoesNotMutateKeychain() async throws {
        let invalidCreds = StoredCredentials(
            endpointOrigin: "http://evil-remote.example.com",
            token: "aos_bad_ep",
            deviceId: "dev_bad",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: invalidCreds)
        let api = ControllableMockAPIClient()

        let outcome = await ColdLaunchHandshakeMachine(api: api, keychain: keychain).run(persistKeychainChanges: false)
        XCTAssertEqual(outcome, .unpaired)
        XCTAssertEqual(keychain.clearCount, 0, "P0-01: persistKeychainChanges=false must NEVER clear Keychain on invalid endpoint")
        XCTAssertEqual(try keychain.loadCredentials(), invalidCreds)
    }

    func testCollaborationOnlyPatchWithMissingDelegationIdSetsNeedsAuthoritativeResyncAndBlocksAccept() throws {
        // P1-07 A: Pure collaboration-only patch with missing delegation id MUST set needsAuthoritativeResync = true
        let collabOnlyPatchJSON = """
        {
          "revision": 2,
          "collaboration": {
            "delegations": [
              {
                "startApprovalStatus": "pending",
                "task": { "revision": 1, "runNo": 1, "attemptNo": 1 }
              }
            ]
          }
        }
        """
        let patch = try JSONDecoder().decode(SessionPatchEventPayload.self, from: Data(collabOnlyPatchJSON.utf8))
        XCTAssertTrue(patch.hasCollaborationPatch)
        XCTAssertTrue(patch.collaboration?.hasUnidentifiedPendingItem ?? false)
        XCTAssertTrue(patch.needsAuthoritativeResync, "P1-07 A: Pure collaboration patch with missing delegation id must trigger authoritative resync")

        // P1-07 B: Start approval with approvalId only (no real delegationId) must NOT decode as actionable
        let startWithoutDelIdJSON = """
        {
          "enabled": true,
          "pendingApprovals": [
            {
              "kind": "delegation_start",
              "approvalId": "start_del_v3_1",
              "tool": "delegation_start"
            }
          ]
        }
        """
        let collabMissingDelId = try JSONDecoder().decode(SessionCollaborationState.self, from: Data(startWithoutDelIdJSON.utf8))
        XCTAssertTrue(collabMissingDelId.pendingApprovals.isEmpty, "P1-07 B: Start approval without real delegationId must be skipped into syncing state")
        XCTAssertTrue(collabMissingDelId.hasUnidentifiedPendingItem)

        // P1-07 C: ReadyReview session with hasUnidentifiedPendingItem MUST block canAccept
        let readySessionWithUnidentified = CockpitSession(
            workItemId: "wi-accept-block",
            stageId: "st-accept-block",
            callsign: "BLOK",
            title: "Ready But Syncing Approval",
            projectId: "p1",
            projectName: "armil",
            status: .readyReview,
            collaboration: collabMissingDelId,
            serverCanAccept: true
        )
        XCTAssertEqual(SessionPolicy.focusCardKind(for: readySessionWithUnidentified), .syncingApproval)
        if case .blocked = SessionPolicy.canAccept(session: readySessionWithUnidentified) {
            // Expected
        } else {
            XCTFail("P1-07 C: ReadyReview session with unidentified pending collaboration item MUST block acceptance")
        }
    }

    func testAPIClientUsesMobileViewAndPaginatedSessionHistory() async throws {
        let endpoint = try EndpointValidator.validate("https://mac.tail1234.ts.net")
        let lock = NSLock()
        var requestedURLs: [URL] = []

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                lock.withLock { requestedURLs.append(req.url!) }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                if req.url!.path == "/api/v1/cockpit" {
                    return (resp, Data(#"{"projects":[],"agents":[],"items":[],"latestEventSeq":5857}"#.utf8))
                }
                return (resp, Data(#"{"workItemId":"wi-1","stageId":"st-1","callsign":"ARM1","title":"T","projectId":"p1","status":"running"}"#.utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let client = URLSessionAPIClient(session: makeMockSession())
        let snapshot = try await client.fetchCockpit(endpoint: endpoint, token: "tok", limit: 2)
        XCTAssertEqual(snapshot.latestEventSeq, 5857)
        _ = try await client.fetchSession(endpoint: endpoint, token: "tok", workItemId: "wi-1")

        let urls = lock.withLock { requestedURLs }
        XCTAssertEqual(urls.count, 2)
        let cockpitItems = URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(cockpitItems.contains(URLQueryItem(name: "view", value: "mobile")))
        XCTAssertTrue(cockpitItems.contains(URLQueryItem(name: "history", value: "summary")))
        XCTAssertTrue(cockpitItems.contains(URLQueryItem(name: "limit", value: "2")))

        let sessionItems = URLComponents(url: urls[1], resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(sessionItems.contains(URLQueryItem(name: "history", value: "summary")))
        XCTAssertTrue(sessionItems.contains(URLQueryItem(name: "limit", value: "10")))
    }

    // MARK: - 9. AppState Async Concurrency & Revocation Integration Tests (Xcode ArmilTests target)
    #if !canImport(ArmilCore) && canImport(SwiftUI)
    @MainActor
    func testSWRHandshakeDoesNotRewriteCredentialsAfterCockpit401Revocation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p0-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_revoked_swr",
            deviceId: "dev_1",
            deviceName: "Old Name",
            hostName: "old-host"
        )
        let keychain = InMemoryKeychainStore(initial: stored)
        let snapCache = SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json"))
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        let cachedSession = CockpitSession(
            workItemId: "wi-cached",
            stageId: "st-cached",
            callsign: "CACH",
            title: "Cached",
            projectId: "p1",
            projectName: "armil",
            status: .running
        )
        snapCache.save(CockpitSnapshot(sessions: [cachedSession]))
        // Flush serial cache write before handshake reads it
        XCTAssertNotNil(snapCache.load())

        let api = ControllableMockAPIClient()
        api.onWhoAmI = {
            // Returns updated hostName/deviceName slightly before cockpit 401 arrives
            WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "New iPhone", hostName: "new-host")
        }
        api.onFetchCockpit = { _ in
            try await Task.sleep(nanoseconds: 50_000_000)
            throw ArmilAPIError.deviceTokenRevoked(message: "Device revoked")
        }
        api.onHealth = {
            try await Task.sleep(nanoseconds: 120_000_000)
            return HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 120)
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            snapshotCache: snapCache,
            sessionDetailCache: detailCache
        )
        await state.performColdLaunchHandshake()

        XCTAssertNil(try keychain.loadCredentials(), "P0-01: Keychain MUST stay wiped after 401 revocation")
        XCTAssertNil(state.credentials)
        XCTAssertTrue(state.snapshot.sessions.isEmpty, "P0-01: In-memory snapshot must be wiped on revocation")
        // MH-IOS-03: revoking a bound host marks it `.revoked` and shows local recovery view inside `.cockpit`
        // (only removing the last host returns to `.pairing`).
        XCTAssertEqual(state.activeHost?.status, .revoked)
        XCTAssertNotNil(state.activeHostRevokedMessage)
        XCTAssertEqual(state.rootRoute, .cockpit)
    }

    @MainActor
    func testApprovalDeterministicFailureRestoresCardAndPostWindowStaleGetCannotOverwriteNewApproval() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_valid",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let keychain = InMemoryKeychainStore(initial: stored)
        let api = ControllableMockAPIClient()

        let approvalA = PendingApproval(requestId: "req-A", toolName: "Bash", command: "echo A")
        let approvalB = PendingApproval(requestId: "req-B", toolName: "Bash", command: "echo B")
        let initialSession = CockpitSession(
            workItemId: "wi-1",
            stageId: "st-1",
            callsign: "ARM1",
            title: "Approval Test",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            attempts: 1,
            pendingApproval: approvalA
        )

        // P1-04: Deterministic 400 failure + failed compensation GET MUST restore approvalA
        api.onRespondToApproval = { _, _, _, _ in
            throw ArmilAPIError.badRequest(message: "Invalid decision", code: "BAD_REQUEST")
        }
        api.onFetchSession = { _ in
            throw URLError(.timedOut)
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [initialSession])
        state.rootRoute = .cockpit

        await state.approveTool(session: initialSession, requestId: "req-A")
        XCTAssertEqual(state.session(by: "wi-1")?.pendingApproval?.requestId, "req-A", "P1-04: Failed POST + failed compensation GET must restore original approval")

        // P1-05: Stale GET-1 started during POST window MUST NOT overwrite newer approvalB returned by post-confirm forceFresh GET-2
        final class AtomicCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func next() -> Int {
                lock.withLock {
                    value += 1
                    return value
                }
            }
        }
        let getCounter = AtomicCounter()
        api.onRespondToApproval = { _, _, _, _ in
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        api.onFetchSession = { _ in
            let idx = getCounter.next()
            if idx == 1 {
                // Slow GET-1 started during POST window finishes AFTER GET-2 with stale approvalA
                try await Task.sleep(nanoseconds: 200_000_000)
                return initialSession
            }
            // Fast post-confirmation forceFresh GET-2 returns brand new approvalB
            return CockpitSession(
                workItemId: "wi-1",
                stageId: "st-1",
                callsign: "ARM1",
                title: "Approval Test",
                projectId: "p1",
                projectName: "armil",
                status: .waitingApproval,
                attempts: 1,
                pendingApproval: approvalB
            )
        }

        let approveTask = Task {
            await state.approveTool(session: initialSession, requestId: "req-A")
        }
        // Start GET-1 while POST is still in flight
        try await Task.sleep(nanoseconds: 25_000_000)
        let staleGetTask = Task {
            await state.refreshSingleSession(workItemId: "wi-1", silent: true, forceFresh: false)
        }
        await approveTask.value
        _ = await staleGetTask.value

        XCTAssertEqual(state.session(by: "wi-1")?.pendingApproval?.requestId, "req-B", "P1-05: Slow pre-confirm GET-1 must never overwrite approvalB from forceFresh GET-2")
    }

    @MainActor
    func testLateMutationsAndLegacyStartApprovalCannotResurrectSessionAfterRevocation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p0-round2-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_old_host",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "old-mac"
        )
        let keychain = InMemoryKeychainStore(initial: stored)
        let snapCache = SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json"))
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        let api = ControllableMockAPIClient()

        let startApproval = DelegationPendingApproval(
            approvalId: "del-legacy-1",
            childStageId: "",
            attempt: 1,
            delegationId: "del-legacy-1",
            toolName: "start",
            kind: "write_delegation"
        )
        let legacySession = CockpitSession(
            workItemId: "wi-legacy",
            stageId: "st-legacy",
            callsign: "LEGC",
            title: "Legacy V2 Start",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(
                enabled: true,
                delegations: [CollaborationDelegation(id: "del-legacy-1", title: "Sub", status: "pending", startApprovalStatus: "pending")],
                pendingApprovals: [startApproval]
            )
        )

        // A. Late V2 resolveLegacyStartApproval finishes AFTER revocation
        api.onResolveLegacyStartApproval = { _, _, _ in
            try await Task.sleep(nanoseconds: 120_000_000)
            return DelegationActionResponse(
                collaboration: SessionCollaborationState(
                    enabled: true,
                    delegations: [CollaborationDelegation(id: "del-legacy-1", title: "Sub", status: "running", startApprovalStatus: "approved")],
                    pendingApprovals: []
                )
            )
        }
        api.onCreateWorkItem = { _ in
            try await Task.sleep(nanoseconds: 120_000_000)
            return CockpitSession(
                workItemId: "wi-created-late",
                stageId: "st-created-late",
                callsign: "LATE",
                title: "Late Created",
                projectId: "p1",
                projectName: "armil",
                status: .running
            )
        }

        let state = AppState(api: api, keychain: keychain, snapshotCache: snapCache, sessionDetailCache: detailCache)
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [legacySession])
        state.rootRoute = .cockpit

        let legacyTask = Task {
            await state.approveDelegationTool(session: legacySession, approval: startApproval)
        }
        let createTask = Task {
            _ = await state.createNewTask(
                CreateWorkItemRequest(projectId: "p1", workspaceMode: .local, developAgentId: "local-claude", model: "claude", body: "hi")
            )
        }

        // Revoke / unpair while both mutations are in flight
        try await Task.sleep(nanoseconds: 30_000_000)
        state.handleRevocation(message: "Device unpaired")

        await legacyTask.value
        await createTask.value

        XCTAssertTrue(state.snapshot.sessions.isEmpty, "P0-01: Late V2 start approval or createWorkItem must NEVER re-insert sessions after revocation")
        XCTAssertNil(snapCache.load(hostKey: state.activeHostBucketKey), "P0-01: Disk snapshot cache must stay cleared after late responses")
        XCTAssertEqual(state.activeHost?.status, .revoked)
        XCTAssertNotNil(state.activeHostRevokedMessage)
    }

    @MainActor
    func testSWRHealthFailureKeepsWriteLockAcrossSSEConnectUntilRevalidationSucceeds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-01-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_swr_lock",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let keychain = InMemoryKeychainStore(initial: stored)
        let snapCache = SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json"))
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        let cachedSession = CockpitSession(
            workItemId: "wi-cached",
            stageId: "st-cached",
            callsign: "LOCK",
            title: "Cached Approval",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            pendingApproval: PendingApproval(requestId: "req-1", toolName: "Bash", command: "ls")
        )
        snapCache.save(CockpitSnapshot(sessions: [cachedSession]))
        XCTAssertNotNil(snapCache.load())

        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            var allowHealth = false
            var approvalCalls = 0
            func getAllowHealth() -> Bool { lock.withLock { allowHealth } }
            func setAllowHealth(_ v: Bool) { lock.withLock { allowHealth = v } }
            func recordApprovalCall() { lock.withLock { approvalCalls += 1 } }
            func getApprovalCalls() -> Int { lock.withLock { approvalCalls } }
        }
        let flags = FlagBox()

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                return (resp, Data("id: 1\nevent: ping\ndata: {}\n\n".utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let api = ControllableMockAPIClient()
        api.onHealth = {
            if !flags.getAllowHealth() {
                throw ArmilAPIError.unsupportedProtocolVersion(0)
            }
            return HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 10)
        }
        api.onWhoAmI = {
            WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac")
        }
        api.onFetchCockpit = { _ in
            CockpitSnapshot(sessions: [cachedSession], latestEventSeq: 10)
        }
        api.onRespondToApproval = { _, _, _, _ in
            flags.recordApprovalCall()
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: snapCache,
            sessionDetailCache: detailCache
        )
        defer { state.stopSSE() }

        await state.performColdLaunchHandshake()
        // Allow SSE `.connected` to run revalidation while `/health` still fails
        try await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertFalse(state.hasValidatedCurrentSession, "P1-01: SSE connected must NOT unlock session when /health fails")
        XCTAssertTrue(state.isReadOnlyCacheMode)
        XCTAssertTrue(state.isMutatingDisabled)

        // Attempting a write mutation MUST be blocked
        await state.approveTool(session: cachedSession, requestId: "req-1")
        XCTAssertEqual(flags.getApprovalCalls(), 0, "P1-01: Writes must stay blocked until /health + /whoami validate")

        // Once Mac Core recovers and SSE reconnects, validation unlocks writes
        flags.setAllowHealth(true)
        state.startSSE()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(state.hasValidatedCurrentSession)
        XCTAssertFalse(state.isMutatingDisabled)
    }

    @MainActor
    func testDelegationInspectorSanitizationAndDetailVersionMonotonicity() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-03-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_v3_detail",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let api = ControllableMockAPIClient()
        let v3Del = CollaborationDelegation(
            id: "del-v3-9",
            title: "V3 Write Delegation",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 2, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let parentSession = CockpitSession(
            workItemId: "wi-v3",
            stageId: "st-v3",
            callsign: "V3IN",
            title: "V3 Inspector",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(
                enabled: true,
                delegations: [v3Del],
                pendingApprovals: [
                    DelegationPendingApproval(
                        approvalId: "del-v3-9",
                        childStageId: "",
                        attempt: 1,
                        delegationId: "del-v3-9",
                        toolName: "delegation_start",
                        kind: "delegation_start"
                    )
                ]
            )
        )

        api.onControlDelegation = { _, _ in
            // Core succeeds but returns minimal payload without delegation body
            DelegationActionResponse()
        }
        // Detail refresh fails offline -> cached detail MUST NOT resurface pending start approval buttons
        api.onFetchDelegationDetail = { _ in
            throw ArmilAPIError.networkUnavailable("timed out")
        }
        api.onFetchSession = { _ in
            throw ArmilAPIError.networkUnavailable("timed out")
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [parentSession])
        state.rootRoute = .cockpit
        state.delegationDetailsById["del-v3-9"] = DelegationDetailResponse(delegation: v3Del)

        let ok = await state.controlDelegation(session: parentSession, delegation: v3Del, action: .approve)
        XCTAssertTrue(ok)
        XCTAssertNil(state.delegationDetailsById["del-v3-9"]?.delegation.startApprovalStatus, "P1-03: Cached detail must clear pending start approval immediately")
        XCTAssertNil(state.delegationDetailsById["del-v3-9"]?.delegation.task?.hold)
        XCTAssertNil(state.sanitizedDelegation(v3Del, workItemId: "wi-v3").startApprovalStatus, "P1-03: sanitizedDelegation must suppress stale pending detail via tombstone")

        // Stale lower-revision detail GET must never overwrite a newer cached revision (rev 3 > rev 1)
        let newerDel = CollaborationDelegation(
            id: "del-v3-9",
            title: "V3 Write Delegation",
            status: "running",
            startApprovalStatus: "approved",
            task: CollaborationTask(revision: 3, runNo: 1, attemptNo: 1)
        )
        state.delegationDetailsById["del-v3-9"] = DelegationDetailResponse(delegation: newerDel)
        api.onFetchDelegationDetail = { _ in
            DelegationDetailResponse(
                delegation: CollaborationDelegation(
                    id: "del-v3-9",
                    title: "Stale Rev 1",
                    status: "pending",
                    startApprovalStatus: "pending",
                    task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
                )
            )
        }
        _ = await state.refreshDelegationDetail(delegationId: "del-v3-9")
        XCTAssertEqual(state.delegationDetailsById["del-v3-9"]?.delegation.task?.revision, 3, "P1-03: Lower-revision detail response must never overwrite rev 3")
    }

    @MainActor
    func testNetworkUnavailableErrorEntersUncertainConfirmationAndChildCompositeRestore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-04-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_net_uncertain",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let api = ControllableMockAPIClient()
        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.rootRoute = .cockpit

        // Part A: Production URLSessionAPIClient wraps URLError into ArmilAPIError.networkUnavailable.
        // When Core actually committed and authoritative GET succeeds with pendingApproval == nil,
        // card MUST stay gone and transientStatusNotice must clear (NOT eagerly rolled back!).
        let approvalA = PendingApproval(requestId: "req-net", toolName: "Bash", command: "echo ok")
        let sessionA = CockpitSession(
            workItemId: "wi-net",
            stageId: "st-net",
            callsign: "NET1",
            title: "Net Uncertain",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            attempts: 1,
            pendingApproval: approvalA
        )
        state.snapshot = CockpitSnapshot(sessions: [sessionA])
        api.onRespondToApproval = { _, _, _, _ in
            throw ArmilAPIError.networkUnavailable("The request timed out.")
        }
        api.onFetchSession = { _ in
            CockpitSession(
                workItemId: "wi-net",
                stageId: "st-net",
                callsign: "NET1",
                title: "Net Uncertain",
                projectId: "p1",
                projectName: "armil",
                status: .running,
                attempts: 1,
                pendingApproval: nil
            )
        }
        await state.approveTool(session: sessionA, requestId: "req-net")
        XCTAssertNil(state.session(by: "wi-net")?.pendingApproval, "P1-04: Committed server state after networkUnavailable must NOT roll back")
        XCTAssertNil(state.transientStatusNotice)
        XCTAssertFalse(state.isOffline)

        // Part B: If BOTH POST and authoritative GET fail with networkUnavailable -> restore card + pending-confirmation banner
        state.snapshot = CockpitSnapshot(sessions: [sessionA])
        api.onFetchSession = { _ in
            throw ArmilAPIError.networkUnavailable("Offline")
        }
        await state.approveTool(session: sessionA, requestId: "req-net")
        XCTAssertEqual(state.session(by: "wi-net")?.pendingApproval?.requestId, "req-net")
        XCTAssertTrue(state.isOffline)
        XCTAssertTrue(state.unconfirmedApprovalWorkItemIds.contains("wi-net"))
        XCTAssertTrue(state.isMutatingDisabled)

        // Part C: Child approvals sharing numeric approvalId "2" on DIFFERENT child stages
        state.isOffline = false
        state.unconfirmedApprovalWorkItemIds.removeAll()
        let child1 = DelegationPendingApproval(approvalId: "2", childStageId: "st-child-1", attempt: 1, toolName: "Bash")
        let child2 = DelegationPendingApproval(approvalId: "2", childStageId: "st-child-2", attempt: 1, toolName: "Bash")
        let childSession = CockpitSession(
            workItemId: "wi-child",
            stageId: "st-parent",
            callsign: "CHLD",
            title: "Child Composite",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, pendingApprovals: [child1, child2])
        )
        state.snapshot = CockpitSnapshot(sessions: [childSession])
        api.onRespondToApproval = { _, _, _, _ in
            throw ArmilAPIError.badRequest(message: "Rejected", code: "BAD_REQUEST")
        }
        api.onFetchSession = { _ in
            throw ArmilAPIError.networkUnavailable("Offline")
        }
        await state.approveDelegationTool(session: childSession, approval: child1)
        let restoredChildren = state.session(by: "wi-child")?.collaboration?.pendingApprovals ?? []
        XCTAssertEqual(restoredChildren.count, 2, "P1-04: Child restore must match composite (approvalId, childStageId, attempt), not bare approvalId")
        XCTAssertTrue(restoredChildren.contains(where: { $0.childStageId == "st-child-1" && $0.approvalId == "2" }))
        XCTAssertTrue(restoredChildren.contains(where: { $0.childStageId == "st-child-2" && $0.approvalId == "2" }))

        // Part D: V3 409 conflict where BOTH detail GET and session GET fail offline -> start approval restores & locks writes
        state.isOffline = false
        state.unconfirmedApprovalWorkItemIds.removeAll()
        let v3Del = CollaborationDelegation(
            id: "del-409",
            title: "Conflict Subtask",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let v3StartItem = DelegationPendingApproval(
            approvalId: "del-409",
            childStageId: "",
            attempt: 1,
            delegationId: "del-409",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let v3Session = CockpitSession(
            workItemId: "wi-409",
            stageId: "st-409",
            callsign: "C409",
            title: "V3 409",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [v3Del], pendingApprovals: [v3StartItem])
        )
        state.snapshot = CockpitSnapshot(sessions: [v3Session])
        api.onControlDelegation = { _, _ in
            throw ArmilAPIError.conflict(message: "Revision mismatch", code: "REVISION_CONFLICT")
        }
        api.onFetchDelegationDetail = { _ in throw ArmilAPIError.networkUnavailable("Offline") }
        api.onFetchSession = { _ in throw ArmilAPIError.networkUnavailable("Offline") }

        let ok409 = await state.controlDelegation(session: v3Session, delegation: v3Del, action: .approve)
        XCTAssertFalse(ok409)
        XCTAssertEqual(state.session(by: "wi-409")?.collaboration?.pendingApprovals.first?.delegationId, "del-409", "P1-04: V3 409 with failed compensation GETs must restore start approval")
        XCTAssertTrue(state.isOffline, "P1-04: V3 409 double compensation failure must lock offline")
        XCTAssertTrue(state.isMutatingDisabled, "P1-04: V3 409 double compensation failure must keep writes disabled")
        XCTAssertTrue(state.unconfirmedApprovalWorkItemIds.contains("wi-409"))
    }

    @MainActor
    func testVisibleSessionWaiterJoinsSupersedingForceFreshInsteadOfClobberingItsToken() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-05-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_waiter",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
            func total() -> Int { lock.withLock { count } }
        }
        let counter = Counter()
        let api = ControllableMockAPIClient()
        let sessionA = CockpitSession(
            workItemId: "wi-w1",
            stageId: "st-w1",
            callsign: "W1",
            title: "Waiter Test",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            pendingApproval: PendingApproval(requestId: "req-old", toolName: "Bash", command: "old")
        )
        let sessionB = CockpitSession(
            workItemId: "wi-w1",
            stageId: "st-w1",
            callsign: "W1",
            title: "Waiter Test",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            pendingApproval: PendingApproval(requestId: "req-fresh", toolName: "Bash", command: "fresh")
        )

        api.onFetchSession = { _ in
            let idx = counter.next()
            if idx == 1 {
                // Silent prefetch GET-A (cancelled when forceFresh GET-B arrives)
                try await Task.sleep(nanoseconds: 250_000_000)
                return sessionA
            }
            // Superseding forceFresh GET-B
            try await Task.sleep(nanoseconds: 80_000_000)
            return sessionB
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [sessionA])
        state.rootRoute = .cockpit

        let silentGetA = Task { await state.refreshSingleSession(workItemId: "wi-w1", silent: true, forceFresh: false) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let visibleWaiterV = Task { await state.refreshSingleSession(workItemId: "wi-w1", silent: false, forceFresh: false) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let forceFreshGetB = Task { await state.refreshSingleSession(workItemId: "wi-w1", silent: true, forceFresh: true) }

        let resA = await silentGetA.value
        let resB = await forceFreshGetB.value
        let resV = await visibleWaiterV.value

        XCTAssertFalse(resA, "P1-05: Superseded GET-A must return false (never pretend authoritative commit)")
        XCTAssertTrue(resB, "P1-05: Superseding forceFresh GET-B must commit cleanly without its token being clobbered")
        XCTAssertTrue(resV, "P1-05: Visible waiter V must join GET-B and succeed")
        XCTAssertEqual(counter.total(), 2, "P1-05: Visible waiter V must NOT spawn a third GET-C that clobbers GET-B")
        XCTAssertEqual(state.session(by: "wi-w1")?.pendingApproval?.requestId, "req-fresh")
    }

    @MainActor
    func testSessionStreamRejectsMismatchedWorkItemPatchAndAttemptSwitchTriggersFreshSync() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-06-08-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_stream_guard",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let oldTurn = SessionTurn(round: 1, summary: "Attempt 1 turn", events: [TurnEventItem(id: "e1", kind: "assistant", text: "Attempt 1 turn")])
        let sessionA = CockpitSession(
            workItemId: "wi-A",
            stageId: "st-A",
            callsign: "AAAA",
            title: "Session A",
            projectId: "p1",
            projectName: "armil",
            status: .waitingApproval,
            attempts: 1,
            pendingApproval: PendingApproval(requestId: "req-att1", toolName: "Bash", command: "att1"),
            turns: [oldTurn]
        )
        let sessionB = CockpitSession(
            workItemId: "wi-B",
            stageId: "st-B",
            callsign: "BBBB",
            title: "Session B",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 1
        )

        final class FetchTracker: @unchecked Sendable {
            private let lock = NSLock()
            var requestedIds: [String] = []
            func record(_ id: String) { lock.withLock { requestedIds.append(id) } }
            func all() -> [String] { lock.withLock { requestedIds } }
        }
        let tracker = FetchTracker()

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                // Frame 1: cross-session patch targeting wi-B on wi-A's stream -> MUST be ignored!
                // Frame 2: attempt switch patch for wi-A (`attempt: 2`) -> MUST NOT mutate attempt in-place, MUST trigger authoritative GET!
                let body = "event: session.patch\ndata: {\"revision\":2,\"workItemId\":\"wi-B\",\"state\":\"approval\",\"approvals\":[{\"id\":\"req-wrong\",\"status\":\"pending\",\"tool\":\"Bash\"}]}\n\nevent: session.patch\ndata: {\"revision\":3,\"workItemId\":\"wi-A\",\"attempt\":2,\"state\":\"running\"}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let api = ControllableMockAPIClient()
        api.onFetchSession = { workItemId in
            tracker.record(workItemId)
            return CockpitSession(
                workItemId: "wi-A",
                stageId: "st-A",
                callsign: "AAAA",
                title: "Session A",
                projectId: "p1",
                projectName: "armil",
                status: .running,
                attempts: 2,
                pendingApproval: nil,
                turns: [SessionTurn(round: 1, summary: "Fresh attempt 2 turn", events: [TurnEventItem(id: "e2", kind: "assistant", text: "Fresh attempt 2 turn")])]
            )
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [sessionA, sessionB])
        state.rootRoute = .cockpit

        state.startSessionStream(workItemId: "wi-A")
        // Wait for stream frames + 350ms debounced forceFresh resync
        try await Task.sleep(nanoseconds: 600_000_000)

        // P1-06: Cross-session patch on wi-A's stream MUST NOT touch wi-B
        XCTAssertEqual(state.session(by: "wi-B")?.status, .running, "P1-06: Subscribed stream for wi-A must reject explicit workItemId=wi-B patch")
        XCTAssertNil(state.session(by: "wi-B")?.pendingApproval)

        // P1-08: Attempt 2 must come cleanly from authoritative GET without retaining attempt 1 turns or approvals
        XCTAssertTrue(tracker.all().contains("wi-A"), "P1-08: Attempt change patch must trigger authoritative session refresh")
        XCTAssertEqual(state.session(by: "wi-A")?.attempts, 2)
        XCTAssertNil(state.session(by: "wi-A")?.pendingApproval)
        XCTAssertEqual(state.session(by: "wi-A")?.turns.first?.events.first?.text, "Fresh attempt 2 turn")
    }

    @MainActor
    func testSWRStaleCockpitSeqCannotOverwriteNewerSSECockpitSeq() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-swr-seq-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_swr_seq",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let keychain = InMemoryKeychainStore(initial: stored)
        let snapCache = SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json"))
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        let cachedSession = CockpitSession(
            workItemId: "wi-1",
            stageId: "st-1",
            callsign: "SEQ1",
            title: "Seq Race",
            projectId: "p1",
            projectName: "armil",
            status: .running
        )
        snapCache.save(CockpitSnapshot(sessions: [cachedSession], latestEventSeq: 90))
        XCTAssertNotNil(snapCache.load())

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                return (resp, Data("id: 101\nevent: ping\ndata: {}\n\n".utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        final class CockpitCounter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        let cockpitCounter = CockpitCounter()

        let api = ControllableMockAPIClient()
        api.onHealth = {
            HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 5)
        }
        api.onWhoAmI = {
            WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac")
        }
        api.onFetchCockpit = { _ in
            let idx = cockpitCounter.next()
            if idx == 1 {
                // Slow SWR initial cockpit returns STALE seq=100 AFTER SSE-triggered seq=101 already committed
                try await Task.sleep(nanoseconds: 250_000_000)
                return CockpitSnapshot(
                    sessions: [
                        CockpitSession(
                            workItemId: "wi-1",
                            stageId: "st-1",
                            callsign: "SEQ1",
                            title: "Seq Race",
                            projectId: "p1",
                            projectName: "armil",
                            status: .waitingApproval,
                            pendingApproval: PendingApproval(requestId: "req-stale-100", toolName: "Bash", command: "old")
                        )
                    ],
                    latestEventSeq: 100
                )
            }
            // Fast SSE `.connected` cockpit returns FRESH seq=101
            return CockpitSnapshot(
                sessions: [
                    CockpitSession(
                        workItemId: "wi-1",
                        stageId: "st-1",
                        callsign: "SEQ1",
                        title: "Seq Race",
                        projectId: "p1",
                        projectName: "armil",
                        status: .waitingApproval,
                        pendingApproval: PendingApproval(requestId: "req-fresh-101", toolName: "Bash", command: "new")
                    )
                ],
                latestEventSeq: 101
            )
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: snapCache,
            sessionDetailCache: detailCache
        )
        defer { state.stopSSE() }

        await state.performColdLaunchHandshake()

        XCTAssertEqual(state.snapshot.latestEventSeq, 101, "Bonus P1: Slow SWR cockpit seq=100 must NEVER regress snapshot below seq=101")
        XCTAssertEqual(state.session(by: "wi-1")?.pendingApproval?.requestId, "req-fresh-101")
    }

    @MainActor
    func testNoCacheHandshakeCannotMutateOrWipeKeychainAfterIdentitySwitch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p0-nocache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let oldCreds = StoredCredentials(
            endpointOrigin: "https://old.tail1234.ts.net",
            token: "aos_old",
            deviceId: "dev_old",
            deviceName: "Old iPhone",
            hostName: "old-host"
        )
        let newCreds = StoredCredentials(
            endpointOrigin: "https://new.tail1234.ts.net",
            token: "aos_new",
            deviceId: "dev_new",
            deviceName: "New iPhone",
            hostName: "new-host"
        )

        // Case 1: Old no-cache handshake finishes late with updated hostName AFTER revocation + re-pair
        let keychain1 = InMemoryKeychainStore(initial: oldCreds)
        let api1 = ControllableMockAPIClient()
        api1.onHealth = {
            HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 10)
        }
        api1.onWhoAmI = {
            try await Task.sleep(nanoseconds: 120_000_000)
            return WhoAmIResponse(actor: "mobile:dev_old", deviceId: "dev_old", deviceName: "Old iPhone", hostName: "old-host-renamed")
        }
        api1.onFetchCockpit = { _ in CockpitSnapshot() }

        let state1 = AppState(
            api: api1,
            keychain: keychain1,
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap1.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details1", isDirectory: true))
        )
        defer { state1.stopSSE() }

        let oldHandshakeTask = Task { await state1.performColdLaunchHandshake() }
        try await Task.sleep(nanoseconds: 30_000_000)
        state1.handleRevocation(message: "Switched host")
        try keychain1.saveCredentials(newCreds)
        await oldHandshakeTask.value

        XCTAssertEqual(try keychain1.loadCredentials(), newCreds, "P0-01: Late no-cache handshake success must NEVER overwrite new identity Keychain")

        // Case 2: Old no-cache handshake finishes late with 401 AFTER identity switch -> must NOT wipe new Keychain
        let keychain2 = InMemoryKeychainStore(initial: oldCreds)
        let api2 = ControllableMockAPIClient()
        api2.onHealth = {
            HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 10)
        }
        api2.onWhoAmI = {
            try await Task.sleep(nanoseconds: 120_000_000)
            throw ArmilAPIError.deviceTokenRevoked(message: "Old token revoked")
        }
        api2.onFetchCockpit = { _ in CockpitSnapshot() }

        let state2 = AppState(
            api: api2,
            keychain: keychain2,
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap2.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details2", isDirectory: true))
        )
        defer { state2.stopSSE() }

        let old401Task = Task { await state2.performColdLaunchHandshake() }
        try await Task.sleep(nanoseconds: 30_000_000)
        state2.handleRevocation(message: "Switched host")
        try keychain2.saveCredentials(newCreds)
        await old401Task.value

        XCTAssertEqual(try keychain2.loadCredentials(), newCreds, "P0-01: Late no-cache handshake 401 must NEVER wipe new identity Keychain")
    }

    @MainActor
    func testCompletePairingDoesNotSwallowWhoAmI401AndKeepsCredentialsCleared() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p0-pair401-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let keychain = InMemoryKeychainStore(initial: nil)
        let api = ControllableMockAPIClient()
        api.onFetchCockpit = { _ in CockpitSnapshot() }
        api.onWhoAmI = {
            throw ArmilAPIError.deviceTokenRevoked(message: "Revoked immediately after pair")
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }

        do {
            try await state.completePairing(rawEndpoint: "https://mac.tail1234.ts.net", code: "123456")
            XCTFail("P0-01: completePairing must throw when whoAmI returns 401")
        } catch let err as ArmilAPIError {
            XCTAssertTrue(err.isRevokedOrUnauthorized)
        }
        XCTAssertNil(try keychain.loadCredentials(), "P0-01: Revoked credentials must NOT be persisted to Keychain")
        XCTAssertFalse(state.hasValidatedCurrentSession)
        XCTAssertNotEqual(state.rootRoute, .cockpit)
    }

    @MainActor
    func testRevocationClearsDraftAndStaleChatViewDisappearCannotWriteDraftBack() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p0-draft-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let suiteName = "armil.test.drafts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let draftStore = ChatDraftStore(defaults: defaults)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_draft",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let state = AppState(
            api: ControllableMockAPIClient(),
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true)),
            draftStore: draftStore
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.rootRoute = .cockpit

        let chatViewGen = state.sessionAuthGeneration
        let hostBucketKey = state.activeHostBucketKey
        state.saveDraft("Secret unsent prompt", for: "wi-draft", authGen: chatViewGen)
        XCTAssertEqual(draftStore.draft(for: "wi-draft", hostKey: hostBucketKey), "Secret unsent prompt")

        // 401 revocation wipes drafts & transitions to pairing; old LiveChatView.onDisappear fires saveDraft with captured authGen
        state.handleRevocation(message: "Revoked")
        state.saveDraft("Secret unsent prompt", for: "wi-draft", authGen: chatViewGen)

        XCTAssertEqual(draftStore.draft(for: "wi-draft", hostKey: hostBucketKey), "", "P0-01: Old LiveChatView onDisappear must NEVER write draft back after revocation")
        XCTAssertTrue(state.draftWorkItemIds.isEmpty)
    }

    @MainActor
    func testNoCacheColdLaunchWithHealthOkFalseStaysNonWritable() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-01-okfalse-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_unhealthy",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let api = ControllableMockAPIClient()
        api.onHealth = {
            HealthCheckResult(response: HealthResponse(ok: false, protocolVersion: 1), latencyMs: 10)
        }
        api.onWhoAmI = {
            WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac")
        }
        api.onFetchCockpit = { _ in CockpitSnapshot() }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }

        await state.performColdLaunchHandshake()
        XCTAssertFalse(state.hasValidatedCurrentSession, "P1-01: ok=false health must keep hasValidatedCurrentSession == false")
        XCTAssertTrue(state.isMutatingDisabled, "P1-01: ok=false health must never unlock writes")
        XCTAssertNotEqual(state.rootRoute, .cockpit)
    }

    @MainActor
    func testSlowControlDelegationRevision3CannotOverwriteNewerDetailRevision4() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-03-ctrl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_ctrl_rev",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let rev2Del = CollaborationDelegation(
            id: "del-race",
            title: "Rev 2",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 2, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let rev3Del = CollaborationDelegation(
            id: "del-race",
            title: "Rev 3",
            status: "running",
            startApprovalStatus: "approved",
            task: CollaborationTask(revision: 3, runNo: 1, attemptNo: 1)
        )
        let rev4Del = CollaborationDelegation(
            id: "del-race",
            title: "Rev 4 New Approval",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 4, runNo: 2, attemptNo: 1, hold: "start_approval")
        )
        let parentSession = CockpitSession(
            workItemId: "wi-race",
            stageId: "st-race",
            callsign: "RACE",
            title: "Rev Race",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [rev2Del])
        )

        final class DetailCounter: @unchecked Sendable {
            private let lock = NSLock()
            var calls = 0
            func next() -> Int { lock.withLock { calls += 1; return calls } }
        }
        let detailCounter = DetailCounter()
        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            // Slow /control response returns stale rev 3 AFTER Inspector already loaded rev 4
            try await Task.sleep(nanoseconds: 140_000_000)
            return DelegationActionResponse(delegation: rev3Del)
        }
        api.onFetchDelegationDetail = { _ in
            if detailCounter.next() == 1 {
                return DelegationDetailResponse(delegation: rev4Del)
            }
            throw ArmilAPIError.networkUnavailable("post-control detail timed out")
        }
        api.onFetchSession = { _ in
            throw ArmilAPIError.networkUnavailable("post-control session timed out")
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [parentSession])
        state.rootRoute = .cockpit
        state.delegationDetailsById["del-race"] = DelegationDetailResponse(delegation: rev2Del)

        let controlTask = Task {
            await state.controlDelegation(session: parentSession, delegation: rev2Del, action: .approve)
        }
        // While control POST is in flight, Inspector refreshes and receives rev 4
        try await Task.sleep(nanoseconds: 35_000_000)
        _ = await state.refreshDelegationDetail(delegationId: "del-race")
        XCTAssertEqual(state.delegationDetailsById["del-race"]?.delegation.task?.revision, 4)

        _ = await controlTask.value
        XCTAssertEqual(state.delegationDetailsById["del-race"]?.delegation.task?.revision, 4, "P1-03: Slow /control response rev 3 must NEVER overwrite cached detail rev 4")
        XCTAssertEqual(state.delegationDetailsById["del-race"]?.delegation.startApprovalStatus, "pending")
    }

    @MainActor
    func testV3SingleSidedCompensationRestoresParentApprovalWhenDetailReturnsPendingAndSessionFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-04-onesided-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_onesided",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let pendingDel = CollaborationDelegation(
            id: "del-1side",
            title: "Still Pending On Core",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let startItem = DelegationPendingApproval(
            approvalId: "del-1side",
            childStageId: "",
            attempt: 1,
            delegationId: "del-1side",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let parentSession = CockpitSession(
            workItemId: "wi-1side",
            stageId: "st-1side",
            callsign: "1SID",
            title: "One-sided V3",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [pendingDel], pendingApprovals: [startItem])
        )

        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            throw ArmilAPIError.networkUnavailable("POST timed out before reaching Core")
        }
        // Detail GET succeeds and confirms server STILL has rev 1 pending, while session GET fails!
        api.onFetchDelegationDetail = { _ in
            DelegationDetailResponse(delegation: pendingDel)
        }
        api.onFetchSession = { _ in
            throw ArmilAPIError.networkUnavailable("Session GET timed out")
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [parentSession])
        state.rootRoute = .cockpit
        state.delegationDetailsById["del-1side"] = DelegationDetailResponse(delegation: pendingDel)

        let ok = await state.controlDelegation(session: parentSession, delegation: pendingDel, action: .approve)
        XCTAssertFalse(ok)
        // Both parent session (Queue) AND cached detail (Inspector) MUST preserve real server pending approval
        XCTAssertEqual(state.session(by: "wi-1side")?.collaboration?.pendingApprovals.first?.delegationId, "del-1side", "P1-04: Single-sided detail=pending must restore parent pendingApprovals")
        XCTAssertEqual(state.session(by: "wi-1side")?.collaboration?.delegations.first?.startApprovalStatus, "pending")
        XCTAssertEqual(state.delegationDetailsById["del-1side"]?.delegation.startApprovalStatus, "pending")
    }

    @MainActor
    func testStaleSingleSessionGetCannotOverwriteNewerSSEPatchApproval() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-06-revdir-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_sse_vs_get",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let runningSession = CockpitSession(
            workItemId: "wi-dir",
            stageId: "st-dir",
            callsign: "DIR1",
            title: "SSE Beats Stale GET",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 1
        )

        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                let body = "event: session.patch\ndata: {\"revision\":2,\"workItemId\":\"wi-dir\",\"state\":\"approval\",\"approvals\":[{\"id\":\"req-sse-B\",\"status\":\"pending\",\"tool\":\"Bash\",\"detail\":\"npm test\"}]}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let api = ControllableMockAPIClient()
        api.onFetchSession = { _ in
            // Slow GET-A started at T0 returns stale running state AFTER SSE rev-2 already delivered req-sse-B
            try await Task.sleep(nanoseconds: 180_000_000)
            return runningSession
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [runningSession])
        state.rootRoute = .cockpit

        let staleGetTask = Task { await state.refreshSingleSession(workItemId: "wi-dir", silent: false, forceFresh: false) }
        try await Task.sleep(nanoseconds: 25_000_000)
        state.startSessionStream(workItemId: "wi-dir")

        let staleGetCommitted = await staleGetTask.value
        XCTAssertFalse(staleGetCommitted, "P1-06: Stale GET-A finishing after newer SSE patch must NOT commit")
        XCTAssertEqual(state.session(by: "wi-dir")?.pendingApproval?.requestId, "req-sse-B", "P1-06: Newer SSE approval B must NOT be overwritten by late GET-A")
    }

    @MainActor
    func testV3StartApprovalRollbackIsSkippedWhenDelegationMovedToNewerVersion() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-08-v3rb-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_v3_rb",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let rev1Del = CollaborationDelegation(
            id: "del-ver",
            title: "Rev 1",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let rev1Start = DelegationPendingApproval(
            approvalId: "del-ver",
            childStageId: "",
            attempt: 1,
            delegationId: "del-ver",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let rev2Del = CollaborationDelegation(
            id: "del-ver",
            title: "Rev 2 Already Running",
            status: "running",
            startApprovalStatus: "approved",
            task: CollaborationTask(revision: 2, runNo: 2, attemptNo: 1)
        )
        let initialSession = CockpitSession(
            workItemId: "wi-ver",
            stageId: "st-ver",
            callsign: "VER1",
            title: "Version Switch Rollback",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [rev1Del], pendingApprovals: [rev1Start])
        )
        let movedSession = CockpitSession(
            workItemId: "wi-ver",
            stageId: "st-ver",
            callsign: "VER1",
            title: "Version Switch Rollback",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [rev2Del], pendingApprovals: [])
        )

        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            try await Task.sleep(nanoseconds: 100_000_000)
            throw ArmilAPIError.badRequest(message: "Stale revision rejected", code: "BAD_REQUEST")
        }
        api.onFetchDelegationDetail = { _ in throw ArmilAPIError.networkUnavailable("offline") }
        api.onFetchSession = { _ in throw ArmilAPIError.networkUnavailable("offline") }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [initialSession])
        state.rootRoute = .cockpit

        let controlTask = Task {
            await state.controlDelegation(session: initialSession, delegation: rev1Del, action: .approve)
        }
        // While rev 1 control POST is in flight, session advances to rev 2 (run 2)
        try await Task.sleep(nanoseconds: 25_000_000)
        state.snapshot = CockpitSnapshot(sessions: [movedSession])

        let ok = await controlTask.value
        XCTAssertFalse(ok)
        XCTAssertTrue(state.session(by: "wi-ver")?.collaboration?.pendingApprovals.isEmpty ?? false, "P1-08: Old rev 1 start approval must NEVER be re-inserted into rev 2 pendingApprovals")
        XCTAssertEqual(state.session(by: "wi-ver")?.collaboration?.delegations.first?.task?.revision, 2)
    }

    @MainActor
    func testControlCollaborationResponsePreservesNewerSiblingDelegationAndRejectsVersionlessDowngrade() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-03-sib-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_sib",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let delARev2 = CollaborationDelegation(
            id: "del-A",
            title: "Delegation A",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 2, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let delARev3 = CollaborationDelegation(
            id: "del-A",
            title: "Delegation A",
            status: "running",
            startApprovalStatus: "approved",
            task: CollaborationTask(revision: 3, runNo: 1, attemptNo: 1)
        )
        let delBRev2 = CollaborationDelegation(
            id: "del-B",
            title: "Delegation B",
            status: "running",
            task: CollaborationTask(revision: 2, runNo: 1, attemptNo: 1)
        )
        let delBRev4 = CollaborationDelegation(
            id: "del-B",
            title: "Delegation B Needs Approval",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 4, runNo: 2, attemptNo: 1, hold: "start_approval")
        )
        let approvalB = DelegationPendingApproval(
            approvalId: "start_del_B",
            childStageId: "",
            attempt: 1,
            delegationId: "del-B",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let initialSession = CockpitSession(
            workItemId: "wi-sib",
            stageId: "st-sib",
            callsign: "SIB1",
            title: "Sibling Race",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [delARev2, delBRev2])
        )

        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            try await Task.sleep(nanoseconds: 120_000_000)
            // Returns updated A (rev 3) but stale B (rev 2, no approvalB) in full collaboration payload
            return DelegationActionResponse(
                delegation: delARev3,
                collaboration: SessionCollaborationState(enabled: true, delegations: [delARev3, delBRev2], pendingApprovals: [])
            )
        }
        // Post-control refreshes fail so we observe the direct control response merge
        api.onFetchDelegationDetail = { _ in
            // Also verify versionless response (task == nil) cannot downgrade cached V3 detail
            DelegationDetailResponse(delegation: CollaborationDelegation(id: "del-A", title: "Partial", status: "running", task: nil))
        }
        api.onFetchSession = { _ in throw ArmilAPIError.networkUnavailable("offline") }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [initialSession])
        state.rootRoute = .cockpit
        state.delegationDetailsById["del-A"] = DelegationDetailResponse(delegation: delARev2)

        let controlTask = Task {
            await state.controlDelegation(session: initialSession, delegation: delARev2, action: .approve)
        }
        // While A's control POST is in flight, sibling B advances to rev 4 with approvalB
        try await Task.sleep(nanoseconds: 30_000_000)
        state.snapshot = CockpitSnapshot(sessions: [
            initialSession.updating(
                collaborationPatch: (
                    true,
                    SessionCollaborationState(enabled: true, delegations: [delARev2, delBRev4], pendingApprovals: [approvalB])
                )
            )
        ])

        let ok = await controlTask.value
        XCTAssertTrue(ok)
        let updatedCollab = state.session(by: "wi-sib")?.collaboration
        XCTAssertEqual(updatedCollab?.delegations.first(where: { $0.id == "del-A" })?.task?.revision, 3)
        XCTAssertEqual(updatedCollab?.delegations.first(where: { $0.id == "del-B" })?.task?.revision, 4, "P1-03: Control response for A must NEVER regress sibling B from rev 4 back to rev 2")
        XCTAssertTrue(updatedCollab?.pendingApprovals.contains(where: { $0.delegationId == "del-B" }) ?? false, "P1-03: Sibling B's rev 4 approval must be preserved")
        XCTAssertEqual(state.delegationDetailsById["del-A"]?.delegation.task?.revision, 3, "P1-03: Versionless detail response must never downgrade V3 rev 3 detail")
    }

    @MainActor
    func testReverseSingleSidedCompensationRestoresDetailCacheAnd409WriteLockHoldsAcrossSSEConnect() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-04-rev-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_rev_comp",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let pendingDel = CollaborationDelegation(
            id: "del-rev",
            title: "Pending Rev 1",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let startItem = DelegationPendingApproval(
            approvalId: "start_del_rev",
            childStageId: "",
            attempt: 1,
            delegationId: "del-rev",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let parentSession = CockpitSession(
            workItemId: "wi-rev",
            stageId: "st-rev",
            callsign: "REV1",
            title: "Reverse One-Sided",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            collaboration: SessionCollaborationState(enabled: true, delegations: [pendingDel], pendingApprovals: [startItem])
        )

        // Part A: Reverse single-sided — detail GET fails, session GET returns real pending -> BOTH Queue & Inspector restore pending
        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            throw ArmilAPIError.networkUnavailable("POST timed out")
        }
        api.onFetchDelegationDetail = { _ in
            throw ArmilAPIError.networkUnavailable("Detail GET timed out")
        }
        api.onFetchSession = { _ in parentSession }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [parentSession])
        state.rootRoute = .cockpit
        state.delegationDetailsById["del-rev"] = DelegationDetailResponse(delegation: pendingDel)

        _ = await state.controlDelegation(session: parentSession, delegation: pendingDel, action: .approve)
        XCTAssertEqual(state.session(by: "wi-rev")?.collaboration?.delegations.first?.startApprovalStatus, "pending")
        XCTAssertEqual(state.delegationDetailsById["del-rev"]?.delegation.startApprovalStatus, "pending", "P1-04: Reverse single-sided session=pending must restore Inspector detail cache too")

        // Part B: 409 double failure keeps write lock active across SSE `.connected` while cockpit/session GETs still fail
        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
                return (resp, Data("id: 1\nevent: ping\ndata: {}\n\n".utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        api.onControlDelegation = { _, _ in throw ArmilAPIError.conflict(message: "Conflict", code: "REVISION_CONFLICT") }
        api.onFetchDelegationDetail = { _ in throw ArmilAPIError.networkUnavailable("offline") }
        api.onFetchSession = { _ in throw ArmilAPIError.networkUnavailable("offline") }
        api.onFetchCockpit = { _ in throw ArmilAPIError.networkUnavailable("offline") }

        _ = await state.controlDelegation(session: parentSession, delegation: pendingDel, action: .approve)
        XCTAssertTrue(state.isMutatingDisabled)
        XCTAssertTrue(state.unconfirmedApprovalWorkItemIds.contains("wi-rev"))

        state.startSSE()
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertTrue(state.isMutatingDisabled, "P1-04: SSE connected must NOT unlock writes while unconfirmed approval still lacks authoritative refresh")
    }

    @MainActor
    func testGlobalCockpitGetCannotOverwriteNewerSSEApprovalAndContextUsagePatchDoesNotStarveAttemptSwitch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-06-ab-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_p1_06",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let runningSession = CockpitSession(
            workItemId: "wi-glob",
            stageId: "st-glob",
            callsign: "GLOB",
            title: "Global vs SSE",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 1
        )

        // Part A: Global cockpit GET in flight (seq 101, running) while single-session SSE adds Approval B
        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
                let body = "event: session.patch\ndata: {\"revision\":2,\"workItemId\":\"wi-glob\",\"state\":\"approval\",\"approvals\":[{\"id\":\"req-sse-global\",\"status\":\"pending\",\"tool\":\"Bash\"}]}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        defer { SyncTestURLProtocol.lock.withLock { SyncTestURLProtocol.handler = nil } }

        let api = ControllableMockAPIClient()
        api.onFetchCockpit = { _ in
            try await Task.sleep(nanoseconds: 160_000_000)
            return CockpitSnapshot(sessions: [runningSession], latestEventSeq: 101)
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            sseClient: SSEClient(session: makeMockSession()),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [runningSession], latestEventSeq: 100)
        state.rootRoute = .cockpit

        let cockpitTask = Task { await state.refreshCockpitSnapshot() }
        try await Task.sleep(nanoseconds: 25_000_000)
        state.startSessionStream(workItemId: "wi-glob")
        await cockpitTask.value

        XCTAssertEqual(state.snapshot.latestEventSeq, 101)
        XCTAssertEqual(state.session(by: "wi-glob")?.pendingApproval?.requestId, "req-sse-global", "P1-06 A: Stale global cockpit GET must NEVER overwrite fresher SSE approval")
        state.stopSessionStream()

        // Part B: Attempt switch forceFresh GET in flight while a contextUsage-only SSE patch arrives -> attempt 2 MUST commit
        SyncTestURLProtocol.lock.withLock {
            SyncTestURLProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
                let body = "event: session.patch\ndata: {\"revision\":3,\"workItemId\":\"wi-glob\",\"contextUsage\":{\"usedTokens\":500,\"contextWindow\":100000}}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        api.onFetchSession = { _ in
            try await Task.sleep(nanoseconds: 150_000_000)
            return CockpitSession(
                workItemId: "wi-glob",
                stageId: "st-glob",
                callsign: "GLOB",
                title: "Global vs SSE",
                projectId: "p1",
                projectName: "armil",
                status: .running,
                attempts: 2
            )
        }

        let attempt2Task = Task { await state.refreshSingleSession(workItemId: "wi-glob", silent: true, forceFresh: true) }
        try await Task.sleep(nanoseconds: 25_000_000)
        state.startSessionStream(workItemId: "wi-glob")
        let committed = await attempt2Task.value

        XCTAssertTrue(committed, "P1-06 B: contextUsage patch must NEVER starve an in-flight attempt-switch GET")
        XCTAssertEqual(state.session(by: "wi-glob")?.attempts, 2)
    }

    @MainActor
    func testStartApprovalMissingDelegationIdOrFailedDetailLookupNeverDispatchesWrongControlOrV2Fallback() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-07b-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_p1_07b",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        final class CallBox: @unchecked Sendable {
            private let lock = NSLock()
            var legacyCalls = 0
            var controlCalls = 0
            func recordLegacy() { lock.withLock { legacyCalls += 1 } }
            func recordControl() { lock.withLock { controlCalls += 1 } }
            func counts() -> (Int, Int) { lock.withLock { (legacyCalls, controlCalls) } }
        }
        let box = CallBox()
        let api = ControllableMockAPIClient()
        api.onResolveLegacyStartApproval = { _, _, _ in
            box.recordLegacy()
            return DelegationActionResponse()
        }
        api.onControlDelegation = { _, _ in
            box.recordControl()
            return DelegationActionResponse()
        }
        api.onFetchDelegationDetail = { _ in throw ArmilAPIError.networkUnavailable("detail lookup failed") }
        api.onFetchSession = { _ in throw ArmilAPIError.networkUnavailable("offline") }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.rootRoute = .cockpit

        let session = CockpitSession(
            workItemId: "wi-07b",
            stageId: "st-07b",
            callsign: "P07B",
            title: "Start Guard",
            projectId: "p1",
            projectName: "armil",
            status: .running
        )
        state.snapshot = CockpitSnapshot(sessions: [session])

        // Case 1: approvalId only, nil delegationId -> MUST NOT call V2 or V3 control
        let noDelIdApproval = DelegationPendingApproval(
            approvalId: "start_del_v3_1",
            childStageId: "",
            attempt: 1,
            delegationId: nil,
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        await state.approveDelegationTool(session: session, approval: noDelIdApproval)

        // Case 2: real delegationId present, not cached, detail lookup FAILS -> MUST NOT fall back to V2 legacy endpoint
        let unknownVersionApproval = DelegationPendingApproval(
            approvalId: "start_del_v3_2",
            childStageId: "",
            attempt: 1,
            delegationId: "del_v3_2",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        await state.approveDelegationTool(session: session, approval: unknownVersionApproval)

        let (legacyCount, controlCount) = box.counts()
        XCTAssertEqual(legacyCount, 0, "P1-07 B: Missing delegationId or failed detail lookup must NEVER call legacy V2 endpoint")
        XCTAssertEqual(controlCount, 0, "P1-07 B: Must not dispatch control without verified delegation target")
    }

    @MainActor
    func testSingleSidedDetailCompensationDoesNotInjectOldDelegationIntoSwitchedParentAttempt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-p1-08b-comp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "aos_p1_08b",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "mac"
        )
        let oldDel = CollaborationDelegation(
            id: "del-att1",
            title: "Attempt 1 Delegation",
            status: "pending",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "start_approval")
        )
        let oldStart = DelegationPendingApproval(
            approvalId: "start_del_att1",
            childStageId: "",
            attempt: 1,
            delegationId: "del-att1",
            toolName: "delegation_start",
            kind: "delegation_start"
        )
        let attempt1Session = CockpitSession(
            workItemId: "wi-sw",
            stageId: "st-sw",
            callsign: "SWAT",
            title: "Parent Execution Switch",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 1,
            collaboration: SessionCollaborationState(enabled: true, delegations: [oldDel], pendingApprovals: [oldStart])
        )
        let attempt2Session = CockpitSession(
            workItemId: "wi-sw",
            stageId: "st-sw",
            callsign: "SWAT",
            title: "Parent Execution Switch",
            projectId: "p1",
            projectName: "armil",
            status: .running,
            attempts: 2,
            collaboration: SessionCollaborationState(enabled: true, delegations: [], pendingApprovals: [])
        )

        let api = ControllableMockAPIClient()
        api.onControlDelegation = { _, _ in
            throw ArmilAPIError.networkUnavailable("POST timed out")
        }
        api.onFetchDelegationDetail = { _ in
            // Detail GET returns attempt 1's still-pending delegation D
            DelegationDetailResponse(delegation: oldDel)
        }
        api.onFetchSession = { _ in
            // Slow session GET fails AFTER parent session has already moved to attempt 2
            try await Task.sleep(nanoseconds: 120_000_000)
            throw ArmilAPIError.networkUnavailable("Session GET failed")
        }

        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        )
        defer { state.stopSSE() }
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validate(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.snapshot = CockpitSnapshot(sessions: [attempt1Session])
        state.rootRoute = .cockpit

        let controlTask = Task {
            await state.controlDelegation(session: attempt1Session, delegation: oldDel, action: .approve)
        }
        // While compensation session GET is waiting, parent session moves to attempt 2 (no oldDel)
        try await Task.sleep(nanoseconds: 40_000_000)
        state.snapshot = CockpitSnapshot(sessions: [attempt2Session])

        _ = await controlTask.value
        XCTAssertEqual(state.session(by: "wi-sw")?.attempts, 2)
        XCTAssertTrue(state.session(by: "wi-sw")?.collaboration?.delegations.isEmpty ?? false, "P1-08 B: Compensation detail from attempt 1 must NEVER insert removed delegation into attempt 2")
        XCTAssertTrue(state.session(by: "wi-sw")?.collaboration?.pendingApprovals.isEmpty ?? false, "P1-08 B: Compensation detail from attempt 1 must NEVER inject old approval into attempt 2")
    }
    #endif
}
