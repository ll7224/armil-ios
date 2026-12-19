import Foundation

// MARK: - Cold Launch Two-Step Handshake Machine (M-IOS-01)

public enum ColdLaunchOutcome: Equatable, Sendable {
    case unpaired
    case authenticated(
        credentials: StoredCredentials,
        whoAmI: WhoAmIResponse,
        snapshot: CockpitSnapshot,
        latencyMs: Int,
        healthCapabilities: HealthCapabilities? = nil,
        healthHostId: String? = nil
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

/// Pure, testable formatter for pairing errors including `409 PAIRING_SCOPE_MISMATCH`.
public enum PairingErrorFormatter {
    public static func format(
        _ error: ArmilAPIError,
        endpoint: String? = nil,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        switch error {
        case .invalidEndpoint(let validationError):
            return validationError.localizedDescription
        case .serviceUnavailable(let message, _):
            return language.t("主机返回 503 服务不可用：\(message)", "Host returned 503 Service Unavailable: \(message)")
        case .networkUnavailable(let detail):
            let trimmedEndpoint = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let validated = try? EndpointValidator.validateStoredEndpoint(trimmedEndpoint), validated.isLoopback {
                #if !targetEnvironment(simulator) && os(iOS)
                return language.t(
                    "真机无法连接本机回环地址（\(validated.origin)），请填写 Mac 的 Tailscale HTTPS 域名（https://<mac>.ts.net）。",
                    "Cannot connect to loopback address (\(validated.origin)) from a physical iPhone. Use your Mac's Tailscale HTTPS origin (https://<mac>.ts.net)."
                )
                #endif
            }
            if !trimmedEndpoint.isEmpty {
                return language.t("连接 \(trimmedEndpoint) 网络异常：\(detail)", "Network error reaching \(trimmedEndpoint): \(detail)")
            }
            return language.t("网络异常：\(detail)", "Network error: \(detail)")
        case .conflict(_, let code):
            if code == "PAIRING_SCOPE_MISMATCH" {
                return language.t(
                    "该配对码仅限远端 Mac 桌面端使用，请在目标 Mac 切换至“手机伴侣”重新生成二维码",
                    "This pairing code is for remote Mac desktop only. Switch to \"Mobile Companion\" on the target Mac and generate a new QR code."
                )
            }
            if code == "PAIRING_CODE_EXPIRED" || code == "PAIRING_CODE_USED" {
                return language.t("配对码已过期或已使用（409），请在 Mac 端重新生成。", "Pairing code expired or already used (409). Generate a new code on your Mac.")
            }
            return language.t("配对码已过期或已使用（409）。", "Pairing code expired or already used (409).")
        case .unauthorized, .deviceTokenRevoked:
            return language.t("配对码无效（401），请核对 Mac 端显示的配对码。", "Invalid pairing code (401). Double-check the code shown on your Mac.")
        case .rateLimited:
            return language.t("配对尝试过于频繁（429），请稍后再试。", "Too many pairing attempts (429). Wait a moment before trying again.")
        default:
            return error.localizedDescription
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
        persistKeychainChanges: Bool = true,
        keychainAccount: String = KeychainStore.legacyPrimaryAccount
    ) async -> ColdLaunchOutcome {
        guard let credentials = try? keychain.loadCredentials(account: keychainAccount) else {
            return .unpaired
        }

        let endpoint: ValidatedEndpoint
        do {
            endpoint = try EndpointValidator.validateStoredEndpoint(credentials.endpointOrigin)
        } catch {
            if persistKeychainChanges {
                try? keychain.clearCredentials(account: keychainAccount)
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
                        if let apiErr = error as? ArmilAPIError, apiErr.isConfirmedTokenInvalidation {
                            return .revoked(apiErr.localizedDescription)
                        }
                        return .offline(error.localizedDescription)
                    }
                case .cockpit(let res):
                    cockpitRes = res
                    if case .failure(let error) = res,
                       let apiErr = error as? ArmilAPIError,
                       apiErr.isConfirmedTokenInvalidation {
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
                try? keychain.clearCredentials(account: keychainAccount)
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
                try? keychain.saveCredentials(updatedCredentials, account: keychainAccount)
            }

            switch cockpitRes {
            case .success(let snapshot):
                return .authenticated(
                    credentials: updatedCredentials,
                    whoAmI: whoAmI,
                    snapshot: snapshot,
                    latencyMs: health.latencyMs,
                    healthCapabilities: health.response.capabilities,
                    healthHostId: health.response.hostId
                )
            case .failure(let error):
                if let cachedSnapshot {
                    return .authenticated(
                        credentials: updatedCredentials,
                        whoAmI: whoAmI,
                        snapshot: cachedSnapshot,
                        latencyMs: health.latencyMs,
                        healthCapabilities: health.response.capabilities,
                        healthHostId: health.response.hostId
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
        // `event: sync` only advances that host's Last-Event-ID watermark (handled in SSEClient)
        // and MUST NOT trigger snapshot refetch or error reconnect.
        if event.event == "sync" {
            return .ignore
        }
        let hint = GlobalSSEEventHint.parse(eventName: event.event, data: event.data)
        switch hint.eventType {
        case "sync", "cockpit.accounts.updated", "cockpit.engines.updated", "intervention.recorded":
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

    /// Full composite SwiftUI view identity isolating per-request `@State` (`QuestionCard` answers/secrets,
    /// `ConfirmRail` drag state, inline deny composer) across requests sharing the same `workItemId`.
    public func identityKey(for session: CockpitSession) -> String {
        switch self {
        case .approval(let a):
            return "approval:\(session.workItemId):\(session.stageId):\(session.attempts):\(a.requestId)"
        case .syncingApproval:
            return "syncing:\(session.workItemId):\(session.stageId):\(session.attempts)"
        case .delegationApproval(let ca):
            let matched = ca.delegationId.flatMap { did in
                session.collaboration?.delegations.first(where: { $0.id == did })
            }
            let ver = matched?.task.map { "v\($0.revision)-r\($0.runNo)-a\($0.attemptNo)" } ?? "v0"
            return "del-approval:\(session.workItemId):\(ca.childStageId):\(ca.attempt):\(ca.approvalId):\(ca.delegationId ?? ""):\(ca.kind ?? ""):\(ver)"
        case .delegationAttention(let att):
            let matched = att.delegationId.flatMap { did in
                session.collaboration?.delegations.first(where: { $0.id == did })
            }
            let ver = matched?.task.map { "v\($0.revision)-r\($0.runNo)-a\($0.attemptNo)" } ?? "v0"
            return "del-attention:\(session.workItemId):\(att.id):\(ver)"
        case .question(let q):
            return "question:\(session.workItemId):\(session.stageId):\(session.attempts):\(q.requestId)"
        case .waitingReply:
            return "waiting-reply:\(session.workItemId):\(session.stageId):\(session.attempts)"
        case .review:
            return "review:\(session.workItemId):\(session.stageId):\(session.attempts)"
        }
    }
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
    /// Optional Core `hostId` (`host_<base64url>`) from `?host=<hostId>` (`MH-IOS-04`).
    public let hostId: String?
    /// `true` for host-only deep links (`armil://host?host=<hostId>`, e.g. test push notifications).
    public let isHostOnly: Bool
    /// `true` whenever a `host=` query parameter was explicitly present in the URL (even if blank),
    /// preventing malformed `?host=` links from silently falling back to the active host.
    public let hasExplicitHostParam: Bool

    public init(
        workItemId: String,
        event: DeepLinkEventKind,
        hostId: String? = nil,
        isHostOnly: Bool = false,
        hasExplicitHostParam: Bool? = nil
    ) {
        self.workItemId = workItemId
        self.event = event
        let trimmedHost = hostId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.hostId = (trimmedHost?.isEmpty == false) ? trimmedHost : nil
        self.isHostOnly = isHostOnly
        self.hasExplicitHostParam = hasExplicitHostParam ?? (self.hostId != nil)
    }

    public static func host(hostId: String) -> ArmilDeepLink {
        ArmilDeepLink(workItemId: "", event: .unknown, hostId: hostId, isHostOnly: true, hasExplicitHostParam: true)
    }

    public var prefersQueueLanding: Bool {
        guard !isHostOnly else { return false }
        switch event {
        case .approval, .question, .review, .delegationApproval, .delegationStart, .delegationAttention, .delegationTakeover:
            return true
        case .interrupted, .goalAttention, .unknown:
            return false
        }
    }
}

public enum DeepLinkHostResolution: Equatable, Sendable {
    case useActiveHost(ArmilDeepLink)
    case switchToHost(SavedHost, ArmilDeepLink)
    case targetHostRevoked(SavedHost, ArmilDeepLink)
    case unknownHost(coreHostId: String)
}

public enum DeepLinkHostResolutionPolicy {
    /// Resolves which `SavedHost` a parsed `ArmilDeepLink` targets (`MH-IOS-04`):
    /// - Missing `host` param (legacy Core push) -> `.useActiveHost`
    /// - Explicit `host` param that is empty/invalid or not found in `savedHosts` -> `.unknownHost` (NEVER silently opens current host!)
    /// - Explicit `host` param matches a non-active host -> `.switchToHost`
    /// - Explicit `host` param matches a `.revoked` active host -> `.targetHostRevoked`
    public static func resolve(
        link: ArmilDeepLink,
        savedHosts: [SavedHost],
        activeHostId: UUID?
    ) -> DeepLinkHostResolution {
        if link.hasExplicitHostParam {
            guard let targetCoreHostId = link.hostId, !targetCoreHostId.isEmpty else {
                return .unknownHost(coreHostId: "")
            }
            return resolveExplicitHostId(targetCoreHostId, link: link, savedHosts: savedHosts, activeHostId: activeHostId)
        }

        guard let targetCoreHostId = link.hostId, !targetCoreHostId.isEmpty else {
            return .useActiveHost(link)
        }
        return resolveExplicitHostId(targetCoreHostId, link: link, savedHosts: savedHosts, activeHostId: activeHostId)
    }

    private static func resolveExplicitHostId(
        _ targetCoreHostId: String,
        link: ArmilDeepLink,
        savedHosts: [SavedHost],
        activeHostId: UUID?
    ) -> DeepLinkHostResolution {
        // Prefer active host if it matches `hostId`, else most recently connected active host, else first match.
        let matched: SavedHost? = {
            if let activeId = activeHostId,
               let active = savedHosts.first(where: { $0.id == activeId && $0.hostId == targetCoreHostId }) {
                return active
            }
            let candidates = savedHosts.filter { $0.hostId == targetCoreHostId }
            if let activeCandidate = candidates
                .filter({ $0.status == .active })
                .sorted(by: { ($0.lastConnectedAt ?? .distantPast) > ($1.lastConnectedAt ?? .distantPast) })
                .first {
                return activeCandidate
            }
            return candidates.first
        }()

        guard let matched else {
            return .unknownHost(coreHostId: targetCoreHostId)
        }

        if matched.id != activeHostId {
            return .switchToHost(matched, link)
        }
        if matched.status == .revoked {
            return .targetHostRevoked(matched, link)
        }
        return .useActiveHost(link)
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

    /// Structured metric items for a clean 3-column summary strip (never collapses into a raw wall of monospace text).
    public static func chainMetrics(
        summary: ChainExecutionSummary,
        activeRecoveries: Int? = nil,
        maxRecoveries: Int? = nil,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> [CollaborationChainMetricItem] {
        var items: [CollaborationChainMetricItem] = [
            CollaborationChainMetricItem(
                id: "quota",
                label: language.t("委派额度", "Quota"),
                value: "\(summary.used)/\(summary.limit)",
                isAlert: summary.limit > 0 && summary.used >= summary.limit
            )
        ]
        if let activeRecoveries, let maxRecoveries {
            items.append(
                CollaborationChainMetricItem(
                    id: "recoveries",
                    label: language.t("自动恢复", "Recoveries"),
                    value: "\(activeRecoveries)/\(maxRecoveries)",
                    isAlert: maxRecoveries > 0 && activeRecoveries >= maxRecoveries
                )
            )
        } else {
            items.append(
                CollaborationChainMetricItem(
                    id: "runs",
                    label: language.t("累计启动", "Runs"),
                    value: "\(summary.startedCount)",
                    isAlert: false
                )
            )
        }
        items.append(
            CollaborationChainMetricItem(
                id: "usage",
                label: language.t("Token 用量", "Usage"),
                value: compactChainUsageValue(for: summary, language: language),
                isAlert: false
            )
        )
        return items
    }

    /// Compact chain token total preserving the V3 invariant: absent/unmeasured tokens ALWAYS display `未知` / `Unknown`, NEVER `0`.
    public static func compactChainUsageValue(
        for summary: ChainExecutionSummary,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        if summary.startedCount <= 0 {
            return language.t("未启动", "Idle")
        }
        let u = summary.usage
        let inTok = max(0, u.inputTokens ?? 0)
        let outTok = max(0, u.outputTokens ?? 0)
        let total = inTok + outTok
        if u.measuredAttempts <= 0 || total <= 0 {
            return language.t("未知", "Unknown")
        }
        let base = tokenCountText(total)
        return u.unknownAttempts > 0 ? "\(base)+" : base
    }

    /// Concise single-line list metadata for sub-agent rows (`model · duration · tokens`), avoiding 4-line dumps
    /// while preserving V3 truthfulness: unstarted models carry `拟用`/`Planned`, unconfirmed running models carry `请求`/`Req`,
    /// and only engine-reported models render without a tentative prefix.
    public static func compactListMeta(
        for delegation: CollaborationDelegation,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        let modelRaw: String = {
            if let reported = delegation.execution?.reportedModel?.trimmingCharacters(in: .whitespacesAndNewlines), !reported.isEmpty {
                return reported
            }
            if let requested = delegation.execution?.requestedModel?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
                let label = requested.lowercased() == "default" ? language.t("引擎默认", "Default") : requested
                return language.t("请求 \(label)", "Req \(label)")
            }
            if let planned = (delegation.task?.route?.model ?? delegation.targetModel ?? delegation.model)?.trimmingCharacters(in: .whitespacesAndNewlines), !planned.isEmpty {
                let label = planned.lowercased() == "default" ? language.t("引擎默认", "Default") : planned
                return language.t("拟用 \(label)", "Planned \(label)")
            }
            return ""
        }()

        var parts: [String] = []
        if !modelRaw.isEmpty {
            parts.append(modelRaw)
        }
        if let exec = delegation.execution {
            if let dur = exec.durationMs, dur > 0 {
                parts.append(durationText(ms: dur, language: language))
            }
            let inTok = max(0, exec.inputTokens ?? 0)
            let outTok = max(0, exec.outputTokens ?? 0)
            let total = inTok + outTok
            if total > 0 {
                parts.append("\(tokenCountText(total)) tok")
            } else {
                parts.append(language.t("用量未知", "Usage unknown"))
            }
        } else if delegation.startApprovalStatus == "pending" {
            parts.append(language.t("等待启动确认", "Awaiting confirmation"))
        } else if delegation.status.lowercased() == "queued" {
            parts.append(language.t("排队中", "Queued"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Strict three-state delegation permission mode (`readonly` / `write` / `unknown`).
/// Never assumes `.readonly` when `mode` is missing or delegation details have not yet synced,
/// preventing accidental one-tap authorization of a `write` delegation.
public enum DelegationPermissionMode: Equatable, Sendable {
    case readonly
    case write
    case unknown

    public func shortLabel(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .readonly: return language.t("只读", "Readonly")
        case .write: return language.t("可写", "Write")
        case .unknown: return language.t("权限同步中", "Mode syncing")
        }
    }

    public func descriptiveLabel(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .readonly: return language.t("只读核验", "Readonly")
        case .write: return language.t("可写委派", "Write Mode")
        case .unknown: return language.t("权限模式待同步", "Permission mode syncing")
        }
    }
}

public extension CollaborationV3Policy {
    /// Resolves strict 3-state permission mode for a delegation or start approval.
    /// - Returns `.write` when `approval.kind == "write_delegation"` or `delegation.mode == "write"`.
    /// - Returns `.readonly` ONLY when `delegation.mode == "readonly"` is explicitly confirmed.
    /// - Returns `.unknown` otherwise so callers MUST disable approval and sync details first.
    static func resolvedPermissionMode(
        approval: DelegationPendingApproval? = nil,
        delegation: CollaborationDelegation?
    ) -> DelegationPermissionMode {
        if approval?.kind == "write_delegation" {
            return .write
        }
        switch delegation?.mode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "write":
            return .write
        case "readonly":
            return .readonly
        default:
            return .unknown
        }
    }
}

// MARK: - Unified iOS Collaboration Dock, Single-Slot Action Queue & Sub-Agent Grouping

public enum CollaborationBadgeTone: Equatable, Sendable {
    case neutral
    case accent
    case stop
}

public struct CollaborationBadgeSpec: Equatable, Sendable {
    public let title: String
    public let tone: CollaborationBadgeTone

    public init(title: String, tone: CollaborationBadgeTone) {
        self.title = title
        self.tone = tone
    }
}

public struct CollaborationChainMetricItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let isAlert: Bool

    public init(id: String, label: String, value: String, isAlert: Bool = false) {
        self.id = id
        self.label = label
        self.value = value
        self.isAlert = isAlert
    }
}

public struct SubAgentAvatarSpec: Equatable, Identifiable, Sendable {
    public let id: String
    public let agentId: String?
    public let engine: String?

    public init(id: String, agentId: String?, engine: String?) {
        self.id = id
        self.agentId = agentId
        self.engine = engine
    }
}

/// Distills a session's collaboration state into a single-line header dock summary with AT MOST ONE
/// highest-priority status badge so iOS never stacks 3–4 competing tags in a horizontal header bar.
public struct CollaborationDockSummary: Equatable, Sendable {
    public let activeCount: Int
    public let totalCount: Int
    public let pendingApprovalCount: Int
    public let hasTakeover: Bool
    public let headline: String
    public let primaryBadge: CollaborationBadgeSpec?
    public let avatars: [SubAgentAvatarSpec]

    public static func build(
        session: CockpitSession,
        collab: SessionCollaborationState,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> CollaborationDockSummary {
        let delegations = collab.delegations
        let activeCount = delegations.filter(\.isActive).count
        let totalCount = delegations.count
        let pendingCount = collab.pendingApprovals.count
        let hasTakeover = delegations.contains(where: {
            $0.task?.isUserOwned == true && $0.deliveredToParent != true && $0.task?.waived != true
        })
        let attention = CollaborationV3Policy.primaryAttention(for: session)

        // Single highest-priority badge (strictly 1 badge max to prevent horizontal crowding)
        let primaryBadge: CollaborationBadgeSpec? = {
            if pendingCount > 0 {
                return CollaborationBadgeSpec(
                    title: language.t("待审批 \(pendingCount)", "\(pendingCount) Pending"),
                    tone: .stop
                )
            }
            if let attention, attention.isUrgentStop {
                return CollaborationBadgeSpec(
                    title: attention.badgeTitle(language: language),
                    tone: .stop
                )
            }
            if collab.hasDeliveryGap {
                return CollaborationBadgeSpec(
                    title: language.t("待补齐交付", "Delivery Gap"),
                    tone: .stop
                )
            }
            if let attention {
                let tone: CollaborationBadgeTone = {
                    switch attention {
                    case .delegationStart, .heldTask, .blocked:
                        return .stop
                    case .userTakeover:
                        return .accent
                    case .stopUnconfirmed, .loopDetected, .readonlyBreach:
                        return .stop
                    }
                }()
                return CollaborationBadgeSpec(
                    title: attention.badgeTitle(language: language),
                    tone: tone
                )
            }
            if hasTakeover {
                return CollaborationBadgeSpec(
                    title: language.t("由你接管", "Taken Over"),
                    tone: .accent
                )
            }
            if collab.limitReached {
                return CollaborationBadgeSpec(
                    title: language.t("已达上限", "Limit Reached"),
                    tone: .stop
                )
            }
            if collab.paused {
                return CollaborationBadgeSpec(
                    title: language.t("已暂停", "Paused"),
                    tone: .neutral
                )
            }
            return nil
        }()

        let headline: String = {
            if totalCount == 0 {
                return language.t("自主协作", "Collaboration")
            }
            if activeCount > 0 {
                return language.t("协作 · \(activeCount)/\(totalCount) 运行中", "Subtasks · \(activeCount)/\(totalCount) active")
            }
            return language.t("协作 · \(totalCount) 个子任务", "Subtasks · \(totalCount)")
        }()

        // Deduplicated avatars (active/pending first, max 3)
        let prioritized = delegations.sorted { lhs, rhs in
            let lScore = (lhs.startApprovalStatus == "pending" ? 0 : (lhs.isActive ? 1 : 2))
            let rScore = (rhs.startApprovalStatus == "pending" ? 0 : (rhs.isActive ? 1 : 2))
            return lScore < rScore
        }
        var seenKeys: Set<String> = []
        var avatars: [SubAgentAvatarSpec] = []
        for item in prioritized {
            let key = item.agentId ?? item.engine ?? item.id
            if seenKeys.insert(key).inserted {
                avatars.append(SubAgentAvatarSpec(id: key, agentId: item.agentId, engine: item.engine))
                if avatars.count >= 3 { break }
            }
        }
        if avatars.isEmpty {
            for pending in collab.pendingApprovals {
                let key = pending.agentId ?? pending.engine ?? pending.id
                if seenKeys.insert(key).inserted {
                    avatars.append(SubAgentAvatarSpec(id: key, agentId: pending.agentId, engine: pending.engine))
                    if avatars.count >= 3 { break }
                }
            }
        }

        return CollaborationDockSummary(
            activeCount: activeCount,
            totalCount: totalCount,
            pendingApprovalCount: pendingCount,
            hasTakeover: hasTakeover,
            headline: headline,
            primaryBadge: primaryBadge,
            avatars: avatars
        )
    }
}

/// Unified single-slot bottom dock item for `LiveChatView`.
/// Prevents main approvals, child delegation approvals, V3 attentions, and structured questions
/// from stacking on top of each other and crushing the chat transcript.
public enum ChatInlineActionItem: Equatable, Identifiable, Sendable {
    case mainApproval(PendingApproval)
    case childQuestion(DelegationPendingApproval, PendingQuestion)
    case childApproval(DelegationPendingApproval)
    case v3Attention(CollaborationV3Attention)
    case mainQuestion(PendingQuestion)

    public var id: String {
        switch self {
        case .mainApproval(let a): return "main-approval:\(a.requestId)"
        case .childQuestion(let ca, _): return "child-question:\(ca.childStageId):\(ca.attempt):\(ca.approvalId)"
        case .childApproval(let ca): return "child-approval:\(ca.childStageId):\(ca.attempt):\(ca.approvalId):\(ca.delegationId ?? ""):\(ca.kind ?? "")"
        case .v3Attention(let att): return "v3-attention:\(att.id)"
        case .mainQuestion(let q): return "main-question:\(q.requestId)"
        }
    }

    /// Full session- and attempt-scoped identity isolating SwiftUI state (`QuestionCard`, `ConfirmRail`, deny form)
    /// whenever switching between requests or across execution attempts.
    public func stableIdentity(for session: CockpitSession) -> String {
        switch self {
        case .mainApproval(let a):
            return "main-approval:\(session.workItemId):\(session.stageId):\(session.attempts):\(a.requestId)"
        case .childQuestion(let ca, _):
            return "child-question:\(session.workItemId):\(ca.childStageId):\(ca.attempt):\(ca.approvalId)"
        case .childApproval(let ca):
            let matched = ca.delegationId.flatMap { did in
                session.collaboration?.delegations.first(where: { $0.id == did })
            }
            let ver = matched?.task.map { "v\($0.revision)-r\($0.runNo)-a\($0.attemptNo)" } ?? "v0"
            return "child-approval:\(session.workItemId):\(ca.childStageId):\(ca.attempt):\(ca.approvalId):\(ca.delegationId ?? ""):\(ca.kind ?? ""):\(ver)"
        case .v3Attention(let att):
            let matched = att.delegationId.flatMap { did in
                session.collaboration?.delegations.first(where: { $0.id == did })
            }
            let ver = matched?.task.map { "v\($0.revision)-r\($0.runNo)-a\($0.attemptNo)" } ?? "v0"
            return "v3-attention:\(session.workItemId):\(att.id):\(ver)"
        case .mainQuestion(let q):
            return "main-question:\(session.workItemId):\(session.stageId):\(session.attempts):\(q.requestId)"
        }
    }

    public static func buildQueue(for session: CockpitSession) -> [ChatInlineActionItem] {
        var items: [ChatInlineActionItem] = []

        if let mainApproval = session.pendingApproval {
            items.append(.mainApproval(mainApproval))
        }

        let childApprovals = session.collaboration?.pendingApprovals ?? []
        var coveredStartDelegationIds: Set<String> = []
        for child in childApprovals {
            if child.isStartApproval, let delId = child.delegationId {
                coveredStartDelegationIds.insert(delId)
            }
            if let q = child.asPendingQuestion {
                items.append(.childQuestion(child, q))
            } else {
                items.append(.childApproval(child))
            }
        }

        // Surface high-priority V3 attention inline ONLY when not already covered by `pendingApprovals`
        // (prevents duplicate start-approval cards).
        if let attention = CollaborationV3Policy.primaryAttention(for: session) {
            let shouldSurface: Bool = {
                switch attention {
                case .delegationStart(let id, _, _):
                    return !coveredStartDelegationIds.contains(id)
                case .heldTask, .stopUnconfirmed, .readonlyBreach, .loopDetected:
                    return true
                case .userTakeover, .blocked:
                    // Surfaced cleanly in the top CollaborationDockBar without crowding the composer
                    return false
                }
            }()
            if shouldSurface {
                items.append(.v3Attention(attention))
            }
        }

        if let question = session.pendingQuestion {
            items.append(.mainQuestion(question))
        }

        return items
    }
}

// MARK: - Composer Single-Slot Collaboration Attention & Dismiss Policy

public enum CollaborationStatusBannerKind: String, Equatable, Sendable {
    case stopUnconfirmed = "stop_unconfirmed"
    case consecutiveFailures = "consecutive_failures"
    case rateLimited = "rate_limited"
    case limitReached = "limit_reached"
    case loopDetected = "loop_detected"
    case autoResumePaused = "auto_resume_paused"
}

public enum CollaborationBannerActionKind: Equatable, Sendable {
    case inspectDelegation(delegationId: String?)
    case retryStop(delegationId: String?)
    case dismiss(kind: CollaborationDismissKind, delegationIds: [String], resumeParent: Bool)
    case extendLimit
    case releaseLoopBreaker
    case resumeAutoFlow
}

public struct CollaborationBannerAction: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kind: CollaborationBannerActionKind

    public init(id: String, title: String, kind: CollaborationBannerActionKind) {
        self.id = id
        self.title = title
        self.kind = kind
    }
}

public struct CollaborationStatusBannerModel: Equatable, Sendable {
    public let kind: CollaborationStatusBannerKind
    public let iconName: String
    public let summary: String
    public let quotaText: String?
    public let actions: [CollaborationBannerAction]
    public let canCollapseLocally: Bool
    public let usesSoftAlertBorder: Bool
    public let targetDelegationIds: [String]
    public let fingerprint: String

    public init(
        kind: CollaborationStatusBannerKind,
        iconName: String,
        summary: String,
        quotaText: String?,
        actions: [CollaborationBannerAction],
        canCollapseLocally: Bool,
        usesSoftAlertBorder: Bool,
        targetDelegationIds: [String],
        fingerprint: String
    ) {
        self.kind = kind
        self.iconName = iconName
        self.summary = summary
        self.quotaText = quotaText
        self.actions = actions
        self.canCollapseLocally = canCollapseLocally
        self.usesSoftAlertBorder = usesSoftAlertBorder
        self.targetDelegationIds = targetDelegationIds
        self.fingerprint = fingerprint
    }
}

public struct CollaborationDeliveryGapBannerModel: Equatable, Sendable {
    public let summary: String
    public let unwaivedFailedDelegationIds: [String]
    public let dismissKind: CollaborationDismissKind
    public let fingerprint: String

    public init(
        summary: String,
        unwaivedFailedDelegationIds: [String],
        dismissKind: CollaborationDismissKind,
        fingerprint: String
    ) {
        self.summary = summary
        self.unwaivedFailedDelegationIds = unwaivedFailedDelegationIds
        self.dismissKind = dismissKind
        self.fingerprint = fingerprint
    }
}

/// Strictly mutually-exclusive single slot above the chat composer (`P0 > P1 > P2`).
/// Guarantees zero double-stacking and true zero height (`.none`) once dismissed or collapsed.
public enum ComposerAttentionSlot: Equatable, Sendable {
    case none
    /// P0: Bubbling approval / question / safety breach cards (never auto-collapsed with `×`).
    case p0Actions([ChatInlineActionItem])
    /// P0: `stop_unconfirmed` safety redline bar (never collapsible with `×`, never calls `/dismiss`).
    case p0StopUnconfirmed(CollaborationStatusBannerModel)
    /// P1: Quiet neutral abnormal-termination or paused collaboration bar (`×` collapsible without falling back to P2).
    case p1Notice(CollaborationStatusBannerModel)
    /// P2: Ultra-light single-line static delivery gap strip (ONLY when no P0/P1 AND main session is idle).
    case p2DeliveryGap(CollaborationDeliveryGapBannerModel)
}

public enum ComposerCollaborationSlotPolicy {
    /// Resolves the single mutually-exclusive slot to render above the chat composer.
    ///
    /// Priority invariants:
    /// - P0: Main/child approvals, questions, `readonlyBreach`, uncovered `delegationStart`, standalone `heldTask`, and `stop_unconfirmed`.
    /// - P1: `consecutive_failures` / `rate_limited` / `limit_reached` / `loop_detected` / `autoResumePaused` (only when `blockedReason == nil`).
    ///   - Whenever P1 is active, P2 `deliveryGap` is NEVER stacked or revealed as a fallback even if P1 is collapsed via `×`.
    /// - P2: Static `deliveryGap` ONLY when no P0/P1 exists AND `session.status != .running`.
    public static func resolve(
        session: CockpitSession,
        dismissedFingerprints: Set<String> = [],
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> ComposerAttentionSlot {
        let collab = session.collaboration
        let normalizedBlocked = collab?.blockedReason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let hasKnownP1BlockedReason: Bool = {
            switch normalizedBlocked {
            case "consecutive_failures", "rate_limited", "limit_reached", "loop_detected":
                return true
            default:
                return false
            }
        }()

        // 1. P0: Bubbling approvals, questions, readonly breach, uncovered start approval, standalone hold
        var p0Items: [ChatInlineActionItem] = []
        if let mainApproval = session.pendingApproval {
            p0Items.append(.mainApproval(mainApproval))
        }
        let childApprovals = collab?.pendingApprovals ?? []
        var coveredStartDelegationIds: Set<String> = []
        for child in childApprovals {
            if child.isStartApproval, let delId = child.delegationId {
                coveredStartDelegationIds.insert(delId)
            }
            if let q = child.asPendingQuestion {
                p0Items.append(.childQuestion(child, q))
            } else {
                p0Items.append(.childApproval(child))
            }
        }
        if let attention = CollaborationV3Policy.primaryAttention(for: session) {
            switch attention {
            case .delegationStart(let id, _, _):
                if !coveredStartDelegationIds.contains(id) {
                    p0Items.append(.v3Attention(attention))
                }
            case .readonlyBreach:
                p0Items.append(.v3Attention(attention))
            case .heldTask:
                // Only surface as a P0 held card when Core has NOT classified it under a P1 blocked reason
                // (e.g. v3 quota hold is now unified under `blockedReason == "rate_limited"`).
                if !hasKnownP1BlockedReason && normalizedBlocked != "stop_unconfirmed" {
                    p0Items.append(.v3Attention(attention))
                }
            case .stopUnconfirmed, .loopDetected, .userTakeover, .blocked:
                break
            }
        }
        if let question = session.pendingQuestion {
            p0Items.append(.mainQuestion(question))
        }
        if !p0Items.isEmpty {
            return .p0Actions(p0Items)
        }

        // Accepted sessions render a read-only receipt bar; do not show mutable collaboration banners above it.
        guard session.status != .accepted, let collab else {
            return .none
        }

        let quotaText = collab.quotaPair.map { "\($0.used)/\($0.limit)" }
        let delegationsById = Dictionary(collab.delegations.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        // 2. P0 Safety Redline: `stop_unconfirmed` (NO `×` collapse, NO `/dismiss` call)
        let stopUnconfirmedIds = collab.effectiveBlockedDelegationIds(for: "stop_unconfirmed")
        if normalizedBlocked == "stop_unconfirmed" || !stopUnconfirmedIds.isEmpty {
            let targetId = stopUnconfirmedIds.first
            let summary = compactSummary(
                detail: collab.blockedDetail,
                fallback: language.t(
                    "子任务停止尚未确认，请确认进程状态或重试停止",
                    "Subtask stop unconfirmed; inspect or retry stop"
                )
            )
            let banner = CollaborationStatusBannerModel(
                kind: .stopUnconfirmed,
                iconName: "exclamationmark.triangle",
                summary: summary,
                quotaText: quotaText,
                actions: [
                    CollaborationBannerAction(
                        id: "inspect-stop-unconfirmed",
                        title: language.t("查看子任务", "View Subtask"),
                        kind: .inspectDelegation(delegationId: targetId)
                    ),
                    CollaborationBannerAction(
                        id: "retry-stop",
                        title: language.t("重试停止", "Retry Stop"),
                        kind: .retryStop(delegationId: targetId)
                    ),
                ],
                canCollapseLocally: false,
                usesSoftAlertBorder: true,
                targetDelegationIds: stopUnconfirmedIds,
                fingerprint: buildTargetFingerprint(
                    prefix: "stop_unconfirmed",
                    collab: collab,
                    targetIds: stopUnconfirmedIds,
                    delegationsById: delegationsById
                )
            )
            return .p0StopUnconfirmed(banner)
        }

        // 3. P1: Abnormal termination / paused dock bar (mutually exclusive with P2; collapsing via `×` NEVER falls back to P2)
        if let p1Banner = buildP1Banner(
            session: session,
            collab: collab,
            normalizedBlocked: normalizedBlocked,
            quotaText: quotaText,
            delegationsById: delegationsById,
            language: language
        ) {
            if p1Banner.canCollapseLocally && dismissedFingerprints.contains(p1Banner.fingerprint) {
                return .none
            }
            return .p1Notice(p1Banner)
        }

        // 4. P2: Static `deliveryGap` light bar — ONLY when no P0/P1 AND main session is idle (`status != .running`)
        guard session.status != .running,
              let trimmedGap = collab.deliveryGap?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedGap.isEmpty else {
            return .none
        }

        let failedIds = collab.unwaivedFailedDelegationIds
        let dismissKind: CollaborationDismissKind = {
            let matched = failedIds.compactMap { delegationsById[$0] }
            if matched.contains(where: { !($0.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }) {
                return .heldTasks
            }
            if matched.contains(where: { $0.status.lowercased() == "rate_limited" || $0.faultKind == .quota || $0.task?.lastFault == .quota }) {
                return .rateLimited
            }
            return .consecutiveFailures
        }()
        let failedSig = targetSignature(ids: failedIds, collab: collab, delegationsById: delegationsById)
        let gapFingerprint = "delivery_gap|\(collab.activeChainId ?? "")|\(trimmedGap)|\(failedSig)"
        if dismissedFingerprints.contains(gapFingerprint) {
            return .none
        }
        return .p2DeliveryGap(
            CollaborationDeliveryGapBannerModel(
                summary: trimmedGap,
                unwaivedFailedDelegationIds: failedIds,
                dismissKind: dismissKind,
                fingerprint: gapFingerprint
            )
        )
    }

    private static func buildP1Banner(
        session: CockpitSession,
        collab: SessionCollaborationState,
        normalizedBlocked: String?,
        quotaText: String?,
        delegationsById: [String: CollaborationDelegation],
        language: ArmilLanguage
    ) -> CollaborationStatusBannerModel? {
        switch normalizedBlocked {
        case "consecutive_failures":
            let targetIds = collab.effectiveBlockedDelegationIds(for: "consecutive_failures")
            let summary = compactSummary(
                detail: collab.blockedDetail,
                fallback: language.t(
                    "协作子任务连续失败，已暂停自动委派",
                    "Subtasks failed repeatedly; auto-delegation paused"
                )
            )
            let resumeParent = CollaborationDismissRequest.shouldResumeParent(
                kind: .consecutiveFailures,
                parentStatus: session.status
            )
            // Never show "交回主 Agent 继续" here even if `collab.paused == true` (`autoResumePaused == true`).
            return CollaborationStatusBannerModel(
                kind: .consecutiveFailures,
                iconName: "person.2",
                summary: summary,
                quotaText: quotaText,
                actions: [
                    CollaborationBannerAction(
                        id: "inspect-failures",
                        title: language.t("查看 / 改派", "Inspect / Reassign"),
                        kind: .inspectDelegation(delegationId: targetIds.first)
                    ),
                    CollaborationBannerAction(
                        id: "dismiss-failures",
                        title: language.t("放弃并继续", "Skip & Continue"),
                        kind: .dismiss(
                            kind: .consecutiveFailures,
                            delegationIds: targetIds,
                            resumeParent: resumeParent
                        )
                    ),
                ],
                canCollapseLocally: true,
                usesSoftAlertBorder: false,
                targetDelegationIds: targetIds,
                fingerprint: buildTargetFingerprint(
                    prefix: "consecutive_failures",
                    collab: collab,
                    targetIds: targetIds,
                    delegationsById: delegationsById
                )
            )

        case "rate_limited":
            let targetIds = collab.effectiveBlockedDelegationIds(for: "rate_limited")
            let summary = compactSummary(
                detail: collab.blockedDetail,
                fallback: language.t(
                    "当前引擎额度不足，协作子任务已挂起",
                    "Engine quota exhausted; subtask paused"
                )
            )
            let resumeParent = CollaborationDismissRequest.shouldResumeParent(
                kind: .rateLimited,
                parentStatus: session.status
            )
            return CollaborationStatusBannerModel(
                kind: .rateLimited,
                iconName: "person.2",
                summary: summary,
                quotaText: quotaText,
                actions: [
                    CollaborationBannerAction(
                        id: "reassign-rate-limited",
                        title: language.t("改派其他引擎", "Reassign Engine"),
                        kind: .inspectDelegation(delegationId: targetIds.first)
                    ),
                    CollaborationBannerAction(
                        id: "dismiss-rate-limited",
                        title: language.t("放弃并继续", "Skip & Continue"),
                        kind: .dismiss(
                            kind: .rateLimited,
                            delegationIds: targetIds,
                            resumeParent: resumeParent
                        )
                    ),
                ],
                canCollapseLocally: true,
                usesSoftAlertBorder: false,
                targetDelegationIds: targetIds,
                fingerprint: buildTargetFingerprint(
                    prefix: "rate_limited",
                    collab: collab,
                    targetIds: targetIds,
                    delegationsById: delegationsById
                )
            )

        case "limit_reached":
            return buildLimitReachedBanner(
                collab: collab,
                quotaText: quotaText,
                language: language
            )

        case "loop_detected":
            let targetIds = collab.effectiveBlockedDelegationIds(for: "loop_detected")
            let summary = compactSummary(
                detail: collab.blockedDetail,
                fallback: language.t(
                    "检测到协作循环，已触发熔断暂停推进",
                    "Collaboration loop detected; circuit breaker active"
                )
            )
            return CollaborationStatusBannerModel(
                kind: .loopDetected,
                iconName: "arrow.triangle.2.circlepath",
                summary: summary,
                quotaText: quotaText,
                actions: [
                    CollaborationBannerAction(
                        id: "release-loop",
                        title: language.t("解除循环熔断", "Release Breaker"),
                        kind: .releaseLoopBreaker
                    ),
                    CollaborationBannerAction(
                        id: "dismiss-loop",
                        title: language.t("停止复检", "Stop Review"),
                        kind: .dismiss(
                            kind: .loopDetected,
                            delegationIds: targetIds,
                            resumeParent: false
                        )
                    ),
                ],
                canCollapseLocally: true,
                usesSoftAlertBorder: true,
                targetDelegationIds: targetIds,
                fingerprint: buildTargetFingerprint(
                    prefix: "loop_detected",
                    collab: collab,
                    targetIds: targetIds,
                    delegationsById: delegationsById
                )
            )

        default:
            break
        }

        // Legacy or inferred `limitReached` when `blockedReason` is absent
        if normalizedBlocked == nil && collab.limitReached {
            return buildLimitReachedBanner(
                collab: collab,
                quotaText: quotaText,
                language: language
            )
        }

        // `autoResumePaused` ONLY when `blockedReason == nil` (and not `limitReached`)
        if normalizedBlocked == nil && collab.paused {
            let hasActiveSubtasks = collab.delegations.contains(where: \.isActive)
            let summary = hasActiveSubtasks
                ? language.t("自动续跑已暂停，子任务仍在运行中", "Auto-resume paused while subtasks run")
                : language.t("自动续跑已暂停，可交回主 Agent 继续", "Auto-resume paused; hand back to main agent")
            let allIds = collab.delegations.map(\.id)
            return CollaborationStatusBannerModel(
                kind: .autoResumePaused,
                iconName: "person.2",
                summary: summary,
                quotaText: quotaText,
                actions: [
                    CollaborationBannerAction(
                        id: "resume-auto-flow",
                        title: hasActiveSubtasks
                            ? language.t("恢复自动续跑", "Resume Auto")
                            : language.t("交回主 Agent 继续", "Hand Back to Agent"),
                        kind: .resumeAutoFlow
                    ),
                ],
                canCollapseLocally: !hasActiveSubtasks,
                usesSoftAlertBorder: false,
                targetDelegationIds: [],
                fingerprint: buildTargetFingerprint(
                    prefix: "auto_resume_paused",
                    collab: collab,
                    targetIds: allIds,
                    delegationsById: delegationsById
                )
            )
        }

        return nil
    }

    private static func buildLimitReachedBanner(
        collab: SessionCollaborationState,
        quotaText: String?,
        language: ArmilLanguage
    ) -> CollaborationStatusBannerModel {
        let targetIds = collab.effectiveBlockedDelegationIds(for: "limit_reached")
        let summary = compactSummary(
            detail: collab.blockedDetail,
            fallback: language.t(
                "本轮协作委派额度已用完",
                "Collaboration delegation limit reached"
            )
        )
        let quotaFingerprint = quotaText ?? "\(collab.chainDelegationsUsed ?? 0)/\(collab.activeChainLimit ?? 0)"
        return CollaborationStatusBannerModel(
            kind: .limitReached,
            iconName: "person.2",
            summary: summary,
            quotaText: quotaText,
            actions: [
                CollaborationBannerAction(
                    id: "extend-limit",
                    title: language.t("追加 6 次并继续", "Add 6 & Continue"),
                    kind: .extendLimit
                ),
                CollaborationBannerAction(
                    id: "dismiss-limit",
                    title: language.t("不再委派", "Stop Delegating"),
                    kind: .dismiss(
                        kind: .limitReached,
                        delegationIds: targetIds,
                        resumeParent: false
                    )
                ),
            ],
            canCollapseLocally: true,
            usesSoftAlertBorder: false,
            targetDelegationIds: targetIds,
            fingerprint: "limit_reached|\(collab.activeChainId ?? "")|\(quotaFingerprint)"
        )
    }

    private static func compactSummary(detail: String?, fallback: String) -> String {
        guard let raw = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return fallback
        }
        let firstLine = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? raw
        return firstLine.count > 120 ? String(firstLine.prefix(119)) + "…" : firstLine
    }

    private static func targetSignature(
        ids: [String],
        collab: SessionCollaborationState,
        delegationsById: [String: CollaborationDelegation]
    ) -> String {
        let failCount = collab.consecutiveFailures ?? 0
        if ids.isEmpty {
            let detailToken = collab.blockedDetail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return "none:\(failCount):\(detailToken.prefix(64))"
        }
        return ids.sorted().map { id in
            if let d = delegationsById[id] {
                let rev = d.task?.revision ?? 0
                let status = d.status.lowercased()
                let effectiveFails = collab.consecutiveFailures ?? d.task?.recoveries ?? 0
                return "\(id)@\(rev):\(status):\(effectiveFails)"
            }
            return "\(id)@0:unknown:\(failCount)"
        }.joined(separator: ",")
    }

    private static func buildTargetFingerprint(
        prefix: String,
        collab: SessionCollaborationState,
        targetIds: [String],
        delegationsById: [String: CollaborationDelegation]
    ) -> String {
        let sig = targetSignature(ids: targetIds, collab: collab, delegationsById: delegationsById)
        return "\(prefix)|\(collab.activeChainId ?? "")|\(sig)"
    }
}

public enum DelegationDisplaySectionKind: String, CaseIterable, Equatable, Identifiable, Sendable {
    case needsAction
    case active
    case finished

    public var id: String { rawValue }

    public func title(language: ArmilLanguage = ArmilLanguageStore.current) -> String {
        switch self {
        case .needsAction: return language.t("待处理", "Needs Action")
        case .active: return language.t("运行中", "Active")
        case .finished: return language.t("已结束", "Completed")
        }
    }
}

public struct DelegationDisplaySection: Equatable, Identifiable, Sendable {
    public let kind: DelegationDisplaySectionKind
    public let items: [CollaborationDelegation]

    public var id: String { kind.rawValue }

    public init(kind: DelegationDisplaySectionKind, items: [CollaborationDelegation]) {
        self.kind = kind
        self.items = items
    }
}

public enum DelegationListGrouping {
    /// Groups sub-agents by actionable urgency so pending/held/breached/takeover sub-agents
    /// always surface at the top of `SubtasksOverviewSheet` instead of getting buried.
    public static func group(
        delegations: [CollaborationDelegation],
        pendingApprovals: [DelegationPendingApproval] = []
    ) -> [DelegationDisplaySection] {
        let pendingDelegationIds = Set(pendingApprovals.compactMap(\.delegationId))
        let pendingChildStageIds = Set(pendingApprovals.map(\.childStageId).filter { !$0.isEmpty })

        var needsAction: [CollaborationDelegation] = []
        var active: [CollaborationDelegation] = []
        var finished: [CollaborationDelegation] = []

        for item in delegations {
            let lower = item.status.lowercased()
            let hasHold = !(item.task?.hold?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasBreach = item.deliveredToParent != true && !(item.readonlyBreachFiles?.isEmpty ?? true)
            let isTakenOverUndelivered = item.task?.isUserOwned == true && item.deliveredToParent != true && item.task?.waived != true
            let matchesPendingApproval = pendingDelegationIds.contains(item.id)
                || (item.childStageId.map { pendingChildStageIds.contains($0) } ?? false)

            let requiresAttention = item.task?.waived != true && (
                item.startApprovalStatus == "pending"
                || lower == "stop_unconfirmed"
                || hasHold
                || hasBreach
                || isTakenOverUndelivered
                || matchesPendingApproval
            )

            if requiresAttention {
                needsAction.append(item)
            } else if item.isActive {
                active.append(item)
            } else {
                finished.append(item)
            }
        }

        var result: [DelegationDisplaySection] = []
        if !needsAction.isEmpty {
            result.append(DelegationDisplaySection(kind: .needsAction, items: needsAction))
        }
        if !active.isEmpty {
            result.append(DelegationDisplaySection(kind: .active, items: active))
        }
        if !finished.isEmpty {
            result.append(DelegationDisplaySection(kind: .finished, items: finished))
        }
        return result
    }
}

public enum DeepLinkRouter {
    /// Parses:
    /// - `armil://session/<workItemId>?event=<kind>[&host=<hostId>]`
    /// - `armil://host?host=<hostId>` (host-direct / test push)
    public static func parse(_ url: URL) -> ArmilDeepLink? {
        guard url.scheme?.lowercased() == "armil" else { return nil }
        guard let routeHost = url.host?.lowercased() else { return nil }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let hostQueryItem = components?.queryItems?.first(where: { $0.name == "host" })
        let hasExplicitHostParam = (hostQueryItem != nil)
        let hostParam = hostQueryItem?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedHostId = (hostParam?.isEmpty == false) ? hostParam : nil

        if routeHost == "host" {
            guard let resolvedHostId else { return nil }
            return ArmilDeepLink.host(hostId: resolvedHostId)
        }

        guard routeHost == "session" else { return nil }

        let pathComponents = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let workItemId = pathComponents.first, !workItemId.isEmpty else {
            return nil
        }

        let eventRaw = components?.queryItems?.first(where: { $0.name == "event" })?.value
        let event = eventRaw.flatMap(DeepLinkEventKind.init(rawValue:)) ?? .unknown

        return ArmilDeepLink(
            workItemId: workItemId,
            event: event,
            hostId: resolvedHostId,
            isHostOnly: false,
            hasExplicitHostParam: hasExplicitHostParam
        )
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

// MARK: - Offline Read-Only Snapshot Cache (Non-Secret Data Only, Host-Bucketed)

public final class SnapshotCacheStore: @unchecked Sendable {
    private let fileURL: URL
    private let bucketsDirectoryURL: URL
    private let ioQueue = DispatchQueue(label: "dev.armil.snapshot-cache", qos: .utility)
    private let stateLock = NSLock()
    private var clearGenerationByBucket: [String: UInt64] = [:]

    private static let legacyBucketKey = "__legacy__"

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
            self.bucketsDirectoryURL = fileURL
                .deletingLastPathComponent()
                .appendingPathComponent("armil_host_snapshots", isDirectory: true)
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = caches.appendingPathComponent("armil_cockpit_snapshot.json")
            self.bucketsDirectoryURL = caches.appendingPathComponent("armil_host_snapshots", isDirectory: true)
        }
    }

    public func load(hostKey: String? = nil) -> CockpitSnapshot? {
        let targetURL = resolvedFileURL(for: hostKey)
        return ioQueue.sync {
            if let data = try? Data(contentsOf: targetURL),
               let decoded = try? JSONDecoder().decode(CockpitSnapshot.self, from: data) {
                return decoded
            }
            return nil
        }
    }

    public func save(_ snapshot: CockpitSnapshot, hostKey: String? = nil) {
        let bucket = normalizedBucketKey(hostKey)
        let targetURL = resolvedFileURL(for: hostKey)
        let parentDir = targetURL.deletingLastPathComponent()
        let gen = stateLock.withLock { clearGenerationByBucket[bucket] ?? 0 }
        ioQueue.async { [weak self] in
            guard let self else { return }
            let stillValid = self.stateLock.withLock { (self.clearGenerationByBucket[bucket] ?? 0) == gen }
            guard stillValid else { return }
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let stillValidBeforeWrite = self.stateLock.withLock { (self.clearGenerationByBucket[bucket] ?? 0) == gen }
            guard stillValidBeforeWrite else { return }
            try? data.write(to: targetURL, options: [.atomic])
        }
    }

    public func clear(hostKey: String? = nil) {
        let bucket = normalizedBucketKey(hostKey)
        stateLock.withLock {
            clearGenerationByBucket[bucket] = (clearGenerationByBucket[bucket] ?? 0) &+ 1
        }
        let targetURL = resolvedFileURL(for: hostKey)
        ioQueue.sync {
            try? FileManager.default.removeItem(at: targetURL)
        }
    }

    /// Migrates a legacy single-host snapshot file into the first migrated host's bucket once (non-destructively if already present).
    public func migrateLegacySnapshotIfNeeded(toHostKey hostKey: String) {
        let targetURL = resolvedFileURL(for: hostKey)
        let legacyURL = self.fileURL
        let parentDir = targetURL.deletingLastPathComponent()
        ioQueue.sync {
            guard !FileManager.default.fileExists(atPath: targetURL.path),
                  FileManager.default.fileExists(atPath: legacyURL.path) else { return }
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: legacyURL, to: targetURL)
        }
    }

    private func normalizedBucketKey(_ hostKey: String?) -> String {
        guard let hostKey, !hostKey.isEmpty else { return Self.legacyBucketKey }
        return hostKey
    }

    private func resolvedFileURL(for hostKey: String?) -> URL {
        guard let hostKey, !hostKey.isEmpty else {
            return fileURL
        }
        let safe = hostKey
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return bucketsDirectoryURL.appendingPathComponent("\(safe).json")
    }
}
