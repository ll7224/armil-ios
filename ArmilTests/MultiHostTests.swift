import Foundation
import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

// MARK: - Test Helpers

private final class MultiHostMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?
    static let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let current = Self.lock.withLock { Self.handler }
        guard let current else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let (response, data) = current(request)
        if (300...399).contains(response.statusCode),
           let loc = response.value(forHTTPHeaderField: "Location"),
           let redirectURL = URL(string: loc) {
            var nextReq = URLRequest(url: redirectURL)
            nextReq.httpMethod = request.httpMethod
            client?.urlProtocol(self, wasRedirectedTo: nextReq, redirectResponse: response)
            // If the task delegate accepted the redirect, URLSession calls stopLoading();
            // if the delegate refused the redirect (completionHandler(nil)), finish delivering the 3xx response.
            if stopped { return }
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        stopped = true
    }
}

private final class MultiHostMockAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _recordedSummaryHosts: [String] = []
    private var _recordedHealthHosts: [String] = []
    private var _recordedUnpairEndpoints: [String] = []
    private var _recordedPushPatches: [PushRelayPatchRequest] = []

    var recordedSummaryHosts: [String] { lock.withLock { _recordedSummaryHosts } }
    var recordedHealthHosts: [String] { lock.withLock { _recordedHealthHosts } }
    var recordedUnpairEndpoints: [String] { lock.withLock { _recordedUnpairEndpoints } }
    var recordedPushPatches: [PushRelayPatchRequest] { lock.withLock { _recordedPushPatches } }

    var onCheckHealth: (@Sendable (ValidatedEndpoint, TimeInterval) async throws -> HealthCheckResult)?
    var onPairDevice: (@Sendable (ValidatedEndpoint, PairDeviceRequest) async throws -> PairDeviceResponse)?
    var onWhoAmI: (@Sendable (ValidatedEndpoint, String) async throws -> WhoAmIResponse)?
    var onHostSummary: (@Sendable (ValidatedEndpoint, String, TimeInterval) async throws -> HostSummaryResponse)?
    var onFetchCockpit: (@Sendable (ValidatedEndpoint, String, Int) async throws -> CockpitSnapshot)?
    var onFetchSession: (@Sendable (ValidatedEndpoint, String, String) async throws -> CockpitSession)?
    var onUnpair: (@Sendable (ValidatedEndpoint, String, TimeInterval) async throws -> Void)?

    func resetConnections(cancelInFlight: Bool) {}

    func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult {
        try await checkHealth(endpoint: endpoint, timeoutSeconds: 12)
    }

    func checkHealth(endpoint: ValidatedEndpoint, timeoutSeconds: TimeInterval) async throws -> HealthCheckResult {
        lock.withLock { _recordedHealthHosts.append(endpoint.origin) }
        if let onCheckHealth {
            return try await onCheckHealth(endpoint, timeoutSeconds)
        }
        return HealthCheckResult(
            response: HealthResponse(
                ok: true,
                protocolVersion: 1,
                hostId: "host_default",
                capabilities: HealthCapabilities(multiHost: true, remoteDesktopPairing: true)
            ),
            latencyMs: 12
        )
    }

    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse {
        if let onPairDevice {
            return try await onPairDevice(endpoint, request)
        }
        return PairDeviceResponse(
            deviceId: "dev_new",
            deviceName: request.deviceName,
            actor: "mobile:dev_new",
            token: "aos_dev_new_tok",
            protocolVersion: 1,
            platform: "ios",
            hostId: "host_new",
            hostName: "Office Mac",
            scope: "mobile_cockpit"
        )
    }

    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse {
        if let onWhoAmI {
            return try await onWhoAmI(endpoint, token)
        }
        return WhoAmIResponse(
            actor: "mobile:dev_1",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "Home Mac",
            protocolVersion: 1,
            scope: "mobile_cockpit",
            platform: "ios",
            hostId: "host_home",
            remoteProjectAddAllowed: false
        )
    }

    func fetchHostIdentity(endpoint: ValidatedEndpoint, token: String) async throws -> HostIdentityResponse {
        HostIdentityResponse(hostId: "host_home", hostName: "Home Mac", customName: nil, osHostname: "home.local")
    }

    func fetchHostSummary(endpoint: ValidatedEndpoint, token: String, timeoutSeconds: TimeInterval) async throws -> HostSummaryResponse {
        lock.withLock { _recordedSummaryHosts.append(endpoint.origin) }
        if let onHostSummary {
            return try await onHostSummary(endpoint, token, timeoutSeconds)
        }
        return HostSummaryResponse(
            hostId: "host_home",
            hostName: "Home Mac",
            protocolVersion: 1,
            cockpitAvailable: true,
            attentionCount: 2,
            runningCount: 1,
            activeSessionCount: 5,
            keepAwakeActive: true,
            acPower: true,
            asOfSeq: 412
        )
    }

    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {
        try await unpairCurrentDevice(endpoint: endpoint, token: token, timeoutSeconds: 10)
    }

    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String, timeoutSeconds: TimeInterval) async throws {
        lock.withLock { _recordedUnpairEndpoints.append(endpoint.origin) }
        if let onUnpair {
            try await onUnpair(endpoint, token, timeoutSeconds)
        }
    }

    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot {
        if let onFetchCockpit {
            return try await onFetchCockpit(endpoint, token, limit)
        }
        return CockpitSnapshot(latestEventSeq: 100)
    }

    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        if let onFetchSession {
            return try await onFetchSession(endpoint, token, workItemId)
        }
        return CockpitSession(
            workItemId: workItemId,
            stageId: "st_\(workItemId)",
            callsign: "MOCK",
            title: "Session \(workItemId)",
            projectId: "p1",
            projectName: "armil",
            status: .running
        )
    }

    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        SessionHistoryResponse(turns: [], hasMore: false)
    }
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse { SlashCatalogResponse() }
    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession {
        fatalError("Unused")
    }
    func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws {}
    func invokeSlashCommand(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, name: String, args: String?) async throws {}
    func interruptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func uploadAttachment(endpoint: ValidatedEndpoint, token: String, fileName: String, data: Data) async throws -> AttachmentUploadResponse {
        AttachmentUploadResponse(id: "att_1", name: fileName, sizeBytes: data.count)
    }
    func downloadAttachment(endpoint: ValidatedEndpoint, token: String, attachmentId: String) async throws -> DownloadedAttachment {
        DownloadedAttachment(data: Data(), contentType: "application/octet-stream", suggestedFileName: attachmentId)
    }
    func respondToApproval(endpoint: ValidatedEndpoint, token: String, stageId: String, requestId: String, attempt: Int, decision: String, message: String?, answers: [String: String]?) async throws {}
    func switchModel(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, model: String, effort: String?) async throws {}
    func switchEffort(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, effort: String) async throws {}
    func requestAgentSwitch(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, requestId: String, agentId: String, note: String?, attachments: [String]?, stopActiveDelegations: Bool) async throws -> AgentSwitchResponse {
        AgentSwitchResponse(accepted: true, pending: false)
    }
    func cancelAgentSwitch(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, requestId: String?) async throws -> CancelSwitchResponse {
        CancelSwitchResponse(cancelled: true)
    }
    func setPermissionMode(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, mode: PermissionMode) async throws {}
    func switchAccount(endpoint: ValidatedEndpoint, token: String, stageId: String, account: String) async throws {}
    func startGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, objective: String, tokenBudget: Int?) async throws {}
    func pauseGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func resumeGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func clearGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, confirmInterrupt: Bool) async throws {}
    func setCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, enabled: Bool?, strategy: CollaborationStrategy?, strategyScope: String?, reviewers: [CollaborationReviewerSpec]?) async throws -> CollaborationPatchResponse {
        CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: true, strategy: .auto))
    }
    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse? { nil }
    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse? { nil }
    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws {}
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws {}
    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse { StageDiffsResponse() }
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt { WorktreeApplyReceipt(applied: true) }
    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: true, active: true, acPower: true)
    }
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: enabled, active: enabled, acPower: true)
    }
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings { PushRelaySettings() }
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings {
        lock.withLock { _recordedPushPatches.append(patch) }
        return PushRelaySettings(
            enabled: patch.enabled ?? true,
            redacted: patch.redacted ?? true,
            includeHostName: patch.includeHostName ?? false
        )
    }
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {}
}

// MARK: - Multi-Host Unit Tests (`MH-IOS-01 ~ MH-IOS-04`)

final class MultiHostTests: XCTestCase {
    private func makeEphemeralDefaults() -> (UserDefaults, String) {
        let suiteName = "dev.armil.tests.multihost.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private func makeMockURLSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MultiHostMockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. MH-IOS-01: Legacy Single-Host Keychain Lossless Migration & No Token in UserDefaults

    func testLegacySingleHostKeychainLosslessMigrationAndWhoAmIBackfill() throws {
        let (defaults, suiteName) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyCreds = StoredCredentials(
            endpointOrigin: "https://home-mac.tail1234.ts.net/",
            token: "aos_dev_secret_legacy_token_12345",
            deviceId: "dev_legacy",
            deviceName: "My iPhone",
            hostName: "Home Mac"
        )
        let keychain = InMemoryKeychainStore(initial: legacyCreds)
        let registry = HostRegistryStore(defaults: defaults, storageKey: "hosts.v1")

        let migrated = registry.migrateLegacyCredentialsIfNeeded(keychain: keychain)
        XCTAssertNotNil(migrated)
        XCTAssertEqual(registry.hosts.count, 1)
        XCTAssertEqual(registry.activeHost?.id, migrated?.id)
        XCTAssertEqual(migrated?.keychainAccount, KeychainStore.legacyPrimaryAccount)
        XCTAssertEqual(migrated?.endpoint, "https://home-mac.tail1234.ts.net")
        XCTAssertNil(migrated?.hostId, "Legacy migration starts with nil hostId until /whoami backfills it")
        XCTAssertEqual(migrated?.credentialRevision, 1)

        // Token stays intact in original Keychain account (zero login loss)
        XCTAssertEqual(try keychain.loadCredentials(account: KeychainStore.legacyPrimaryAccount)?.token, "aos_dev_secret_legacy_token_12345")
        XCTAssertEqual(keychain.clearCount, 0)

        // Verify bearer token is NEVER persisted in UserDefaults!
        let persistedData = defaults.data(forKey: "hosts.v1")
        XCTAssertNotNil(persistedData)
        let persistedJSON = String(data: persistedData ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(persistedJSON.contains("aos_dev_secret_legacy_token_12345"), "SavedHost in UserDefaults MUST NEVER contain plaintext bearer tokens")

        // Backfill hostId & hostName after /whoami succeeds
        let backfilled = registry.mutateHost(id: migrated!.id) { host in
            host.hostId = "host_abc123def456"
            host.hostName = "Home Studio"
        }
        XCTAssertEqual(backfilled?.hostId, "host_abc123def456")
        XCTAssertEqual(backfilled?.hostName, "Home Studio")

        // Re-running migration is idempotent and does not duplicate hosts
        XCTAssertNil(registry.migrateLegacyCredentialsIfNeeded(keychain: keychain))
        XCTAssertEqual(registry.hosts.count, 1)
    }

    // MARK: - 2. MH-IOS-01: Strict Endpoint Normalization, Trust Anchor & Pairing Reconciliation

    func testMultiHostEndpointNormalizationAndTrustAnchor() throws {
        // Accepts https:// with valid path prefix & strips trailing slashes + default :443
        let withPrefix = try EndpointValidator.normalizeHostEndpoint("  HTTPS://Mac-Work.Tail99.TS.NET:443/armil/v1///  ")
        XCTAssertEqual(withPrefix.origin, "https://mac-work.tail99.ts.net/armil/v1")
        XCTAssertEqual(withPrefix.baseOrigin, "https://mac-work.tail99.ts.net")
        XCTAssertEqual(withPrefix.pathPrefix, "/armil/v1")
        XCTAssertEqual(withPrefix.compactDisplayHost, "mac-work.tail99.ts.net/armil/v1")

        let bare = try EndpointValidator.normalizeHostEndpoint("https://mac-home.ts.net/")
        XCTAssertEqual(bare.origin, "https://mac-home.ts.net")
        XCTAssertEqual(bare.pathPrefix, "")

        // Strictly rejects http:// (even loopback!), embedded creds, query, fragment, traversal
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("http://127.0.0.1:4318")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .httpsRequired)
        }
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("https://user:pass@mac.ts.net")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .embeddedCredentialsNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("https://mac.ts.net/armil?foo=1")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .queryNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("https://mac.ts.net/armil#frag")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .fragmentNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("https://mac.ts.net/armil/../etc")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .invalidPathPrefix)
        }
        XCTAssertThrowsError(try EndpointValidator.normalizeHostEndpoint("https://mac.ts.net/a//b")) { err in
            XCTAssertEqual(err as? EndpointValidationError, .invalidPathPrefix)
        }

        // Trust anchor: saved token bound to Host A MUST NEVER be sent to a different endpoint even with same hostId!
        let hostA = SavedHost(hostId: "host_same", endpoint: "https://mac-a.ts.net", hostName: "Mac A")
        let credsA = StoredCredentials(endpointOrigin: "https://mac-a.ts.net", token: "aos_dev_a", deviceId: "d1", deviceName: "iPhone")
        let endpointA = try EndpointValidator.normalizeHostEndpoint("https://mac-a.ts.net")
        let endpointEvil = try EndpointValidator.normalizeHostEndpoint("https://evil-proxy.ts.net")

        XCTAssertNoThrow(try HostTrustAnchor.verifyTokenBinding(host: hostA, credentials: credsA, targetEndpoint: endpointA))
        XCTAssertThrowsError(try HostTrustAnchor.verifyTokenBinding(host: hostA, credentials: credsA, targetEndpoint: endpointEvil)) { err in
            XCTAssertEqual(err as? HostTrustAnchorError, .endpointMismatch(boundEndpoint: "https://mac-a.ts.net", attemptedEndpoint: "https://evil-proxy.ts.net"))
        }

        // Pairing reconciliation:
        // 1) Same hostId at DIFFERENT endpoint -> requires explicit user confirmation
        let decisionSameHost = HostPairingReconciliationPolicy.evaluate(
            existingHosts: [hostA],
            normalizedEndpoint: "https://mac-a-new.ts.net",
            incomingHostId: "host_same",
            incomingHostName: "Mac A"
        )
        XCTAssertEqual(decisionSameHost, .confirmSameHostIdDifferentEndpoint(existingHost: hostA, newEndpoint: "https://mac-a-new.ts.net"))

        // 2) Same endpoint reporting DIFFERENT hostId -> refuses cache reuse & requires confirmation
        let decisionMismatch = HostPairingReconciliationPolicy.evaluate(
            existingHosts: [hostA],
            normalizedEndpoint: "https://mac-a.ts.net",
            incomingHostId: "host_different",
            incomingHostName: "Mac B"
        )
        XCTAssertEqual(
            decisionMismatch,
            .confirmEndpointHostIdMismatch(existingHost: hostA, incomingHostId: "host_different", incomingHostName: "Mac B")
        )
    }

    // MARK: - 3. MH-IOS-03: Multi-Host State Bucketing Isolation

    func testMultiHostStateBucketingIsolationAcrossSnapshotsDetailsDraftsAttachmentsAndSSE() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-buckets-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let (defaults, suiteName) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let hostAKey = UUID().uuidString.lowercased()
        let hostBKey = UUID().uuidString.lowercased()

        // 1. SnapshotCacheStore bucketing
        let snapStore = SnapshotCacheStore(fileURL: dir.appendingPathComponent("legacy.json"))
        let snapA = CockpitSnapshot(projects: [ProjectSummary(id: "p_a", name: "HomeRepo")], latestEventSeq: 10)
        let snapB = CockpitSnapshot(projects: [ProjectSummary(id: "p_b", name: "WorkRepo")], latestEventSeq: 99)
        snapStore.save(snapA, hostKey: hostAKey)
        snapStore.save(snapB, hostKey: hostBKey)
        XCTAssertEqual(snapStore.load(hostKey: hostAKey)?.projects.first?.name, "HomeRepo")
        XCTAssertEqual(snapStore.load(hostKey: hostBKey)?.projects.first?.name, "WorkRepo")

        // Clearing Host A NEVER deletes Host B's snapshot cache
        snapStore.clear(hostKey: hostAKey)
        XCTAssertNil(snapStore.load(hostKey: hostAKey))
        XCTAssertEqual(snapStore.load(hostKey: hostBKey)?.projects.first?.name, "WorkRepo")

        // 2. SessionDetailCache bucketing (identical workItemId across two hosts!)
        let detailCache = SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true))
        let sessionA = CockpitSession(
            workItemId: "wi_shared_1",
            stageId: "st_a",
            callsign: "HOME",
            title: "Home Task",
            projectId: "p_a",
            projectName: "HomeRepo",
            status: .running,
            turns: [SessionTurn(round: 1, summary: "Home turn")]
        )
        let sessionB = CockpitSession(
            workItemId: "wi_shared_1",
            stageId: "st_b",
            callsign: "WORK",
            title: "Work Task",
            projectId: "p_b",
            projectName: "WorkRepo",
            status: .readyReview,
            turns: [SessionTurn(round: 1, summary: "Work turn")]
        )
        detailCache.save(sessionA, hostKey: hostAKey)
        detailCache.save(sessionB, hostKey: hostBKey)
        XCTAssertEqual(detailCache.load(for: "wi_shared_1", hostKey: hostAKey)?.title, "Home Task")
        XCTAssertEqual(detailCache.load(for: "wi_shared_1", hostKey: hostBKey)?.title, "Work Task")

        detailCache.clear(hostKey: hostAKey)
        XCTAssertNil(detailCache.load(for: "wi_shared_1", hostKey: hostAKey))
        XCTAssertEqual(detailCache.load(for: "wi_shared_1", hostKey: hostBKey)?.title, "Work Task")

        // 3. ChatDraftStore bucketing
        let draftStore = ChatDraftStore(defaults: defaults, storageKey: "drafts.v1")
        draftStore.saveDraft("Home draft", for: "wi_shared_1", hostKey: hostAKey)
        draftStore.saveDraft("Work draft", for: "wi_shared_1", hostKey: hostBKey)
        XCTAssertEqual(draftStore.draft(for: "wi_shared_1", hostKey: hostAKey), "Home draft")
        XCTAssertEqual(draftStore.draft(for: "wi_shared_1", hostKey: hostBKey), "Work draft")
        draftStore.clearAll(hostKey: hostAKey)
        XCTAssertEqual(draftStore.draft(for: "wi_shared_1", hostKey: hostAKey), "")
        XCTAssertEqual(draftStore.draft(for: "wi_shared_1", hostKey: hostBKey), "Work draft")

        // 4. PendingAttachmentDraftStore bucketing (staged uploads + temp files)
        let pendingAtts = PendingAttachmentDraftStore(baseDirectoryURL: dir.appendingPathComponent("pending_atts", isDirectory: true))
        let fileA = try pendingAtts.writeTempFile(data: Data("A".utf8), fileName: "shot.png", hostKey: hostAKey)
        let fileB = try pendingAtts.writeTempFile(data: Data("B".utf8), fileName: "shot.png", hostKey: hostBKey)
        pendingAtts.setStagedAttachments([AttachmentUploadResponse(id: "att_a", name: "shot.png", sizeBytes: 1)], for: "wi_shared_1", hostKey: hostAKey)
        pendingAtts.setStagedAttachments([AttachmentUploadResponse(id: "att_b", name: "shot.png", sizeBytes: 1)], for: "wi_shared_1", hostKey: hostBKey)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileB.path))
        pendingAtts.clearHost(hostKey: hostAKey)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileB.path))
        XCTAssertTrue(pendingAtts.stagedAttachments(for: "wi_shared_1", hostKey: hostAKey).isEmpty)
        XCTAssertEqual(pendingAtts.stagedAttachments(for: "wi_shared_1", hostKey: hostBKey).map(\.id), ["att_b"])

        // 5. SSEClient Last-Event-ID bucketing
        let sse = SSEClient(session: makeMockURLSession())
        await sse.seedLastEventId("120", for: "/api/v1/events", hostKey: hostAKey)
        await sse.seedLastEventId("980", for: "/api/v1/events", hostKey: hostBKey)
        let curA = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostAKey)
        let curB = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostBKey)
        XCTAssertEqual(curA, "120")
        XCTAssertEqual(curB, "980")

        await sse.resetLastEventId(hostKey: hostAKey)
        let curAAfter = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostAKey)
        let curBAfter = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostBKey)
        XCTAssertNil(curAAfter)
        XCTAssertEqual(curBAfter, "980")
    }

    // MARK: - 4. MH-IOS-03: hostSwitchGeneration Race Guard & Scoped 401 credentialRevision Protection

    func testHostSwitchGenerationAndStaleCredentialRevision401Guard() throws {
        let (defaults, suiteName) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = InMemoryKeychainStore()
        let registry = HostRegistryStore(defaults: defaults, storageKey: "hosts.v1")

        let hostA = try registry.addHost(
            SavedHost(hostId: "host_a", endpoint: "https://a.ts.net", hostName: "Mac A", credentialRevision: 1),
            credentials: StoredCredentials(endpointOrigin: "https://a.ts.net", token: "tok_a_v1", deviceId: "d1", deviceName: "iPhone"),
            keychain: keychain
        )
        let hostB = try registry.addHost(
            SavedHost(hostId: "host_b", endpoint: "https://b.ts.net", hostName: "Mac B", credentialRevision: 1),
            credentials: StoredCredentials(endpointOrigin: "https://b.ts.net", token: "tok_b_v1", deviceId: "d2", deviceName: "iPhone"),
            keychain: keychain,
            makeActive: false
        )

        // HostAsyncToken detects host switch & generation bump immediately
        let tokenGen1 = HostAsyncToken(hostId: hostA.id, switchGeneration: 1, credentialRevision: 1)
        XCTAssertTrue(tokenGen1.matches(activeHostId: hostA.id, currentSwitchGeneration: 1, currentCredentialRevision: 1))
        XCTAssertFalse(tokenGen1.matches(activeHostId: hostB.id, currentSwitchGeneration: 2, currentCredentialRevision: 1))
        XCTAssertFalse(tokenGen1.matches(activeHostId: hostA.id, currentSwitchGeneration: 2, currentCredentialRevision: 1))
        XCTAssertFalse(tokenGen1.matches(activeHostId: hostA.id, currentSwitchGeneration: 1, currentCredentialRevision: 2))

        // Re-pair Host A -> credentialRevision increments from 1 -> 2 with new token
        let updatedHostA = try registry.updateHostCredentials(
            id: hostA.id,
            credentials: StoredCredentials(endpointOrigin: "https://a.ts.net", token: "tok_a_v2", deviceId: "d1_new", deviceName: "iPhone"),
            keychain: keychain
        )!
        XCTAssertEqual(updatedHostA.credentialRevision, 2)

        // Late 401 DEVICE_TOKEN_REVOKED from old revision 1 MUST NOT delete new token v2!
        let stale401Decision = HostRevocationPolicy.evaluate(
            error: .deviceTokenRevoked(message: "Revoked"),
            targetHostId: hostA.id,
            capturedCredentialRevision: 1,
            currentHost: updatedHostA
        )
        XCTAssertEqual(stale401Decision, .ignoreStaleRevision)
        XCTAssertNil(registry.revokeHost(id: hostA.id, expectedCredentialRevision: 1, keychain: keychain))
        XCTAssertEqual(try keychain.loadCredentials(account: hostA.keychainAccount)?.token, "tok_a_v2")
        XCTAssertEqual(registry.host(by: hostA.id)?.status, .active)

        // Reverse-proxy 401 (no DEVICE_TOKEN_REVOKED / INVALID_TOKEN code) MUST NEVER delete token!
        let proxy401Decision = HostRevocationPolicy.evaluate(
            error: .unauthorized(message: "Proxy auth required", code: "PROXY_AUTH"),
            targetHostId: hostA.id,
            capturedCredentialRevision: 2,
            currentHost: updatedHostA
        )
        XCTAssertEqual(proxy401Decision, .doNotRevoke)

        let bare401Decision = HostRevocationPolicy.evaluate(
            error: .unauthorized(message: "Unauthorized", code: nil),
            targetHostId: hostA.id,
            capturedCredentialRevision: 2,
            currentHost: updatedHostA
        )
        XCTAssertEqual(bare401Decision, .doNotRevoke)

        // Confirmed INVALID_TOKEN matching revision 2 revokes ONLY Host A, leaving Host B completely untouched!
        let confirmed401Decision = HostRevocationPolicy.evaluate(
            error: .unauthorized(message: "Invalid token", code: "INVALID_TOKEN"),
            targetHostId: hostA.id,
            capturedCredentialRevision: 2,
            currentHost: updatedHostA
        )
        XCTAssertEqual(confirmed401Decision, .revokeHost(hostId: hostA.id, message: "Invalid token"))

        let revokedA = registry.revokeHost(id: hostA.id, expectedCredentialRevision: 2, keychain: keychain)
        XCTAssertEqual(revokedA?.status, .revoked)
        XCTAssertNil(try keychain.loadCredentials(account: hostA.keychainAccount))
        XCTAssertEqual(try keychain.loadCredentials(account: hostB.keychainAccount)?.token, "tok_b_v1")
        XCTAssertEqual(registry.host(by: hostB.id)?.status, .active)
    }

    // MARK: - 5. Pairing Scope Mismatch (409), No Authorization Header & No 3xx Redirects on /auth/pair

    func testPairingScopeMismatchAndIndependentNoRedirectPairRequest() async throws {
        // 1. PAIRING_SCOPE_MISMATCH 409 error mapping & exact user-facing Chinese guidance
        let mismatchData = Data(#"{"error":"Scope mismatch","code":"PAIRING_SCOPE_MISMATCH"}"#.utf8)
        let mapped = URLSessionAPIClient.mapHTTPError(statusCode: 409, data: mismatchData)
        XCTAssertTrue(mapped.isPairingScopeMismatch)
        let zhMsg = PairingErrorFormatter.format(mapped, endpoint: "https://mac.ts.net", language: .zhHans)
        XCTAssertEqual(
            zhMsg,
            "该配对码仅限远端 Mac 桌面端使用，请在目标 Mac 切换至“手机伴侣”重新生成二维码"
        )

        // 2. POST /api/v1/auth/pair sends NO Authorization header & decodes new 201 fields
        let lock = NSLock()
        var capturedAuthHeader: String?
        var capturedPath: String?
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                lock.withLock {
                    capturedAuthHeader = req.value(forHTTPHeaderField: "Authorization")
                    capturedPath = req.url?.path
                }
                let json = """
                {
                  "deviceId": "dev_mobile_9",
                  "deviceName": "iPhone 16",
                  "platform": "ios",
                  "actor": "mobile:dev_mobile_9",
                  "token": "aos_dev_tok_9",
                  "createdAt": "2026-12-18T00:00:00Z",
                  "hostId": "host_office_128",
                  "hostName": "公司 Mac",
                  "scope": "mobile_cockpit"
                }
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 201, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data(json.utf8))
            }
        }
        defer { MultiHostMockURLProtocol.lock.withLock { MultiHostMockURLProtocol.handler = nil } }

        let client = URLSessionAPIClient(session: makeMockURLSession())
        let epWithPrefix = try EndpointValidator.normalizeHostEndpoint("https://office.tail12.ts.net/armil/")
        let pairRes = try await client.pairDevice(
            endpoint: epWithPrefix,
            request: PairDeviceRequest(code: "ABCD-1234", deviceName: "iPhone 16")
        )
        XCTAssertNil(capturedAuthHeader, "POST /api/v1/auth/pair MUST NEVER attach an Authorization header")
        XCTAssertEqual(capturedPath, "/armil/api/v1/auth/pair")
        XCTAssertEqual(pairRes.hostId, "host_office_128")
        XCTAssertEqual(pairRes.hostName, "公司 Mac")
        XCTAssertEqual(pairRes.scope, "mobile_cockpit")
        XCTAssertEqual(pairRes.platform, "ios")

        // 3. POST /api/v1/auth/pair MUST refuse 3xx redirects!
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 307,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "https://evil.example.com/steal"]
                )!
                return (resp, Data())
            }
        }
        do {
            _ = try await client.pairDevice(
                endpoint: epWithPrefix,
                request: PairDeviceRequest(code: "ABCD-1234", deviceName: "iPhone 16")
            )
            XCTFail("Expected redirect to be rejected on /api/v1/auth/pair")
        } catch let error as ArmilAPIError {
            guard case .httpError(let status, _, let code) = error else {
                return XCTFail("Expected httpError(307, REDIRECT_NOT_ALLOWED), got \(error)")
            }
            XCTAssertEqual(status, 307)
            XCTAssertEqual(code, "REDIRECT_NOT_ALLOWED")
        }
    }

    // MARK: - 6. SSE `event: sync` Advances Host Cursor Without Triggering Refetch or Error

    func testSSESyncEventAdvancesHostCursorSilentlyAndProxy401DoesNotRevoke() async throws {
        let ep = try EndpointValidator.normalizeHostEndpoint("https://mac.tail1234.ts.net")
        let hostKey = "host_sync_test"

        // GlobalSSEEventPolicy classifies `event: sync` as `.ignore` (no snapshot refetch)
        let syncEvent = SSEEvent(
            id: "512",
            event: "sync",
            data: #"{"seq":512,"type":"sync","createdAt":"2026-12-18T00:00:00Z","payload":{"seq":512}}"#
        )
        XCTAssertEqual(GlobalSSEEventPolicy.classify(event: syncEvent), .ignore)

        // SSEClient advances Last-Event-ID for `event: sync`
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                let body = "id: 512\nevent: sync\ndata: {\"seq\":512,\"type\":\"sync\",\"createdAt\":\"2026-12-18T00:00:00Z\",\"payload\":{\"seq\":512}}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        defer { MultiHostMockURLProtocol.lock.withLock { MultiHostMockURLProtocol.handler = nil } }

        let sse = SSEClient(session: makeMockURLSession())
        let receiveTask = Task<SSEEvent?, Never> {
            let stream = await sse.stream(endpoint: ep, token: "tok", path: "/api/v1/events", hostKey: hostKey, trackLastEventId: true)
            for await msg in stream {
                if case .event(let ev) = msg {
                    return ev
                }
            }
            return nil
        }
        let received = await receiveTask.value
        XCTAssertEqual(received?.event, "sync")
        let cursor = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostKey)
        XCTAssertEqual(cursor, "512")

        // Verify reverse-proxy 401 (no Core revocation code) yields `.disconnected`, NOT `.revoked`!
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data(#"{"error":"Proxy auth required"}"#.utf8))
            }
        }
        let proxyMsgTask = Task<SSEStreamMessage?, Never> {
            let stream = await sse.stream(endpoint: ep, token: "tok", path: "/api/v1/events", hostKey: hostKey, trackLastEventId: true)
            for await msg in stream {
                return msg
            }
            return nil
        }
        let proxyMsg = await proxyMsgTask.value
        if case .disconnected = proxyMsg {
            // Expected — proxy 401 must NOT trigger `.revoked`
        } else {
            XCTFail("Expected .disconnected for proxy 401 without Core machine code, got \(String(describing: proxyMsg))")
        }

        // Verify Core 401 with DEVICE_TOKEN_REVOKED yields `.revoked`!
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data(#"{"error":"Token revoked","code":"DEVICE_TOKEN_REVOKED"}"#.utf8))
            }
        }
        let revokedMsgTask = Task<SSEStreamMessage?, Never> {
            let stream = await sse.stream(endpoint: ep, token: "tok", path: "/api/v1/events", hostKey: hostKey, trackLastEventId: true)
            for await msg in stream {
                return msg
            }
            return nil
        }
        let revokedMsg = await revokedMsgTask.value
        if case .revoked = revokedMsg {
            // Expected
        } else {
            XCTFail("Expected .revoked for DEVICE_TOKEN_REVOKED, got \(String(describing: revokedMsg))")
        }
    }

    // MARK: - 7. Legacy Core Capability Degradation (Never Call /host/summary or Send includeHostName)

    func testLegacyCoreNeverCallsHostSummaryOrSendsIncludeHostName() async throws {
        let keychain = InMemoryKeychainStore()
        let api = MultiHostMockAPIClient()

        let legacyHost = SavedHost(
            hostId: nil,
            endpoint: "https://legacy-mac.ts.net",
            hostName: "Legacy Mac",
            capabilitiesCache: HealthCapabilities(multiHost: false)
        )
        let modernHost = SavedHost(
            hostId: "host_modern",
            endpoint: "https://modern-mac.ts.net",
            hostName: "Modern Mac",
            capabilitiesCache: HealthCapabilities(multiHost: true, remoteDesktopPairing: true)
        )
        let unknownLegacyHost = SavedHost(
            hostId: nil,
            endpoint: "https://unknown-legacy.ts.net",
            hostName: "Unknown Legacy",
            capabilitiesCache: nil
        )

        try keychain.saveCredentials(StoredCredentials(endpointOrigin: legacyHost.endpoint, token: "tok_leg", deviceId: "d1", deviceName: "iPhone"), account: legacyHost.keychainAccount)
        try keychain.saveCredentials(StoredCredentials(endpointOrigin: modernHost.endpoint, token: "tok_mod", deviceId: "d2", deviceName: "iPhone"), account: modernHost.keychainAccount)
        try keychain.saveCredentials(StoredCredentials(endpointOrigin: unknownLegacyHost.endpoint, token: "tok_unk", deviceId: "d3", deviceName: "iPhone"), account: unknownLegacyHost.keychainAccount)

        api.onCheckHealth = { endpoint, _ in
            if endpoint.origin == unknownLegacyHost.endpoint || endpoint.origin == legacyHost.endpoint {
                return HealthCheckResult(
                    response: HealthResponse(ok: true, protocolVersion: 1, hostId: nil, capabilities: HealthCapabilities(multiHost: false)),
                    latencyMs: 22
                )
            }
            return HealthCheckResult(
                response: HealthResponse(ok: true, protocolVersion: 1, hostId: "host_modern", capabilities: HealthCapabilities(multiHost: true, remoteDesktopPairing: true)),
                latencyMs: 9
            )
        }
        api.onHostSummary = { endpoint, _, _ in
            if endpoint.origin != modernHost.endpoint {
                XCTFail("Legacy Core MUST NEVER receive GET /api/v1/host/summary!")
                throw ArmilAPIError.forbidden(message: "Desktop only", code: "DESKTOP_ONLY")
            }
            return HostSummaryResponse(
                hostId: "host_modern",
                hostName: "公司 Mac",
                protocolVersion: 1,
                cockpitAvailable: true,
                attentionCount: 3,
                runningCount: 2,
                activeSessionCount: 7,
                keepAwakeActive: true,
                acPower: true,
                asOfSeq: 412
            )
        }

        let coordinator = HostProbeCoordinator(api: api, keychain: keychain, timeoutSeconds: 2.0)
        let outcomes = await coordinator.probeAll(hosts: [legacyHost, modernHost, unknownLegacyHost])

        XCTAssertEqual(api.recordedSummaryHosts, [modernHost.endpoint], "ONLY multiHost==true hosts may call /api/v1/host/summary")
        XCTAssertEqual(outcomes[legacyHost.id]?.state.reachability, .online)
        XCTAssertNil(outcomes[legacyHost.id]?.state.summary)
        XCTAssertEqual(outcomes[unknownLegacyHost.id]?.state.reachability, .online)
        XCTAssertNil(outcomes[unknownLegacyHost.id]?.state.summary)
        XCTAssertEqual(outcomes[modernHost.id]?.state.reachability, .online)
        XCTAssertEqual(outcomes[modernHost.id]?.state.summary?.attentionCount, 3)
        XCTAssertEqual(outcomes[modernHost.id]?.state.summary?.runningCount, 2)

        // Verify PushRelayPatchRequest strips `includeHostName` on legacy Cores
        let patchWithHostName = PushRelayPatchRequest(enabled: true, includeHostName: true)
        let legacyPatch = patchWithHostName.sanitized(supportsMultiHost: false)
        let legacyJSON = String(data: try JSONEncoder().encode(legacyPatch), encoding: .utf8) ?? ""
        XCTAssertFalse(legacyJSON.contains("includeHostName"), "Legacy Core PATCH /notifications/push MUST NEVER include includeHostName")

        let modernPatch = patchWithHostName.sanitized(supportsMultiHost: true)
        let modernJSON = String(data: try JSONEncoder().encode(modernPatch), encoding: .utf8) ?? ""
        XCTAssertTrue(modernJSON.contains("\"includeHostName\":true"))

        // Verify actorLabels decoding on CockpitSnapshot & CockpitSession
        let cockpitJSON = """
        {
          "projects": [],
          "agents": [],
          "sessions": [],
          "latestEventSeq": 412,
          "actorLabels": {
            "mobile:dev_1": "iPhone 16",
            "desktop:mac_1": "公司 Mac"
          }
        }
        """
        let decodedCockpit = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(cockpitJSON.utf8))
        XCTAssertEqual(decodedCockpit.actorLabels["mobile:dev_1"], "iPhone 16")
        XCTAssertEqual(decodedCockpit.actorLabels["desktop:mac_1"], "公司 Mac")
    }

    // MARK: - 8. MH-IOS-04: Multi-Host Deep Link Parsing & Routing Policy

    func testMultiHostDeepLinkParsingAndResolution() {
        let hostHome = SavedHost(hostId: "host_home_1", endpoint: "https://home.ts.net", hostName: "Home Mac", status: .active)
        let hostWork = SavedHost(hostId: "host_work_2", endpoint: "https://work.ts.net", hostName: "Work Mac", status: .active)
        let hostRevoked = SavedHost(hostId: "host_rev_3", endpoint: "https://old.ts.net", hostName: "Old Mac", status: .revoked)
        let allHosts = [hostHome, hostWork, hostRevoked]

        // 1. Session deep link WITH host param targeting a non-active host -> switches to that host
        let workSessionURL = URL(string: "armil://session/wi_77?event=approval&host=host_work_2")!
        let parsedWork = DeepLinkRouter.parse(workSessionURL)
        XCTAssertEqual(parsedWork, ArmilDeepLink(workItemId: "wi_77", event: .approval, hostId: "host_work_2"))
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedWork!, savedHosts: allHosts, activeHostId: hostHome.id),
            .switchToHost(hostWork, parsedWork!)
        )

        // 2. Host-only deep link (`armil://host?host=<hostId>`, e.g. test push)
        let hostOnlyURL = URL(string: "armil://host?host=host_work_2")!
        let parsedHostOnly = DeepLinkRouter.parse(hostOnlyURL)
        XCTAssertEqual(parsedHostOnly, ArmilDeepLink.host(hostId: "host_work_2"))
        XCTAssertTrue(parsedHostOnly!.isHostOnly)
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedHostOnly!, savedHosts: allHosts, activeHostId: hostHome.id),
            .switchToHost(hostWork, parsedHostOnly!)
        )

        // 3. Explicit unknown `host` param -> `.unknownHost` (MUST NEVER silently open active host!)
        let unknownHostURL = URL(string: "armil://session/wi_88?event=review&host=host_never_paired")!
        let parsedUnknown = DeepLinkRouter.parse(unknownHostURL)!
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedUnknown, savedHosts: allHosts, activeHostId: hostHome.id),
            .unknownHost(coreHostId: "host_never_paired")
        )

        // 4. Legacy deep link WITHOUT `host` param -> acts on current active host
        let legacyURL = URL(string: "armil://session/wi_12?event=question")!
        let parsedLegacy = DeepLinkRouter.parse(legacyURL)!
        XCTAssertNil(parsedLegacy.hostId)
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedLegacy, savedHosts: allHosts, activeHostId: hostHome.id),
            .useActiveHost(parsedLegacy)
        )

        // 5. Revoked active host deep link -> `.targetHostRevoked`
        let revokedURL = URL(string: "armil://session/wi_99?event=approval&host=host_rev_3")!
        let parsedRev = DeepLinkRouter.parse(revokedURL)!
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedRev, savedHosts: allHosts, activeHostId: hostRevoked.id),
            .targetHostRevoked(hostRevoked, parsedRev)
        )

        // 6. Explicit empty/whitespace `host` query param MUST be rejected as `.unknownHost`, NEVER `.useActiveHost`!
        let emptyHostURL = URL(string: "armil://session/wi_42?event=approval&host=")!
        let parsedEmpty = DeepLinkRouter.parse(emptyHostURL)!
        XCTAssertTrue(parsedEmpty.hasExplicitHostParam)
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedEmpty, savedHosts: allHosts, activeHostId: hostHome.id),
            .unknownHost(coreHostId: "")
        )
        let whitespaceHostURL = URL(string: "armil://session/wi_42?host=%20%20")!
        let parsedWhitespace = DeepLinkRouter.parse(whitespaceHostURL)!
        XCTAssertTrue(parsedWhitespace.hasExplicitHostParam)
        XCTAssertEqual(
            DeepLinkHostResolutionPolicy.resolve(link: parsedWhitespace, savedHosts: allHosts, activeHostId: hostHome.id),
            .unknownHost(coreHostId: "")
        )
    }

    // MARK: - 8b. Security & Protocol Edge-Case Regressions (Review Findings)

    func testPercentEncodedPathPrefixNotDoubleEncodedAndAttachmentDownloadRejectsRedirects() async throws {
        let ep = try EndpointValidator.normalizeHostEndpoint("https://office.tail12.ts.net/my%20mac/")
        XCTAssertEqual(ep.pathPrefix, "/my%20mac")

        let lock = NSLock()
        var capturedURLs: [String] = []
        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                lock.withLock {
                    if let abs = req.url?.absoluteString {
                        capturedURLs.append(abs)
                    }
                }
                if req.url?.path.hasSuffix("/events") == true {
                    let resp = HTTPURLResponse(
                        url: req.url!,
                        statusCode: 200,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "text/event-stream"]
                    )!
                    let body = "id: 7\nevent: sync\ndata: {\"seq\":7,\"type\":\"sync\",\"payload\":{\"seq\":7}}\n\n"
                    return (resp, Data(body.utf8))
                }
                if req.url?.path.contains("/attachments/") == true {
                    let resp = HTTPURLResponse(
                        url: req.url!,
                        statusCode: 302,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Location": "https://evil.example.com/leak"]
                    )!
                    return (resp, Data())
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data(#"{"ok":true,"protocolVersion":1}"#.utf8))
            }
        }
        defer { MultiHostMockURLProtocol.lock.withLock { MultiHostMockURLProtocol.handler = nil } }

        let client = URLSessionAPIClient(session: makeMockURLSession())
        _ = try await client.checkHealth(endpoint: ep)

        let sse = SSEClient(session: makeMockURLSession())
        let sseTask = Task<Void, Never> {
            let stream = await sse.stream(endpoint: ep, token: "tok", path: "/api/v1/events", hostKey: "enc_host", trackLastEventId: true)
            for await msg in stream {
                if case .event = msg { break }
            }
        }
        await sseTask.value

        let urls = lock.withLock { capturedURLs }
        XCTAssertTrue(urls.contains("https://office.tail12.ts.net/my%20mac/api/v1/health"), "Expected single-encoded health URL, got \(urls)")
        XCTAssertTrue(urls.contains("https://office.tail12.ts.net/my%20mac/api/v1/events"), "Expected single-encoded SSE URL, got \(urls)")
        XCTAssertFalse(urls.contains(where: { $0.contains("%2520") }), "Path prefix MUST NOT be double-encoded: \(urls)")

        // Attachment download MUST refuse 3xx redirects!
        do {
            _ = try await client.downloadAttachment(endpoint: ep, token: "tok", attachmentId: "att_1")
            XCTFail("Expected downloadAttachment to reject 3xx redirect")
        } catch let error as ArmilAPIError {
            guard case .httpError(let status, _, let code) = error else {
                return XCTFail("Expected httpError(302, REDIRECT_NOT_ALLOWED), got \(error)")
            }
            XCTAssertEqual(status, 302)
            XCTAssertEqual(code, "REDIRECT_NOT_ALLOWED")
        }
    }

    func testSSESyncWithoutExplicitIdAdvancesCursorFromDataSeq() async throws {
        let ep = try EndpointValidator.normalizeHostEndpoint("https://mac.tail1234.ts.net")
        let hostKey = "host_sync_no_id"

        MultiHostMockURLProtocol.lock.withLock {
            MultiHostMockURLProtocol.handler = { req in
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                // Frame 1 sets id: 100; Frame 2 is `event: sync` with NO `id:` line, carrying seq 150 in JSON data.
                let body = "id: 100\nevent: session.updated\ndata: {\"seq\":100}\n\nevent: sync\ndata: {\"seq\":150,\"type\":\"sync\",\"createdAt\":\"2026-12-18T00:00:00Z\",\"payload\":{\"seq\":150}}\n\n"
                return (resp, Data(body.utf8))
            }
        }
        defer { MultiHostMockURLProtocol.lock.withLock { MultiHostMockURLProtocol.handler = nil } }

        let sse = SSEClient(session: makeMockURLSession())
        let receiveTask = Task<[SSEEvent], Never> {
            var events: [SSEEvent] = []
            let stream = await sse.stream(endpoint: ep, token: "tok", path: "/api/v1/events", hostKey: hostKey, trackLastEventId: true)
            for await msg in stream {
                if case .event(let ev) = msg {
                    events.append(ev)
                    if events.count >= 2 { break }
                }
            }
            return events
        }
        let received = await receiveTask.value
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received[1].event, "sync")
        XCTAssertFalse(received[1].hasExplicitId)
        let cursor = await sse.currentLastEventId(for: "/api/v1/events", hostKey: hostKey)
        XCTAssertEqual(cursor, "150", "event: sync without explicit frame id MUST advance watermark from data.seq")
    }

    func testRePairCrossEndpointRequiresConfirmAndRevisionGuardedRemoveAndTransientKeychainMigration() throws {
        // 1. Re-pair targeting host A at a DIFFERENT endpoint with same hostId MUST still require confirmation!
        let existingA = SavedHost(
            hostId: "host_shared_1",
            endpoint: "https://old-a.ts.net",
            hostName: "Mac A"
        )
        let rePairDecision = HostPairingReconciliationPolicy.evaluate(
            existingHosts: [existingA],
            normalizedEndpoint: "https://new-a.ts.net",
            incomingHostId: "host_shared_1",
            incomingHostName: "Mac A",
            rePairTargetHostId: existingA.id
        )
        XCTAssertEqual(
            rePairDecision,
            .confirmSameHostIdDifferentEndpoint(existingHost: existingA, newEndpoint: "https://new-a.ts.net")
        )

        // 2. Revision-guarded removeHost refuses to delete concurrently re-paired host
        let (defaults, suiteName) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let keychain = InMemoryKeychainStore()
        let registry = HostRegistryStore(defaults: defaults, storageKey: "hosts.rev.v1")
        let host = try registry.addHost(
            SavedHost(hostId: "host_r", endpoint: "https://r.ts.net", hostName: "R Mac"),
            credentials: StoredCredentials(endpointOrigin: "https://r.ts.net", token: "tok_v1", deviceId: "d1", deviceName: "iPhone"),
            keychain: keychain
        )
        // Simulate concurrent re-pair bumping revision to 2
        _ = try registry.updateHostCredentials(
            id: host.id,
            newEndpoint: "https://r.ts.net",
            hostId: "host_r",
            hostName: "R Mac",
            deviceId: "d2",
            actor: nil,
            capabilities: nil,
            credentials: StoredCredentials(endpointOrigin: "https://r.ts.net", token: "tok_v2", deviceId: "d2", deviceName: "iPhone"),
            keychain: keychain
        )
        // Stale unbind captured revision 1 -> MUST NOT remove host or delete tok_v2!
        let (removedStale, _) = registry.removeHost(id: host.id, expectedCredentialRevision: 1, keychain: keychain)
        XCTAssertNil(removedStale)
        XCTAssertNotNil(registry.host(by: host.id))
        XCTAssertEqual(try keychain.loadCredentials(account: host.keychainAccount)?.token, "tok_v2")

        // 3. Transient Keychain error during legacy migration MUST NOT permanently mark migration completed
        final class TransientFailingKeychain: KeychainStoreProtocol, @unchecked Sendable {
            var shouldFail = true
            let backing: InMemoryKeychainStore
            init(backing: InMemoryKeychainStore) { self.backing = backing }
            func loadCredentials() throws -> StoredCredentials? {
                try loadCredentials(account: KeychainStore.legacyPrimaryAccount)
            }
            func saveCredentials(_ credentials: StoredCredentials) throws {
                try saveCredentials(credentials, account: KeychainStore.legacyPrimaryAccount)
            }
            func clearCredentials() throws {
                try clearCredentials(account: KeychainStore.legacyPrimaryAccount)
            }
            func loadCredentials(account: String) throws -> StoredCredentials? {
                if shouldFail { throw KeychainError.unexpectedStatus(-25308) }
                return try backing.loadCredentials(account: account)
            }
            func saveCredentials(_ credentials: StoredCredentials, account: String) throws {
                try backing.saveCredentials(credentials, account: account)
            }
            func clearCredentials(account: String) throws {
                try backing.clearCredentials(account: account)
            }
        }
        let legacyCreds = StoredCredentials(endpointOrigin: "https://legacy.ts.net", token: "tok_leg", deviceId: "d_leg", deviceName: "iPhone", hostName: "Legacy")
        let flakyKeychain = TransientFailingKeychain(backing: InMemoryKeychainStore(initial: legacyCreds))
        let (migDefaults, migSuite) = makeEphemeralDefaults()
        defer { migDefaults.removePersistentDomain(forName: migSuite) }
        let migStore = HostRegistryStore(defaults: migDefaults, storageKey: "hosts.mig.v1")

        // First attempt while device is locked fails transiently -> does NOT mark migrated
        XCTAssertNil(migStore.migrateLegacyCredentialsIfNeeded(keychain: flakyKeychain))
        XCTAssertTrue(migStore.hosts.isEmpty)

        // Second attempt after unlock succeeds!
        flakyKeychain.shouldFail = false
        let migrated = migStore.migrateLegacyCredentialsIfNeeded(keychain: flakyKeychain)
        XCTAssertNotNil(migrated)
        XCTAssertEqual(migrated?.keychainAccount, KeychainStore.legacyPrimaryAccount)
        XCTAssertEqual(migrated?.endpoint, "https://legacy.ts.net")
    }

    func testDowngradedCoreSummary403FallsBackToHealthWithFreshCapabilities() async throws {
        let keychain = InMemoryKeychainStore()
        let api = MultiHostMockAPIClient()
        let host = SavedHost(
            hostId: "host_down",
            endpoint: "https://downgraded.ts.net",
            hostName: "Downgraded Mac",
            capabilitiesCache: HealthCapabilities(multiHost: true, remoteDesktopPairing: true)
        )
        try keychain.saveCredentials(
            StoredCredentials(endpointOrigin: host.endpoint, token: "tok_d", deviceId: "d1", deviceName: "iPhone"),
            account: host.keychainAccount
        )
        api.onHostSummary = { _, _, _ in
            throw ArmilAPIError.forbidden(message: "Desktop only", code: "DESKTOP_ONLY")
        }
        api.onCheckHealth = { _, _ in
            HealthCheckResult(
                response: HealthResponse(ok: true, protocolVersion: 1, hostId: nil, capabilities: nil),
                latencyMs: 18
            )
        }
        let coordinator = HostProbeCoordinator(api: api, keychain: keychain, timeoutSeconds: 2.0)
        let outcomes = await coordinator.probeAll(hosts: [host])
        let outcome = try XCTUnwrap(outcomes[host.id])
        XCTAssertEqual(outcome.state.reachability, .online)
        XCTAssertTrue(outcome.state.hasFreshCapabilities)
        XCTAssertNil(outcome.state.discoveredCapabilities, "Downgraded Core /health without capabilities must clear stale multiHost=true")
    }

    // MARK: - 9. AppState Multi-Host End-to-End Integration Tests (Xcode ArmilTests target)
    #if !canImport(ArmilCore) && canImport(SwiftUI)
    @MainActor
    func testAppStateHostSwitchingIsolatesStateAndDeepLinkAutoSwitches() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-appstate-mh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let (defaults, suiteName) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = InMemoryKeychainStore()
        let hostStore = HostRegistryStore(defaults: defaults, storageKey: "hosts.v1")
        let hostHome = try hostStore.addHost(
            SavedHost(hostId: "host_home", endpoint: "https://home.ts.net", hostName: "Home Mac", capabilitiesCache: HealthCapabilities(multiHost: true)),
            credentials: StoredCredentials(endpointOrigin: "https://home.ts.net", token: "tok_home", deviceId: "d1", deviceName: "iPhone", hostName: "Home Mac"),
            keychain: keychain,
            makeActive: true
        )
        let hostWork = try hostStore.addHost(
            SavedHost(hostId: "host_work", endpoint: "https://work.ts.net", hostName: "Work Mac", capabilitiesCache: HealthCapabilities(multiHost: true)),
            credentials: StoredCredentials(endpointOrigin: "https://work.ts.net", token: "tok_work", deviceId: "d2", deviceName: "iPhone", hostName: "Work Mac"),
            keychain: keychain,
            makeActive: false
        )

        let api = MultiHostMockAPIClient()
        api.onCheckHealth = { ep, _ in
            let hid = ep.origin == hostWork.endpoint ? "host_work" : "host_home"
            return HealthCheckResult(
                response: HealthResponse(ok: true, protocolVersion: 1, hostId: hid, capabilities: HealthCapabilities(multiHost: true)),
                latencyMs: 10
            )
        }
        api.onWhoAmI = { ep, _ in
            let isWork = ep.origin == hostWork.endpoint
            return WhoAmIResponse(
                actor: isWork ? "mobile:d2" : "mobile:d1",
                deviceId: isWork ? "d2" : "d1",
                deviceName: "iPhone",
                hostName: isWork ? "Work Mac" : "Home Mac",
                hostId: isWork ? "host_work" : "host_home"
            )
        }
        api.onFetchCockpit = { ep, _, _ in
            let isWork = ep.origin == hostWork.endpoint
            let wiId = isWork ? "wi_work_1" : "wi_home_1"
            return CockpitSnapshot(
                sessions: [
                    CockpitSession(
                        workItemId: wiId,
                        stageId: "st_\(wiId)",
                        callsign: isWork ? "WORK" : "HOME",
                        title: isWork ? "Work Session" : "Home Session",
                        projectId: "p1",
                        projectName: isWork ? "WorkRepo" : "HomeRepo",
                        status: .running
                    )
                ],
                latestEventSeq: isWork ? 200 : 100
            )
        }

        let state = AppState(
            api: api,
            keychain: keychain,
            hostStore: hostStore,
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true)),
            draftStore: ChatDraftStore(defaults: defaults, storageKey: "drafts.v1"),
            pendingAttachmentStore: PendingAttachmentDraftStore(baseDirectoryURL: dir.appendingPathComponent("atts", isDirectory: true))
        )
        defer { state.stopSSE() }

        await state.performColdLaunchHandshake()
        XCTAssertEqual(state.activeHostId, hostHome.id)
        XCTAssertEqual(state.snapshot.sessions.first?.workItemId, "wi_home_1")
        state.saveDraft("Unsent home note", for: "wi_home_1")

        // Unknown host deep link MUST warn and MUST NOT switch or open current host's session
        let genBeforeUnknown = state.hostSwitchGeneration
        state.handleDeepLink(URL(string: "armil://session/wi_unknown?event=approval&host=host_missing")!)
        XCTAssertEqual(state.hostSwitchGeneration, genBeforeUnknown)
        XCTAssertEqual(state.activeHostId, hostHome.id)
        XCTAssertNil(state.selectedChatWorkItemId)
        XCTAssertNotNil(state.transientStatusNotice)

        // Switch to Work Mac -> hostSwitchGeneration bumps, Home draft stays isolated, Work session loads
        await state.switchHost(to: hostWork.id)
        XCTAssertGreaterThan(state.hostSwitchGeneration, genBeforeUnknown)
        XCTAssertEqual(state.activeHostId, hostWork.id)
        XCTAssertEqual(state.snapshot.sessions.first?.workItemId, "wi_work_1")
        XCTAssertEqual(state.draftText(for: "wi_home_1"), "")

        // Deep link back to Home Mac session auto-switches and opens it
        state.handleDeepLink(URL(string: "armil://session/wi_home_1?event=interrupted&host=host_home")!)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(state.activeHostId, hostHome.id)
        XCTAssertEqual(state.selectedChatWorkItemId, "wi_home_1")
        XCTAssertEqual(state.draftText(for: "wi_home_1"), "Unsent home note")

        // Unbind active Home Mac -> forces runtime switch to Work Mac; late 401 from deleted Home Mac MUST NOT revoke Work Mac!
        let homeSwitchGen = state.hostSwitchGeneration
        let unbindResult = await state.unbindHost(id: hostHome.id, forceLocalOnFailure: true)
        XCTAssertEqual(unbindResult, .removed)
        XCTAssertEqual(state.activeHostId, hostWork.id)
        XCTAssertEqual(state.validatedEndpoint?.origin, hostWork.endpoint)
        XCTAssertEqual(state.credentials?.token, "tok_work")
        XCTAssertEqual(state.snapshot.sessions.first?.workItemId, "wi_work_1")

        // Late 401 from already-unbound Home Mac MUST be ignored and NEVER clear Work Mac's Keychain!
        state.handleScopedRevocation(
            hostId: hostHome.id,
            expectedCredentialRevision: hostHome.credentialRevision,
            message: "Late 401 from deleted host A"
        )
        XCTAssertEqual(state.activeHostId, hostWork.id)
        XCTAssertNil(state.activeHostRevokedMessage)
        XCTAssertEqual(try keychain.loadCredentials(account: hostWork.keychainAccount)?.token, "tok_work")

        // Stale attachment upload captured on Home Mac MUST be rejected after switching to Work Mac!
        let staleUpload = await state.uploadAttachment(
            fileName: "secret-home.png",
            data: Data([0x89, 0x50, 0x4E, 0x47]),
            mimeType: "image/png",
            expectedHostId: hostHome.id,
            expectedSwitchGeneration: homeSwitchGen
        )
        XCTAssertNil(staleUpload, "Upload captured on previous host MUST NOT be sent to newly active host")
    }
    #endif
}
