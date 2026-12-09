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
    func setCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, enabled: Bool?, strategy: CollaborationStrategy?) async throws -> CollaborationPatchResponse {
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
        guard case .authenticated(_, let whoAmI, _, let latency) = outcome else {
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
        guard case .authenticated(_, let whoAmI, let snap, _) = fallbackOutcome else {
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
