import Foundation

// MARK: - Cold Launch Two-Step Handshake Machine (M-IOS-01)

public enum ColdLaunchOutcome: Equatable, Sendable {
    case unpaired
    case authenticated(
        credentials: StoredCredentials,
        whoAmI: WhoAmIResponse,
        snapshot: CockpitSnapshot,
        latencyMs: Int
    )
    case revoked(message: String)
    case offline(
        credentials: StoredCredentials,
        reason: String,
        cachedSnapshot: CockpitSnapshot?
    )
}

public struct ColdLaunchHandshakeMachine: Sendable {
    private let api: ArmilAPIClientProtocol
    private let keychain: KeychainStoreProtocol

    public init(api: ArmilAPIClientProtocol, keychain: KeychainStoreProtocol) {
        self.api = api
        self.keychain = keychain
    }

    /// Executes the two-step cold launch handshake (`docs/SPEC.md` M-IOS-01):
    /// 1. `GET /api/v1/health` -> verifies reachability, TLS latency, and `protocolVersion >= 1`.
    /// 2. `GET /api/v1/auth/whoami` + `GET /api/v1/cockpit?history=summary&limit=10` -> verifies Keychain token
    ///    and preloads Focus Stack count.
    /// On `401` (`DEVICE_TOKEN_REVOKED` or invalid token), immediately wipes Keychain and returns `.revoked`.
    public func run(cachedSnapshot: CockpitSnapshot? = nil) async -> ColdLaunchOutcome {
        guard let credentials = try? keychain.loadCredentials() else {
            return .unpaired
        }

        let endpoint: ValidatedEndpoint
        do {
            endpoint = try EndpointValidator.validate(credentials.endpointOrigin)
        } catch {
            try? keychain.clearCredentials()
            return .unpaired
        }

        // Step 1: Health check (unauthenticated)
        let health: HealthCheckResult
        do {
            health = try await api.checkHealth(endpoint: endpoint)
        } catch let error as ArmilAPIError {
            return .offline(
                credentials: credentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        } catch {
            return .offline(
                credentials: credentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        }

        // Step 2: Verify authentication (`GET /api/v1/auth/whoami`, tiny ~200B probe)
        let whoAmI: WhoAmIResponse
        do {
            whoAmI = try await api.whoAmI(endpoint: endpoint, token: credentials.token)
        } catch let error as ArmilAPIError {
            if error.isRevokedOrUnauthorized {
                try? keychain.clearCredentials()
                return .revoked(message: error.localizedDescription)
            }
            return .offline(
                credentials: credentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        } catch {
            return .offline(
                credentials: credentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        }

        // Refresh stored hostName once authentication is confirmed
        let updatedCredentials = StoredCredentials(
            endpointOrigin: credentials.endpointOrigin,
            token: credentials.token,
            deviceId: whoAmI.deviceId,
            deviceName: whoAmI.deviceName,
            hostName: whoAmI.hostName
        )
        if updatedCredentials != credentials {
            try? keychain.saveCredentials(updatedCredentials)
        }

        // Step 3: Lightweight cockpit preload (`limit=1` cuts startup payload ~50% over cellular DERP).
        // If `/health` + `/whoami` already proved Mac is online and auth is valid, gracefully fall back
        // to `cachedSnapshot` on a transient snapshot timeout so the user enters Cockpit immediately
        // while SSE & background resync catch up.
        do {
            let snapshot = try await api.fetchCockpit(endpoint: endpoint, token: credentials.token, limit: 1)
            return .authenticated(
                credentials: updatedCredentials,
                whoAmI: whoAmI,
                snapshot: snapshot,
                latencyMs: health.latencyMs
            )
        } catch let error as ArmilAPIError {
            if error.isRevokedOrUnauthorized {
                try? keychain.clearCredentials()
                return .revoked(message: error.localizedDescription)
            }
            if let cachedSnapshot {
                return .authenticated(
                    credentials: updatedCredentials,
                    whoAmI: whoAmI,
                    snapshot: cachedSnapshot,
                    latencyMs: health.latencyMs
                )
            }
            return .offline(
                credentials: updatedCredentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        } catch {
            if let cachedSnapshot {
                return .authenticated(
                    credentials: updatedCredentials,
                    whoAmI: whoAmI,
                    snapshot: cachedSnapshot,
                    latencyMs: health.latencyMs
                )
            }
            return .offline(
                credentials: updatedCredentials,
                reason: error.localizedDescription,
                cachedSnapshot: cachedSnapshot
            )
        }
    }
}

// MARK: - Session Policies & State Gates (M-IOS-02 ~ M-IOS-05)

public enum AcceptGateResult: Equatable, Sendable {
    case allowed
    case blocked(reason: String)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

public enum SwitchGateResult: Equatable, Sendable {
    case allowed(willQueue: Bool)
    case blocked(reason: String)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

public enum WorktreeApplyGateResult: Equatable, Sendable {
    case hidden
    case allowed
    case alreadyApplied
    case blocked(reason: String)
}

public enum FocusQueueCardKind: Equatable, Sendable {
    case approval(PendingApproval)
    case delegationApproval(DelegationPendingApproval)
    case question(PendingQuestion)
    case waitingReply
    case review
}

public enum QueueFilterKind: String, CaseIterable, Equatable, Sendable {
    case all
    case approval
    case question
    case review

    public var label: String {
        switch self {
        case .all: return armilText("全部", "All")
        case .approval: return armilText("审批", "Approval")
        case .question: return armilText("提问", "Question")
        case .review: return armilText("待验收", "Review")
        }
    }
}

public enum SessionPolicy {
    /// Filters out orphaned projectless empty `idle` placeholders.
    public static func isOrphanPlaceholder(_ session: CockpitSession) -> Bool {
        session.projectId.isEmpty
            && session.title == "Untitled Session"
            && session.turns.isEmpty
            && session.status == .idle
    }

    /// Mac-aligned archive rule: accepted/completed, explicitly archived, and historical interrupted sessions
    /// are grouped into the dedicated Archive module rather than active project sidebar or Queue.
    public static func isArchived(_ session: CockpitSession) -> Bool {
        session.isArchivedExplicit || session.status == .accepted || session.status == .interrupted
    }

    /// Active unarchived sessions shown in the Projects & Sessions sidebar (matches Mac desktop sidebar).
    public static func activeUnarchivedSessions(from sessions: [CockpitSession]) -> [CockpitSession] {
        sessions.filter { !isOrphanPlaceholder($0) && !isArchived($0) }
    }

    /// Archived / historical sessions shown in the dedicated Archive module.
    public static func archivedSessions(from sessions: [CockpitSession]) -> [CockpitSession] {
        sessions.filter { !isOrphanPlaceholder($0) && isArchived($0) }
    }

    /// Mac-aligned Queue (待办) classification — matches Mac 🔵 blue-dot actionable items:
    /// 1. Pending Tool Approval (`pendingApproval` or `waiting_approval`)
    /// 2. Waiting Question / Reply (`pendingQuestion` or `waiting_question`)
    /// 3. Task Complete / Ready for Review (`ready_review`)
    /// Running (`🟢`) stays in active sidebar only; historical `interrupted` & `accepted` live in Archive.
    public static func focusCardKind(for session: CockpitSession) -> FocusQueueCardKind? {
        guard !isOrphanPlaceholder(session), !isArchived(session) else {
            return nil
        }
        if let approval = session.pendingApproval {
            return .approval(approval)
        }
        if let childApproval = session.collaboration?.pendingApprovals.first {
            return .delegationApproval(childApproval)
        }
        if session.status == .waitingApproval {
            return .approval(
                PendingApproval(
                    requestId: session.stageId,
                    toolName: "Permission Approval",
                    summary: session.latestAssistantPreview
                )
            )
        }
        if let question = session.pendingQuestion {
            return .question(question)
        }
        if session.status == .waitingQuestion {
            return .waitingReply
        }
        if session.status == .readyReview {
            return .review
        }
        return nil
    }

    public static func filterKind(for session: CockpitSession) -> QueueFilterKind? {
        switch focusCardKind(for: session) {
        case .approval, .delegationApproval: return .approval
        case .question, .waitingReply: return .question
        case .review: return .review
        case nil: return nil
        }
    }

    /// Returns Focus Stack Queue sessions ordered by urgency:
    /// 1. Tool Approval / Delegation Approval, 2. Question / Waiting Reply, 3. Ready for Review, then newest updatedAt first.
    public static func actionableQueue(from sessions: [CockpitSession]) -> [CockpitSession] {
        activeUnarchivedSessions(from: sessions)
            .filter { focusCardKind(for: $0) != nil }
            .sorted { lhs, rhs in
                let lp = priority(for: lhs)
                let rp = priority(for: rhs)
                if lp != rp { return lp < rp }
                return (lhs.updatedAt ?? "") > (rhs.updatedAt ?? "")
            }
    }

    private static func priority(for session: CockpitSession) -> Int {
        switch focusCardKind(for: session) {
        case .approval, .delegationApproval: return 0
        case .question, .waitingReply: return 1
        case .review: return 2
        case nil: return 99
        }
    }

    /// Strict `canAccept` guard mirroring Core (`docs/SPEC.md` M-IOS-05):
    /// - Allowed ONLY when `status == .readyReview`, no pending approval/question (including child delegation approvals),
    ///   no active Goal, and server did not explicitly flag `canAccept == false`.
    public static func canAccept(session: CockpitSession) -> AcceptGateResult {
        if session.status == .accepted {
            return .blocked(reason: armilText("该会话已验收归档。", "Session is already accepted."))
        }
        if session.pendingApproval != nil {
            return .blocked(reason: armilText("请先处理待审批操作后再验收。", "Resolve the pending tool approval before accepting."))
        }
        if !(session.collaboration?.pendingApprovals.isEmpty ?? true) {
            return .blocked(reason: armilText("请先处理协作子任务的待审批操作后再验收。", "Resolve pending child delegation approvals before accepting."))
        }
        if session.pendingQuestion != nil {
            return .blocked(reason: armilText("请先回答或跳过待确认问题后再验收。", "Answer or skip the pending question before accepting."))
        }
        if session.goal?.active == true {
            return .blocked(reason: armilText("请先结束或清除活跃的 Goal 模式后再验收。", "Clear or finish the active Goal before accepting."))
        }
        if session.serverCanAccept == false {
            return .blocked(reason: armilText("当前没有可验收的完成轮次，请进入对话查看最新状态。", "No completed turn is available to accept. Open chat to check the latest state."))
        }
        switch session.status {
        case .readyReview:
            return .allowed
        case .running:
            return .blocked(reason: armilText("请等待当前轮次执行完成后再验收。", "Wait for the active turn to finish before accepting."))
        case .interrupted:
            return .blocked(reason: armilText("已打断的会话需先在对话中继续后再验收。", "Interrupted sessions must be resumed in Chat before accepting."))
        case .waitingApproval:
            return .blocked(reason: armilText("请先处理待审批操作后再验收。", "Resolve the pending tool approval before accepting."))
        case .waitingQuestion:
            return .blocked(reason: armilText("请先回答待确认问题后再验收。", "Answer the pending question before accepting."))
        case .idle, .failed:
            return .blocked(reason: armilText("当前会话尚未进入待验收状态。", "Session is not ready for review."))
        case .accepted:
            return .blocked(reason: armilText("该会话已验收归档。", "Session is already accepted."))
        }
    }

    /// Filters Mac Core `agents[]` by `projectIds` for a given project so mobile never offers
    /// an unadmitted agent (which would trigger 409 on Core). Optionally preserves `currentAgentId`
    /// so the active session's agent stays visible as the current selection.
    public static func eligibleAgents(
        from agents: [AgentDescriptor],
        forProjectId projectId: String,
        includingAgentId currentAgentId: String? = nil
    ) -> [AgentDescriptor] {
        agents.filter { agent in
            agent.supports(projectId: projectId) || (currentAgentId != nil && agent.id == currentAgentId)
        }
    }

    /// Strict Agent Handoff (`requestSwitch`) guard mirroring Core (`docs/SPEC.md` M-IOS-04):
    /// - Blocked when pending approval/question, active Goal, accepted, or handoff already queued.
    /// - Hibernated sessions (`session.isHibernated == true`) are allowed directly without wake-up.
    /// - Queues gracefully (`willQueue: true`) when session is currently `running`.
    public static func canRequestSwitch(session: CockpitSession, targetAgentId: String? = nil) -> SwitchGateResult {
        if session.status == .accepted {
            return .blocked(reason: armilText("已验收会话为只读，无法交接。", "Accepted sessions are read-only and cannot switch agents."))
        }
        if session.pendingApproval != nil {
            return .blocked(reason: armilText("请先处理待审批操作后再交接。", "Resolve the pending tool approval before switching agents."))
        }
        if session.pendingQuestion != nil {
            return .blocked(reason: armilText("请先回答或跳过待确认问题后再交接。", "Answer or skip the pending question before switching agents."))
        }
        if session.goal?.active == true {
            return .blocked(reason: armilText("请先清除活跃的 Goal 模式后再交接。", "Clear the active Goal before switching agents."))
        }
        if session.queuedHandoff != nil {
            return .blocked(reason: armilText("当前已有待执行的交接请求，请先取消后再选择其他 Agent。", "An agent handoff is already queued. Cancel it first to pick another agent."))
        }
        if let targetAgentId, targetAgentId == session.agentId {
            return .blocked(reason: armilText("当前会话已在使用该 Agent。", "Session is already using this agent."))
        }
        return .allowed(willQueue: session.status == .running && !session.isHibernated)
    }

    /// Adapts reasoning effort when switching to a target model (`docs/SPEC.md` M-IOS-04):
    /// - If target model has no effort levels, returns `nil`.
    /// - If current effort is supported by target model, preserves it.
    /// - Otherwise falls back to nearest tier or `targetModel.defaultEffort` or first supported effort.
    public static func adaptEffortForModel(
        currentEffort: String?,
        targetModel: ModelDescriptor
    ) -> String? {
        let supported = targetModel.supportedEfforts
        guard !supported.isEmpty else {
            return nil
        }

        if let current = currentEffort, supported.contains(current) {
            return current
        }

        // Canonical effort ordering for closest-tier mapping
        let rankOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
        if let current = currentEffort?.lowercased(),
           let currentRank = rankOrder.firstIndex(of: current) {
            var bestMatch: String?
            var bestDistance = Int.max
            for candidate in supported {
                if let candidateRank = rankOrder.firstIndex(of: candidate.lowercased()) {
                    let distance = abs(candidateRank - currentRank)
                    if distance < bestDistance {
                        bestDistance = distance
                        bestMatch = candidate
                    }
                }
            }
            if let bestMatch {
                return bestMatch
            }
        }

        if let preferred = targetModel.defaultEffort, supported.contains(preferred) {
            return preferred
        }
        return supported.first
    }

    /// Worktree vs. Local guard (`docs/SPEC.md` M-IOS-05):
    /// - Local sessions NEVER show `HEAD..worktree` or Apply to Local.
    /// - Worktree sessions expose Apply only when non-running, and show single-use receipt once applied.
    public static func worktreeApplyGate(session: CockpitSession) -> WorktreeApplyGateResult {
        guard session.workspaceMode == .worktree else {
            return .hidden
        }
        if session.worktreeApplied {
            return .alreadyApplied
        }
        if session.status == .running {
            return .blocked(reason: armilText("请等待当前轮次结束后再将 Worktree 改动应用到本地。", "Wait for the running turn to finish before applying worktree changes."))
        }
        return .allowed
    }

    /// Running `agy` Goal requires `confirmInterrupt=true` on `DELETE /goal`.
    public static func requiresInterruptConfirmToClearGoal(session: CockpitSession) -> Bool {
        session.goal?.active == true
            && session.status == .running
            && session.agentId == EngineKind.localAgy.rawValue
    }

    /// Workspace mode auto-lock for New Task (`docs/SPEC.md` M-IOS-06):
    /// Non-Git projects are locked to `.local`.
    public static func effectiveWorkspaceMode(requested: WorkspaceMode, project: ProjectSummary?) -> WorkspaceMode {
        guard let project else { return .local }
        return project.isGitRepo ? requested : .local
    }
}

// MARK: - Center-Origin Confirm Rail Logic (DESIGN.md §5 & SPEC.md §3)

public enum ConfirmRailOutcome: Equatable, Sendable {
    case none
    case approveOrAccept
    case denyOrFollowUp
}

public enum ConfirmRailLogic {
    public static let restPosition: Double = 0.50
    public static let approveThreshold: Double = 0.84
    public static let denyThreshold: Double = 0.16
    public static let voiceOverConfirmTimeoutSeconds: TimeInterval = 2.0

    public static func evaluateRelease(normalizedPosition: Double) -> ConfirmRailOutcome {
        let clamped = min(1.0, max(0.0, normalizedPosition))
        if clamped >= approveThreshold {
            return .approveOrAccept
        }
        if clamped <= denyThreshold {
            return .denyOrFollowUp
        }
        return .none
    }
}

// MARK: - Deep Link Router (M-IOS-07)

public enum DeepLinkEventKind: String, Equatable, Sendable {
    case approval
    case question
    case review
    case interrupted
    case goalAttention = "goal_attention"
    case delegationApproval = "delegation_approval"
    case unknown
}

public struct ArmilDeepLink: Equatable, Sendable {
    public let workItemId: String
    public let event: DeepLinkEventKind

    public init(workItemId: String, event: DeepLinkEventKind) {
        self.workItemId = workItemId
        self.event = event
    }

    public var prefersQueueLanding: Bool {
        switch event {
        case .approval, .question, .review, .delegationApproval:
            return true
        case .interrupted, .goalAttention, .unknown:
            return false
        }
    }
}

public enum DeepLinkRouter {
    /// Parses `armil://session/<workItemId>?event=<kind>` (`docs/PROTOCOL.md` §5).
    public static func parse(_ url: URL) -> ArmilDeepLink? {
        guard url.scheme?.lowercased() == "armil" else { return nil }
        guard url.host?.lowercased() == "session" else { return nil }

        let pathComponents = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let workItemId = pathComponents.first, !workItemId.isEmpty else {
            return nil
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let eventRaw = components?.queryItems?.first(where: { $0.name == "event" })?.value
        let event = eventRaw.flatMap(DeepLinkEventKind.init(rawValue:)) ?? .unknown

        return ArmilDeepLink(workItemId: workItemId, event: event)
    }
}

// MARK: - 7-Day Free Personal Signing Expiry Policy (M-IOS-01 & M-IOS-07)

public struct SigningExpiryStatus: Equatable, Sendable {
    public let isFreeTier: Bool
    public let daysRemaining: Int
    public let shouldShowBanner: Bool
    public let expiresAt: Date?

    public init(isFreeTier: Bool, daysRemaining: Int, shouldShowBanner: Bool, expiresAt: Date?) {
        self.isFreeTier = isFreeTier
        self.daysRemaining = daysRemaining
        self.shouldShowBanner = shouldShowBanner
        self.expiresAt = expiresAt
    }
}

public enum SigningExpiryPolicy {
    public static let freeProfileValidityDays = 7
    public static let warningThresholdDays = 2

    /// Evaluates whether the 7-day free-signing expiry banner should appear (`<= 2` days remaining on free tier).
    /// Always hidden for paid/TestFlight tiers (`signingTier != "free"`).
    public static func evaluate(
        buildTimestampISO8601: String?,
        signingTier: String?,
        now: Date = Date()
    ) -> SigningExpiryStatus {
        let tier = (signingTier ?? "free").lowercased()
        guard tier == "free" else {
            return SigningExpiryStatus(isFreeTier: false, daysRemaining: 365, shouldShowBanner: false, expiresAt: nil)
        }

        guard let raw = buildTimestampISO8601, !raw.isEmpty else {
            return SigningExpiryStatus(isFreeTier: true, daysRemaining: freeProfileValidityDays, shouldShowBanner: false, expiresAt: nil)
        }

        let formatter = ISO8601DateFormatter()
        guard let buildDate = formatter.date(from: raw) else {
            return SigningExpiryStatus(isFreeTier: true, daysRemaining: freeProfileValidityDays, shouldShowBanner: false, expiresAt: nil)
        }

        let expiresAt = buildDate.addingTimeInterval(TimeInterval(freeProfileValidityDays * 86_400))
        let remainingSeconds = expiresAt.timeIntervalSince(now)
        let daysRemaining = max(0, Int(ceil(remainingSeconds / 86_400.0)))
        let shouldShow = daysRemaining <= warningThresholdDays

        return SigningExpiryStatus(
            isFreeTier: true,
            daysRemaining: daysRemaining,
            shouldShowBanner: shouldShow,
            expiresAt: expiresAt
        )
    }
}

// MARK: - Offline Read-Only Snapshot Cache (Non-Secret Data Only)

public final class SnapshotCacheStore: @unchecked Sendable {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = caches.appendingPathComponent("armil_cockpit_snapshot.json")
        }
    }

    public func load() -> CockpitSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(CockpitSnapshot.self, from: data)
    }

    public func save(_ snapshot: CockpitSnapshot) {
        let targetURL = self.fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: targetURL, options: [.atomic])
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
