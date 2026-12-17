import Foundation

// MARK: - Cold Launch Two-Step Handshake Machine (M-IOS-01)

public enum ColdLaunchOutcome: Equatable, Sendable {
    case unpaired
    case authenticated(
        credentials: StoredCredentials,
        whoAmI: WhoAmIResponse,
        snapshot: CockpitSnapshot,
        latencyMs: Int,
        healthCapabilities: HealthCapabilities? = nil
    )
    case revoked(message: String)
    case offline(
        credentials: StoredCredentials,
        reason: String,
        cachedSnapshot: CockpitSnapshot?
    )
}

/// Unified health gate enforced across SWR startup, cold-launch handshake, SSE revalidation, and pairing.
public enum HealthValidationPolicy {
    public static func validate(_ response: HealthResponse) throws {
        guard response.protocolVersion >= 1 else {
            throw ArmilAPIError.unsupportedProtocolVersion(response.protocolVersion)
        }
        guard response.ok else {
            throw ArmilAPIError.serviceUnavailable(
                message: "Mac Core reported unhealthy health status (ok=false).",
                code: "CORE_UNHEALTHY"
            )
        }
    }
}

/// Manages per-execution pagination state for Live Chat so temporary session disappearance
/// (`attempt 1 -> session transiently missing -> attempt 2`) can NEVER re-attach stale turns.
public struct LiveChatPaginationState: Equatable, Sendable {
    public var executionKey: String = ""
    public var extraEarlierTurns: [SessionTurn] = []
    public var hasMoreEarlierOverride: Bool? = nil
    public var visibleTurnLimit: Int = 8

    public init() {}

    /// Reconciles execution identity (`"\(stageId):\(attempts)"`).
    /// Keeps `executionKey` intact across transient disappearance (`""`), and clears pagination state
    /// whenever a non-empty new key differs from the previously recorded `executionKey`.
    public mutating func reconcile(executionKey newKey: String) {
        guard !newKey.isEmpty else { return }
        if !executionKey.isEmpty && executionKey != newKey {
            extraEarlierTurns = []
            hasMoreEarlierOverride = nil
            visibleTurnLimit = 8
        }
        executionKey = newKey
    }

    public func mergedTurns(for session: CockpitSession) -> [SessionTurn] {
        let currentKey = "\(session.stageId):\(session.attempts)"
        var byRound: [Int: SessionTurn] = [:]
        if executionKey.isEmpty || executionKey == currentKey {
            for turn in extraEarlierTurns {
                byRound[turn.round] = turn
            }
        }
        for turn in session.turns {
            byRound[turn.round] = turn
        }
        return byRound.values.sorted(by: { $0.round < $1.round })
    }
}

public struct ColdLaunchHandshakeMachine: Sendable {
    private let api: ArmilAPIClientProtocol
    private let keychain: KeychainStoreProtocol

    public init(api: ArmilAPIClientProtocol, keychain: KeychainStoreProtocol) {
        self.api = api
        self.keychain = keychain
    }

    /// Executes the cold launch handshake concurrently (`health` + `whoami` + `cockpit?limit=1` in 1 parallel RTT
    /// instead of 3 sequential round-trips).
    /// On `401` (`DEVICE_TOKEN_REVOKED` or invalid token), immediately wipes Keychain and returns `.revoked`.
    /// Runs the cold-launch probe sequence.
    /// Pass `persistKeychainChanges: false` when driven by `AppState` so Keychain writes/clears
    /// execute ONLY AFTER `AppState` validates `authGeneration == startAuthGen`.
    public func run(
        cachedSnapshot: CockpitSnapshot? = nil,
        persistKeychainChanges: Bool = true
    ) async -> ColdLaunchOutcome {
        guard let credentials = try? keychain.loadCredentials() else {
            return .unpaired
        }

        let endpoint: ValidatedEndpoint
        do {
            endpoint = try EndpointValidator.validate(credentials.endpointOrigin)
        } catch {
            if persistKeychainChanges {
                try? keychain.clearCredentials()
            }
            return .unpaired
        }

        // Fire all 3 probes concurrently and consume completions in arrival order so fast 401 revocation
        // or fast /health failures terminate immediately without waiting for a slow /cockpit timeout.
        enum ProbeOutcome: Sendable {
            case health(Result<HealthCheckResult, Error>)
            case whoAmI(Result<WhoAmIResponse, Error>)
            case cockpit(Result<CockpitSnapshot, Error>)
        }

        enum GroupDecision: Sendable {
            case revoked(String)
            case offline(String)
            case completed(HealthCheckResult, WhoAmIResponse, Result<CockpitSnapshot, Error>)
        }

        let decision = await withTaskGroup(of: ProbeOutcome.self, returning: GroupDecision.self) { group in
            group.addTask {
                do { return .health(.success(try await api.checkHealth(endpoint: endpoint))) }
                catch { return .health(.failure(error)) }
            }
            group.addTask {
                do { return .whoAmI(.success(try await api.whoAmI(endpoint: endpoint, token: credentials.token))) }
                catch { return .whoAmI(.failure(error)) }
            }
            group.addTask {
                do { return .cockpit(.success(try await api.fetchCockpit(endpoint: endpoint, token: credentials.token, limit: 1))) }
                catch { return .cockpit(.failure(error)) }
            }

            var healthRes: Result<HealthCheckResult, Error>?
            var whoAmIRes: Result<WhoAmIResponse, Error>?
            var cockpitRes: Result<CockpitSnapshot, Error>?

            while let outcome = await group.next() {
                switch outcome {
                case .health(let res):
                    switch res {
                    case .success(let health):
                        do {
                            try HealthValidationPolicy.validate(health.response)
                            healthRes = .success(health)
                        } catch {
                            healthRes = .failure(error)
                            group.cancelAll()
                            return .offline(error.localizedDescription)
                        }
                    case .failure(let error):
                        healthRes = res
                        group.cancelAll()
                        return .offline(error.localizedDescription)
                    }
                case .whoAmI(let res):
                    whoAmIRes = res
                    if case .failure(let error) = res {
                        group.cancelAll()
                        if let apiErr = error as? ArmilAPIError, apiErr.isRevokedOrUnauthorized {
                            return .revoked(apiErr.localizedDescription)
                        }
                        return .offline(error.localizedDescription)
                    }
                case .cockpit(let res):
                    cockpitRes = res
                    if case .failure(let error) = res,
                       let apiErr = error as? ArmilAPIError,
                       apiErr.isRevokedOrUnauthorized {
                        group.cancelAll()
                        return .revoked(apiErr.localizedDescription)
                    }
                }
            }

            guard case .success(let health) = healthRes else {
                let reason = healthRes?.failureError?.localizedDescription ?? "Health probe cancelled"
                return .offline(reason)
            }
            guard case .success(let identity) = whoAmIRes else {
                let reason = whoAmIRes?.failureError?.localizedDescription ?? "Identity probe cancelled"
                return .offline(reason)
            }
            return .completed(health, identity, cockpitRes ?? .failure(CancellationError()))
        }

        switch decision {
        case .revoked(let message):
            if persistKeychainChanges {
                try? keychain.clearCredentials()
            }
            return .revoked(message: message)
        case .offline(let reason):
            return .offline(
                credentials: credentials,
                reason: reason,
                cachedSnapshot: cachedSnapshot
            )
        case .completed(let health, let whoAmI, let cockpitRes):
            // Refresh stored hostName once authentication is confirmed
            let updatedCredentials = StoredCredentials(
                endpointOrigin: credentials.endpointOrigin,
                token: credentials.token,
                deviceId: whoAmI.deviceId,
                deviceName: whoAmI.deviceName,
                hostName: whoAmI.hostName
            )
            if persistKeychainChanges && updatedCredentials != credentials {
                try? keychain.saveCredentials(updatedCredentials)
            }

            switch cockpitRes {
            case .success(let snapshot):
                return .authenticated(
                    credentials: updatedCredentials,
                    whoAmI: whoAmI,
                    snapshot: snapshot,
                    latencyMs: health.latencyMs,
                    healthCapabilities: health.response.capabilities
                )
            case .failure(let error):
                if let cachedSnapshot {
                    return .authenticated(
                        credentials: updatedCredentials,
                        whoAmI: whoAmI,
                        snapshot: cachedSnapshot,
                        latencyMs: health.latencyMs,
                        healthCapabilities: health.response.capabilities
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
}

private extension Result {
    var failureError: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

// MARK: - Scoped Approval Resolution Tombstone & Global SSE Event Filter

/// Scoped composite identity for a locally decided approval/question/start-approval.
/// Prevents cross-session numeric ID collisions (e.g. `"1"`, `"2"`) and prevents V3 `delegationStart`
/// tombstones from swallowing subsequent tool approvals emitted by the same delegation.
public enum ApprovalTombstoneKey: Hashable, Sendable {
    case toolApproval(workItemId: String, stageId: String, attempt: Int?, requestId: String)
    case question(workItemId: String, stageId: String, attempt: Int?, requestId: String)
    case childApproval(workItemId: String, childStageId: String, attempt: Int?, approvalId: String)
    case delegationStart(workItemId: String, delegationId: String, revision: Int?, runNo: Int?, attemptNo: Int?)

    public var workItemId: String {
        switch self {
        case .toolApproval(let wi, _, _, _),
             .question(let wi, _, _, _),
             .childApproval(let wi, _, _, _),
             .delegationStart(let wi, _, _, _, _):
            return wi
        }
    }
}

/// Prevents stale in-flight `/cockpit` or `/sessions/:id` responses from resurrecting
/// tool/delegation approvals or structured questions that the user has already decided locally.
/// In-flight decisions never expire via TTL; TTL begins ONLY once server confirmation completes.
public struct ApprovalResolutionGuard: Sendable {
    private enum EntryState: Sendable {
        case inFlight
        case confirmed(at: Date)
    }

    private var entries: [ApprovalTombstoneKey: EntryState] = [:]
    public let ttlSeconds: TimeInterval

    public init(ttlSeconds: TimeInterval = 30.0) {
        self.ttlSeconds = ttlSeconds
    }

    /// Marks an approval decision as actively in-flight (never expires by TTL until confirmed or cancelled).
    public mutating func beginResolution(_ key: ApprovalTombstoneKey) {
        entries[key] = .inFlight
    }

    /// Marks an approval decision as confirmed by Mac Core and starts the post-confirmation TTL window.
    public mutating func confirmResolution(_ key: ApprovalTombstoneKey, now: Date = Date()) {
        pruneExpired(now: now)
        entries[key] = .confirmed(at: now)
    }

    /// Removes a tombstone (used on deterministic rejection or rollback).
    public mutating func cancelResolution(_ key: ApprovalTombstoneKey) {
        entries.removeValue(forKey: key)
    }

    public mutating func clearAll() {
        entries.removeAll()
    }

    public mutating func activeKeys(for workItemId: String, now: Date = Date()) -> Set<ApprovalTombstoneKey> {
        pruneExpired(now: now)
        return Set(entries.keys.filter { $0.workItemId == workItemId })
    }

    public mutating func sanitizing(_ session: CockpitSession, now: Date = Date()) -> CockpitSession {
        let keys = activeKeys(for: session.workItemId, now: now)
        guard !keys.isEmpty else { return session }
        return session.applyingApprovalTombstones(keys)
    }

    private mutating func pruneExpired(now: Date) {
        entries = entries.filter { _, state in
            switch state {
            case .inFlight:
                return true
            case .confirmed(let confirmedAt):
                return now.timeIntervalSince(confirmedAt) < ttlSeconds
            }
        }
    }

    /// Returns `true` when Mac Core rejects a duplicate approval with HTTP 409 because the request
    /// was already allowed, denied, cancelled, or no longer pending (e.g. response dropped after Core committed).
    public static func isAlreadyResolvedConflict(_ error: ArmilAPIError) -> Bool {
        guard case .conflict(let message, _) = error else { return false }
        let lower = message.lowercased()
        let markers = [
            "已经允许",
            "已经拒绝",
            "已经作废",
            "没有这个审批请求",
            "already allowed",
            "already denied",
            "already approved",
            "already resolved",
            "already cancelled",
            "not pending",
        ]
        return markers.contains(where: { lower.contains($0) })
    }
}

public enum GlobalSSEAction: Equatable, Sendable {
    case ignore
    case immediateFullResync
    case resyncCockpit(hintWorkItemId: String?)
}

public enum GlobalSSEEventPolicy {
    /// Classifies global `/api/v1/events` messages so background engine/account scans and redundant audit
    /// events never trigger expensive full cockpit refreshes on cellular links.
    public static func classify(event: SSEEvent) -> GlobalSSEAction {
        if event.event == "reset" {
            return .immediateFullResync
        }
        let hint = GlobalSSEEventHint.parse(eventName: event.event, data: event.data)
        switch hint.eventType {
        case "cockpit.accounts.updated", "cockpit.engines.updated", "intervention.recorded":
            return .ignore
        default:
            return .resyncCockpit(hintWorkItemId: hint.workItemId)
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

public enum CollaborationV3Attention: Equatable, Sendable {
    case delegationStart(delegationId: String, title: String, reason: String?)
    case heldTask(delegationId: String, title: String, reason: String)
    case userTakeover(delegationId: String, title: String, status: String)
    case stopUnconfirmed(delegationId: String?, title: String?, detail: String?)
    case loopDetected(detail: String?)
    case readonlyBreach(delegationId: String, title: String, files: [String])
    case blocked(reason: String, detail: String?)

    public var id: String {
        switch self {
        case .delegationStart(let id, _, _): return "start:\(id)"
        case .heldTask(let id, _, let reason): return "hold:\(id):\(reason)"
        case .userTakeover(let id, _, let status): return "takeover:\(id):\(status)"
        case .stopUnconfirmed(let id, _, _): return "stop_unconfirmed:\(id ?? "chain")"
        case .loopDetected: return "loop_detected"
        case .readonlyBreach(let id, _, let files): return "breach:\(id):\(files.count)"
        case .blocked(let reason, _): return "blocked:\(reason)"
        }
    }

    public var delegationId: String? {
        switch self {
        case .delegationStart(let id, _, _),
             .heldTask(let id, _, _),
             .userTakeover(let id, _, _),
             .readonlyBreach(let id, _, _):
            return id
        case .stopUnconfirmed(let id, _, _):
            return id
        case .loopDetected, .blocked:
            return nil
        }
    }

    public var isUrgentStop: Bool {
        switch self {
        case .stopUnconfirmed, .loopDetected, .readonlyBreach:
            return true
        case .delegationStart, .heldTask, .userTakeover, .blocked:
            return false
        }
    }

    public var deepLinkEvent: DeepLinkEventKind {
        switch self {
        case .delegationStart: return .delegationStart
        case .userTakeover: return .delegationTakeover
        case .heldTask, .stopUnconfirmed, .loopDetected, .readonlyBreach, .blocked:
            return .delegationAttention
        }
    }

    public func badgeTitle(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .delegationStart: return language.t("委派待确认", "Confirm Delegation")
        case .heldTask: return language.t("子任务待处理", "Task On Hold")
        case .userTakeover: return language.t("由你接管", "Taken Over")
        case .stopUnconfirmed: return language.t("停止未确认", "Stop Unconfirmed")
        case .loopDetected: return language.t("疑似循环", "Loop Detected")
        case .readonlyBreach: return language.t("只读越界", "Readonly Breach")
        case .blocked(let reason, _): return CollaborationV3Formatter.blockedReasonTitle(reason, language: language)
        }
    }

    public func headline(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .delegationStart(_, let title, _):
            return language.t("确认启动协作子任务：\(title)", "Confirm delegation start: \(title)")
        case .heldTask(_, let title, _):
            return language.t("协作子任务已挂起：\(title)", "Delegation on hold: \(title)")
        case .userTakeover(_, let title, let status):
            if status.lowercased() == "completed" {
                return language.t("由你接管（已完成待回传）：\(title)", "Taken over (completed, ready to return): \(title)")
            }
            return language.t("由你接管中：\(title)", "Taken over by you: \(title)")
        case .stopUnconfirmed(_, let title, _):
            if let title, !title.isEmpty {
                return language.t("子任务停止尚未确认：\(title)", "Stop unconfirmed: \(title)")
            }
            return language.t("协作子任务停止尚未确认", "Delegation stop unconfirmed")
        case .loopDetected:
            return language.t("协作链触发循环保护，已暂停自动推进", "Collaboration loop detected; auto-advance paused")
        case .readonlyBreach(_, let title, let files):
            return language.t("只读子任务检测到 \(files.count) 处改动：\(title)", "Readonly task modified \(files.count) file(s): \(title)")
        case .blocked(let reason, _):
            return CollaborationV3Formatter.blockedReasonTitle(reason, language: language)
        }
    }

    public func detailText(language: ArmilLanguage = ArmilLanguageStore.current) -> String? {
        switch self {
        case .delegationStart(_, _, let reason):
            return reason
        case .heldTask(_, _, let reason):
            return reason
        case .userTakeover(_, _, let status):
            if status.lowercased() == "completed" {
                return language.t("可在子任务透视中继续追问、回传结论或交还主 Agent。", "Inspect to follow up, return findings, or hand back.")
            }
            return language.t("自动接力已交由你控制，可在透视中补充指令或交还。", "Auto-relay is under your control; inspect to guide or hand back.")
        case .stopUnconfirmed(_, _, let detail):
            return detail ?? language.t("请确认旧进程已停止后再继续推进或交还。", "Confirm the previous run stopped before proceeding.")
        case .loopDetected(let detail):
            return detail ?? language.t("请查看子任务历史后决定改派、接管或终止。", "Inspect attempts to reassign, take over, or cancel.")
        case .readonlyBreach(_, _, let files):
            return files.prefix(3).joined(separator: "、")
        case .blocked(_, let detail):
            return detail
        }
    }
}

public enum FocusQueueCardKind: Equatable, Sendable {
    case approval(PendingApproval)
    case syncingApproval
    case delegationApproval(DelegationPendingApproval)
    case delegationAttention(CollaborationV3Attention)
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
            if childApproval.isStartApproval && (childApproval.delegationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                return .syncingApproval
            }
            return .delegationApproval(childApproval)
        }
        if let collabAttention = CollaborationV3Policy.primaryAttention(for: session) {
            return .delegationAttention(collabAttention)
        }
        if session.collaboration?.hasUnidentifiedPendingItem == true {
            return .syncingApproval
        }
        if session.status == .waitingApproval {
            // Never fabricate a submittable approval using `stageId` as `requestId`;
            // render a non-actionable syncing card and fetch the authoritative session detail.
            return .syncingApproval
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
        case .approval, .syncingApproval, .delegationApproval, .delegationAttention: return .approval
        case .question, .waitingReply: return .question
        case .review: return .review
        case nil: return nil
        }
    }

    /// Returns Focus Stack Queue sessions ordered by urgency:
    /// 1. Tool Approval / Delegation Approval / Urgent V3 Attention, 2. Question / Takeover / Waiting Reply, 3. Ready for Review, then newest updatedAt first.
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
        case .approval, .syncingApproval, .delegationApproval: return 0
        case .delegationAttention(let attention):
            switch attention {
            case .delegationStart, .heldTask, .stopUnconfirmed, .loopDetected, .readonlyBreach:
                return 0
            case .userTakeover, .blocked:
                return 1
            }
        case .question, .waitingReply: return 1
        case .review: return 2
        case nil: return 99
        }
    }

    /// Strict `canAccept` guard mirroring Core (`docs/SPEC.md` M-IOS-05 & Collaboration V3 §3.2):
    /// - Blocked whenever `collaboration.deliveryGap` is non-empty (surfaces exact gap reason).
    /// - Allowed ONLY when `status == .readyReview`, no pending approval/question (including child delegation approvals),
    ///   no active Goal, no unconfirmed stop / held / user-taken-over V3 task, and server did not flag `canAccept == false`.
    public static func canAccept(session: CockpitSession) -> AcceptGateResult {
        if session.status == .accepted {
            return .blocked(reason: armilText("该会话已验收归档。", "Session is already accepted."))
        }
        if let gap = session.collaboration?.deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines), !gap.isEmpty {
            return .blocked(reason: gap)
        }
        if session.pendingApproval != nil {
            return .blocked(reason: armilText("请先处理待审批操作后再验收。", "Resolve the pending tool approval before accepting."))
        }
        if !(session.collaboration?.pendingApprovals.isEmpty ?? true) {
            return .blocked(reason: armilText("请先处理协作子任务的待审批操作后再验收。", "Resolve pending child delegation approvals before accepting."))
        }
        if session.collaboration?.hasUnidentifiedPendingItem == true {
            return .blocked(reason: armilText("协作审批信息同步中，请等待同步完成后再验收。", "Collaboration approval details are still syncing — wait before accepting."))
        }
        if let attention = CollaborationV3Policy.acceptBlockingAttention(for: session) {
            return .blocked(reason: attention.headline())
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
    /// so the active session's agent stays visible as the current selection. Preserves `sortOrder`.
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

    /// Running inferred-sync Goal (such as `agy`) requires `confirmInterrupt=true` on `DELETE /goal`.
    public static func requiresInterruptConfirmToClearGoal(session: CockpitSession, agent: AgentDescriptor? = nil) -> Bool {
        SessionCapabilityPolicy.requiresInterruptConfirmToClearGoal(session: session, agent: agent)
    }

    /// Workspace mode auto-lock for New Task (`docs/SPEC.md` M-IOS-06):
    /// Non-Git projects are locked to `.local`.
    public static func effectiveWorkspaceMode(requested: WorkspaceMode, project: ProjectSummary?) -> WorkspaceMode {
        guard let project else { return .local }
        return project.isGitRepo ? requested : .local
    }
}

// MARK: - Capability-Driven Multi-Agent UI Policies (`IOS-MA-02` / `IOS-MA-03` / `IOS-MA-04`)

public enum SessionCapabilityPolicy {
    /// Whether the Goal Mode UI should be offered for this agent.
    /// Falls back to `true` for legacy Core snapshots lacking `capabilities`.
    public static func supportsGoalMode(agent: AgentDescriptor?) -> Bool {
        guard let caps = agent?.capabilities else { return true }
        return caps.goalMode != GoalModeCapability.none
    }

    /// Whether Goal Mode supports pause/resume controls.
    public static func supportsGoalPauseResume(session: CockpitSession, agent: AgentDescriptor? = nil) -> Bool {
        if let cap = session.goal?.capabilities {
            return cap.canPauseResume
        }
        let engine = agent?.resolvedEngine ?? session.agentId
        return engine == "codex" || engine == EngineKind.localCodex.rawValue
    }

    /// Whether Goal Mode accepts an optional token budget input.
    public static func supportsGoalTokenBudget(session: CockpitSession, agent: AgentDescriptor? = nil) -> Bool {
        if let cap = session.goal?.capabilities {
            return cap.supportsTokenBudget
        }
        let engine = agent?.resolvedEngine ?? session.agentId
        return engine == "codex" || engine == EngineKind.localCodex.rawValue
    }

    /// Running inferred-sync Goal (e.g. `agy`) requires `confirmInterrupt=true` when clearing while active.
    public static func requiresInterruptConfirmToClearGoal(session: CockpitSession, agent: AgentDescriptor? = nil) -> Bool {
        guard session.goal?.active == true, session.status == .running else { return false }
        if let stateSync = session.goal?.capabilities?.stateSync {
            return stateSync == "inferred"
        }
        let engine = agent?.resolvedEngine ?? session.agentId
        return engine == "agy" || engine == EngineKind.localAgy.rawValue
    }

    /// Available permission modes filtered strictly by `capabilities.permissionModes` when present.
    public static func availablePermissionModes(for agent: AgentDescriptor?) -> [PermissionMode] {
        guard let declared = agent?.capabilities?.permissionModes, !declared.isEmpty else {
            return PermissionMode.allCases
        }
        var modes: [PermissionMode] = []
        for raw in declared {
            if let mode = PermissionMode(rawValue: raw), !modes.contains(mode) {
                modes.append(mode)
            }
        }
        return modes.isEmpty ? PermissionMode.allCases : modes
    }

    /// Picks a safe default permission mode allowed by the agent.
    public static func defaultPermissionMode(for agent: AgentDescriptor?) -> PermissionMode {
        let allowed = availablePermissionModes(for: agent)
        if let preferred = agent?.permissionMode, allowed.contains(preferred) {
            return preferred
        }
        if allowed.contains(.auto) {
            return .auto
        }
        return allowed.first ?? .auto
    }

    /// Pi / OMP engines expose only `["auto"]` with `hostApproval == .none` (L3 Git snapshot audit).
    public static func showsL3SnapshotPermissionHint(for agent: AgentDescriptor?) -> Bool {
        guard let caps = agent?.capabilities else { return false }
        let modes = availablePermissionModes(for: agent)
        return modes == [.auto] && caps.hostApproval == HostApprovalCapability.none
    }

    /// Resolved effort levels for a session/model, honoring `capabilities.effort`.
    public static func supportedEfforts(
        session: CockpitSession? = nil,
        agent: AgentDescriptor? = nil,
        model: ModelDescriptor? = nil
    ) -> [String] {
        let sessionEfforts = session?.effortSupported ?? []
        let modelEfforts = model?.supportedEfforts ?? []
        if let caps = agent?.capabilities, !caps.effort {
            // Respect explicit runtime effort list only if Core provided one; otherwise hide.
            return sessionEfforts
        }
        if !sessionEfforts.isEmpty {
            return sessionEfforts
        }
        return modelEfforts
    }

    /// Resolved service tier options (`priority` / `fast` / `ultrafast`) for a session or new task model.
    public static func supportedServiceTiers(
        session: CockpitSession? = nil,
        agent: AgentDescriptor? = nil,
        model: ModelDescriptor? = nil
    ) -> [SessionServiceTierOption] {
        let sessionTiers = session?.serviceTier?.supported ?? []
        if !sessionTiers.isEmpty {
            return sessionTiers
        }
        let modelTiers = model?.serviceTiers ?? []
        if !modelTiers.isEmpty {
            return modelTiers
        }
        if agent?.capabilities?.serviceTier == true, let requested = session?.serviceTier?.requested, !requested.isEmpty {
            return [SessionServiceTierOption(id: requested, name: requested.capitalized)]
        }
        return []
    }

    /// Whether 5H/7D quota progress bars should be displayed for an engine/account.
    /// Strictly `true` only for `full-isolated` (or legacy Core where `accountPool == nil`) when quota windows exist.
    /// Never shows empty 5H/7D bars for `env-profiles` (e.g. `dsh`) or `host-only` (e.g. `omp`, `custom:*`).
    public static func shouldShowQuotaBars(
        accountPool: AccountPoolCapability?,
        quota: CockpitEngineQuota?
    ) -> Bool {
        guard let windows = quota?.windows, !windows.isEmpty else { return false }
        switch accountPool {
        case .fullIsolated, .none:
            return true
        case .envProfiles, .hostOnly, .other:
            return false
        }
    }
}

// MARK: - Searchable Agent Filter & Handoff Partitioning (`IOS-MA-03`)

public struct HandoffAgentSections: Equatable, Sendable {
    public let current: AgentDescriptor?
    public let previouslyParticipated: [AgentDescriptor]
    public let otherEnabled: [AgentDescriptor]

    public var isEmpty: Bool {
        current == nil && previouslyParticipated.isEmpty && otherEnabled.isEmpty
    }
}

public enum AgentPickerPolicy {
    /// Threshold above which the searchable input bar automatically appears (`IOS-MA-03`).
    public static let searchBarThreshold = 4

    public static func shouldShowSearchBar(agentCount: Int) -> Bool {
        agentCount > searchBarThreshold
    }

    /// Matches displayName, shortName, name, resolvedEngine, id, and category (case-insensitive).
    public static func filter(agents: [AgentDescriptor], query: String) -> [AgentDescriptor] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return agents }
        return agents.filter { agent in
            agent.preferredDisplayName.lowercased().contains(needle)
                || (agent.displayName?.lowercased().contains(needle) ?? false)
                || (agent.shortName?.lowercased().contains(needle) ?? false)
                || agent.name.lowercased().contains(needle)
                || agent.resolvedEngine.lowercased().contains(needle)
                || agent.id.lowercased().contains(needle)
                || (agent.category?.lowercased().contains(needle) ?? false)
        }
    }

    /// Partitions eligible handoff agents into: Current, Previously Participated (`nativeAgents`), and Other Enabled.
    public static func partitionForHandoff(
        agents: [AgentDescriptor],
        session: CockpitSession
    ) -> HandoffAgentSections {
        var current: AgentDescriptor?
        var participated: [AgentDescriptor] = []
        var others: [AgentDescriptor] = []

        for agent in agents {
            if agent.id == session.agentId {
                current = agent
            } else if session.nativeAgents[agent.id] != nil {
                participated.append(agent)
            } else {
                others.append(agent)
            }
        }
        return HandoffAgentSections(
            current: current,
            previouslyParticipated: participated,
            otherEnabled: others
        )
    }

    /// Whether handing off to this agent can use native session resume (as opposed to 16K summary briefing).
    public static func canNativeResume(agent: AgentDescriptor, in session: CockpitSession) -> Bool {
        guard session.nativeAgents[agent.id] != nil else { return false }
        guard let cap = agent.capabilities?.nativeResume else { return true }
        return cap != NativeResumeCapability.none
    }
}

// MARK: - Collaboration Preset Slot Matching (`IOS-MA-04`)

public struct MatchedCollaborationPreset: Equatable, Sendable {
    public let reviewers: [CollaborationReviewerSpec]
    public let skippedEngines: [String]
}

public enum CollaborationPresetMatcher {
    /// Resolves a `CollaborationPreset`'s slots against the project's currently enabled agents.
    /// - If `slot.agentId` is explicitly specified and enabled, uses it.
    /// - Otherwise picks the first enabled agent whose `resolvedEngine` matches `slot.engine`
    ///   (preferring an agent different from `currentAgentId` when multiple agents share an engine).
    /// - Records any unmatched slot engines in `skippedEngines` so UI can show a gentle notice.
    public static func match(
        preset: CollaborationPreset,
        eligibleAgents: [AgentDescriptor],
        currentAgentId: String? = nil
    ) -> MatchedCollaborationPreset {
        var reviewers: [CollaborationReviewerSpec] = []
        var skipped: [String] = []
        var usedAgentIds: Set<String> = []

        for slot in preset.slots {
            if reviewers.count >= 4 { break }
            let matchedAgent: AgentDescriptor? = {
                if let explicitId = slot.agentId, !explicitId.isEmpty {
                    return eligibleAgents.first(where: { $0.id == explicitId })
                }
                let normalizedTarget = slot.engine.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let sameEngine = eligibleAgents.filter { agent in
                    agent.resolvedEngine.lowercased() == normalizedTarget
                        || (normalizedTarget == "claude-code" && agent.resolvedEngine.lowercased() == "claude")
                }
                if let unusedOther = sameEngine.first(where: { !usedAgentIds.contains($0.id) && $0.id != currentAgentId }) {
                    return unusedOther
                }
                if let unusedAny = sameEngine.first(where: { !usedAgentIds.contains($0.id) }) {
                    return unusedAny
                }
                return sameEngine.first
            }()

            if let agent = matchedAgent {
                usedAgentIds.insert(agent.id)
                reviewers.append(
                    CollaborationReviewerSpec(
                        agentId: agent.id,
                        model: slot.model,
                        effort: slot.effort,
                        focus: slot.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : slot.role
                    )
                )
            } else {
                skipped.append(slot.engine)
            }
        }

        return MatchedCollaborationPreset(reviewers: reviewers, skippedEngines: skipped)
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
    case delegationStart = "delegation_start"
    case delegationAttention = "delegation_attention"
    case delegationTakeover = "delegation_takeover"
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
        case .approval, .question, .review, .delegationApproval, .delegationStart, .delegationAttention, .delegationTakeover:
            return true
        case .interrupted, .goalAttention, .unknown:
            return false
        }
    }
}

// MARK: - Collaboration 3.0 Policies & Display Formatters (§3.2, §4.1, §5.2, §7.2)

public enum CollaborationV3Policy {
    /// Detects the highest-priority V3 collaboration attention state that requires the user ("Needs Me" / 等我).
    public static func primaryAttention(for session: CockpitSession) -> CollaborationV3Attention? {
        guard let collab = session.collaboration else { return nil }
        let delegations = collab.delegations

        // 1. Stop unconfirmed (highest safety urgency)
        if let unconfirmed = delegations.first(where: { $0.status.lowercased() == "stop_unconfirmed" && $0.task?.waived != true }) {
            return .stopUnconfirmed(delegationId: unconfirmed.id, title: unconfirmed.title, detail: collab.blockedDetail ?? unconfirmed.error)
        }
        if collab.blockedReason == "stop_unconfirmed" {
            return .stopUnconfirmed(delegationId: nil, title: nil, detail: collab.blockedDetail)
        }

        // 2. Readonly breach (undelivered)
        if let breached = delegations.first(where: {
            $0.deliveredToParent != true && !($0.readonlyBreachFiles?.isEmpty ?? true) && $0.task?.waived != true
        }) {
            return .readonlyBreach(delegationId: breached.id, title: breached.title, files: breached.readonlyBreachFiles ?? [])
        }

        // 3. Pending start approval not already surfaced via `pendingApprovals`
        if let pendingStart = delegations.first(where: {
            $0.startApprovalStatus == "pending" && $0.task?.waived != true && $0.task?.stopping != true
        }) {
            return .delegationStart(
                delegationId: pendingStart.id,
                title: pendingStart.title,
                reason: pendingStart.task?.hold ?? pendingStart.triggerReason
            )
        }

        // 4. Held V3 task (`task.hold`)
        if let held = delegations.first(where: { d in
            guard let t = d.task, t.waived != true, t.stopping != true else { return false }
            return !(t.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }) {
            return .heldTask(
                delegationId: held.id,
                title: held.title,
                reason: held.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            )
        }

        // 5. Loop detected
        if collab.blockedReason == "loop_detected" {
            return .loopDetected(detail: collab.blockedDetail)
        }

        // 6. User-taken-over V3 task (`owner == "user"` and not yet returned/waived)
        if let takenOver = delegations.first(where: { d in
            guard let t = d.task, t.waived != true else { return false }
            return t.owner == "user" && d.deliveredToParent != true
        }) {
            return .userTakeover(delegationId: takenOver.id, title: takenOver.title, status: takenOver.status)
        }

        // 7. Other blocked chain states (`consecutive_failures`, `rate_limited`, `limit_reached`)
        if let reason = collab.blockedReason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            return .blocked(reason: reason, detail: collab.blockedDetail)
        }

        return nil
    }

    /// Returns an attention condition that blocks session acceptance even if `deliveryGap` was omitted.
    public static func acceptBlockingAttention(for session: CockpitSession) -> CollaborationV3Attention? {
        guard let attention = primaryAttention(for: session) else { return nil }
        switch attention {
        case .stopUnconfirmed, .delegationStart, .heldTask, .loopDetected, .userTakeover, .readonlyBreach:
            return attention
        case .blocked:
            return nil
        }
    }

    /// Mirrors Core `http.ts` (`POST /api/v1/stages/:childStageId/input` V3 check):
    /// Supports supplementing while running, OR multi-turn follow-up when `task.owner == "user"` and status is `completed` / `needs_clarification`.
    public static func canSupplementChildInput(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else {
            return delegation.isActive
        }
        if delegation.deliveredToParent == true { return false }
        if !(t.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) { return false }
        if t.stopping == true || t.stopped == true || t.waived == true { return false }
        let lower = delegation.status.lowercased()
        if lower == "running" { return true }
        if t.owner == "user" && (lower == "completed" || lower == "needs_clarification") {
            return true
        }
        return false
    }

    /// Mirrors Desktop `collaboration-inspector.ts` `canReturn` predicate.
    public static func canReturnResult(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else { return false }
        guard t.owner == "user" else { return false }
        guard delegation.status.lowercased() == "completed" else { return false }
        guard !(delegation.conclusion?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) else { return false }
        guard delegation.execution != nil else { return false }
        guard t.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true else { return false }
        guard delegation.deliveredToParent != true, t.waived != true else { return false }
        return delegation.mode == "write" || delegation.readonlyVerification == "clean"
    }

    /// Mirrors Desktop `collaboration-inspector.ts` `canWaive` predicate.
    public static func canWaive(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else { return false }
        if t.waived == true { return false }
        let hasHold = !(t.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return delegation.isTerminal && (t.origin != "auto" || hasHold)
    }

    public static func canStopRelay(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else { return false }
        return delegation.isActive && t.relayStopped != true && t.stopping != true && t.waived != true
    }

    public static func canCancel(delegation: CollaborationDelegation) -> Bool {
        guard delegation.isActive else { return false }
        return delegation.task?.stopping != true && delegation.task?.waived != true
    }

    public static func canTakeover(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else { return false }
        return t.owner != "user" && t.waived != true && t.stopping != true && delegation.deliveredToParent != true
            && (delegation.isActive || !(t.hold?.isEmpty ?? true))
    }

    public static func canHandback(delegation: CollaborationDelegation) -> Bool {
        guard let t = delegation.task else { return false }
        return t.owner == "user" && t.waived != true && t.stopping != true && delegation.deliveredToParent != true
    }

    /// Mirrors Desktop `collaboration-inspector.ts` reassign candidate filtering:
    /// - Route must be available (`unavailable == nil`).
    /// - Protection tier must satisfy `route.tier <= task.minProtection` (1 strongest, 3 weakest).
    /// - Must respect `policy.allowedAgentIds` / `policy.excludedAgentIds` / `policy.allowedRoutes`.
    /// - When `task.slot != nil`, must satisfy `task.locks` (`agentId`, `model`, `effort`, `accountId`, `routeLabel`).
    public static func filterReassignCandidates(
        routes: [CollaborationRoute],
        policy: SessionCollaborationPolicy?,
        task: CollaborationTask
    ) -> [CollaborationRoute] {
        let excludedAgents = Set(policy?.excludedAgentIds ?? [])
        let allowedAgents: Set<String>? = policy?.allowedAgentIds.map(Set.init)
        let allowedRoutesByAgent = policy?.allowedRoutes ?? [:]
        let locks = (task.slot != nil) ? task.locks : nil

        return routes.filter { route in
            guard route.isAvailable else { return false }
            guard route.tier <= task.minProtection else { return false }
            if excludedAgents.contains(route.agentId) { return false }
            if let allowedAgents, !allowedAgents.contains(route.agentId) { return false }
            if let explicitRoutes = allowedRoutesByAgent[route.agentId], !explicitRoutes.isEmpty,
               !explicitRoutes.contains(route.id) {
                return false
            }
            if let locks {
                if let lockedAgent = locks.agentId, !lockedAgent.isEmpty, route.agentId != lockedAgent { return false }
                if let lockedModel = locks.model, !lockedModel.isEmpty, route.model != lockedModel { return false }
                if let lockedEffort = locks.effort, !lockedEffort.isEmpty, route.effort != lockedEffort { return false }
                if let lockedAccount = locks.accountId, !lockedAccount.isEmpty, route.accountId != lockedAccount { return false }
                if let lockedRoute = locks.routeLabel, !lockedRoute.isEmpty, route.routeLabel != lockedRoute { return false }
            }
            return true
        }
    }
}

public enum CollaborationV3Formatter {
    private static func formatModelEffort(model: String?, effort: String?, language: ArmilLanguage) -> String {
        let cleanedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let m: String
        if cleanedModel.isEmpty {
            m = ""
        } else if cleanedModel.lowercased() == "default" {
            m = language.t("引擎默认", "Engine Default")
        } else {
            m = cleanedModel
        }
        let cleanedEffort = effort?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !m.isEmpty && !cleanedEffort.isEmpty {
            return "\(m) · \(cleanedEffort)"
        }
        return !m.isEmpty ? m : cleanedEffort
    }

    /// Mirrors Desktop `delegation-ui.ts` model fact presentation:
    /// - Unstarted (`execution == nil`): `拟用 …` / `等待启动` or `拟用 … · 实际未确认`.
    /// - Started without `reportedModel`: `请求 … · 实际未确认`.
    /// - Started matching `reportedModel == requested`: `已确认 …`.
    /// - Started diverging: `请求 … · 引擎报告 …`.
    public static func modelSummary(
        for delegation: CollaborationDelegation,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        let planned = formatModelEffort(
            model: delegation.task?.route?.model ?? delegation.targetModel ?? delegation.model,
            effort: delegation.task?.route?.effort ?? delegation.targetEffort,
            language: language
        )
        guard let exec = delegation.execution else {
            let lower = delegation.status.lowercased()
            if lower == "queued" || delegation.startApprovalStatus == "pending" {
                return planned.isEmpty
                    ? language.t("等待启动", "Waiting to start")
                    : language.t("拟用 \(planned)", "Planned \(planned)")
            }
            return planned.isEmpty
                ? language.t("实际未确认", "Actual unconfirmed")
                : language.t("拟用 \(planned) · 实际未确认", "Planned \(planned) · Unconfirmed")
        }

        let requested = formatModelEffort(
            model: exec.requestedModel ?? delegation.targetModel ?? delegation.model,
            effort: exec.requestedEffort ?? delegation.targetEffort,
            language: language
        )
        let reportedModel = exec.reportedModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if reportedModel.isEmpty {
            return requested.isEmpty
                ? language.t("实际未确认", "Actual unconfirmed")
                : language.t("请求 \(requested) · 实际未确认", "Requested \(requested) · Unconfirmed")
        }
        let reported = formatModelEffort(model: reportedModel, effort: exec.reportedEffort, language: language)
        if !requested.isEmpty && reported == requested {
            return language.t("已确认 \(reported)", "Confirmed \(reported)")
        }
        if !requested.isEmpty {
            return language.t("请求 \(requested) · 引擎报告 \(reported)", "Requested \(requested) · Engine reported \(reported)")
        }
        return language.t("引擎报告 \(reported)", "Engine reported \(reported)")
    }

    /// Mirrors Desktop `delegation-ui.ts` route/account label presentation:
    /// Always explicitly tags local route/account info with `（上游未确认）` so users never confuse local config with upstream proof.
    public static func routeSummary(
        for delegation: CollaborationDelegation,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        let account = (delegation.execution?.accountLabel ?? delegation.task?.route?.accountLabel)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let route = (delegation.execution?.routeLabel ?? delegation.task?.route?.routeLabel)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var parts: [String] = []
        if !account.isEmpty { parts.append(account) }
        if !route.isEmpty && route != account { parts.append(route) }
        guard !parts.isEmpty else {
            return language.t("渠道未确认", "Channel unconfirmed")
        }
        let joined = parts.joined(separator: " · ")
        return language.t("\(joined)（上游未确认）", "\(joined) (Upstream unconfirmed)")
    }

    public static func tokenCountText(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
    }

    public static func durationText(ms: Int, language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        if ms < 1_000 {
            return "\(ms)ms"
        }
        let seconds = Double(ms) / 1_000.0
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        let mins = Int(seconds) / 60
        let rem = Int(seconds) % 60
        return language.t("\(mins)分\(rem)秒", "\(mins)m \(rem)s")
    }

    /// Mirrors Desktop `collaboration-inspector.ts` attempt usage rules:
    /// - No `execution`: terminal cancelled/failed → `未启动（不计执行）`, else `尚未启动`.
    /// - Missing tokens: MUST display `未知`, NEVER `0`!
    public static func attemptUsageText(
        for delegation: CollaborationDelegation,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        guard let exec = delegation.execution else {
            let lower = delegation.status.lowercased()
            if lower == "cancelled" || lower == "failed" {
                return language.t("未启动（不计执行）", "Not started (uncounted)")
            }
            return language.t("尚未启动", "Not started")
        }
        let inTok = (exec.inputTokens ?? 0) > 0 ? exec.inputTokens : nil
        let outTok = (exec.outputTokens ?? 0) > 0 ? exec.outputTokens : nil

        var parts: [String] = []
        if inTok != nil || outTok != nil {
            var tokenPieces: [String] = []
            if let inTok {
                tokenPieces.append(language.t("输入 \(tokenCountText(inTok))", "In \(tokenCountText(inTok))"))
            }
            if let outTok {
                tokenPieces.append(language.t("输出 \(tokenCountText(outTok))", "Out \(tokenCountText(outTok))"))
            }
            parts.append(language.t("用量 \(tokenPieces.joined(separator: " · ")) tokens", "Usage \(tokenPieces.joined(separator: " · ")) tokens"))
        } else {
            parts.append(language.t("用量 未知", "Usage unknown"))
        }
        if let dur = exec.durationMs, dur > 0 {
            parts.append(language.t("耗时 \(durationText(ms: dur, language: language))", "Duration \(durationText(ms: dur, language: language))"))
        }
        return parts.joined(separator: " · ")
    }

    /// Mirrors Desktop `collaboration-inspector.ts` chain usage summary:
    /// - `startedCount <= 0` → `尚未启动`
    /// - `measuredAttempts <= 0` or no positive tokens → `未知` (NEVER `0`)
    /// - `unknownAttempts > 0` → appends `（另有 N 次未知）`
    public static func chainUsageText(
        for summary: ChainExecutionSummary,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        if summary.startedCount <= 0 {
            return language.t("尚未启动", "Not started")
        }
        let u = summary.usage
        let inTok = (u.inputTokens ?? 0) > 0 ? u.inputTokens : nil
        let outTok = (u.outputTokens ?? 0) > 0 ? u.outputTokens : nil
        if u.measuredAttempts <= 0 || (inTok == nil && outTok == nil) {
            return language.t("未知", "Unknown")
        }
        var pieces: [String] = []
        if let inTok {
            pieces.append(language.t("输入 \(tokenCountText(inTok))", "In \(tokenCountText(inTok))"))
        }
        if let outTok {
            pieces.append(language.t("输出 \(tokenCountText(outTok))", "Out \(tokenCountText(outTok))"))
        }
        let base = "\(pieces.joined(separator: " · ")) tokens"
        if u.unknownAttempts > 0 {
            return language.t("\(base)（另有 \(u.unknownAttempts) 次未知）", "\(base) (\(u.unknownAttempts) unknown)")
        }
        return base
    }

    public static func chainHeaderText(
        summary: ChainExecutionSummary,
        activeRecoveries: Int? = nil,
        maxRecoveries: Int? = nil,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        var parts: [String] = [
            language.t("委派 \(summary.used)/\(summary.limit)", "Delegations \(summary.used)/\(summary.limit)")
        ]
        if let activeRecoveries, let maxRecoveries {
            parts.append(language.t("恢复 \(activeRecoveries)/\(maxRecoveries)", "Recoveries \(activeRecoveries)/\(maxRecoveries)"))
        }
        parts.append(language.t("共启动 \(summary.startedCount) 次", "\(summary.startedCount) run(s)"))
        let usageStr = chainUsageText(for: summary, language: language)
        parts.append(language.t("用量 \(usageStr)", "Usage \(usageStr)"))
        return parts.joined(separator: " · ")
    }

    /// Formats control log actor identifiers (`mobile:*` → `你（移动端）`).
    public static func actorDisplayName(_ actor: String, language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        if actor == "core" { return language.t("核心", "Core") }
        if actor.hasPrefix("agent:") { return language.t("主 Agent", "Main Agent") }
        if actor.hasPrefix("mobile:") { return language.t("你（移动端）", "You (Mobile)") }
        return language.t("你", "You")
    }

    public static func originDisplayName(_ origin: String, language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch origin {
        case "auto": return language.t("主 Agent 按需自主委派", "Main agent autonomous delegation")
        case "review": return language.t("交付复核", "Delivery review")
        case "user": return language.t("你指定的协作要求", "User-requested collaboration")
        case "manual": return language.t("手动派发", "Manual dispatch")
        default: return origin
        }
    }

    public static func blockedReasonTitle(_ reason: String, language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch reason {
        case "stop_unconfirmed": return language.t("停止未确认", "Stop Unconfirmed")
        case "loop_detected": return language.t("检测到疑似循环", "Loop Detected")
        case "limit_reached": return language.t("已达协作上限", "Chain Limit Reached")
        case "consecutive_failures": return language.t("连续失败已暂停", "Paused After Failures")
        case "rate_limited": return language.t("额度限流等待中", "Rate Limited")
        default: return reason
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
    private let ioQueue = DispatchQueue(label: "dev.armil.snapshot-cache", qos: .utility)
    private let stateLock = NSLock()
    private var clearGeneration: UInt64 = 0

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
        ioQueue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return nil }
            return try? JSONDecoder().decode(CockpitSnapshot.self, from: data)
        }
    }

    public func save(_ snapshot: CockpitSnapshot) {
        let targetURL = self.fileURL
        let gen = stateLock.withLock { clearGeneration }
        ioQueue.async { [weak self] in
            guard let self else { return }
            let stillValid = self.stateLock.withLock { self.clearGeneration == gen }
            guard stillValid else { return }
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let stillValidBeforeWrite = self.stateLock.withLock { self.clearGeneration == gen }
            guard stillValidBeforeWrite else { return }
            try? data.write(to: targetURL, options: [.atomic])
        }
    }

    public func clear() {
        stateLock.withLock { clearGeneration &+= 1 }
        let targetURL = self.fileURL
        ioQueue.sync {
            try? FileManager.default.removeItem(at: targetURL)
        }
    }
}
