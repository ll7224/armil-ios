import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

private final class MockArmilAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    var healthResult: Result<HealthCheckResult, Error> = .success(
        HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 14)
    )
    var whoAmIResult: Result<WhoAmIResponse, Error> = .success(
        WhoAmIResponse(actor: "mobile:dev_1", deviceId: "dev_1", deviceName: "iPhone", hostName: "mac-studio")
    )
    var cockpitResult: Result<CockpitSnapshot, Error> = .success(CockpitSnapshot())
    var resetCount: Int = 0
    var lastCockpitLimit: Int?

    func resetConnections(cancelInFlight: Bool) {
        resetCount += 1
    }

    func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult {
        try healthResult.get()
    }
    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse {
        PairDeviceResponse(deviceId: "dev_1", deviceName: request.deviceName, actor: "mobile:dev_1", token: "aos_dev_test", protocolVersion: 1)
    }
    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse {
        try whoAmIResult.get()
    }
    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {}
    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot {
        lastCockpitLimit = limit
        return try cockpitResult.get()
    }
    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        fatalError("Unused in mock")
    }
    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        SessionHistoryResponse(turns: [], hasMore: false)
    }
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse {
        SlashCatalogResponse()
    }
    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession {
        fatalError("Unused in mock")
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
    func respondToApproval(endpoint: ValidatedEndpoint, token: String, stageId: String, requestId: String, attempt: Int, decision: String, message: String?, answers: [String: String]?) async throws {}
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
    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse {
        StageDiffsResponse()
    }
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt {
        WorktreeApplyReceipt(applied: true)
    }
    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: true, active: true, acPower: true)
    }
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: enabled, active: enabled, acPower: true)
    }
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings {
        PushRelaySettings()
    }
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings {
        PushRelaySettings(redacted: patch.redacted ?? true)
    }
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {}
}

final class StateMachineAndPolicyTests: XCTestCase {
    // MARK: - Cold Launch Handshake & 401 Wipe

    func testColdLaunchUnpairedRoutesToPairing() async {
        let keychain = InMemoryKeychainStore(initial: nil)
        let api = MockArmilAPIClient()
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)

        let outcome = await machine.run()
        XCTAssertEqual(outcome, .unpaired)
    }

    func testColdLaunchTwoStepHandshakeAuthenticates() async {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac-studio.tail1234.ts.net",
            token: "aos_dev_secret",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = MockArmilAPIClient()
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)

        let outcome = await machine.run()
        guard case .authenticated(_, let whoAmI, _, let latency, _, _) = outcome else {
            return XCTFail("Expected .authenticated, got \(outcome)")
        }
        XCTAssertEqual(whoAmI.hostName, "mac-studio")
        XCTAssertEqual(latency, 14)
    }

    func testColdLaunch401RevokedWipesKeychainImmediately() async throws {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac-studio.tail1234.ts.net",
            token: "aos_dev_revoked",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = MockArmilAPIClient()
        api.whoAmIResult = .failure(ArmilAPIError.deviceTokenRevoked(message: "Revoked on Mac"))

        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let outcome = await machine.run()

        guard case .revoked(let msg) = outcome else {
            return XCTFail("Expected .revoked, got \(outcome)")
        }
        XCTAssertEqual(msg, "Revoked on Mac")
        XCTAssertNil(try keychain.loadCredentials())
        XCTAssertEqual(keychain.clearCount, 1)
    }

    func testColdLaunchOfflinePreservesKeychainAndCachedSnapshot() async throws {
        let creds = StoredCredentials(
            endpointOrigin: "https://mac-studio.tail1234.ts.net",
            token: "aos_dev_ok",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = MockArmilAPIClient()
        api.healthResult = .failure(ArmilAPIError.networkUnavailable("Timed out"))

        let cached = CockpitSnapshot(projects: [ProjectSummary(id: "p1", name: "armil")])
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let outcome = await machine.run(cachedSnapshot: cached)

        guard case .offline(_, _, let returnedCache) = outcome else {
            return XCTFail("Expected .offline, got \(outcome)")
        }
        XCTAssertEqual(returnedCache, cached)
        XCTAssertNotNil(try keychain.loadCredentials())
    }

    // MARK: - canAccept Guard

    func testCanAcceptStrictGating() {
        let ready = makeSession(status: .readyReview)
        XCTAssertEqual(SessionPolicy.canAccept(session: ready), .allowed)

        let running = makeSession(status: .running)
        XCTAssertFalse(SessionPolicy.canAccept(session: running).isAllowed)

        let interrupted = makeSession(status: .interrupted)
        XCTAssertFalse(SessionPolicy.canAccept(session: interrupted).isAllowed)

        let withApproval = makeSession(
            status: .readyReview,
            pendingApproval: PendingApproval(requestId: "a1", toolName: "bash", command: "rm -rf")
        )
        XCTAssertFalse(SessionPolicy.canAccept(session: withApproval).isAllowed)

        let withQuestion = makeSession(
            status: .readyReview,
            pendingQuestion: PendingQuestion(requestId: "q1", questions: [StructuredQuestionItem(id: "1", prompt: "Pick one")])
        )
        XCTAssertFalse(SessionPolicy.canAccept(session: withQuestion).isAllowed)

        let withGoal = makeSession(
            status: .readyReview,
            goal: GoalState(active: true, objective: "Finish refactor")
        )
        XCTAssertFalse(SessionPolicy.canAccept(session: withGoal).isAllowed)

        let serverDisallowed = makeSession(
            status: .readyReview,
            serverCanAccept: false
        )
        XCTAssertFalse(SessionPolicy.canAccept(session: serverDisallowed).isAllowed)

        let serverAllowed = makeSession(
            status: .readyReview,
            serverCanAccept: true
        )
        XCTAssertEqual(SessionPolicy.canAccept(session: serverAllowed), .allowed)

        // Child delegation pending approval blocks accept and surfaces in Queue even when parent is running
        let childApproval = DelegationPendingApproval(
            approvalId: "ap_child_1",
            childStageId: "st_child_1",
            attempt: 2,
            delegationId: "del_1",
            delegationTitle: "双引擎复核",
            agentId: "local-codex",
            toolName: "Bash",
            command: "swift test"
        )
        let runningWithChildApproval = makeSession(
            id: "s_child_appr",
            status: .running,
            collaboration: SessionCollaborationState(
                enabled: true,
                strategy: .dualReview,
                pendingApprovals: [childApproval]
            )
        )
        XCTAssertEqual(SessionPolicy.focusCardKind(for: runningWithChildApproval), .delegationApproval(childApproval))
        XCTAssertEqual(SessionPolicy.filterKind(for: runningWithChildApproval), .approval)

        let reviewWithChildApproval = makeSession(
            id: "s_rev_child",
            status: .readyReview,
            collaboration: SessionCollaborationState(
                enabled: true,
                pendingApprovals: [childApproval]
            )
        )
        XCTAssertFalse(SessionPolicy.canAccept(session: reviewWithChildApproval).isAllowed)
    }

    // MARK: - requestSwitch Gating

    func testRequestSwitchGating() {
        let idle = makeSession(status: .readyReview, agentId: "local-claude")
        XCTAssertEqual(SessionPolicy.canRequestSwitch(session: idle, targetAgentId: "local-codex"), .allowed(willQueue: false))
        XCTAssertFalse(SessionPolicy.canRequestSwitch(session: idle, targetAgentId: "local-claude").isAllowed)

        let running = makeSession(status: .running, agentId: "local-claude")
        XCTAssertEqual(SessionPolicy.canRequestSwitch(session: running, targetAgentId: "local-codex"), .allowed(willQueue: true))

        let queued = makeSession(
            status: .running,
            queuedHandoff: QueuedHandoff(requestId: "r1", targetAgentId: "local-codex")
        )
        XCTAssertFalse(SessionPolicy.canRequestSwitch(session: queued, targetAgentId: "local-agy").isAllowed)

        let accepted = makeSession(status: .accepted)
        XCTAssertFalse(SessionPolicy.canRequestSwitch(session: accepted, targetAgentId: "local-codex").isAllowed)

        let activeGoal = makeSession(status: .running, goal: GoalState(active: true, objective: "Ship"))
        XCTAssertFalse(SessionPolicy.canRequestSwitch(session: activeGoal, targetAgentId: "local-codex").isAllowed)

        // Hibernated session allows direct switch without waking first
        let hibernated = makeSession(status: .idle, agentId: "local-claude", isHibernated: true)
        XCTAssertEqual(SessionPolicy.canRequestSwitch(session: hibernated, targetAgentId: "local-codex"), .allowed(willQueue: false))

        // Dynamic projectIds agent filtering
        let agents = [
            AgentDescriptor(id: "local-claude", name: "Claude", projectIds: ["proj_1"]),
            AgentDescriptor(id: "local-codex", name: "Codex", projectIds: ["proj_2"]),
            AgentDescriptor(id: "custom-agy", name: "Custom AGY", projectIds: nil)
        ]
        let eligible = SessionPolicy.eligibleAgents(from: agents, forProjectId: "proj_1")
        XCTAssertEqual(eligible.map(\.id), ["local-claude", "custom-agy"])
    }

    // MARK: - adaptEffortForModel

    func testAdaptEffortForModel() {
        let modelWithThree = ModelDescriptor(id: "m1", label: "M1", supportedEfforts: ["low", "medium", "high"], defaultEffort: "medium")
        XCTAssertEqual(SessionPolicy.adaptEffortForModel(currentEffort: "high", targetModel: modelWithThree), "high")
        XCTAssertEqual(SessionPolicy.adaptEffortForModel(currentEffort: "xhigh", targetModel: modelWithThree), "high")
        XCTAssertEqual(SessionPolicy.adaptEffortForModel(currentEffort: "minimal", targetModel: modelWithThree), "low")
        XCTAssertEqual(SessionPolicy.adaptEffortForModel(currentEffort: nil, targetModel: modelWithThree), "medium")

        let modelWithoutEffort = ModelDescriptor(id: "m2", label: "M2", supportedEfforts: [])
        XCTAssertNil(SessionPolicy.adaptEffortForModel(currentEffort: "high", targetModel: modelWithoutEffort))
    }

    // MARK: - Worktree, Agy Goal Clear & Workspace Lock

    func testWorktreeAndGoalPolicies() {
        let localSession = makeSession(status: .readyReview, workspaceMode: .local)
        XCTAssertEqual(SessionPolicy.worktreeApplyGate(session: localSession), .hidden)

        let runningWorktree = makeSession(status: .running, workspaceMode: .worktree)
        guard case .blocked = SessionPolicy.worktreeApplyGate(session: runningWorktree) else {
            return XCTFail("Expected .blocked for running worktree")
        }

        let readyWorktree = makeSession(status: .readyReview, workspaceMode: .worktree)
        XCTAssertEqual(SessionPolicy.worktreeApplyGate(session: readyWorktree), .allowed)

        let appliedWorktree = makeSession(status: .readyReview, workspaceMode: .worktree, worktreeApplied: true)
        XCTAssertEqual(SessionPolicy.worktreeApplyGate(session: appliedWorktree), .alreadyApplied)

        let runningAgyGoal = makeSession(status: .running, agentId: "local-agy", goal: GoalState(active: true, objective: "Build"))
        XCTAssertTrue(SessionPolicy.requiresInterruptConfirmToClearGoal(session: runningAgyGoal))

        let runningClaudeGoal = makeSession(status: .running, agentId: "local-claude", goal: GoalState(active: true, objective: "Build"))
        XCTAssertFalse(SessionPolicy.requiresInterruptConfirmToClearGoal(session: runningClaudeGoal))

        let nonGit = ProjectSummary(id: "p2", name: "scratch", isGitRepo: false)
        XCTAssertEqual(SessionPolicy.effectiveWorkspaceMode(requested: .worktree, project: nonGit), .local)
    }

    // MARK: - ConfirmRail Thresholds

    func testConfirmRailThresholds() {
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.50), .none)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.83), .none)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.84), .approveOrAccept)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 1.00), .approveOrAccept)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.17), .none)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.16), .denyOrFollowUp)
        XCTAssertEqual(ConfirmRailLogic.evaluateRelease(normalizedPosition: 0.00), .denyOrFollowUp)
    }

    // MARK: - Deep Link & 7-Day Free Signing Policy

    func testDeepLinkParsing() {
        let approvalURL = URL(string: "armil://session/wi_99?event=approval")!
        let parsed = DeepLinkRouter.parse(approvalURL)
        XCTAssertEqual(parsed, ArmilDeepLink(workItemId: "wi_99", event: .approval))
        XCTAssertEqual(parsed?.prefersQueueLanding, true)

        let goalURL = URL(string: "armil://session/wi_42?event=goal_attention")!
        let parsedGoal = DeepLinkRouter.parse(goalURL)
        XCTAssertEqual(parsedGoal, ArmilDeepLink(workItemId: "wi_42", event: .goalAttention))
        XCTAssertEqual(parsedGoal?.prefersQueueLanding, false)

        XCTAssertNil(DeepLinkRouter.parse(URL(string: "https://example.com/session/wi_1")!))
    }

    func testFreeSigningExpiryBannerPolicy() {
        let now = ISO8601DateFormatter().date(from: "2026-12-08T00:00:00Z")!

        // Built 6 days ago -> 1 day left -> show banner on free tier
        let oneDayLeft = SigningExpiryPolicy.evaluate(
            buildTimestampISO8601: "2026-12-02T00:00:00Z",
            signingTier: "free",
            now: now
        )
        XCTAssertTrue(oneDayLeft.shouldShowBanner)
        XCTAssertEqual(oneDayLeft.daysRemaining, 1)

        // Built 2 days ago -> 5 days left -> hide banner
        let fiveDaysLeft = SigningExpiryPolicy.evaluate(
            buildTimestampISO8601: "2026-12-06T00:00:00Z",
            signingTier: "free",
            now: now
        )
        XCTAssertFalse(fiveDaysLeft.shouldShowBanner)
        XCTAssertEqual(fiveDaysLeft.daysRemaining, 5)

        // Paid / TestFlight tier -> always hidden
        let paid = SigningExpiryPolicy.evaluate(
            buildTimestampISO8601: "2026-12-01T00:00:00Z",
            signingTier: "paid",
            now: now
        )
        XCTAssertFalse(paid.shouldShowBanner)
        XCTAssertFalse(paid.isFreeTier)
    }

    // MARK: - Mac-Aligned Queue vs Active Sidebar vs Archive Partitioning

    func testMacAlignedQueueActiveAndArchivePartitioning() {
        let approval = makeSession(
            id: "s_approval",
            status: .waitingApproval,
            pendingApproval: PendingApproval(requestId: "r1", toolName: "Bash", command: "git push")
        )
        let waitingQuestionNoPayload = makeSession(id: "s_wq", status: .waitingQuestion)
        let review = makeSession(id: "s_review", status: .readyReview)
        let running = makeSession(id: "s_running", status: .running)
        let interrupted = makeSession(id: "s_interrupted", status: .interrupted)
        let accepted = makeSession(id: "s_accepted", status: .accepted)
        let orphanIdle = CockpitSession(
            workItemId: "s_orphan",
            stageId: "st_orphan",
            callsign: "ORPH",
            title: "Untitled Session",
            projectId: "",
            projectName: "",
            status: .idle
        )

        let all = [orphanIdle, accepted, interrupted, running, review, waitingQuestionNoPayload, approval]

        // Queue (待办) = strictly Mac 🔵 blue dots: approval -> question/waitingReply -> review
        let queue = SessionPolicy.actionableQueue(from: all)
        XCTAssertEqual(queue.map(\.workItemId), ["s_approval", "s_wq", "s_review"])
        XCTAssertEqual(SessionPolicy.focusCardKind(for: waitingQuestionNoPayload), .waitingReply)
        XCTAssertNil(SessionPolicy.focusCardKind(for: running))
        XCTAssertNil(SessionPolicy.focusCardKind(for: interrupted))
        XCTAssertNil(SessionPolicy.focusCardKind(for: accepted))

        // Active Unarchived Sidebar = 🔵 + 🟢 (excludes accepted, interrupted, orphan)
        let active = SessionPolicy.activeUnarchivedSessions(from: all)
        XCTAssertEqual(Set(active.map(\.workItemId)), Set(["s_approval", "s_wq", "s_review", "s_running"]))

        // Dedicated Archive Module = accepted + historical interrupted (excludes active & orphan)
        let archived = SessionPolicy.archivedSessions(from: all)
        XCTAssertEqual(Set(archived.map(\.workItemId)), Set(["s_accepted", "s_interrupted"]))
    }

    // MARK: - Bilingual Language Store (`zh-Hans` / `en`)

    func testBilingualLanguageSwitchingUpdatesDomainLabels() {
        let original = ArmilLanguageStore.current
        defer { ArmilLanguageStore.current = original }

        ArmilLanguageStore.current = .zhHans
        XCTAssertEqual(QueueFilterKind.review.label, "待验收")
        XCTAssertEqual(PermissionMode.auto.displayTitle, "自动")
        XCTAssertEqual(CollaborationStrategy.dualReview.displayTitle, "双引擎复核")

        ArmilLanguageStore.current = .en
        XCTAssertEqual(QueueFilterKind.review.label, "Review")
        XCTAssertEqual(PermissionMode.auto.displayTitle, "Auto")
        XCTAssertEqual(CollaborationStrategy.dualReview.displayTitle, "Dual Review")
    }

    // MARK: - Chat Drafts, Diff Quotes & Quick Replies

    func testChatDraftStorePersistenceAndQuoteFormatting() {
        let suiteName = "dev.armil.tests.drafts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ChatDraftStore(defaults: defaults, storageKey: "drafts")
        XCTAssertFalse(store.hasDraft(for: "wi_1"))

        store.saveDraft("请检查一下并发锁", for: "wi_1")
        XCTAssertTrue(store.hasDraft(for: "wi_1"))
        XCTAssertEqual(store.draft(for: "wi_1"), "请检查一下并发锁")
        XCTAssertEqual(store.allDraftWorkItemIds(), ["wi_1"])

        let diffQuote = ChatDraftStore.formatDiffQuote(
            filePath: "Armil/App/AppState.swift",
            lineNumber: 42,
            snippet: "  let token = credentials?.token  ",
            language: .zhHans
        )
        XCTAssertTrue(diffQuote.contains("Armil/App/AppState.swift:42"))
        XCTAssertTrue(diffQuote.contains("let token = credentials?.token"))

        let merged = ChatDraftStore.mergedDraft(existing: "请检查一下并发锁", prefill: diffQuote)
        XCTAssertTrue(merged.hasPrefix("请检查一下并发锁\n\n"))
        XCTAssertTrue(merged.contains("Armil/App/AppState.swift:42"))
        XCTAssertEqual(ChatDraftStore.mergedDraft(existing: merged, prefill: diffQuote), merged)

        let msgQuote = ChatDraftStore.formatMessageQuote(text: "**结论**：已完成迁移。")
        XCTAssertEqual(msgQuote, "> 结论：已完成迁移。\n\n")

        store.clearDraft(for: "wi_1")
        XCTAssertFalse(store.hasDraft(for: "wi_1"))
        XCTAssertEqual(store.draft(for: "wi_1"), "")
    }

    func testQuickReplyStoreBuiltInsAndCustomCRUD() {
        let suiteName = "dev.armil.tests.quickreplies.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = QuickReplyStore(defaults: defaults, storageKey: "quickReplies")
        let zhDefaults = store.allItems(language: .zhHans)
        let enDefaults = store.allItems(language: .en)
        XCTAssertEqual(zhDefaults.count, 5)
        XCTAssertEqual(enDefaults.count, 5)
        XCTAssertNotEqual(zhDefaults[0].title, enDefaults[0].title)

        let added = store.addCustom(title: "只看单测", prompt: "只运行单元测试并贴出结果。")
        XCTAssertNotNil(added)
        XCTAssertEqual(store.customItems().count, 1)
        XCTAssertEqual(store.allItems(language: .zhHans).first?.title, "只看单测")

        if let id = added?.id {
            store.removeCustom(id: id)
        }
        XCTAssertTrue(store.customItems().isEmpty)
    }

    func testSessionTurnMergerPreservesRicherCachedTurnsWhileUpdatingLiveMetadata() {
        let cachedTurns = [
            SessionTurn(round: 1, summary: "R1", events: [
                TurnEventItem(id: "u1", kind: "user", text: "第一步"),
                TurnEventItem(id: "t1", kind: "tool", text: "ls"),
                TurnEventItem(id: "a1", kind: "assistant", text: "详细分析结果很长很完整"),
            ]),
            SessionTurn(round: 2, summary: "R2", events: [
                TurnEventItem(id: "u2", kind: "user", text: "第二步"),
                TurnEventItem(id: "a2", kind: "assistant", text: "已完成修改"),
            ]),
        ]
        let cached = CockpitSession(
            workItemId: "wi_merge",
            stageId: "st_merge",
            callsign: "MRG1",
            title: "Merge Test",
            projectId: "proj_1",
            projectName: "armil",
            status: .running,
            turns: cachedTurns,
            hasMoreHistory: false
        )

        // Case 1: Summary snapshot omits turns completely but advances status to readyReview
        let emptyTurnsSummary = CockpitSession(
            workItemId: "wi_merge",
            stageId: "st_merge",
            callsign: "MRG1",
            title: "Merge Test",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: [],
            hasMoreHistory: true
        )
        let merged1 = SessionTurnMerger.mergeSummary(emptyTurnsSummary, preservingRicher: cached)
        XCTAssertEqual(merged1.status, .readyReview)
        XCTAssertEqual(merged1.turns.map(\.round), [1, 2])

        // Case 2: Summary carries round 2 (shorter) + brand new round 3
        let newerSummary = CockpitSession(
            workItemId: "wi_merge",
            stageId: "st_merge",
            callsign: "MRG1",
            title: "Merge Test",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: [
                SessionTurn(round: 2, summary: "R2", events: [
                    TurnEventItem(id: "a2", kind: "assistant", text: "简短")
                ]),
                SessionTurn(round: 3, summary: "R3", events: [
                    TurnEventItem(id: "u3", kind: "user", text: "第三步"),
                    TurnEventItem(id: "a3", kind: "assistant", text: "验证通过"),
                ]),
            ],
            hasMoreHistory: true
        )
        let merged2 = SessionTurnMerger.mergeSummary(newerSummary, preservingRicher: cached)
        XCTAssertEqual(merged2.turns.map(\.round), [1, 2, 3])
        XCTAssertEqual(merged2.turns[1].events.count, 2) // Preserved richer cached round 2
        XCTAssertEqual(merged2.turns[2].events.last?.text, "验证通过")
        XCTAssertFalse(merged2.hasMoreHistory) // Preserved cached earliest round's hasMoreHistory=false
    }

    func testSessionDetailCacheMemoryDiskAndClear() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("armil-session-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = SessionDetailCache(directoryURL: tempDir, maxMemoryEntries: 4)
        let session = CockpitSession(
            workItemId: "wi_cache_1",
            stageId: "st_cache_1",
            callsign: "CSH1",
            title: "Cached Session",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: [SessionTurn(round: 1, summary: "R1", events: [TurnEventItem(kind: "assistant", text: "Hello")])]
        )
        cache.save(session)
        XCTAssertEqual(cache.memorySession(for: "wi_cache_1")?.turns.count, 1)

        cache.clearAll()
        XCTAssertNil(cache.memorySession(for: "wi_cache_1"))
        XCTAssertNil(cache.load(for: "wi_cache_1"))
    }

    func testModelCatalogFormatterParsesRealMacCoreLabelsGroupsAndQuickPicks() {
        let models = [
            ModelDescriptor(
                id: "",
                label: "跟随 CLI 默认（当前 sonnet[1m]）"
            ),
            ModelDescriptor(
                id: "auto/gpt-6.1-sol",
                label: "GPT-6.1 Sol · routing group (auto/gpt-6.1-sol)"
            ),
            ModelDescriptor(
                id: "https-cheesecat-duckdns-org/gemini-3.5-flash-lite[1m]",
                label: "Gemini 3.5 Flash Lite · https://cheesecat.yanfuti.com/ (https-cheesecat-duckdns-org/gemini-3.5-flash-lite[1m])"
            ),
            ModelDescriptor(
                id: "codex-2/gpt-6.2-astra",
                label: "GPT-6.2 Astra · codex 2 (codex-2/gpt-6.2-astra)"
            ),
            ModelDescriptor(
                id: "vm2api/claude-fable-5-2",
                label: "Claude Fable 5.2 · vm2api (vm2api/claude-fable-5-2)"
            ),
        ]

        let parsedDefault = ModelCatalogFormatter.parse(models[0])
        XCTAssertTrue(parsedDefault.isDefault)
        XCTAssertEqual(parsedDefault.displayName, "跟随 CLI 默认")
        XCTAssertEqual(parsedDefault.defaultDetail, "sonnet")
        XCTAssertEqual(parsedDefault.contextBadge, "1M")

        let parsedSol = ModelCatalogFormatter.parse(models[1])
        XCTAssertFalse(parsedSol.isDefault)
        XCTAssertEqual(parsedSol.displayName, "GPT-6.1 Sol")
        XCTAssertEqual(parsedSol.providerLabel, "routing group")
        XCTAssertNil(parsedSol.contextBadge)

        let parsedGemini = ModelCatalogFormatter.parse(models[2])
        XCTAssertEqual(parsedGemini.displayName, "Gemini 3.5 Flash Lite")
        XCTAssertEqual(parsedGemini.providerLabel, "cheesecat.yanfuti.com")
        XCTAssertEqual(parsedGemini.contextBadge, "1M")

        let groups = ModelCatalogFormatter.grouped(models, language: .zhHans)
        XCTAssertEqual(groups.map(\.title), ["默认", "routing group", "cheesecat.yanfuti.com", "codex 2", "vm2api"])

        let quick = ModelCatalogFormatter.quickPickItems(
            from: models,
            selectedModelId: "codex-2/gpt-6.2-astra",
            pinnedIds: ["vm2api/claude-fable-5-2"],
            recentIds: ["auto/gpt-6.1-sol"],
            limit: 4
        )
        XCTAssertEqual(
            quick.map(\.id),
            ["", "codex-2/gpt-6.2-astra", "vm2api/claude-fable-5-2", "auto/gpt-6.1-sol"]
        )

        XCTAssertEqual(
            ModelCatalogFormatter.compactDisplayName(
                modelId: "https-cheesecat-duckdns-org/gemini-3.5-flash-lite[1m]",
                agentModels: models
            ),
            "Gemini 3.5 Flash Lite"
        )
    }

    func testModelPreferenceStoreRecentAndPinnedPersistence() {
        let suiteName = "dev.armil.tests.modelprefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ModelPreferenceStore(defaults: defaults, maxRecentPerAgent: 3)
        store.recordRecent(modelId: "m1", for: "local-claude")
        store.recordRecent(modelId: "m2", for: "local-claude")
        store.recordRecent(modelId: "m1", for: "local-claude")
        XCTAssertEqual(store.recentModelIds(for: "local-claude"), ["m1", "m2"])

        XCTAssertTrue(store.togglePinned(modelId: "m2", for: "local-claude"))
        XCTAssertEqual(store.pinnedModelIds(for: "local-claude"), ["m2"])
        XCTAssertFalse(store.togglePinned(modelId: "m2", for: "local-claude"))
        XCTAssertTrue(store.pinnedModelIds(for: "local-claude").isEmpty)
    }

    func testTurnTimelineBuilderGroupsInterleavedActionsAndFormatsSteps() {
        let events: [TurnEventItem] = [
            TurnEventItem(id: "u1", kind: "user", text: "修复加载问题"),
            TurnEventItem(id: "t1", kind: "tool", text: "/Users/Apple/work/Armil/LiveChatView.swift", toolName: "read_file"),
            TurnEventItem(id: "t2", kind: "tool", text: "Run unit tests", toolName: "run_command", detail: "swift test"),
            TurnEventItem(id: "c1", kind: "commentary", text: "我将按排障流程先构造最小复现测试。"),
            TurnEventItem(id: "t3", kind: "tool", text: "Update checklist", toolName: "update_steps"),
            TurnEventItem(id: "t4", kind: "tool", text: "/Users/Apple/work/Armil/LiveChatRenderReproTests.swift", toolName: "edit_file"),
            TurnEventItem(id: "c2", kind: "commentary", text: "已编写复现测试，正在执行。"),
            TurnEventItem(id: "t5", kind: "tool", text: "xcodebuild test", toolName: "Bash"),
            TurnEventItem(id: "a1", kind: "assistant", text: "根因已定位并修复完成。")
        ]

        let segments = TurnTimelineBuilder.buildSegments(from: events)
        XCTAssertEqual(segments.count, 7)

        guard case .user(let u) = segments[0] else { return XCTFail("Expected user first") }
        XCTAssertEqual(u.id, "u1")

        guard case .actionGroup(let g1) = segments[1] else { return XCTFail("Expected first action group") }
        XCTAssertEqual(g1.events.count, 2)
        XCTAssertEqual(g1.leadIconName, "terminal")
        XCTAssertEqual(g1.summaryTitle(language: .zhHans), "读取了文件、运行了命令")
        XCTAssertEqual(g1.summaryTitle(language: .en), "Read files, ran commands")

        guard case .commentary(let c1) = segments[2] else { return XCTFail("Expected first commentary") }
        XCTAssertEqual(c1.id, "c1")

        guard case .actionGroup(let g2) = segments[3] else { return XCTFail("Expected second action group") }
        XCTAssertEqual(g2.events.count, 2)
        XCTAssertEqual(g2.leadIconName, "pencil")
        XCTAssertEqual(g2.summaryTitle(language: .zhHans), "调用了工具、编辑了文件")
        XCTAssertEqual(g2.summaryTitle(language: .en), "Used tools, edited files")

        guard case .commentary(let c2) = segments[4] else { return XCTFail("Expected second commentary") }
        XCTAssertEqual(c2.id, "c2")

        guard case .actionGroup(let g3) = segments[5] else { return XCTFail("Expected third action group") }
        XCTAssertEqual(g3.events.count, 1)
        XCTAssertEqual(g3.summaryTitle(language: .zhHans), "运行了命令")

        guard case .assistant(let a1) = segments[6] else { return XCTFail("Expected final assistant") }
        XCTAssertEqual(a1.id, "a1")

        // Step formatting shortens host absolute paths & classifies special tools accurately
        let readStep = TurnTimelineBuilder.formattedStep(for: events[1], language: .zhHans)
        XCTAssertEqual(readStep.icon, "doc.text")
        XCTAssertEqual(readStep.title, "读取 · LiveChatView.swift")
        XCTAssertNil(readStep.detail)

        let cmdStep = TurnTimelineBuilder.formattedStep(for: events[2], language: .en)
        XCTAssertEqual(cmdStep.icon, "terminal")
        XCTAssertEqual(cmdStep.title, "Run · Run unit tests")
        XCTAssertEqual(cmdStep.detail, "swift test")

        XCTAssertEqual(TurnActionCategory.classify(event: TurnEventItem(kind: "tool", text: "todo", toolName: "TodoWrite")), .tool)
        XCTAssertEqual(TurnActionCategory.classify(event: TurnEventItem(kind: "tool", text: "y\n", toolName: "write_stdin")), .command)

        let thinkingStep = TurnTimelineBuilder.formattedStep(
            for: TurnEventItem(kind: "thinking", text: "Evaluating scroll state"),
            language: .zhHans
        )
        XCTAssertEqual(thinkingStep.icon, "sparkles")
        XCTAssertEqual(thinkingStep.title, "思考过程")
        XCTAssertEqual(thinkingStep.detail, "Evaluating scroll state")

        // SessionTurnMerger prefers richer narrative turns when total event count is equal
        let legacyTurn = SessionTurn(round: 1, summary: "R1", events: [
            TurnEventItem(id: "e1", kind: "tool", text: "abc", toolName: "Bash"),
            TurnEventItem(id: "e2", kind: "tool", text: "def", toolName: "Bash")
        ])
        let decodedTurn = SessionTurn(round: 1, summary: "R1", events: [
            TurnEventItem(id: "e1", kind: "tool", text: "abc", toolName: "Bash"),
            TurnEventItem(id: "e2", kind: "commentary", text: "def")
        ])
        let oldSession = makeSession(id: "wi_m", status: .idle).updating(turns: [legacyTurn])
        let newSession = makeSession(id: "wi_m", status: .idle).updating(turns: [decodedTurn])
        let merged = SessionTurnMerger.mergeSummary(newSession, preservingRicher: oldSession)
        XCTAssertEqual(merged.turns.first?.events.map(\.kind), ["tool", "commentary"])
    }

    func testCellularNetworkTransitionErrorFormattingColdLaunchFallbackAndDiagnostics() async throws {
        // 1. NetworkPathSnapshot labels, VPN detection & transition policy
        let unknown = NetworkPathSnapshot()
        let wifi = NetworkPathSnapshot(status: .satisfied, primaryInterface: .wifi, usesVPN: true, interfaceNames: ["en0", "utun4"])
        let cellular = NetworkPathSnapshot(status: .satisfied, primaryInterface: .cellular, usesVPN: true, isExpensive: true, isConstrained: true, interfaceNames: ["pdp_ip0", "utun4"])
        let offline = NetworkPathSnapshot(status: .unsatisfied, primaryInterface: .none)

        XCTAssertTrue(NetworkPathSnapshot.detectVPN(interfaceNames: ["pdp_ip0", "utun5"], hasOtherInterface: false))
        XCTAssertFalse(NetworkPathSnapshot.detectVPN(interfaceNames: ["en0"], hasOtherInterface: false))
        XCTAssertEqual(cellular.summaryLabel(language: .zhHans), "蜂窝网络 · VPN · 低数据模式")
        XCTAssertEqual(cellular.summaryLabel(language: .en), "Cellular · VPN · Low Data")
        XCTAssertEqual(offline.summaryLabel(language: .zhHans), "无可用网络")

        XCTAssertFalse(NetworkTransitionPolicy.shouldResetConnections(from: unknown, to: wifi))
        XCTAssertFalse(NetworkTransitionPolicy.shouldResetConnections(from: wifi, to: wifi))
        XCTAssertFalse(NetworkTransitionPolicy.shouldResetConnections(from: wifi, to: offline))
        XCTAssertTrue(NetworkTransitionPolicy.shouldResetConnections(from: wifi, to: cellular))
        XCTAssertTrue(NetworkTransitionPolicy.shouldResetConnections(from: offline, to: cellular))

        // 2. NetworkErrorFormatter includes endpoint path + URLError numeric code
        let timedOut = URLError(.timedOut)
        let formatted = NetworkErrorFormatter.format(error: timedOut, path: "/api/v1/cockpit")
        XCTAssertTrue(formatted.contains("/api/v1/cockpit"))
        XCTAssertTrue(formatted.contains("-1001"))
        XCTAssertTrue(NetworkErrorFormatter.isTransientRetryableTransportError(timedOut))
        XCTAssertFalse(NetworkErrorFormatter.isTransientRetryableTransportError(URLError(.cancelled)))

        // 3. URLSessionAPIClient & SSEClient default configs keep cellular explicitly enabled
        let apiConfig = URLSessionAPIClient.makeDefaultConfiguration()
        XCTAssertTrue(apiConfig.allowsCellularAccess)
        XCTAssertTrue(apiConfig.allowsExpensiveNetworkAccess)
        XCTAssertTrue(apiConfig.allowsConstrainedNetworkAccess)
        XCTAssertGreaterThanOrEqual(apiConfig.timeoutIntervalForRequest, 25)
        XCTAssertGreaterThanOrEqual(apiConfig.timeoutIntervalForResource, 60)

        let sseConfig = SSEClient.makeDefaultConfiguration()
        XCTAssertTrue(sseConfig.allowsCellularAccess)
        XCTAssertLessThanOrEqual(sseConfig.timeoutIntervalForRequest, 90)

        // 4. ColdLaunch uses limit=1 and falls back to cached snapshot when health+whoami pass but cockpit times out
        let creds = StoredCredentials(
            endpointOrigin: "https://mac-studio.tail1234.ts.net",
            token: "aos_dev_ok",
            deviceId: "dev_1",
            deviceName: "iPhone"
        )
        let keychain = InMemoryKeychainStore(initial: creds)
        let api = MockArmilAPIClient()
        api.cockpitResult = .failure(ArmilAPIError.networkUnavailable("[/api/v1/cockpit] 请求超时 (-1001)"))
        let cached = CockpitSnapshot(projects: [ProjectSummary(id: "p1", name: "armil")])

        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let fallbackOutcome = await machine.run(cachedSnapshot: cached)
        guard case .authenticated(_, let whoAmI, let snap, _, _, _) = fallbackOutcome else {
            return XCTFail("Expected cached-fallback .authenticated when health & whoami pass, got \(fallbackOutcome)")
        }
        XCTAssertEqual(api.lastCockpitLimit, 1)
        XCTAssertEqual(whoAmI.hostName, "mac-studio")
        XCTAssertEqual(snap, cached)

        // Without cache, returns .offline with the exact failing step reason
        let noCacheOutcome = await machine.run(cachedSnapshot: nil)
        guard case .offline(_, let reason, _) = noCacheOutcome else {
            return XCTFail("Expected .offline when no cache exists, got \(noCacheOutcome)")
        }
        XCTAssertTrue(reason.contains("/api/v1/cockpit"))

        // 5. ConnectionDiagnosticsRunner resets connections and probes all 3 steps independently
        let endpoint = try EndpointValidator.validate("https://mac-studio.tail1234.ts.net")
        let report = await ConnectionDiagnosticsRunner.run(
            api: api,
            endpoint: endpoint,
            token: "aos_dev_ok",
            networkPath: cellular
        )
        XCTAssertEqual(api.resetCount, 1)
        XCTAssertEqual(report.steps.count, 3)
        XCTAssertTrue(report.steps[0].succeeded)
        XCTAssertTrue(report.steps[1].succeeded)
        XCTAssertFalse(report.steps[2].succeeded)
        XCTAssertFalse(report.allPassed)
        XCTAssertTrue(report.steps[2].detail.contains("/api/v1/cockpit"))
    }

    // MARK: - IOS-MA-02 ~ IOS-MA-04 Multi-Agent Policies, Icons, Search & Presets

    func testBrandIconRegistryResolves33PlusEnginesAndCustomFallback() {
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "claude-code"), "claude")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(agentId: "local-claude"), "claude")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "dsh"), "dsh")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "workbuddy"), "codebuddy")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "qwen-code"), "qwen")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "gemini-cli"), "gemini")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(agentId: "local-omp"), "omp")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "opencode"), "opencode")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(engine: "custom:corp-agent"), "custom")
        XCTAssertEqual(AgentBrandIconRegistry.resolveKey(agentId: "local-unknown-cli"), "custom")
        XCTAssertGreaterThanOrEqual(AgentBrandIconRegistry.knownIconKeys.count, 33)
    }

    func testSessionCapabilityPolicyDrivesGoalPermissionsServiceTierAndQuotaBars() {
        let ompCaps = EngineCapabilities(
            effort: true,
            serviceTier: false,
            permissionModes: ["auto"],
            hostApproval: .none,
            accountPool: .hostOnly,
            goalMode: .none
        )
        let ompAgent = AgentDescriptor(
            id: "local-omp",
            name: "Oh My Pi",
            engine: "omp",
            shortName: "OMP",
            safetyTier: .l3Snapshot,
            capabilities: ompCaps
        )
        XCTAssertFalse(SessionCapabilityPolicy.supportsGoalMode(agent: ompAgent))
        XCTAssertEqual(SessionCapabilityPolicy.availablePermissionModes(for: ompAgent), [.auto])
        XCTAssertTrue(SessionCapabilityPolicy.showsL3SnapshotPermissionHint(for: ompAgent))

        let dshCaps = EngineCapabilities(
            effort: false,
            serviceTier: false,
            permissionModes: ["default", "auto", "bypassPermissions"],
            hostApproval: .acpHost,
            accountPool: .envProfiles,
            goalMode: .none
        )
        let dshAgent = AgentDescriptor(
            id: "local-dsh",
            name: "Doubao Shell",
            engine: "dsh",
            shortName: "DSH",
            safetyTier: .l2HostGate,
            capabilities: dshCaps
        )
        XCTAssertFalse(SessionCapabilityPolicy.supportsGoalMode(agent: dshAgent))
        XCTAssertFalse(SessionCapabilityPolicy.showsL3SnapshotPermissionHint(for: dshAgent))
        XCTAssertEqual(
            SessionCapabilityPolicy.availablePermissionModes(for: dshAgent),
            [.default, .auto, .bypassPermissions]
        )

        // Legacy Core (capabilities == nil) preserves full backward compatibility
        let legacyAgent = AgentDescriptor(id: "local-claude", name: "Claude")
        XCTAssertTrue(SessionCapabilityPolicy.supportsGoalMode(agent: legacyAgent))
        XCTAssertEqual(SessionCapabilityPolicy.availablePermissionModes(for: legacyAgent), PermissionMode.allCases)

        // Quota bars shown ONLY for `full-isolated` (or legacy nil) when windows exist
        let sampleQuota = CockpitEngineQuota(windows: [CockpitQuotaWindow(label: "5H", usedPercent: 30)])
        XCTAssertTrue(SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: .fullIsolated, quota: sampleQuota))
        XCTAssertFalse(SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: .envProfiles, quota: sampleQuota))
        XCTAssertFalse(SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: .hostOnly, quota: sampleQuota))
        XCTAssertFalse(SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: .fullIsolated, quota: nil))

        // Goal capabilities override engine-ID checks
        let customGoalSession = makeSession(
            status: .running,
            agentId: "local-custom:goal-bot",
            goal: GoalState(
                active: true,
                objective: "Finish",
                capabilities: SessionGoalCapabilities(
                    supported: true,
                    canPauseResume: true,
                    canEdit: true,
                    supportsTokenBudget: true,
                    stateSync: "inferred"
                )
            )
        )
        XCTAssertTrue(SessionCapabilityPolicy.supportsGoalPauseResume(session: customGoalSession))
        XCTAssertTrue(SessionCapabilityPolicy.supportsGoalTokenBudget(session: customGoalSession))
        XCTAssertTrue(SessionCapabilityPolicy.requiresInterruptConfirmToClearGoal(session: customGoalSession))
    }

    func testAgentPickerSearchHandoffPartitioningAndCollaborationPresetMatcher() {
        let agents = [
            AgentDescriptor(id: "local-claude", name: "Claude Code", engine: "claude-code", shortName: "Claude", sortOrder: 1),
            AgentDescriptor(id: "local-codex", name: "Codex", engine: "codex", shortName: "Codex", sortOrder: 2),
            AgentDescriptor(id: "local-dsh", name: "Doubao Shell", engine: "dsh", shortName: "DSH", sortOrder: 10),
            AgentDescriptor(id: "local-omp", name: "Oh My Pi", engine: "omp", shortName: "OMP", sortOrder: 20),
            AgentDescriptor(
                id: "local-custom:corp",
                name: "Corp Agent",
                engine: "custom:corp",
                shortName: "Corp",
                sortOrder: 30,
                capabilities: EngineCapabilities(nativeResume: .none)
            ),
        ]

        // 1. Search bar threshold > 4 and multi-field matching
        XCTAssertFalse(AgentPickerPolicy.shouldShowSearchBar(agentCount: 4))
        XCTAssertTrue(AgentPickerPolicy.shouldShowSearchBar(agentCount: 5))
        XCTAssertEqual(AgentPickerPolicy.filter(agents: agents, query: "dsh").map(\.id), ["local-dsh"])
        XCTAssertEqual(AgentPickerPolicy.filter(agents: agents, query: "corp").map(\.id), ["local-custom:corp"])
        XCTAssertEqual(AgentPickerPolicy.filter(agents: agents, query: "  ").count, 5)

        // 2. Handoff partitioning into Current / Previously Participated / Other Enabled
        let sessionWithNative = CockpitSession(
            workItemId: "wi_p",
            stageId: "st_p",
            callsign: "P001",
            title: "Multi-agent thread",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            agentId: "local-claude",
            nativeAgents: [
                "local-dsh": SessionNativeAgentRecord(attempt: 1, engine: "dsh"),
                "local-custom:corp": SessionNativeAgentRecord(attempt: 2, engine: "custom:corp"),
            ]
        )
        let sections = AgentPickerPolicy.partitionForHandoff(agents: agents, session: sessionWithNative)
        XCTAssertEqual(sections.current?.id, "local-claude")
        XCTAssertEqual(sections.previouslyParticipated.map(\.id), ["local-dsh", "local-custom:corp"])
        XCTAssertEqual(sections.otherEnabled.map(\.id), ["local-codex", "local-omp"])
        XCTAssertTrue(AgentPickerPolicy.canNativeResume(agent: agents[2], in: sessionWithNative))
        XCTAssertFalse(AgentPickerPolicy.canNativeResume(agent: agents[4], in: sessionWithNative))

        // 3. Collaboration Preset slot matching & skipped disabled engines
        let cnFastPreset = CollaborationPreset(
            id: "builtin-cn-fast",
            name: "国产高速复核",
            strategy: .dualReview,
            defaultScope: "session",
            slots: [
                CollaborationPresetSlot(role: "logic", engine: "dsh"),
                CollaborationPresetSlot(role: "style", engine: "kimi"),
            ],
            isBuiltin: true
        )
        let matched = CollaborationPresetMatcher.match(
            preset: cnFastPreset,
            eligibleAgents: agents,
            currentAgentId: "local-claude"
        )
        XCTAssertEqual(matched.reviewers.map(\.agentId), ["local-dsh"])
        XCTAssertEqual(matched.reviewers.first?.focus, "logic")
        XCTAssertEqual(matched.skippedEngines, ["kimi"])
    }

    // MARK: - Collaboration 3.0 Formatters, Delivery Gap, Focus Queue & Reassign Policies

    func testCollaborationV3FormattersAndExecutionTruth() {
        // 1. Model & Route summaries (local route always tagged "上游未确认")
        let unstartedQueued = CollaborationDelegation(
            id: "d1",
            targetModel: "claude-opus-4-6",
            targetEffort: "high",
            title: "Audit",
            status: "queued",
            startApprovalStatus: "pending",
            task: CollaborationTask(
                route: CollaborationRoute(
                    id: "r1", agentId: "local-claude", name: "Claude", engine: "claude-code",
                    tier: 1, model: "claude-opus-4-6", effort: "high", accountLabel: "主号", routeLabel: "官方直连"
                )
            )
        )
        XCTAssertEqual(CollaborationV3Formatter.modelSummary(for: unstartedQueued, language: .zhHans), "拟用 claude-opus-4-6 · high")
        XCTAssertEqual(CollaborationV3Formatter.routeSummary(for: unstartedQueued, language: .zhHans), "主号 · 官方直连（上游未确认）")
        XCTAssertEqual(CollaborationV3Formatter.attemptUsageText(for: unstartedQueued, language: .zhHans), "尚未启动")

        let unstartedCancelled = CollaborationDelegation(id: "d2", title: "Cancelled", status: "cancelled")
        XCTAssertEqual(CollaborationV3Formatter.attemptUsageText(for: unstartedCancelled, language: .zhHans), "未启动（不计执行）")

        let startedNoReportNoTokens = CollaborationDelegation(
            id: "d3",
            targetModel: "gpt-5.3-codex",
            title: "Check",
            status: "completed",
            execution: DelegationExecution(
                stageAttempt: 1,
                inputSeq: 1,
                requestedModel: "gpt-5.3-codex",
                reportedModel: nil,
                accountLabel: nil,
                routeLabel: nil,
                inputTokens: nil,
                outputTokens: nil,
                durationMs: 2500
            )
        )
        XCTAssertEqual(CollaborationV3Formatter.modelSummary(for: startedNoReportNoTokens, language: .zhHans), "请求 gpt-5.3-codex · 实际未确认")
        XCTAssertEqual(CollaborationV3Formatter.routeSummary(for: startedNoReportNoTokens, language: .zhHans), "渠道未确认")
        let unknownUsage = CollaborationV3Formatter.attemptUsageText(for: startedNoReportNoTokens, language: .zhHans)
        XCTAssertTrue(unknownUsage.contains("用量 未知"))
        XCTAssertFalse(unknownUsage.contains("0 tokens"))

        let startedMatched = CollaborationDelegation(
            id: "d4",
            title: "Confirmed",
            status: "completed",
            execution: DelegationExecution(
                requestedModel: "claude-sonnet-4-5",
                reportedModel: "claude-sonnet-4-5",
                inputTokens: 1200,
                outputTokens: 450,
                durationMs: 8200
            )
        )
        XCTAssertEqual(CollaborationV3Formatter.modelSummary(for: startedMatched, language: .zhHans), "已确认 claude-sonnet-4-5")
        XCTAssertTrue(CollaborationV3Formatter.attemptUsageText(for: startedMatched, language: .zhHans).contains("1,200"))

        let startedDiverged = CollaborationDelegation(
            id: "d5",
            title: "Diverged",
            status: "completed",
            execution: DelegationExecution(
                requestedModel: "gpt-5.3-codex",
                reportedModel: "gpt-5.3-codex-mini"
            )
        )
        XCTAssertEqual(CollaborationV3Formatter.modelSummary(for: startedDiverged, language: .zhHans), "请求 gpt-5.3-codex · 引擎报告 gpt-5.3-codex-mini")

        // 2. Chain usage summary (never 0 when unmeasured; appends unknownAttempts)
        let unstartedChain = ChainExecutionSummary(chainId: "c0", used: 0, limit: 6, startedCount: 0, usage: CollaborationUsageSummary())
        XCTAssertEqual(CollaborationV3Formatter.chainUsageText(for: unstartedChain, language: .zhHans), "尚未启动")

        let allUnknownChain = ChainExecutionSummary(chainId: "c1", used: 1, limit: 6, startedCount: 2, usage: CollaborationUsageSummary(measuredAttempts: 0, unknownAttempts: 2))
        XCTAssertEqual(CollaborationV3Formatter.chainUsageText(for: allUnknownChain, language: .zhHans), "未知")

        let partialUnknownChain = ChainExecutionSummary(chainId: "c2", used: 2, limit: 6, startedCount: 3, usage: CollaborationUsageSummary(inputTokens: 5000, outputTokens: 1000, measuredAttempts: 2, unknownAttempts: 1))
        XCTAssertTrue(CollaborationV3Formatter.chainUsageText(for: partialUnknownChain, language: .zhHans).contains("另有 1 次未知"))

        // 3. Control log actor formatting (`mobile:*` -> `你（移动端）`)
        XCTAssertEqual(CollaborationV3Formatter.actorDisplayName("mobile:iphone-1", language: .zhHans), "你（移动端）")
        XCTAssertEqual(CollaborationV3Formatter.actorDisplayName("core", language: .zhHans), "核心")
        XCTAssertEqual(CollaborationV3Formatter.actorDisplayName("agent:local-claude", language: .zhHans), "主 Agent")

        // 4. V3 task status priority order
        let waived = CollaborationDelegation(id: "s1", title: "T", status: "failed", task: CollaborationTask(owner: "user", waived: true))
        XCTAssertEqual(waived.v3StatusTitle(language: .zhHans), "要求已撤销")
        let stopUnc = CollaborationDelegation(id: "s2", title: "T", status: "stop_unconfirmed", task: CollaborationTask(owner: "user"))
        XCTAssertEqual(stopUnc.v3StatusTitle(language: .zhHans), "停止未确认")
        let takenOver = CollaborationDelegation(id: "s3", title: "T", status: "running", task: CollaborationTask(owner: "user"))
        XCTAssertEqual(takenOver.v3StatusTitle(language: .zhHans), "由你接管")
        let held = CollaborationDelegation(id: "s4", title: "T", status: "running", task: CollaborationTask(hold: "渠道受限"))
        XCTAssertEqual(held.v3StatusTitle(language: .zhHans), "等你确认")
        let pendingReturn = CollaborationDelegation(id: "s5", title: "T", status: "completed", deliveredToParent: false, task: CollaborationTask())
        XCTAssertEqual(pendingReturn.v3StatusTitle(language: .zhHans), "待回传")
        let returnedHandled = CollaborationDelegation(
            id: "s6", title: "T", status: "completed", deliveredToParent: true,
            task: CollaborationTask(findings: [CollaborationFinding(decision: "adopted", evidence: "a.swift:1", reason: "ok", verification: "tested")])
        )
        XCTAssertEqual(returnedHandled.v3StatusTitle(language: .zhHans), "已处理")
    }

    func testCollaborationV3DeliveryGapFocusQueueTakeoverAndReassignPolicy() {
        // 1. deliveryGap blocks accept even on readyReview + serverCanAccept=true
        let gappedSession = makeSession(
            id: "wi_gap",
            status: .readyReview,
            serverCanAccept: true,
            collaboration: SessionCollaborationState(
                deliveryGap: "仍有 1 项复核结论未处理",
                policy: SessionCollaborationPolicy(enabled: true, version: 3, revision: 2, processEnabled: true, strategy: .verify)
            )
        )
        XCTAssertEqual(SessionPolicy.canAccept(session: gappedSession), .blocked(reason: "仍有 1 项复核结论未处理"))

        // 2. Focus Queue & Needs Me recognition for hold, stop_unconfirmed, loop_detected, takeover, delegation_start
        let heldDel = CollaborationDelegation(
            id: "del_hold", title: "核查索引", status: "failed",
            task: CollaborationTask(owner: "agent", hold: "403 渠道拒绝客户端")
        )
        let heldSession = makeSession(
            id: "wi_hold", status: .running,
            collaboration: SessionCollaborationState(policy: SessionCollaborationPolicy(enabled: true, version: 3), delegations: [heldDel])
        )
        XCTAssertEqual(
            SessionPolicy.focusCardKind(for: heldSession),
            .delegationAttention(.heldTask(delegationId: "del_hold", title: "核查索引", reason: "403 渠道拒绝客户端"))
        )

        let stopSession = makeSession(
            id: "wi_stop", status: .running,
            collaboration: SessionCollaborationState(
                policy: SessionCollaborationPolicy(enabled: true, version: 3),
                blockedReason: "stop_unconfirmed",
                blockedDetail: "旧子进程退出未确认"
            )
        )
        XCTAssertEqual(
            SessionPolicy.focusCardKind(for: stopSession),
            .delegationAttention(.stopUnconfirmed(delegationId: nil, title: nil, detail: "旧子进程退出未确认"))
        )

        let loopSession = makeSession(
            id: "wi_loop", status: .running,
            collaboration: SessionCollaborationState(
                policy: SessionCollaborationPolicy(enabled: true, version: 3),
                blockedReason: "loop_detected",
                blockedDetail: "循环检测触发"
            )
        )
        XCTAssertEqual(
            SessionPolicy.focusCardKind(for: loopSession),
            .delegationAttention(.loopDetected(detail: "循环检测触发"))
        )

        let takeoverDel = CollaborationDelegation(
            id: "del_to", title: "人工接管复核", status: "completed",
            conclusion: "完成排查", readonlyVerification: "clean", deliveredToParent: false,
            execution: DelegationExecution(requestedModel: "gpt-5.3-codex"),
            task: CollaborationTask(owner: "user", origin: "review")
        )
        let takeoverSession = makeSession(
            id: "wi_to", status: .running,
            collaboration: SessionCollaborationState(policy: SessionCollaborationPolicy(enabled: true, version: 3), delegations: [takeoverDel])
        )
        XCTAssertEqual(
            SessionPolicy.focusCardKind(for: takeoverSession),
            .delegationAttention(.userTakeover(delegationId: "del_to", title: "人工接管复核", status: "completed"))
        )

        // 3. Multi-turn supplementary input allowed on user-owned completed & needs_clarification, blocked when delivered or held
        XCTAssertTrue(CollaborationV3Policy.canSupplementChildInput(delegation: takeoverDel))
        XCTAssertTrue(CollaborationV3Policy.canReturnResult(delegation: takeoverDel))
        XCTAssertTrue(CollaborationV3Policy.canWaive(delegation: takeoverDel))

        let agentCompletedDel = CollaborationDelegation(
            id: "del_ac", title: "Auto done", status: "completed", deliveredToParent: false,
            task: CollaborationTask(owner: "agent", origin: "auto")
        )
        XCTAssertFalse(CollaborationV3Policy.canSupplementChildInput(delegation: agentCompletedDel))
        XCTAssertFalse(CollaborationV3Policy.canReturnResult(delegation: agentCompletedDel))
        XCTAssertFalse(CollaborationV3Policy.canWaive(delegation: agentCompletedDel))

        // 4. Deep link V3 events prefer queue landing
        let startLink = DeepLinkRouter.parse(URL(string: "armil://session/wi_1?event=delegation_start")!)
        XCTAssertEqual(startLink, ArmilDeepLink(workItemId: "wi_1", event: .delegationStart))
        XCTAssertEqual(startLink?.prefersQueueLanding, true)

        let takeoverLink = DeepLinkRouter.parse(URL(string: "armil://session/wi_1?event=delegation_takeover")!)
        XCTAssertEqual(takeoverLink, ArmilDeepLink(workItemId: "wi_1", event: .delegationTakeover))
        XCTAssertEqual(takeoverLink?.prefersQueueLanding, true)

        // 5. Reassign candidate filtering honors availability, minProtection tier, policy exclusions, and slot locks
        let routes = [
            CollaborationRoute(id: "r_l1", agentId: "local-codex", name: "Codex", engine: "codex", tier: 1, model: "gpt-5.3-codex"),
            CollaborationRoute(id: "r_l2", agentId: "local-dsh", name: "DSH", engine: "dsh", tier: 2, model: "doubao"),
            CollaborationRoute(id: "r_l3", agentId: "local-omp", name: "OMP", engine: "omp", tier: 3, model: "sonnet"),
            CollaborationRoute(id: "r_unavail", agentId: "local-codex", name: "Codex Cooling", engine: "codex", tier: 1, model: "gpt-5.3-codex", unavailable: "冷却中"),
        ]
        let policy = SessionCollaborationPolicy(enabled: true, version: 3, excludedAgentIds: ["local-dsh"])
        let lockedTask = CollaborationTask(locks: CollaborationRouteLock(agentId: "local-codex"), slot: "review-0", minProtection: 2)
        let filtered = CollaborationV3Policy.filterReassignCandidates(routes: routes, policy: policy, task: lockedTask)
        XCTAssertEqual(filtered.map(\.id), ["r_l1"])

        let unlockedTask = CollaborationTask(slot: nil, minProtection: 2)
        let filteredUnlocked = CollaborationV3Policy.filterReassignCandidates(routes: routes, policy: policy, task: unlockedTask)
        XCTAssertEqual(filteredUnlocked.map(\.id), ["r_l1"]) // r_l2 excluded by policy, r_l3 exceeds tier 2, r_unavail unavailable
    }

    func testCollaborationDockSummaryInlineActionQueueAndSubAgentGrouping() {
        let startApproval = DelegationPendingApproval(
            approvalId: "ap_start_1",
            childStageId: "st_child_1",
            attempt: 1,
            delegationId: "del_start",
            delegationTitle: "Write UI Refactor",
            agentId: "local-codex",
            engine: "codex",
            toolName: "Start Delegation",
            kind: "delegation_start"
        )
        let toolApproval = DelegationPendingApproval(
            approvalId: "ap_tool_2",
            childStageId: "st_child_2",
            attempt: 1,
            delegationId: "del_running",
            delegationTitle: "Run Swift Tests",
            agentId: "local-claude",
            engine: "claude-code",
            toolName: "Bash",
            command: "swift test"
        )

        let pendingDel = CollaborationDelegation(
            id: "del_start",
            childStageId: "st_child_1",
            agentId: "local-codex",
            engine: "codex",
            mode: "write",
            title: "Write UI Refactor",
            status: "queued",
            startApprovalStatus: "pending",
            task: CollaborationTask(revision: 1, runNo: 1, attemptNo: 1, hold: "可写委派需确认")
        )
        let runningDel = CollaborationDelegation(
            id: "del_running",
            childStageId: "st_child_2",
            agentId: "local-claude",
            engine: "claude-code",
            mode: "readonly",
            title: "Run Swift Tests",
            status: "running",
            execution: DelegationExecution(requestedModel: "claude-sonnet-4-6", reportedModel: "claude-sonnet-4-6", inputTokens: 8_000, outputTokens: 4_500, durationMs: 12_400)
        )
        let doneDel1 = CollaborationDelegation(
            id: "del_done_1",
            agentId: "local-agy",
            engine: "agy",
            mode: "readonly",
            title: "Review Diff",
            status: "completed",
            deliveredToParent: true
        )
        let doneDel2 = CollaborationDelegation(
            id: "del_done_2",
            agentId: "local-codex",
            engine: "codex",
            mode: "readonly",
            title: "Audit Concurrency",
            status: "completed",
            deliveredToParent: true
        )
        let extraRunningDel = CollaborationDelegation(
            id: "del_active_clean",
            agentId: "local-dsh",
            engine: "dsh",
            mode: "readonly",
            title: "Check Copy",
            status: "running"
        )

        let collab = SessionCollaborationState(
            deliveryGap: "还有 1 项未处理",
            policy: SessionCollaborationPolicy(enabled: true, version: 3, processEnabled: true, strategy: .auto),
            paused: true,
            limitReached: true,
            delegations: [doneDel1, pendingDel, runningDel, doneDel2, extraRunningDel],
            pendingApprovals: [startApproval, toolApproval]
        )
        let mainQuestion = PendingQuestion(
            requestId: "q_main",
            questions: [StructuredQuestionItem(id: "q1", prompt: "Continue?")]
        )
        let session = makeSession(
            id: "wi_collab_ui",
            status: .running,
            pendingQuestion: mainQuestion,
            collaboration: collab
        )

        // 1. CollaborationDockSummary picks strictly ONE highest-priority badge (pending approvals > deliveryGap > paused > limit)
        let dockZh = CollaborationDockSummary.build(session: session, collab: collab, language: .zhHans)
        XCTAssertEqual(dockZh.activeCount, 3) // pendingDel (queued), runningDel, extraRunningDel
        XCTAssertEqual(dockZh.totalCount, 5)
        XCTAssertEqual(dockZh.primaryBadge, CollaborationBadgeSpec(title: "待审批 2", tone: .stop))
        // Avatar cluster deduplicates agentId and caps at 3 with pending/active first
        XCTAssertEqual(dockZh.avatars.count, 3)
        XCTAssertEqual(dockZh.avatars.first?.agentId, "local-codex")

        // When no pendingApprovals exist, deliveryGap surfaces cleanly as the single badge
        let gapCollab = SessionCollaborationState(
            deliveryGap: "缺少复核回执",
            policy: SessionCollaborationPolicy(enabled: true, version: 3),
            paused: true,
            delegations: [doneDel1]
        )
        let gapSession = makeSession(id: "wi_gap", status: .readyReview, collaboration: gapCollab)
        let gapDock = CollaborationDockSummary.build(session: gapSession, collab: gapCollab, language: .zhHans)
        XCTAssertEqual(gapDock.primaryBadge, CollaborationBadgeSpec(title: "待补齐交付", tone: .stop))

        // 2. ChatInlineActionItem deduplicates V3 delegationStart when already present in pendingApprovals
        let queue = ChatInlineActionItem.buildQueue(for: session)
        XCTAssertEqual(queue.count, 3) // startApproval, toolApproval, mainQuestion (NO duplicate v3Attention for del_start!)
        XCTAssertEqual(queue[0], .childApproval(startApproval))
        XCTAssertEqual(queue[1], .childApproval(toolApproval))
        XCTAssertEqual(queue[2], .mainQuestion(mainQuestion))

        // 3. DelegationListGrouping orders needsAction -> active -> finished cleanly
        let sections = DelegationListGrouping.group(delegations: collab.delegations, pendingApprovals: collab.pendingApprovals)
        XCTAssertEqual(sections.map(\.kind), [.needsAction, .active, .finished])
        XCTAssertEqual(sections[0].items.map(\.id), ["del_start", "del_running"]) // del_start pending + del_running matches toolApproval
        XCTAssertEqual(sections[1].items.map(\.id), ["del_active_clean"])
        XCTAssertEqual(sections[2].items.map(\.id), ["del_done_1", "del_done_2"])

        // 4. Chain metrics & compact list metadata honor V3 truthfulness (unknown tokens never display 0)
        let unknownChain = ChainExecutionSummary(
            chainId: "chain_1",
            used: 2,
            limit: 6,
            startedCount: 2,
            usage: CollaborationUsageSummary(measuredAttempts: 0, unknownAttempts: 2)
        )
        let unknownMetrics = CollaborationV3Formatter.chainMetrics(summary: unknownChain, activeRecoveries: 1, maxRecoveries: 2, language: .zhHans)
        XCTAssertEqual(unknownMetrics.map(\.value), ["2/6", "1/2", "未知"])

        let partialChain = ChainExecutionSummary(
            chainId: "chain_2",
            used: 6,
            limit: 6,
            startedCount: 4,
            usage: CollaborationUsageSummary(inputTokens: 10_000, outputTokens: 2_500, measuredAttempts: 3, unknownAttempts: 1)
        )
        let partialMetrics = CollaborationV3Formatter.chainMetrics(summary: partialChain, language: .en)
        XCTAssertEqual(partialMetrics.map(\.value), ["6/6", "4", "12.5k+"])
        XCTAssertTrue(partialMetrics[0].isAlert)

        let compactRunning = CollaborationV3Formatter.compactListMeta(for: runningDel, language: .zhHans)
        XCTAssertTrue(compactRunning.contains("claude-sonnet-4-6"))
        XCTAssertTrue(compactRunning.contains("12.4s"))
        XCTAssertTrue(compactRunning.contains("12.5k tok"))
    }

    func testPermissionModeThreeStateRequestIdentityIsolationAndCompactModelTruthfulness() {
        // 1. Strict 3-state permission mode: never default unknown delegation_start to readonly
        let startUnknown = DelegationPendingApproval(
            approvalId: "ap_u1",
            childStageId: "st_c1",
            attempt: 1,
            delegationId: "del_missing",
            toolName: "Start Delegation",
            kind: "delegation_start"
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(approval: startUnknown, delegation: nil),
            .unknown
        )

        let delegationWithoutMode = CollaborationDelegation(
            id: "del_no_mode",
            mode: nil,
            title: "Pending",
            status: "queued",
            startApprovalStatus: "pending"
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(approval: startUnknown, delegation: delegationWithoutMode),
            .unknown
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(delegation: delegationWithoutMode),
            .unknown
        )

        let writeKindApproval = DelegationPendingApproval(
            approvalId: "ap_w1",
            childStageId: "st_c1",
            attempt: 1,
            delegationId: nil,
            toolName: "Write Delegation",
            kind: "write_delegation"
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(approval: writeKindApproval, delegation: nil),
            .write
        )

        let writeDelegation = CollaborationDelegation(
            id: "del_w",
            mode: "write",
            title: "Edit Code",
            status: "queued",
            startApprovalStatus: "pending"
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(approval: startUnknown, delegation: writeDelegation),
            .write
        )

        let readonlyDelegation = CollaborationDelegation(
            id: "del_r",
            mode: "readonly",
            title: "Audit",
            status: "queued",
            startApprovalStatus: "pending"
        )
        XCTAssertEqual(
            CollaborationV3Policy.resolvedPermissionMode(approval: startUnknown, delegation: readonlyDelegation),
            .readonly
        )

        // 2. Request identity isolation across consecutive child questions reusing "q1" on the same workItemId
        let q1Approval = DelegationPendingApproval(
            approvalId: "ap_q_1",
            childStageId: "st_child_a",
            attempt: 1,
            delegationId: "del_a",
            toolName: "AskUserQuestion",
            questions: [StructuredQuestionItem(id: "q1", prompt: "Enter secret token", isSecret: true)]
        )
        let q2Approval = DelegationPendingApproval(
            approvalId: "ap_q_2",
            childStageId: "st_child_a",
            attempt: 1,
            delegationId: "del_a",
            toolName: "AskUserQuestion",
            questions: [StructuredQuestionItem(id: "q1", prompt: "Enter public branch name", isSecret: false)]
        )
        let q2RetryApproval = DelegationPendingApproval(
            approvalId: "ap_q_2",
            childStageId: "st_child_a",
            attempt: 2,
            delegationId: "del_a",
            toolName: "AskUserQuestion",
            questions: [StructuredQuestionItem(id: "q1", prompt: "Enter public branch name", isSecret: false)]
        )

        let baseSession = makeSession(id: "wi_iso", status: .running)
        let focusId1 = FocusQueueCardKind.delegationApproval(q1Approval).identityKey(for: baseSession)
        let focusId2 = FocusQueueCardKind.delegationApproval(q2Approval).identityKey(for: baseSession)
        let focusId2Retry = FocusQueueCardKind.delegationApproval(q2RetryApproval).identityKey(for: baseSession)
        XCTAssertNotEqual(focusId1, focusId2)
        XCTAssertNotEqual(focusId2, focusId2Retry)

        let dockId1 = ChatInlineActionItem.childQuestion(q1Approval, q1Approval.asPendingQuestion!).stableIdentity(for: baseSession)
        let dockId2 = ChatInlineActionItem.childQuestion(q2Approval, q2Approval.asPendingQuestion!).stableIdentity(for: baseSession)
        let dockId2Retry = ChatInlineActionItem.childQuestion(q2RetryApproval, q2RetryApproval.asPendingQuestion!).stableIdentity(for: baseSession)
        XCTAssertNotEqual(dockId1, dockId2)
        XCTAssertNotEqual(dockId2, dockId2Retry)

        // 3. Compact list meta preserves tentative prefixes when model is NOT engine-reported
        let plannedDel = CollaborationDelegation(
            id: "del_planned",
            mode: "readonly",
            title: "Queued check",
            status: "queued",
            task: CollaborationTask(
                route: CollaborationRoute(id: "r1", agentId: "local-codex", name: "Codex", engine: "codex", tier: 1, model: "gpt-5.4")
            )
        )
        let plannedZh = CollaborationV3Formatter.compactListMeta(for: plannedDel, language: .zhHans)
        XCTAssertTrue(plannedZh.contains("拟用 gpt-5.4"))

        let requestedUnconfirmedDel = CollaborationDelegation(
            id: "del_req",
            mode: "readonly",
            title: "Running check",
            status: "running",
            execution: DelegationExecution(requestedModel: "claude-sonnet-4-6", reportedModel: nil)
        )
        let reqEn = CollaborationV3Formatter.compactListMeta(for: requestedUnconfirmedDel, language: .en)
        XCTAssertTrue(reqEn.contains("Req claude-sonnet-4-6"))
    }

    // MARK: - Helper

    private func makeSession(
        id: String = "wi_test",
        status: SessionStatus,
        agentId: String = "local-claude",
        workspaceMode: WorkspaceMode = .local,
        worktreeApplied: Bool = false,
        pendingApproval: PendingApproval? = nil,
        pendingQuestion: PendingQuestion? = nil,
        goal: GoalState? = nil,
        queuedHandoff: QueuedHandoff? = nil,
        serverCanAccept: Bool? = nil,
        isHibernated: Bool = false,
        collaboration: SessionCollaborationState? = nil
    ) -> CockpitSession {
        CockpitSession(
            workItemId: id,
            stageId: "st_\(id)",
            callsign: "T001",
            title: "Test Session",
            projectId: "proj_1",
            projectName: "armil",
            status: status,
            attempts: 1,
            agentId: agentId,
            model: "claude-sonnet-4-5",
            effort: "medium",
            workspaceMode: workspaceMode,
            collaboration: collaboration,
            worktreeApplied: worktreeApplied,
            pendingApproval: pendingApproval,
            pendingQuestion: pendingQuestion,
            goal: goal,
            queuedHandoff: queuedHandoff,
            serverCanAccept: serverCanAccept,
            isHibernated: isHibernated
        )
    }
}
