#if canImport(SwiftUI)
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum AppRootRoute: Equatable {
    case coldLaunch
    case pairing(revocationBanner: String?)
    case cockpit
}

public enum ColdLaunchDisplayState: Equatable {
    case handshaking
    case readyBeat(latencyMs: Int, pendingCount: Int)
    case offline(reason: String, hasCachedSnapshot: Bool)
}

public enum QueueDisplayMode: String, Equatable {
    case focus
    case expanded
}

public enum AgentSwitchOutcome: Equatable {
    case accepted(pending: Bool)
    case requiresStopActiveDelegations(message: String, delegations: [ActiveDelegationSummary])
    case failed
}

public struct InspectedDelegationTarget: Identifiable, Equatable, Sendable {
    public let workItemId: String
    public let delegationId: String

    public var id: String { "\(workItemId):\(delegationId)" }

    public init(workItemId: String, delegationId: String) {
        self.workItemId = workItemId
        self.delegationId = delegationId
    }
}

@Observable
@MainActor
public final class AppState {
    // Dependencies
    public let api: ArmilAPIClientProtocol
    public let keychain: KeychainStoreProtocol
    public let sseClient: SSEClient
    public let snapshotCache: SnapshotCacheStore
    public let sessionDetailCache: SessionDetailCache
    public let draftStore: ChatDraftStore
    public let quickReplyStore: QuickReplyStore
    public let modelPreferences: ModelPreferenceStore
    public let notificationManager: ArmilNotificationManager

    // Root Routing & Launch
    public var rootRoute: AppRootRoute = .coldLaunch
    public var coldLaunchState: ColdLaunchDisplayState = .handshaking

    // Authenticated Session Identity
    public var credentials: StoredCredentials?
    public var validatedEndpoint: ValidatedEndpoint?
    public var whoAmI: WhoAmIResponse?
    public var latencyMs: Int?
    public var healthCapabilities: HealthCapabilities?
    public var engineFullViews: [CockpitEngineFullView] = []
    public var collaborationPresets: [CollaborationPreset] = []

    /// Whether the connected Core supports open multi-agent dynamic engines (`GET /api/v1/health` capability or non-empty `engines[]`).
    public var supportsDynamicEngines: Bool {
        healthCapabilities?.dynamicEngines ?? !snapshot.engines.isEmpty
    }

    /// Whether the connected Core supports Collaboration 3.0 (`GET /api/v1/health` `capabilities.collaborationV3` or any V3 policy).
    public var supportsCollaborationV3: Bool {
        if let declared = healthCapabilities?.collaborationV3 {
            return declared
        }
        return snapshot.sessions.contains(where: { $0.collaboration?.policy.isV3 == true })
    }

    // Collaboration 3.0 detail & route caches
    public var inspectedDelegation: InspectedDelegationTarget?
    public var delegationDetailsById: [String: DelegationDetailResponse] = [:]
    public var collaborationRoutesByStageId: [String: [CollaborationRoute]] = [:]
    public var busyDelegationIds: Set<String> = []

    // Cockpit Data (updating `snapshot` rebuilds O(1) derived indices once instead of re-sorting on every render)
    public var snapshot: CockpitSnapshot = CockpitSnapshot() {
        didSet {
            rebuildSnapshotIndices()
        }
    }
    @ObservationIgnored private var cachedActionableQueue: [CockpitSession] = []
    @ObservationIgnored private var cachedActiveUnarchived: [CockpitSession] = []
    @ObservationIgnored private var cachedArchived: [CockpitSession] = []
    @ObservationIgnored private var cachedSessionsById: [String: CockpitSession] = [:]
    @ObservationIgnored private var cachedAgentsById: [String: AgentDescriptor] = [:]
    @ObservationIgnored private var cachedEnginesByKey: [String: CockpitEngineStatus] = [:]
    public var slashCatalog: SlashCatalogResponse = SlashCatalogResponse()
    public var isLoadingSlashCatalog: Bool = false
    public var slashCatalogError: String?
    public var keepAwakeStatus: HostKeepAwakeStatus?
    public var pushRelaySettings: PushRelaySettings?

    // Focus Stack & Navigation State
    public var activeQueueIndex: Int = 0
    public var language: ArmilLanguage = ArmilLanguageStore.current {
        didSet {
            ArmilLanguageStore.current = language
            quickReplyItems = quickReplyStore.allItems(language: language)
            if isOffline {
                offlineBannerMessage = isReadOnlyCacheMode
                    ? language.t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
                    : language.t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            }
        }
    }
    public var queueDisplayMode: QueueDisplayMode = .focus {
        didSet {
            UserDefaults.standard.set(queueDisplayMode.rawValue, forKey: "armil.queue.displayMode")
        }
    }
    public var queueFilter: QueueFilterKind = .all
    public var selectedChatWorkItemId: String?
    public var selectedDiffWorkItemId: String?
    public var chatDraftPrefill: String = ""
    public var showSessionsDrawer: Bool = false
    public var showNewTaskSheet: Bool = false
    public var showHostStatusSheet: Bool = false
    public var pendingDeepLink: ArmilDeepLink?

    // Resilience & Diagnostics
    public var isOffline: Bool = false
    public var isReadOnlyCacheMode: Bool = false
    public var isValidatingCachedSession: Bool = false
    public var hasValidatedCurrentSession: Bool = false
    public var offlineBannerMessage: String?
    public var lastConnectionError: String?
    public var networkPath: NetworkPathSnapshot = NetworkPathSnapshot()
    public var diagnosticReport: ConnectionDiagnosticReport?
    public var isRunningDiagnostics: Bool = false
    public var conflictBannerMessage: String?
    public var transientStatusNotice: String?
    public var quickReplyItems: [QuickReplyItem] = []
    public var modelPreferenceRevision: Int = 0
    public var draftWorkItemIds: Set<String> = []
    public var loadingSessionIds: Set<String> = []
    public var hydratedSessionIds: Set<String> = []
    public var unconfirmedApprovalWorkItemIds: Set<String> = []
    public var signingExpiry: SigningExpiryStatus
    public var busyWorkItemIds: Set<String> = []

    // In-memory attachment cache (avoids refetching thumbnails while scrolling)
    private var attachmentCache: [String: DownloadedAttachment] = [:]
    private var attachmentCacheOrder: [String] = []
    private let maxCachedAttachments = 48

    private enum SingleSessionFetchOutcome: Sendable {
        case committed
        case supersededOrStale
        case failed
    }

    private enum DelegationDetailFetchOutcome: Sendable {
        case updated(DelegationDetailResponse)
        case ignoredStale
        case failed
    }

    // In-flight single-session request deduplication, recency throttle & monotonic identity/mutation guards
    private var authGeneration: UInt64 = 0
    public var sessionAuthGeneration: UInt64 { authGeneration }
    private var cockpitFetchToken: UUID?
    private var cockpitRequestOrder: UInt64 = 0
    private var lastCommittedCockpitRequestOrder: UInt64 = 0
    private var lastCommittedCockpitSeq: Int?
    private var sessionStreamRevision: [String: Int] = [:]
    private var sessionAuthoritativeEpoch: [String: UInt64] = [:]
    private var dirtyAuthoritativeResyncWorkItemIds: Set<String> = []
    private var inFlightSessionTasks: [String: Task<SingleSessionFetchOutcome, Never>] = [:]
    private var inFlightSessionTaskTokens: [String: UUID] = [:]
    private var lastFullFetchAt: [String: Date] = [:]
    private var approvalGuard = ApprovalResolutionGuard()
    private var sessionMutationGen: [String: UInt64] = [:]
    private var delegationMutationGen: [String: UInt64] = [:]
    private var lastCockpitRefreshAt: Date?
    private var lastAuxiliaryRefreshAt: Date?

    // Internal Tasks & Path Monitor
    private let networkMonitor = LiveNetworkPathMonitor()
    private var pathReconnectDebounceTask: Task<Void, Never>?
    private var isHandshaking: Bool = false
    private var sseTask: Task<Void, Never>?
    private var sessionStreamTask: Task<Void, Never>?
    private var activeStreamWorkItemId: String?
    private var sessionResyncDebounceTask: Task<Void, Never>?
    private var resyncDebounceTask: Task<Void, Never>?
    private var deferredAuxiliaryTask: Task<Void, Never>?
    private var isRefreshingCockpit: Bool = false
    private var needsAnotherCockpitRefresh: Bool = false

    public init(
        api: ArmilAPIClientProtocol = URLSessionAPIClient(),
        keychain: KeychainStoreProtocol = KeychainStore(),
        sseClient: SSEClient = SSEClient(),
        snapshotCache: SnapshotCacheStore = SnapshotCacheStore(),
        sessionDetailCache: SessionDetailCache = SessionDetailCache(),
        draftStore: ChatDraftStore = ChatDraftStore(),
        quickReplyStore: QuickReplyStore = QuickReplyStore(),
        modelPreferences: ModelPreferenceStore = ModelPreferenceStore(),
        notificationManager: ArmilNotificationManager = ArmilNotificationManager()
    ) {
        self.api = api
        self.keychain = keychain
        self.sseClient = sseClient
        self.snapshotCache = snapshotCache
        self.sessionDetailCache = sessionDetailCache
        self.draftStore = draftStore
        self.quickReplyStore = quickReplyStore
        self.modelPreferences = modelPreferences
        self.notificationManager = notificationManager

        let info = Bundle.main.infoDictionary
        let plistTimestamp = (info?["ArmilBuildTimestamp"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileTimestamp = Bundle.main.url(forResource: "ArmilBuildTimestamp", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildTimestamp = (plistTimestamp?.isEmpty == false) ? plistTimestamp : fileTimestamp
        let signingTier = info?["ArmilSigningTier"] as? String
        self.signingExpiry = SigningExpiryPolicy.evaluate(
            buildTimestampISO8601: buildTimestamp,
            signingTier: signingTier
        )

        if let rawMode = UserDefaults.standard.string(forKey: "armil.queue.displayMode"),
           let savedMode = QueueDisplayMode(rawValue: rawMode) {
            self.queueDisplayMode = savedMode
        }

        self.draftWorkItemIds = draftStore.allDraftWorkItemIds()
        self.quickReplyItems = quickReplyStore.allItems(language: self.language)
        self.notificationManager.onOpenDeepLink = { [weak self] url in
            self?.handleDeepLink(url)
        }
        self.notificationManager.configureDelegate()
        self.networkMonitor.start { [weak self] path in
            Task { @MainActor in
                self?.handleNetworkPathUpdate(path)
            }
        }
    }

    private func handleNetworkPathUpdate(_ nextPath: NetworkPathSnapshot) {
        let previous = networkPath
        networkPath = nextPath
        guard NetworkTransitionPolicy.shouldResetConnections(from: previous, to: nextPath) else {
            return
        }
        pathReconnectDebounceTask?.cancel()
        pathReconnectDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.recoverConnectionsAfterNetworkChange()
        }
    }

    public func recoverConnectionsAfterNetworkChange() async {
        let startAuthGen = authGeneration
        api.resetConnections(cancelInFlight: true)
        await sseClient.resetConnections(cancelInFlight: true)
        guard authGeneration == startAuthGen else { return }

        switch rootRoute {
        case .coldLaunch:
            if case .offline = coldLaunchState {
                await performColdLaunchHandshake(resetConnections: false)
            }
        case .cockpit:
            await refreshCockpitSnapshot()
            guard authGeneration == startAuthGen, rootRoute == .cockpit else { return }
            startSSE()
            if let openChatId = selectedChatWorkItemId {
                startSessionStream(workItemId: openChatId)
            }
        case .pairing:
            break
        }
    }

    /// Manual user-initiated reconnect: tears down any stale sockets before retrying.
    public func manualReconnect() async {
        let startAuthGen = authGeneration
        api.resetConnections(cancelInFlight: true)
        await sseClient.resetConnections(cancelInFlight: true)
        guard authGeneration == startAuthGen else { return }
        await refreshCockpitSnapshot()
        guard authGeneration == startAuthGen, rootRoute == .cockpit else { return }
        startSSE()
        if let openChatId = selectedChatWorkItemId {
            await refreshSingleSession(workItemId: openChatId)
            guard authGeneration == startAuthGen, selectedChatWorkItemId == openChatId else { return }
            startSessionStream(workItemId: openChatId)
        }
    }

    /// Runs a sequential 3-step live probe (`/health` -> `/whoami` -> `/cockpit?limit=1`)
    /// so users can immediately diagnose cellular/VPN latency or exact failing endpoints.
    public func runConnectionDiagnostics() async {
        guard !isRunningDiagnostics else { return }
        let stored = credentials ?? (try? keychain.loadCredentials())
        guard let stored, let endpoint = try? EndpointValidator.validate(stored.endpointOrigin) else {
            return
        }
        let startAuthGen = authGeneration
        isRunningDiagnostics = true
        defer { isRunningDiagnostics = false }

        let report = await ConnectionDiagnosticsRunner.run(
            api: api,
            endpoint: endpoint,
            token: stored.token,
            networkPath: networkPath
        )
        guard authGeneration == startAuthGen else { return }
        diagnosticReport = report
        if report.allPassed {
            lastConnectionError = nil
        } else if let failed = report.steps.first(where: { !$0.succeeded }) {
            lastConnectionError = failed.detail
        }
    }

    // MARK: - Computed Helpers (O(1) Precomputed Indices)

    private func rebuildSnapshotIndices() {
        let sessions = snapshot.sessions
        cachedActionableQueue = SessionPolicy.actionableQueue(from: sessions)
        cachedActiveUnarchived = SessionPolicy.activeUnarchivedSessions(from: sessions)
        cachedArchived = SessionPolicy.archivedSessions(from: sessions)
        cachedSessionsById = Dictionary(sessions.map { ($0.workItemId, $0) }, uniquingKeysWith: { _, latest in latest })
        cachedAgentsById = Dictionary(snapshot.agents.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        cachedEnginesByKey = Dictionary(snapshot.engines.map { ($0.engine, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    public var actionableQueue: [CockpitSession] {
        _ = snapshot
        return cachedActionableQueue
    }

    public var activeUnarchivedSessions: [CockpitSession] {
        _ = snapshot
        return cachedActiveUnarchived
    }

    public var archivedSessions: [CockpitSession] {
        _ = snapshot
        return cachedArchived
    }

    public var isMutatingDisabled: Bool {
        isOffline || isReadOnlyCacheMode || isValidatingCachedSession || !hasValidatedCurrentSession || !unconfirmedApprovalWorkItemIds.isEmpty
    }

    /// Applies active scoped start-approval tombstones to a standalone `CollaborationDelegation`
    /// (used by `DelegationInspectorSheet` so cached detail views never resurrect an already-decided start approval).
    public func sanitizedDelegation(_ delegation: CollaborationDelegation, workItemId: String) -> CollaborationDelegation {
        guard delegation.startApprovalStatus == "pending" else { return delegation }
        let keys = approvalGuard.activeKeys(for: workItemId)
        let suppressed = keys.contains { key in
            guard case .delegationStart(_, let keyDid, let keyRev, let keyRun, let keyAtt) = key else {
                return false
            }
            guard keyDid == delegation.id else { return false }
            if let task = delegation.task {
                if let keyRev, task.revision != keyRev { return false }
                if let keyRun, task.runNo != keyRun { return false }
                if let keyAtt, task.attemptNo != keyAtt { return false }
            }
            return true
        }
        return suppressed ? delegation.withStartApprovalResolved() : delegation
    }

    public func t(_ zh: String, _ en: String) -> String {
        language.t(zh, en)
    }

    public func isSessionBusy(_ workItemId: String) -> Bool {
        busyWorkItemIds.contains(workItemId)
    }

    public func isSessionLoading(_ workItemId: String) -> Bool {
        loadingSessionIds.contains(workItemId)
    }

    public func hasHydratedSession(_ workItemId: String) -> Bool {
        hydratedSessionIds.contains(workItemId)
    }

    /// Opens a session in Live Chat with zero-delay cache hydration and immediate background refresh
    /// kicked off *before* the NavigationStack push transition finishes (~350ms head start).
    public func openChat(workItemId: String) {
        hydrateSessionFromCacheIfRicher(workItemId: workItemId)
        selectedDiffWorkItemId = nil
        selectedChatWorkItemId = workItemId
        if !isOffline {
            Task { await self.refreshSingleSession(workItemId: workItemId) }
        }
    }

    /// Quietly prefetches a session's full turn history in the background (deduped & throttled).
    public func prefetchSessionIfNeeded(workItemId: String, minIntervalSeconds: TimeInterval = 15) {
        guard !isOffline, validatedEndpoint != nil, credentials?.token != nil else { return }
        hydrateSessionFromCacheIfRicher(workItemId: workItemId)
        if inFlightSessionTasks[workItemId] != nil { return }
        if let last = lastFullFetchAt[workItemId], Date().timeIntervalSince(last) < minIntervalSeconds {
            return
        }
        Task {
            await self.refreshSingleSession(workItemId: workItemId, silent: true)
        }
    }

    private func hydrateSessionFromCacheIfRicher(workItemId: String) {
        if let mem = sessionDetailCache.memorySession(for: workItemId) {
            mergeCachedDetailIntoSnapshot(mem)
            return
        }
        // Load from disk cache off the main thread so tapping never hitches UI
        let cache = sessionDetailCache
        let startAuthGen = authGeneration
        Task { [weak self] in
            let diskSession = await Task.detached(priority: .userInitiated) {
                let loaded = cache.load(for: workItemId)
                if let loaded {
                    for turn in loaded.turns.suffix(8) {
                        for event in turn.events where event.kind == "assistant" || event.kind == "commentary" {
                            _ = ArmilMarkdownParser.parseBlocks(event.text)
                        }
                    }
                }
                return loaded
            }.value
            guard let self, self.authGeneration == startAuthGen, let diskSession else { return }
            self.mergeCachedDetailIntoSnapshot(diskSession)
        }
    }

    private func mergeCachedDetailIntoSnapshot(_ cached: CockpitSession) {
        var sessions = snapshot.sessions
        if let idx = sessions.firstIndex(where: { $0.workItemId == cached.workItemId }) {
            let current = sessions[idx]
            let merged = SessionTurnMerger.mergeSummary(current, preservingRicher: cached)
            if merged.turns.count > current.turns.count || merged.turns != current.turns {
                sessions[idx] = merged
                snapshot = snapshot.replacingSessions(sessions)
            }
        }
    }

    public func session(by workItemId: String) -> CockpitSession? {
        _ = snapshot
        return cachedSessionsById[workItemId]
    }

    public func agentDescriptor(for agentId: String) -> AgentDescriptor? {
        _ = snapshot
        return cachedAgentsById[agentId]
    }

    public func engineStatus(for engineOrAgentId: String) -> CockpitEngineStatus? {
        _ = snapshot
        if let direct = cachedEnginesByKey[engineOrAgentId] {
            return direct
        }
        if let agent = cachedAgentsById[engineOrAgentId] {
            return cachedEnginesByKey[agent.resolvedEngine]
        }
        let stripped = engineOrAgentId.hasPrefix("local-") ? String(engineOrAgentId.dropFirst(6)) : engineOrAgentId
        if let direct = cachedEnginesByKey[stripped] {
            return direct
        }
        if stripped == "claude" {
            return cachedEnginesByKey["claude-code"]
        }
        return nil
    }

    public func engineFullView(for engineOrAgentId: String) -> CockpitEngineFullView? {
        let engineKey = agentDescriptor(for: engineOrAgentId)?.resolvedEngine
            ?? (engineOrAgentId.hasPrefix("local-") ? String(engineOrAgentId.dropFirst(6)) : engineOrAgentId)
        let normalized = engineKey == "claude" ? "claude-code" : engineKey
        return engineFullViews.first(where: { $0.engine == normalized || $0.engine == engineKey })
    }

    public func currentDeviceName() -> String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "iPhone"
        #endif
    }

    public func currentAppVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    // MARK: - Cold Launch & Stale-While-Revalidate Handshake (M-IOS-01)

    public func performColdLaunchHandshake(resetConnections: Bool = false) async {
        guard !isHandshaking else { return }
        isHandshaking = true
        defer { isHandshaking = false }

        if resetConnections {
            api.resetConnections(cancelInFlight: true)
            await sseClient.resetConnections(cancelInFlight: true)
        }

        let startAuthGen = authGeneration

        // Fast Stale-While-Revalidate path: returning paired devices with a cached snapshot enter Cockpit
        // immediately (< 50ms) in read-only validating mode while verifying health/whoami and fetching fresh state
        // in arrival order. Fast 401 revocation or health failure cancels slow remaining probes immediately.
        if !resetConnections,
           let stored = try? keychain.loadCredentials(),
           let endpoint = try? EndpointValidator.validate(stored.endpointOrigin),
           let cached = snapshotCache.load(),
           (!cached.sessions.isEmpty || !cached.projects.isEmpty) {
            guard authGeneration == startAuthGen else { return }
            credentials = stored
            validatedEndpoint = endpoint
            snapshot = cached
            isOffline = false
            isReadOnlyCacheMode = false
            isValidatingCachedSession = true
            hasValidatedCurrentSession = false
            offlineBannerMessage = nil
            lastConnectionError = nil
            diagnosticReport = nil
            conflictBannerMessage = nil
            rootRoute = .cockpit
            syncLocalAlertsAndBadge()
            consumePendingDeepLinkIfReady()

            enum SWRProbeOutcome: Sendable {
                case health(Result<HealthCheckResult, Error>)
                case whoAmI(Result<WhoAmIResponse, Error>)
                case cockpit(Result<(CockpitSnapshot, Int), Error>)
            }

            let startedMutationGens = sessionMutationGen
            let startedSessionEpochs = sessionAuthoritativeEpoch
            let swrCockpitOrder = nextCockpitRequestOrder()
            let apiClient = self.api
            var healthValidated = false
            var whoAmIValidated = false
            var pendingUpdatedCreds: StoredCredentials?
            var terminatedEarly = false

            await withTaskGroup(of: SWRProbeOutcome.self) { group in
                group.addTask {
                    do { return .health(.success(try await apiClient.checkHealth(endpoint: endpoint))) }
                    catch { return .health(.failure(error)) }
                }
                group.addTask {
                    do { return .whoAmI(.success(try await apiClient.whoAmI(endpoint: endpoint, token: stored.token))) }
                    catch { return .whoAmI(.failure(error)) }
                }
                group.addTask {
                    do {
                        let start = Date()
                        let fresh = try await apiClient.fetchCockpit(endpoint: endpoint, token: stored.token, limit: 2)
                        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
                        return .cockpit(.success((fresh, ms)))
                    } catch {
                        return .cockpit(.failure(error))
                    }
                }

                while let outcome = await group.next() {
                    guard self.authGeneration == startAuthGen else {
                        group.cancelAll()
                        terminatedEarly = true
                        return
                    }

                    switch outcome {
                    case .whoAmI(let res):
                        switch res {
                        case .success(let identity):
                            whoAmIValidated = true
                            self.whoAmI = identity
                            let updated = StoredCredentials(
                                endpointOrigin: stored.endpointOrigin,
                                token: stored.token,
                                deviceId: identity.deviceId,
                                deviceName: identity.deviceName,
                                hostName: identity.hostName
                            )
                            if updated != stored {
                                pendingUpdatedCreds = updated
                            }
                            if healthValidated {
                                self.hasValidatedCurrentSession = true
                                self.isValidatingCachedSession = false
                                if self.sseTask == nil {
                                    self.startSSE()
                                }
                            }
                        case .failure(let err):
                            group.cancelAll()
                            terminatedEarly = true
                            self.isValidatingCachedSession = false
                            self.hasValidatedCurrentSession = false
                            if let apiErr = err as? ArmilAPIError, apiErr.isRevokedOrUnauthorized {
                                self.handleRevocation(message: apiErr.localizedDescription)
                            } else {
                                self.isOffline = true
                                self.isReadOnlyCacheMode = true
                                self.lastConnectionError = err.localizedDescription
                                self.offlineBannerMessage = self.t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
                                self.startSSE()
                            }
                            return
                        }

                    case .health(let res):
                        switch res {
                        case .success(let health):
                            do {
                                try HealthValidationPolicy.validate(health.response)
                            } catch {
                                group.cancelAll()
                                terminatedEarly = true
                                self.isValidatingCachedSession = false
                                self.hasValidatedCurrentSession = false
                                self.isOffline = true
                                self.isReadOnlyCacheMode = true
                                self.lastConnectionError = error.localizedDescription
                                self.offlineBannerMessage = error.localizedDescription
                                self.startSSE()
                                return
                            }
                            healthValidated = true
                            self.latencyMs = health.latencyMs
                            self.healthCapabilities = health.response.capabilities
                            if whoAmIValidated {
                                self.hasValidatedCurrentSession = true
                                self.isValidatingCachedSession = false
                                if self.sseTask == nil {
                                    self.startSSE()
                                }
                            }
                        case .failure(let err):
                            group.cancelAll()
                            terminatedEarly = true
                            self.isValidatingCachedSession = false
                            self.hasValidatedCurrentSession = false
                            self.isOffline = true
                            self.isReadOnlyCacheMode = true
                            self.lastConnectionError = err.localizedDescription
                            self.offlineBannerMessage = self.t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
                            self.startSSE()
                            return
                        }

                    case .cockpit(let res):
                        switch res {
                        case .success(let (fresh, elapsedMs)):
                            await self.commitCockpitSnapshot(
                                fresh,
                                elapsedMs: elapsedMs,
                                requestOrder: swrCockpitOrder,
                                startedMutationGens: startedMutationGens,
                                startedSessionEpochs: startedSessionEpochs,
                                startAuthGen: startAuthGen
                            )
                        case .failure(let err):
                            if let apiErr = err as? ArmilAPIError, apiErr.isRevokedOrUnauthorized {
                                group.cancelAll()
                                terminatedEarly = true
                                self.isValidatingCachedSession = false
                                self.hasValidatedCurrentSession = false
                                self.handleRevocation(message: apiErr.localizedDescription)
                                return
                            }
                            // Non-401 cockpit failure (e.g. timeout) does not abort fast health/whoami validation;
                            // SSE or subsequent resync will refresh once validated.
                        }
                    }
                }
            }

            guard !terminatedEarly, authGeneration == startAuthGen, rootRoute == .cockpit else {
                return
            }

            if let updatedCreds = pendingUpdatedCreds {
                credentials = updatedCreds
                try? keychain.saveCredentials(updatedCreds)
            }
            if healthValidated && whoAmIValidated {
                hasValidatedCurrentSession = true
            }
            isValidatingCachedSession = false
            if sseTask == nil {
                startSSE()
            }
            scheduleDeferredAuxiliaryRefresh()
            if let topWorkItemId = actionableQueue.first?.workItemId {
                prefetchSessionIfNeeded(workItemId: topWorkItemId)
            }
            return
        }

        coldLaunchState = .handshaking
        let initialStoredCreds = try? keychain.loadCredentials()
        let cached = snapshotCache.load()
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let outcome = await machine.run(cachedSnapshot: cached, persistKeychainChanges: false)
        guard authGeneration == startAuthGen else { return }

        switch outcome {
        case .unpaired:
            authGeneration &+= 1
            stopSSE()
            try? keychain.clearCredentials()
            credentials = nil
            validatedEndpoint = nil
            whoAmI = nil
            healthCapabilities = nil
            snapshot = CockpitSnapshot()
            lastCommittedCockpitSeq = nil
            lastCommittedCockpitRequestOrder = 0
            hasValidatedCurrentSession = false
            engineFullViews = []
            collaborationPresets = []
            inspectedDelegation = nil
            delegationDetailsById = [:]
            collaborationRoutesByStageId = [:]
            busyDelegationIds = []
            isValidatingCachedSession = false
            lastConnectionError = nil
            diagnosticReport = nil
            rootRoute = .pairing(revocationBanner: nil)

        case .revoked(let message):
            handleRevocation(message: message)

        case .offline(let stored, let reason, let cachedSnapshot):
            print("[Armil] ColdLaunch offline for \(stored.endpointOrigin): \(reason)")
            credentials = stored
            validatedEndpoint = try? EndpointValidator.validate(stored.endpointOrigin)
            isOffline = true
            isValidatingCachedSession = false
            hasValidatedCurrentSession = false
            lastConnectionError = reason
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            if let cachedSnapshot {
                snapshot = cachedSnapshot
            }
            coldLaunchState = .offline(reason: reason, hasCachedSnapshot: cachedSnapshot != nil)

        case .authenticated(let stored, let identity, let freshSnapshot, let latency, let capabilities):
            if stored != initialStoredCreds {
                try? keychain.saveCredentials(stored)
            }
            credentials = stored
            validatedEndpoint = try? EndpointValidator.validate(stored.endpointOrigin)
            whoAmI = identity
            latencyMs = latency
            healthCapabilities = capabilities
            let usedCachedFallback = (cached != nil && freshSnapshot == cached)
            let sanitizedSessions = freshSnapshot.sessions.map { approvalGuard.sanitizing($0) }
            let cleanSnapshot = CockpitSnapshot(
                projects: freshSnapshot.projects,
                agents: freshSnapshot.agents,
                engines: freshSnapshot.engines,
                sessions: sanitizedSessions,
                latestEventSeq: freshSnapshot.latestEventSeq
            )
            snapshot = cleanSnapshot
            snapshotCache.save(cleanSnapshot)
            if !usedCachedFallback {
                lastCockpitRefreshAt = Date()
            }
            if let seq = cleanSnapshot.latestEventSeq {
                await sseClient.seedLastEventId(String(seq), for: "/api/v1/events")
                guard authGeneration == startAuthGen else { return }
            }
            isOffline = false
            isReadOnlyCacheMode = false
            isValidatingCachedSession = false
            hasValidatedCurrentSession = true
            lastCommittedCockpitSeq = cleanSnapshot.latestEventSeq
            lastCommittedCockpitRequestOrder = nextCockpitRequestOrder()
            offlineBannerMessage = nil
            lastConnectionError = nil
            diagnosticReport = nil
            conflictBannerMessage = nil

            let pendingCount = SessionPolicy.actionableQueue(from: cleanSnapshot.sessions).count
            coldLaunchState = .readyBeat(latencyMs: latency, pendingCount: pendingCount)
            syncLocalAlertsAndBadge()

            rootRoute = .cockpit
            startSSE()
            if usedCachedFallback {
                Task { await self.refreshCockpitSnapshot() }
            }
            scheduleDeferredAuxiliaryRefresh()
            if let topWorkItemId = SessionPolicy.actionableQueue(from: cleanSnapshot.sessions).first?.workItemId {
                prefetchSessionIfNeeded(workItemId: topWorkItemId)
            }
            consumePendingDeepLinkIfReady()
        }
    }

    private func scheduleDeferredAuxiliaryRefresh() {
        deferredAuxiliaryTask?.cancel()
        let startAuthGen = authGeneration
        deferredAuxiliaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled, self.authGeneration == startAuthGen else { return }
            await self.refreshAuxiliaryMetadata()
        }
    }

    public func enterOfflineCachedQueue() {
        guard let cached = snapshotCache.load() else { return }
        snapshot = cached
        isOffline = true
        isReadOnlyCacheMode = true
        hasValidatedCurrentSession = false
        offlineBannerMessage = t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
        rootRoute = .cockpit
        startSSE()
    }

    // MARK: - Pairing Completion (M-IOS-01)

    public func completePairing(rawEndpoint: String, code: String) async throws {
        let endpoint: ValidatedEndpoint
        do {
            endpoint = try EndpointValidator.validate(rawEndpoint)
        } catch let err as EndpointValidationError {
            throw ArmilAPIError.invalidEndpoint(err)
        }

        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            throw ArmilAPIError.badRequest(message: t("请输入 Mac 端显示的一次性配对码。", "Enter the one-time pairing code shown on your Mac."), code: nil)
        }

        let pairRequest = PairDeviceRequest(
            code: trimmedCode,
            deviceName: currentDeviceName(),
            platform: "ios",
            appVersion: currentAppVersion()
        )

        authGeneration &+= 1
        let pairingAuthGen = authGeneration
        stopSSE()
        resyncDebounceTask?.cancel()
        deferredAuxiliaryTask?.cancel()
        for task in inFlightSessionTasks.values { task.cancel() }
        inFlightSessionTasks.removeAll()
        inFlightSessionTaskTokens.removeAll()
        cockpitFetchToken = nil
        lastCommittedCockpitSeq = nil
        lastCommittedCockpitRequestOrder = 0
        hasValidatedCurrentSession = false
        sessionStreamRevision.removeAll()
        sessionAuthoritativeEpoch.removeAll()
        dirtyAuthoritativeResyncWorkItemIds.removeAll()
        unconfirmedApprovalWorkItemIds.removeAll()
        sessionMutationGen.removeAll()
        delegationMutationGen.removeAll()
        approvalGuard.clearAll()
        delegationDetailsById = [:]
        collaborationRoutesByStageId = [:]
        snapshotCache.clear()
        sessionDetailCache.clearAll()
        draftStore.clearAll()
        draftWorkItemIds = []
        chatDraftPrefill = ""

        let pairResponse = try await api.pairDevice(endpoint: endpoint, request: pairRequest)
        guard authGeneration == pairingAuthGen else { return }

        let stored = StoredCredentials(
            endpointOrigin: endpoint.origin,
            token: pairResponse.token,
            deviceId: pairResponse.deviceId,
            deviceName: pairResponse.deviceName,
            hostName: nil
        )

        // Immediately verify authenticated cockpit, identity, and health BEFORE persisting credentials
        // or marking the session validated. Never swallow 401/revocation or unhealthy core responses.
        let freshSnapshot = try await api.fetchCockpit(endpoint: endpoint, token: stored.token, limit: 2)
        guard authGeneration == pairingAuthGen else { return }

        let identity: WhoAmIResponse?
        do {
            identity = try await api.whoAmI(endpoint: endpoint, token: stored.token)
        } catch let error as ArmilAPIError where error.isRevokedOrUnauthorized {
            if authGeneration == pairingAuthGen {
                try? keychain.clearCredentials()
                hasValidatedCurrentSession = false
            }
            throw error
        } catch {
            identity = nil
        }
        guard authGeneration == pairingAuthGen else { return }

        do {
            let healthResult = try await api.checkHealth(endpoint: endpoint)
            guard authGeneration == pairingAuthGen else { return }
            try HealthValidationPolicy.validate(healthResult.response)
            healthCapabilities = healthResult.response.capabilities
        } catch let error as ArmilAPIError where error.isRevokedOrUnauthorized {
            if authGeneration == pairingAuthGen {
                try? keychain.clearCredentials()
                hasValidatedCurrentSession = false
            }
            throw error
        } catch {
            if authGeneration == pairingAuthGen {
                try? keychain.clearCredentials()
                hasValidatedCurrentSession = false
            }
            throw error
        }
        guard authGeneration == pairingAuthGen else { return }

        if let seq = freshSnapshot.latestEventSeq {
            await sseClient.seedLastEventId(String(seq), for: "/api/v1/events")
            guard authGeneration == pairingAuthGen else { return }
        }

        let finalCreds = StoredCredentials(
            endpointOrigin: endpoint.origin,
            token: stored.token,
            deviceId: stored.deviceId,
            deviceName: stored.deviceName,
            hostName: identity?.hostName
        )
        try keychain.saveCredentials(finalCreds)
        credentials = finalCreds
        validatedEndpoint = endpoint
        whoAmI = identity
        snapshot = freshSnapshot
        snapshotCache.save(freshSnapshot)
        lastCockpitRefreshAt = Date()
        isOffline = false
        isReadOnlyCacheMode = false
        isValidatingCachedSession = false
        hasValidatedCurrentSession = true
        lastCommittedCockpitSeq = freshSnapshot.latestEventSeq
        lastCommittedCockpitRequestOrder = nextCockpitRequestOrder()
        offlineBannerMessage = nil
        lastConnectionError = nil
        diagnosticReport = nil
        conflictBannerMessage = nil
        selectedChatWorkItemId = nil
        selectedDiffWorkItemId = nil
        activeQueueIndex = 0
        rootRoute = .cockpit
        syncLocalAlertsAndBadge()

        startSSE()
        scheduleDeferredAuxiliaryRefresh()
        consumePendingDeepLinkIfReady()
    }

    // MARK: - SSE & Foreground Resilience (M-IOS-02 & M-IOS-06)

    private func nextCockpitRequestOrder() -> UInt64 {
        cockpitRequestOrder &+= 1
        return cockpitRequestOrder
    }

    /// Re-verifies `/health` (protocol compatibility) + `/whoami` (token validity) before unlocking writes
    /// after an SWR or offline-cached startup reconnects over SSE. Terminates fast on 401 or failure.
    private func revalidateCachedSessionIfNeeded(authGen: UInt64) async -> Bool {
        if hasValidatedCurrentSession { return true }
        guard authGeneration == authGen,
              let endpoint = validatedEndpoint,
              let stored = credentials else {
            return false
        }
        isValidatingCachedSession = true
        defer {
            if authGeneration == authGen {
                isValidatingCachedSession = false
            }
        }
        enum RevalOutcome: Sendable {
            case health(Result<HealthCheckResult, Error>)
            case whoAmI(Result<WhoAmIResponse, Error>)
        }
        let apiClient = self.api
        var validHealth: HealthCheckResult?
        var validIdentity: WhoAmIResponse?
        var failedError: Error?
        var revokedMessage: String?

        await withTaskGroup(of: RevalOutcome.self) { group in
            group.addTask {
                do { return .health(.success(try await apiClient.checkHealth(endpoint: endpoint))) }
                catch { return .health(.failure(error)) }
            }
            group.addTask {
                do { return .whoAmI(.success(try await apiClient.whoAmI(endpoint: endpoint, token: stored.token))) }
                catch { return .whoAmI(.failure(error)) }
            }
            while let outcome = await group.next() {
                guard self.authGeneration == authGen else {
                    group.cancelAll()
                    return
                }
                switch outcome {
                case .whoAmI(let res):
                    switch res {
                    case .success(let identity):
                        validIdentity = identity
                    case .failure(let err):
                        group.cancelAll()
                        if let apiErr = err as? ArmilAPIError, apiErr.isRevokedOrUnauthorized {
                            revokedMessage = apiErr.localizedDescription
                        } else {
                            failedError = err
                        }
                        return
                    }
                case .health(let res):
                    switch res {
                    case .success(let health):
                        do {
                            try HealthValidationPolicy.validate(health.response)
                            validHealth = health
                        } catch {
                            group.cancelAll()
                            failedError = error
                            return
                        }
                    case .failure(let err):
                        group.cancelAll()
                        failedError = err
                        return
                    }
                }
            }
        }

        guard authGeneration == authGen else { return false }
        if let revokedMessage {
            handleRevocation(message: revokedMessage)
            return false
        }
        guard let health = validHealth, let identity = validIdentity else {
            isReadOnlyCacheMode = true
            if let failedError {
                lastConnectionError = failedError.localizedDescription
                offlineBannerMessage = failedError.localizedDescription
            }
            return false
        }

        latencyMs = health.latencyMs
        healthCapabilities = health.response.capabilities
        whoAmI = identity
        let updated = StoredCredentials(
            endpointOrigin: stored.endpointOrigin,
            token: stored.token,
            deviceId: identity.deviceId,
            deviceName: identity.deviceName,
            hostName: identity.hostName
        )
        if updated != stored {
            credentials = updated
            try? keychain.saveCredentials(updated)
        }
        hasValidatedCurrentSession = true
        isReadOnlyCacheMode = false
        return true
    }

    public func startSSE() {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        let streamAuthGen = authGeneration
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.sseClient.stream(
                endpoint: endpoint,
                token: token,
                path: "/api/v1/events",
                trackLastEventId: true
            )
            for await message in stream {
                if Task.isCancelled || self.authGeneration != streamAuthGen { break }
                switch message {
                case .connected:
                    let wasOffline = self.isOffline
                    if !self.hasValidatedCurrentSession {
                        let validated = await self.revalidateCachedSessionIfNeeded(authGen: streamAuthGen)
                        guard !Task.isCancelled, self.authGeneration == streamAuthGen else { break }
                        if !validated {
                            // Keep read-only lock active until `/health` & `/whoami` succeed.
                            continue
                        }
                    }
                    let recentlyRefreshed = self.lastCockpitRefreshAt.map { Date().timeIntervalSince($0) < 3.0 } ?? false
                    if !self.unconfirmedApprovalWorkItemIds.isEmpty {
                        // Keep write lock active until authoritative cockpit & session refreshes confirm
                        // all pending-confirmation approvals after an offline drop or 409 conflict.
                        await self.refreshCockpitSnapshot()
                        guard !Task.isCancelled, self.authGeneration == streamAuthGen else { break }
                        for unconfirmedId in Array(self.unconfirmedApprovalWorkItemIds) {
                            _ = await self.refreshSingleSession(workItemId: unconfirmedId, silent: true, forceFresh: true)
                            guard !Task.isCancelled, self.authGeneration == streamAuthGen else { break }
                        }
                        if self.unconfirmedApprovalWorkItemIds.isEmpty && self.hasValidatedCurrentSession {
                            self.isOffline = false
                            self.isReadOnlyCacheMode = false
                            self.offlineBannerMessage = nil
                            self.lastConnectionError = nil
                        }
                    } else {
                        self.isOffline = false
                        self.isReadOnlyCacheMode = false
                        self.offlineBannerMessage = nil
                        self.lastConnectionError = nil
                        if wasOffline || !recentlyRefreshed {
                            await self.refreshCockpitSnapshot()
                        }
                    }
                case .event(let sse):
                    switch GlobalSSEEventPolicy.classify(event: sse) {
                    case .ignore:
                        break
                    case .immediateFullResync:
                        await self.refreshCockpitSnapshot()
                    case .resyncCockpit(let hintWorkItemId):
                        let needsSingleResync = self.applyIncrementalSSEPatchIfApplicable(sse)
                        if let hintId = hintWorkItemId,
                           hintId == self.selectedChatWorkItemId,
                           (self.sessionStreamTask == nil || needsSingleResync) {
                            self.scheduleSingleSessionResync(workItemId: hintId, delayMs: 250, forceFresh: needsSingleResync)
                        }
                        self.scheduleSnapshotResync()
                    }
                case .revoked(let msg):
                    guard self.authGeneration == streamAuthGen else { return }
                    self.handleRevocation(message: msg)
                    return
                case .disconnected(let reason):
                    guard self.authGeneration == streamAuthGen else { return }
                    self.isOffline = true
                    self.lastConnectionError = reason
                    self.offlineBannerMessage = self.isReadOnlyCacheMode || !self.hasValidatedCurrentSession
                        ? self.t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
                        : self.t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
                }
            }
        }
    }

    public func stopSSE() {
        sseTask?.cancel()
        sseTask = nil
        stopSessionStream()
    }

    /// Stops any active single-session stream for `workItemId` before an authoritative post-mutation GET
    /// so no stale buffered frames can race with the fresh response.
    private func stopSessionStreamIfActive(workItemId: String) {
        guard activeStreamWorkItemId == workItemId else { return }
        stopSessionStream()
    }

    /// Re-subscribes to the single-session stream strictly AFTER an authoritative post-mutation GET completes
    /// so Core's new rev-1 `session.snapshot` is guaranteed >= the committed state.
    private func restartSessionStreamIfViewing(workItemId: String) {
        guard selectedChatWorkItemId == workItemId, rootRoute == .cockpit else { return }
        if activeStreamWorkItemId != workItemId || sessionStreamTask == nil {
            startSessionStream(workItemId: workItemId)
        }
    }

    /// Subscribes to single-session SSE stream (`GET /api/v1/cockpit/sessions/:workItemId/stream`)
    /// while the user is actively viewing a session in Live Chat (`docs/PROTOCOL.md` §3).
    /// Strictly validates target identity & stream revision, guards against pre-GET/pre-mutation buffered snapshots,
    /// merges turn history instead of truncating, and NEVER shares `Last-Event-ID` with `/api/v1/events`.
    public func startSessionStream(workItemId: String) {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        if activeStreamWorkItemId == workItemId, sessionStreamTask != nil { return }
        stopSessionStream()
        activeStreamWorkItemId = workItemId
        sessionStreamRevision[workItemId] = nil
        let streamAuthGen = authGeneration
        let encodedId = workItemId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? workItemId
        let path = "/api/v1/cockpit/sessions/\(encodedId)/stream"

        sessionStreamTask = Task { [weak self] in
            guard let self else { return }
            var hasConnectedOnce = false
            var streamConnectEpoch = self.sessionAuthoritativeEpoch[workItemId] ?? 0
            let stream = await self.sseClient.stream(
                endpoint: endpoint,
                token: token,
                path: path,
                trackLastEventId: false
            )
            for await message in stream {
                if Task.isCancelled || self.authGeneration != streamAuthGen || self.activeStreamWorkItemId != workItemId {
                    break
                }
                switch message {
                case .connected:
                    // Core resets stream revision to 1 and immediately pushes a fresh `session.snapshot`
                    // on every connect/reconnect. Do NOT synchronously await GET before consuming that frame
                    // (otherwise a newer GET could commit first and then be overwritten by the buffered rev-1 snapshot).
                    // Keep the initial `streamConnectEpoch` captured before opening the HTTP stream; only advance
                    // `streamConnectEpoch` on reconnects (`hasConnectedOnce == true`).
                    self.sessionStreamRevision[workItemId] = nil
                    if hasConnectedOnce {
                        streamConnectEpoch = self.sessionAuthoritativeEpoch[workItemId] ?? 0
                        self.scheduleSingleSessionResync(workItemId: workItemId, delayMs: 400)
                    }
                    hasConnectedOnce = true
                case .event(let sse):
                    if sse.event == "session.snapshot" {
                        guard let data = sse.data.data(using: .utf8),
                              let payload = try? JSONDecoder().decode(SessionSnapshotEventPayload.self, from: data),
                              payload.session.workItemId == workItemId else {
                            // Identity-less or malformed snapshot frame must NEVER insert a synthetic UUID session.
                            self.scheduleSingleSessionResync(workItemId: workItemId, delayMs: 200, forceFresh: true)
                            continue
                        }
                        if let rev = payload.revision,
                           let lastRev = self.sessionStreamRevision[workItemId],
                           rev < lastRev {
                            continue
                        }
                        // Drop a buffered initial snapshot (rev <= 1) if an authoritative GET or local mutation
                        // already committed AFTER this stream connection opened.
                        let currentEpoch = self.sessionAuthoritativeEpoch[workItemId] ?? 0
                        if currentEpoch > streamConnectEpoch && (payload.revision ?? 1) <= 1 {
                            continue
                        }
                        if let rev = payload.revision {
                            self.sessionStreamRevision[workItemId] = rev
                        }
                        // Do not let an older queued snapshot overwrite an actively in-flight local approval/mutation.
                        if self.busyWorkItemIds.contains(workItemId) {
                            continue
                        }
                        self.sessionResyncDebounceTask?.cancel()
                        self.commitSessionUpdate(payload.session, mergeHistory: true, persistDetail: true)
                        self.hydratedSessionIds.insert(workItemId)
                        self.lastFullFetchAt[workItemId] = Date()
                    } else if sse.event == "session.patch" {
                        let needsResync = self.applyIncrementalSSEPatchIfApplicable(sse, defaultWorkItemId: workItemId)
                        if needsResync {
                            self.scheduleSingleSessionResync(workItemId: workItemId, delayMs: 350, forceFresh: true)
                        }
                    } else if sse.event == "session.closed" {
                        self.scheduleSnapshotResync()
                    }
                case .revoked(let msg):
                    guard self.authGeneration == streamAuthGen else { return }
                    self.handleRevocation(message: msg)
                    return
                case .disconnected:
                    // Global `/api/v1/events` tracks host connectivity; keep per-session disconnects silent.
                    break
                }
            }
        }
    }

    public func stopSessionStream() {
        sessionStreamTask?.cancel()
        sessionStreamTask = nil
        sessionResyncDebounceTask?.cancel()
        sessionResyncDebounceTask = nil
        if let prevId = activeStreamWorkItemId {
            sessionStreamRevision.removeValue(forKey: prevId)
        }
        activeStreamWorkItemId = nil
    }

    private func scheduleSingleSessionResync(workItemId: String, delayMs: UInt64 = 500, forceFresh: Bool = false) {
        sessionResyncDebounceTask?.cancel()
        let startAuthGen = authGeneration
        sessionResyncDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            guard let self, !Task.isCancelled, self.authGeneration == startAuthGen else { return }
            _ = await self.refreshSingleSession(workItemId: workItemId, silent: true, forceFresh: forceFresh)
        }
    }

    public func handleSceneBecameActive() {
        switch rootRoute {
        case .coldLaunch:
            if case .offline = coldLaunchState {
                Task {
                    await self.performColdLaunchHandshake(resetConnections: true)
                }
            }
        case .cockpit:
            let startAuthGen = authGeneration
            Task {
                await notificationManager.refreshAuthorizationStatus()
                guard self.authGeneration == startAuthGen, self.rootRoute == .cockpit else { return }
                if isOffline {
                    api.resetConnections(cancelInFlight: true)
                    await sseClient.resetConnections(cancelInFlight: true)
                    guard self.authGeneration == startAuthGen, self.rootRoute == .cockpit else { return }
                }
                await refreshCockpitSnapshot()
                guard self.authGeneration == startAuthGen, self.rootRoute == .cockpit else { return }
                startSSE()
                if let openChatId = selectedChatWorkItemId {
                    startSessionStream(workItemId: openChatId)
                }
            }
        case .pairing:
            break
        }
    }

    public func handleSceneMovedToBackground() {
        stopSSE()
    }

    private func scheduleSnapshotResync() {
        resyncDebounceTask?.cancel()
        resyncDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshCockpitSnapshot()
        }
    }

    private func commitCockpitSnapshot(
        _ fresh: CockpitSnapshot,
        elapsedMs: Int,
        requestOrder: UInt64,
        startedMutationGens: [String: UInt64],
        startedSessionEpochs: [String: UInt64],
        startAuthGen: UInt64
    ) async {
        guard authGeneration == startAuthGen else { return }
        // Never regress UI or persisted snapshot to an older event seq (e.g. slow SWR cockpit returning seq=100
        // after an SSE-triggered cockpit refresh already committed seq=101).
        if let incomingSeq = fresh.latestEventSeq,
           let committedSeq = lastCommittedCockpitSeq,
           incomingSeq < committedSeq {
            return
        }
        if fresh.latestEventSeq == nil && requestOrder < lastCommittedCockpitRequestOrder {
            return
        }

        latencyMs = elapsedMs
        lastCockpitRefreshAt = Date()
        lastCommittedCockpitRequestOrder = max(lastCommittedCockpitRequestOrder, requestOrder)
        if let seq = fresh.latestEventSeq {
            lastCommittedCockpitSeq = max(lastCommittedCockpitSeq ?? seq, seq)
            await sseClient.seedLastEventId(String(seq), for: "/api/v1/events")
            guard authGeneration == startAuthGen else { return }
            // Re-check monotonicity across the await suspension point.
            if let committedAfterAwait = lastCommittedCockpitSeq, seq < committedAfterAwait {
                return
            }
        }
        let previousById = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.workItemId, $0) })
        var confirmedWorkItemIds = Set<String>()
        let mergedSessions = fresh.sessions.map { rawIncoming -> CockpitSession in
            let incoming = approvalGuard.sanitizing(rawIncoming)
            let startGen = startedMutationGens[incoming.workItemId] ?? 0
            let currentGen = sessionMutationGen[incoming.workItemId] ?? 0
            let startEpoch = startedSessionEpochs[incoming.workItemId] ?? 0
            let currentEpoch = sessionAuthoritativeEpoch[incoming.workItemId] ?? 0
            if (currentGen > startGen || currentEpoch > startEpoch || busyWorkItemIds.contains(incoming.workItemId)),
               let newerLocal = previousById[incoming.workItemId] {
                // Either a local mutation OR a fresher single-session SSE snapshot/patch committed while this
                // global cockpit GET was in flight. Never overwrite fresher live metadata with a stale cockpit response.
                return approvalGuard.sanitizing(newerLocal)
            }
            confirmedWorkItemIds.insert(incoming.workItemId)
            let richer = previousById[incoming.workItemId]
                ?? sessionDetailCache.memorySession(for: incoming.workItemId)
            return approvalGuard.sanitizing(
                SessionTurnMerger.mergeSummary(incoming, preservingRicher: richer)
            )
        }
        for confirmedId in confirmedWorkItemIds {
            unconfirmedApprovalWorkItemIds.remove(confirmedId)
        }
        let mergedSnapshot = CockpitSnapshot(
            projects: fresh.projects,
            agents: fresh.agents,
            engines: fresh.engines,
            sessions: mergedSessions,
            latestEventSeq: fresh.latestEventSeq ?? snapshot.latestEventSeq
        )
        snapshot = mergedSnapshot
        snapshotCache.save(mergedSnapshot)
        if hasValidatedCurrentSession && unconfirmedApprovalWorkItemIds.isEmpty {
            isOffline = false
            isReadOnlyCacheMode = false
            offlineBannerMessage = nil
        }
        lastConnectionError = nil
        conflictBannerMessage = nil
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    public func refreshCockpitSnapshot() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        if isRefreshingCockpit {
            needsAnotherCockpitRefresh = true
            return
        }
        let startAuthGen = authGeneration
        let fetchToken = UUID()
        let reqOrder = nextCockpitRequestOrder()
        cockpitFetchToken = fetchToken
        isRefreshingCockpit = true
        let startedMutationGens = sessionMutationGen
        let startedSessionEpochs = sessionAuthoritativeEpoch
        defer {
            if cockpitFetchToken == fetchToken {
                isRefreshingCockpit = false
                cockpitFetchToken = nil
                if needsAnotherCockpitRefresh && authGeneration == startAuthGen {
                    needsAnotherCockpitRefresh = false
                    Task { await self.refreshCockpitSnapshot() }
                } else {
                    needsAnotherCockpitRefresh = false
                }
            }
        }

        do {
            let start = Date()
            let fresh = try await api.fetchCockpit(endpoint: endpoint, token: token, limit: 2)
            guard authGeneration == startAuthGen, cockpitFetchToken == fetchToken else { return }
            let elapsedMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
            await commitCockpitSnapshot(
                fresh,
                elapsedMs: elapsedMs,
                requestOrder: reqOrder,
                startedMutationGens: startedMutationGens,
                startedSessionEpochs: startedSessionEpochs,
                startAuthGen: startAuthGen
            )
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen, cockpitFetchToken == fetchToken else { return }
            handleAPIError(error)
        } catch {
            guard authGeneration == startAuthGen, cockpitFetchToken == fetchToken else { return }
            isOffline = true
            lastConnectionError = error.localizedDescription
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
        }
    }

    private func clampQueueIndex() {
        let queueCount = actionableQueue.count
        if queueCount == 0 {
            activeQueueIndex = 0
        } else if activeQueueIndex >= queueCount {
            activeQueueIndex = queueCount - 1
        }
    }

    @discardableResult
    public func refreshSingleSession(workItemId: String, silent: Bool = false, forceFresh: Bool = false) async -> Bool {
        let initialAuthGen = authGeneration
        guard validatedEndpoint != nil, credentials?.token != nil else { return false }

        // Deduplicate concurrent fetches for the same session ONLY when `forceFresh == false`.
        // Capture `initialAuthGen` and `epochBeforeWait` BEFORE awaiting so:
        // 1. Unpair/re-pair during the wait can never retry with old credentials under a new identity generation.
        // 2. If a superseding `forceFresh` task took over (or already completed and advanced `sessionAuthoritativeEpoch`),
        //    this caller joins/reuses that fresher result instead of spawning a third GET that clobbers its token.
        if !forceFresh && inFlightSessionTasks[workItemId] != nil {
            let epochBeforeWait = sessionAuthoritativeEpoch[workItemId] ?? 0
            var lastOutcome: SingleSessionFetchOutcome = .failed
            while let existingTask = inFlightSessionTasks[workItemId] {
                let existingToken = inFlightSessionTaskTokens[workItemId]
                lastOutcome = await existingTask.value
                guard authGeneration == initialAuthGen else { return false }
                if (sessionAuthoritativeEpoch[workItemId] ?? 0) > epochBeforeWait {
                    return true
                }
                if let nextToken = inFlightSessionTaskTokens[workItemId], nextToken != existingToken {
                    continue
                }
                break
            }
            if lastOutcome == .committed || silent {
                return lastOutcome == .committed
            }
            // A silent background prefetch truly failed (with no newer task taking over or committing)
            // while the user actively opened this session — retry visibly with fresh credentials check below.
        }

        guard authGeneration == initialAuthGen,
              let endpoint = validatedEndpoint,
              let token = credentials?.token else {
            return false
        }

        if forceFresh {
            inFlightSessionTasks[workItemId]?.cancel()
            dirtyAuthoritativeResyncWorkItemIds.insert(workItemId)
        }

        let startAuthGen = initialAuthGen
        let startGen = sessionMutationGen[workItemId] ?? 0
        let startEpoch = sessionAuthoritativeEpoch[workItemId] ?? 0
        let fetchToken = UUID()
        inFlightSessionTaskTokens[workItemId] = fetchToken
        if !silent {
            loadingSessionIds.insert(workItemId)
        }
        let task = Task<SingleSessionFetchOutcome, Never> { [weak self] in
            guard let self else { return .failed }
            defer {
                if self.inFlightSessionTaskTokens[workItemId] == fetchToken {
                    self.loadingSessionIds.remove(workItemId)
                    self.inFlightSessionTasks.removeValue(forKey: workItemId)
                    self.inFlightSessionTaskTokens.removeValue(forKey: workItemId)
                }
            }
            do {
                let rawUpdated = try await self.api.fetchSession(endpoint: endpoint, token: token, workItemId: workItemId)
                guard self.authGeneration == startAuthGen else { return .supersededOrStale }
                guard self.inFlightSessionTaskTokens[workItemId] == fetchToken else { return .supersededOrStale }
                let currentGen = self.sessionMutationGen[workItemId] ?? 0
                let currentEpoch = self.sessionAuthoritativeEpoch[workItemId] ?? 0
                let existingSession = self.cachedSessionsById[workItemId]
                let advancesExecution: Bool = {
                    guard let existingSession else { return false }
                    return rawUpdated.stageId != existingSession.stageId || rawUpdated.attempts > existingSession.attempts
                }()
                if currentGen > startGen {
                    // A newer local mutation happened while this GET was in flight — ignore stale overwrite.
                    return .supersededOrStale
                }
                if currentEpoch > startEpoch && !advancesExecution {
                    // A fresher actionable SSE snapshot/patch committed on the same execution while this GET
                    // was in flight — never overwrite fresher live state with an older GET response.
                    // If a dirty authoritative resync (e.g. attempt switch / unidentified approval) is still pending,
                    // schedule one coalesced follow-up refresh so it never stalls.
                    if self.dirtyAuthoritativeResyncWorkItemIds.contains(workItemId) {
                        self.scheduleSingleSessionResync(workItemId: workItemId, delayMs: 80, forceFresh: true)
                    }
                    return .supersededOrStale
                }
                self.commitSessionUpdate(rawUpdated, mergeHistory: true, persistDetail: true)
                self.hydratedSessionIds.insert(workItemId)
                self.lastFullFetchAt[workItemId] = Date()
                return .committed
            } catch let error as ArmilAPIError {
                guard self.authGeneration == startAuthGen,
                      self.inFlightSessionTaskTokens[workItemId] == fetchToken else {
                    return .supersededOrStale
                }
                if error.isRevokedOrUnauthorized {
                    self.handleRevocation(message: error.localizedDescription)
                } else if !silent {
                    self.handleAPIError(error)
                }
                return .failed
            } catch {
                guard self.authGeneration == startAuthGen,
                      self.inFlightSessionTaskTokens[workItemId] == fetchToken,
                      !(error is CancellationError) else {
                    return .supersededOrStale
                }
                if !silent {
                    self.isOffline = true
                    self.lastConnectionError = error.localizedDescription
                    self.offlineBannerMessage = self.t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
                }
                return .failed
            }
        }
        inFlightSessionTasks[workItemId] = task
        return await task.value == .committed
    }

    public func slashCommands(for session: CockpitSession) -> (commands: [SlashCommandDescriptor], isFallback: Bool) {
        let engine = agentDescriptor(for: session.agentId)?.resolvedEngine
        let resolved = slashCatalog.commands(forAgentId: session.agentId, engine: engine)
        if !resolved.isEmpty {
            return (resolved, false)
        }
        return (SlashCatalogResponse.fallbackCommands(forAgentId: session.agentId, engine: engine), true)
    }

    public func refreshSlashCatalog() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        guard !isLoadingSlashCatalog else { return }
        let startAuthGen = authGeneration
        isLoadingSlashCatalog = true
        defer { isLoadingSlashCatalog = false }
        do {
            let catalog = try await api.fetchSlashCatalog(endpoint: endpoint, token: token)
            guard authGeneration == startAuthGen else { return }
            slashCatalog = catalog
            slashCatalogError = nil
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            } else {
                slashCatalogError = error.localizedDescription
            }
        } catch {
            guard authGeneration == startAuthGen else { return }
            slashCatalogError = error.localizedDescription
        }
    }

    public func refreshEngines() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        let startAuthGen = authGeneration
        if let response = try? await api.fetchEngines(endpoint: endpoint, token: token),
           authGeneration == startAuthGen,
           !response.engines.isEmpty {
            engineFullViews = response.engines
        }
    }

    public func refreshCollaborationPresets() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        let startAuthGen = authGeneration
        if let response = try? await api.fetchCollaborationPresets(endpoint: endpoint, token: token),
           authGeneration == startAuthGen {
            collaborationPresets = response.presets
        }
    }

    public func fetchHandoffPreflight(
        session: CockpitSession,
        targetAgentId: String,
        mode: String = "inplace"
    ) async -> HandoffPreflightResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token, !isOffline else { return nil }
        return try? await api.fetchHandoffPreflight(
            endpoint: endpoint,
            token: token,
            stageId: session.stageId,
            agentId: targetAgentId,
            mode: mode
        )
    }

    public func refreshAuxiliaryMetadata(force: Bool = false) async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        if !force, let last = lastAuxiliaryRefreshAt, Date().timeIntervalSince(last) < 60.0 {
            return
        }
        let startAuthGen = authGeneration
        lastAuxiliaryRefreshAt = Date()
        async let slashTask: Void = refreshSlashCatalog()
        async let enginesTask: Void = refreshEngines()
        async let presetsTask: Void = refreshCollaborationPresets()
        async let keepAwakeTask = try? api.fetchKeepAwake(endpoint: endpoint, token: token)
        async let pushTask = try? api.fetchPushRelay(endpoint: endpoint, token: token)
        _ = await (slashTask, enginesTask, presetsTask)
        guard authGeneration == startAuthGen else { return }
        if let keepAwake = await keepAwakeTask {
            guard authGeneration == startAuthGen else { return }
            keepAwakeStatus = keepAwake
        }
        if let push = await pushTask {
            guard authGeneration == startAuthGen else { return }
            pushRelaySettings = push
        }
    }

    @discardableResult
    private func applyIncrementalSSEPatchIfApplicable(_ sse: SSEEvent, defaultWorkItemId: String? = nil) -> Bool {
        guard sse.event == "session.patch", let data = sse.data.data(using: .utf8) else {
            return false
        }
        guard let patch = try? JSONDecoder().decode(SessionPatchEventPayload.self, from: data) else {
            return defaultWorkItemId != nil
        }

        var sessions = snapshot.sessions
        let targetIndex: Int?
        if let subscribedWi = defaultWorkItemId, !subscribedWi.isEmpty {
            // Single-session stream subscription MUST strictly match the subscribed session.
            if let explicitWi = patch.workItemId, !explicitWi.isEmpty, explicitWi != subscribedWi {
                return false
            }
            guard let idx = sessions.firstIndex(where: { $0.workItemId == subscribedWi }) else {
                return patch.hasRoundPatch || patch.needsAuthoritativeResync
            }
            if let explicitSt = patch.stageId, !explicitSt.isEmpty, sessions[idx].stageId != explicitSt {
                dirtyAuthoritativeResyncWorkItemIds.insert(sessions[idx].workItemId)
                return true
            }
            targetIndex = idx
        } else if let wi = patch.workItemId, !wi.isEmpty {
            guard let idx = sessions.firstIndex(where: { $0.workItemId == wi }) else {
                return false
            }
            if let explicitSt = patch.stageId, !explicitSt.isEmpty, sessions[idx].stageId != explicitSt {
                dirtyAuthoritativeResyncWorkItemIds.insert(sessions[idx].workItemId)
                return true
            }
            targetIndex = idx
        } else if let st = patch.stageId, !st.isEmpty {
            targetIndex = sessions.firstIndex(where: { $0.stageId == st })
        } else {
            targetIndex = nil
        }

        guard let idx = targetIndex else {
            return patch.hasRoundPatch || patch.needsAuthoritativeResync
        }

        let targetSession = sessions[idx]
        // Do not let a pre-mutation queued patch overwrite optimistic state while a mutation is in flight.
        if busyWorkItemIds.contains(targetSession.workItemId) {
            return false
        }
        if defaultWorkItemId != nil, let rev = patch.revision {
            if let lastRev = sessionStreamRevision[targetSession.workItemId], rev < lastRev {
                return false
            }
            sessionStreamRevision[targetSession.workItemId] = rev
        }

        // Execution attempt switch MUST NOT mutate `attempts` in-place while reusing old turns/approvals.
        // Mark dirty and trigger an authoritative single-session refresh for the new execution attempt instead.
        if let patchAttempt = patch.attempt, patchAttempt != targetSession.attempts {
            dirtyAuthoritativeResyncWorkItemIds.insert(targetSession.workItemId)
            return true
        }
        if patch.needsAuthoritativeResync {
            dirtyAuthoritativeResyncWorkItemIds.insert(targetSession.workItemId)
        }

        let hasActionableStatePatch = patch.status != nil
            || patch.hasCanAcceptPatch
            || patch.hasApprovalsPatch
            || patch.hasCollaborationPatch
            || patch.hasPendingSwitchPatch
            || patch.hasGoalPatch
            || patch.hasFaultPatch
        let hasMetadataPatch = hasActionableStatePatch || patch.hasContextUsagePatch

        if hasMetadataPatch {
            let nextCollaboration = patch.hasCollaborationPatch ? patch.collaboration : targetSession.collaboration
            let nextChildApprovals = nextCollaboration?.pendingApprovals ?? []
            var resolvedPatchStatus = patch.status
            // Normalize waiting states when a patch explicitly clears `approvals: []` without sending `state`,
            // preventing `SessionPolicy.focusCardKind` from leaving a stale waitingApproval state.
            if resolvedPatchStatus == nil,
               patch.hasApprovalsPatch,
               !patch.needsAuthoritativeResync,
               patch.pendingApproval == nil,
               patch.pendingQuestion == nil,
               nextChildApprovals.isEmpty,
               (targetSession.status == .waitingApproval || targetSession.status == .waitingQuestion) {
                resolvedPatchStatus = .running
            }

            let updated = targetSession.updating(
                status: resolvedPatchStatus,
                collaborationPatch: (patch.hasCollaborationPatch, patch.collaboration),
                pendingSwitchPatch: (patch.hasPendingSwitchPatch, patch.pendingSwitch),
                pendingApprovalPatch: (patch.hasApprovalsPatch, patch.pendingApproval),
                pendingQuestionPatch: (patch.hasApprovalsPatch, patch.pendingQuestion),
                goalPatch: (patch.hasGoalPatch, patch.goal),
                faultPatch: (patch.hasFaultPatch, patch.fault),
                contextUsagePatch: (patch.hasContextUsagePatch, patch.contextUsage),
                serverCanAcceptPatch: (patch.hasCanAcceptPatch, patch.canAccept)
            )
            sessions[idx] = approvalGuard.sanitizing(updated)
            // Only actionable state changes advance `sessionAuthoritativeEpoch`; telemetry-only `contextUsage`
            // patches must never invalidate an in-flight authoritative GET (e.g. an attempt-switch resync).
            if hasActionableStatePatch {
                sessionAuthoritativeEpoch[targetSession.workItemId] = (sessionAuthoritativeEpoch[targetSession.workItemId] ?? 0) &+ 1
            }
            snapshot = snapshot.replacingSessions(sessions)
            clampQueueIndex()
            syncLocalAlertsAndBadge()
        }
        return patch.hasRoundPatch || patch.needsAuthoritativeResync
    }

    /// Unified session commit entry point: preserves richer cached/in-memory turns on same stage & attempt
    /// (preventing `limit=10` summary GET or SSE `session.snapshot` from truncating history or creating gaps),
    /// applies scoped approval tombstones, and preserves snapshot metadata (`latestEventSeq`).
    private func commitSessionUpdate(
        _ rawIncoming: CockpitSession,
        mergeHistory: Bool,
        persistDetail: Bool
    ) {
        sessionAuthoritativeEpoch[rawIncoming.workItemId] = (sessionAuthoritativeEpoch[rawIncoming.workItemId] ?? 0) &+ 1
        dirtyAuthoritativeResyncWorkItemIds.remove(rawIncoming.workItemId)
        unconfirmedApprovalWorkItemIds.remove(rawIncoming.workItemId)
        let projectName = snapshot.projects.first(where: { $0.id == rawIncoming.projectId })?.name ?? rawIncoming.projectName
        let withProject = projectName == rawIncoming.projectName ? rawIncoming : rawIncoming.updating(projectName: projectName)

        let merged: CockpitSession
        if mergeHistory {
            let existingMem = cachedSessionsById[withProject.workItemId]
            let existingCache = sessionDetailCache.memorySession(for: withProject.workItemId)
            let mergedWithCache = SessionTurnMerger.mergeSummary(withProject, preservingRicher: existingCache)
            merged = SessionTurnMerger.mergeSummary(mergedWithCache, preservingRicher: existingMem)
        } else {
            merged = withProject
        }

        let normalized = approvalGuard.sanitizing(merged)
        var sessions = snapshot.sessions
        if let idx = sessions.firstIndex(where: { $0.workItemId == normalized.workItemId }) {
            sessions[idx] = normalized
        } else {
            sessions.insert(normalized, at: 0)
        }
        if persistDetail {
            sessionDetailCache.save(normalized)
            ArmilMarkdownParser.prewarm(turns: normalized.turns)
        }
        snapshot = snapshot.replacingSessions(sessions)
        snapshotCache.save(snapshot)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    private func replaceSession(_ updated: CockpitSession, persistDetail: Bool = false) {
        commitSessionUpdate(updated, mergeHistory: persistDetail, persistDetail: persistDetail)
    }

    // MARK: - Revocation & Error Handling (SPEC §1.3)

    public func handleRevocation(message: String) {
        authGeneration &+= 1
        stopSSE()
        resyncDebounceTask?.cancel()
        resyncDebounceTask = nil
        deferredAuxiliaryTask?.cancel()
        deferredAuxiliaryTask = nil
        pathReconnectDebounceTask?.cancel()
        pathReconnectDebounceTask = nil
        cockpitFetchToken = nil
        lastCommittedCockpitSeq = nil
        lastCommittedCockpitRequestOrder = 0
        isRefreshingCockpit = false
        needsAnotherCockpitRefresh = false
        isValidatingCachedSession = false
        hasValidatedCurrentSession = false
        sessionStreamRevision.removeAll()
        sessionAuthoritativeEpoch.removeAll()
        dirtyAuthoritativeResyncWorkItemIds.removeAll()
        unconfirmedApprovalWorkItemIds.removeAll()
        try? keychain.clearCredentials()
        snapshot = CockpitSnapshot()
        snapshotCache.clear()
        sessionDetailCache.clearAll()
        for task in inFlightSessionTasks.values { task.cancel() }
        inFlightSessionTasks.removeAll()
        inFlightSessionTaskTokens.removeAll()
        lastFullFetchAt.removeAll()
        approvalGuard.clearAll()
        sessionMutationGen.removeAll()
        delegationMutationGen.removeAll()
        lastCockpitRefreshAt = nil
        lastAuxiliaryRefreshAt = nil
        Task { await sseClient.resetLastEventId() }
        loadingSessionIds.removeAll()
        hydratedSessionIds.removeAll()
        draftStore.clearAll()
        draftWorkItemIds = []
        chatDraftPrefill = ""
        attachmentCache.removeAll()
        attachmentCacheOrder.removeAll()
        notificationManager.resetTracking()
        credentials = nil
        validatedEndpoint = nil
        whoAmI = nil
        healthCapabilities = nil
        engineFullViews = []
        collaborationPresets = []
        inspectedDelegation = nil
        delegationDetailsById = [:]
        collaborationRoutesByStageId = [:]
        busyDelegationIds = []
        selectedChatWorkItemId = nil
        selectedDiffWorkItemId = nil
        showSessionsDrawer = false
        showNewTaskSheet = false
        showHostStatusSheet = false
        isOffline = false
        isReadOnlyCacheMode = false
        offlineBannerMessage = nil
        lastConnectionError = nil
        diagnosticReport = nil
        conflictBannerMessage = nil
        rootRoute = .pairing(revocationBanner: message)
    }

    public func handleAPIError(_ error: ArmilAPIError) {
        if error.isRevokedOrUnauthorized {
            handleRevocation(message: error.localizedDescription)
            return
        }
        if error.isConflict {
            conflictBannerMessage = t(
                "Mac 端状态已变化（\(error.localizedDescription)），正在重新同步…",
                "State changed on Mac (\(error.localizedDescription)). Resyncing…"
            )
            Task {
                await refreshCockpitSnapshot()
            }
            return
        }
        if error.isOfflineOrUnreachable {
            isOffline = true
            lastConnectionError = error.localizedDescription
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return
        }
        transientStatusNotice = error.localizedDescription
    }

    public func dismissConflictBannerAndSync() {
        conflictBannerMessage = nil
        Task { await refreshCockpitSnapshot() }
    }

    // MARK: - Deep Link Routing (`armil://`, M-IOS-07)

    public func handleDeepLink(_ url: URL) {
        guard let link = DeepLinkRouter.parse(url) else { return }
        pendingDeepLink = link
        consumePendingDeepLinkIfReady()
    }

    public func consumePendingDeepLinkIfReady() {
        guard rootRoute == .cockpit, let link = pendingDeepLink else { return }
        pendingDeepLink = nil

        if link.prefersQueueLanding,
           let queueIdx = actionableQueue.firstIndex(where: { $0.workItemId == link.workItemId }) {
            selectedChatWorkItemId = nil
            selectedDiffWorkItemId = nil
            activeQueueIndex = queueIdx
            prefetchSessionIfNeeded(workItemId: link.workItemId)
        } else {
            openChat(workItemId: link.workItemId)
        }
    }

    // MARK: - Mutations (M-IOS-02 ~ M-IOS-07)

    @discardableResult
    private func bumpMutationGeneration(for workItemId: String) -> UInt64 {
        let next = (sessionMutationGen[workItemId] ?? 0) &+ 1
        sessionMutationGen[workItemId] = next
        return next
    }

    private struct ApprovalRollbackSnapshot {
        let stageId: String
        let attempts: Int
        let status: SessionStatus
        let pendingApproval: PendingApproval?
        let pendingQuestion: PendingQuestion?
        let collaboration: SessionCollaborationState?
    }

    private func captureApprovalRollback(workItemId: String) -> ApprovalRollbackSnapshot? {
        guard let current = cachedSessionsById[workItemId] else { return nil }
        return ApprovalRollbackSnapshot(
            stageId: current.stageId,
            attempts: current.attempts,
            status: current.status,
            pendingApproval: current.pendingApproval,
            pendingQuestion: current.pendingQuestion,
            collaboration: current.collaboration
        )
    }

    private func applyOptimisticApprovalRemoval(workItemId: String, key: ApprovalTombstoneKey) {
        var sessions = snapshot.sessions
        guard let idx = sessions.firstIndex(where: { $0.workItemId == workItemId }) else { return }
        let updated = sessions[idx].applyingApprovalTombstones([key])
        guard updated != sessions[idx] else { return }
        sessionAuthoritativeEpoch[workItemId] = (sessionAuthoritativeEpoch[workItemId] ?? 0) &+ 1
        sessions[idx] = updated
        snapshot = snapshot.replacingSessions(sessions)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    /// Restores an optimistically removed approval/question/delegation-start back into the live session
    /// when submission fails deterministically or remains offline after failed verification.
    /// Never overwrites newer replacement approvals or terminal session states.
    private func restoreOptimisticApproval(
        workItemId: String,
        key: ApprovalTombstoneKey,
        backup: ApprovalRollbackSnapshot?
    ) {
        guard let backup else { return }
        var sessions = snapshot.sessions
        guard let idx = sessions.firstIndex(where: { $0.workItemId == workItemId }) else { return }
        let current = sessions[idx]
        guard current.status != .accepted, current.status != .interrupted else { return }

        var restored = current
        switch key {
        case .toolApproval(_, let stageId, let attempt, let requestId):
            guard current.stageId == stageId,
                  (attempt == nil || current.attempts == attempt),
                  current.pendingApproval == nil,
                  let original = backup.pendingApproval,
                  original.requestId == requestId else { return }
            let nextStatus: SessionStatus = current.status == .running ? .waitingApproval : current.status
            restored = current.updating(
                status: nextStatus,
                pendingApprovalPatch: (true, original)
            )

        case .question(_, let stageId, let attempt, let requestId):
            guard current.stageId == stageId,
                  (attempt == nil || current.attempts == attempt),
                  current.pendingQuestion == nil,
                  let original = backup.pendingQuestion,
                  original.requestId == requestId else { return }
            let nextStatus: SessionStatus = current.status == .running ? .waitingQuestion : current.status
            restored = current.updating(
                status: nextStatus,
                pendingQuestionPatch: (true, original)
            )

        case .childApproval(_, let childStageId, let attempt, let approvalId):
            guard current.stageId == backup.stageId,
                  current.attempts == backup.attempts,
                  let backupCollab = backup.collaboration,
                  let originalItem = backupCollab.pendingApprovals.first(where: {
                      !$0.isStartApproval
                          && $0.approvalId == approvalId
                          && (childStageId.isEmpty || $0.childStageId.isEmpty || $0.childStageId == childStageId)
                          && (attempt == nil || $0.attempt == attempt)
                  }),
                  let currentCollab = current.collaboration else { return }
            let alreadyPresent = currentCollab.pendingApprovals.contains { existing in
                !existing.isStartApproval
                    && existing.approvalId == originalItem.approvalId
                    && existing.childStageId == originalItem.childStageId
                    && existing.attempt == originalItem.attempt
            }
            guard !alreadyPresent else { return }
            let mergedApprovals = [originalItem] + currentCollab.pendingApprovals
            let nextCollab = SessionCollaborationState(
                deliveryGap: currentCollab.deliveryGap,
                policy: currentCollab.policy,
                activeChainId: currentCollab.activeChainId,
                activeChainLimit: currentCollab.activeChainLimit,
                activeChainSummary: currentCollab.activeChainSummary,
                waitingForDelegations: currentCollab.waitingForDelegations,
                envReady: currentCollab.envReady,
                pendingRestartNotice: currentCollab.pendingRestartNotice,
                paused: currentCollab.paused,
                limitReached: currentCollab.limitReached,
                blockedReason: currentCollab.blockedReason,
                blockedDetail: currentCollab.blockedDetail,
                chainDelegationsUsed: currentCollab.chainDelegationsUsed,
                delegations: currentCollab.delegations,
                pendingApprovals: mergedApprovals
            )
            restored = current.updating(collaborationPatch: (true, nextCollab))

        case .delegationStart(_, let delegationId, let rev, let run, let att):
            guard current.stageId == backup.stageId,
                  current.attempts == backup.attempts,
                  let backupCollab = backup.collaboration,
                  let currentCollab = current.collaboration,
                  let existingDelegation = currentCollab.delegations.first(where: { $0.id == delegationId }) else { return }
            // Verify the delegation is still on the EXACT execution version before mutating pendingApprovals
            // or restoring the delegation entry — never attach an old start approval onto a newer revision/run/attempt.
            if let existingTask = existingDelegation.task {
                if let rev, existingTask.revision != rev { return }
                if let run, existingTask.runNo != run { return }
                if let att, existingTask.attemptNo != att { return }
            } else if rev != nil || run != nil || att != nil {
                return
            }
            let backupStartItem = backupCollab.pendingApprovals.first(where: {
                $0.isStartApproval && ($0.delegationId ?? $0.approvalId) == delegationId
            })
            let backupDelegation = backupCollab.delegations.first(where: { $0.id == delegationId })
            var nextApprovals = currentCollab.pendingApprovals
            if let backupStartItem,
               !nextApprovals.contains(where: { $0.isStartApproval && ($0.delegationId ?? $0.approvalId) == delegationId }) {
                nextApprovals.insert(backupStartItem, at: 0)
            }
            let nextDelegations = currentCollab.delegations.map { existing -> CollaborationDelegation in
                guard existing.id == delegationId, let backupDelegation else { return existing }
                return backupDelegation
            }
            let nextCollab = SessionCollaborationState(
                deliveryGap: currentCollab.deliveryGap,
                policy: currentCollab.policy,
                activeChainId: currentCollab.activeChainId,
                activeChainLimit: currentCollab.activeChainLimit,
                activeChainSummary: currentCollab.activeChainSummary,
                waitingForDelegations: currentCollab.waitingForDelegations,
                envReady: currentCollab.envReady,
                pendingRestartNotice: currentCollab.pendingRestartNotice,
                paused: currentCollab.paused,
                limitReached: currentCollab.limitReached,
                blockedReason: currentCollab.blockedReason,
                blockedDetail: currentCollab.blockedDetail,
                chainDelegationsUsed: currentCollab.chainDelegationsUsed,
                delegations: nextDelegations,
                pendingApprovals: nextApprovals
            )
            restored = current.updating(collaborationPatch: (true, nextCollab))
        }

        guard restored != current else { return }
        sessionAuthoritativeEpoch[workItemId] = (sessionAuthoritativeEpoch[workItemId] ?? 0) &+ 1
        sessions[idx] = restored
        snapshot = snapshot.replacingSessions(sessions)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    /// Executes a tool/delegation approval or question mutation with:
    /// 1. Immediate optimistic removal + scoped in-flight tombstone (`ApprovalResolutionGuard`) that never expires
    ///    by TTL while the POST is in progress, and starts its post-confirmation TTL only after Core confirms.
    /// 2. Dual mutation generation bumps (before POST and after confirmation), buffered session-stream invalidation,
    ///    and `forceFresh: true` refresh that cancels any superseded in-flight GET.
    /// 3. Strict two-phase commit: `request` performs ONLY network I/O; `onSuccess` runs ONLY AFTER verifying
    ///    `authGeneration == startAuthGen` so late responses can never resurrect data after revocation/re-pairing.
    /// 4. Real rollback on deterministic rejection (400/403/404/500) and authoritative verification + offline recovery
    ///    on uncertain transport drops (including `ArmilAPIError.networkUnavailable` wrapped by `URLSessionAPIClient`).
    private func performApprovalMutation<T>(
        session: CockpitSession,
        key: ApprovalTombstoneKey,
        request: (ValidatedEndpoint, String) async throws -> T,
        onSuccess: ((T) -> Void)? = nil
    ) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return
        }

        let startAuthGen = authGeneration
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }

        let backup = captureApprovalRollback(workItemId: session.workItemId)
        approvalGuard.beginResolution(key)
        bumpMutationGeneration(for: session.workItemId)
        applyOptimisticApprovalRemoval(workItemId: session.workItemId, key: key)

        func handleUncertainNetworkDrop(_ message: String) async {
            transientStatusNotice = t("网络中断，正在确认审批结果…", "Connection lost — verifying approval result…")
            approvalGuard.cancelResolution(key)
            bumpMutationGeneration(for: session.workItemId)
            let synced = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            guard authGeneration == startAuthGen else { return }
            if synced {
                unconfirmedApprovalWorkItemIds.remove(session.workItemId)
                transientStatusNotice = nil
            } else {
                restoreOptimisticApproval(workItemId: session.workItemId, key: key, backup: backup)
                unconfirmedApprovalWorkItemIds.insert(session.workItemId)
                isOffline = true
                lastConnectionError = message
                offlineBannerMessage = t("Mac 离线 · 审批结果待确认，重连后自动同步", "Mac offline · Approval pending confirmation")
            }
        }

        do {
            let value = try await request(endpoint, token)
            guard authGeneration == startAuthGen else { return }
            approvalGuard.confirmResolution(key)
            bumpMutationGeneration(for: session.workItemId)
            onSuccess?(value)
            stopSessionStreamIfActive(workItemId: session.workItemId)
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            guard authGeneration == startAuthGen else { return }
            restartSessionStreamIfViewing(workItemId: session.workItemId)
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            } else if error.isOfflineOrUnreachable {
                await handleUncertainNetworkDrop(error.localizedDescription)
            } else if ApprovalResolutionGuard.isAlreadyResolvedConflict(error) {
                // Core already processed this exact request (e.g. response dropped on cellular or decided on Mac).
                approvalGuard.confirmResolution(key)
                bumpMutationGeneration(for: session.workItemId)
                conflictBannerMessage = nil
                stopSessionStreamIfActive(workItemId: session.workItemId)
                _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                guard authGeneration == startAuthGen else { return }
                restartSessionStreamIfViewing(workItemId: session.workItemId)
            } else {
                approvalGuard.cancelResolution(key)
                restoreOptimisticApproval(workItemId: session.workItemId, key: key, backup: backup)
                bumpMutationGeneration(for: session.workItemId)
                handleAPIError(error)
                _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            }
        } catch {
            guard authGeneration == startAuthGen else { return }
            await handleUncertainNetworkDrop(error.localizedDescription)
        }
    }

    private func performApprovalMutation(
        session: CockpitSession,
        key: ApprovalTombstoneKey,
        _ request: (ValidatedEndpoint, String) async throws -> Void
    ) async {
        await performApprovalMutation(session: session, key: key, request: request, onSuccess: nil)
    }

    public func approveTool(session: CockpitSession, requestId: String) async {
        let key = ApprovalTombstoneKey.toolApproval(
            workItemId: session.workItemId,
            stageId: session.stageId,
            attempt: session.attempts,
            requestId: requestId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                requestId: requestId,
                attempt: session.attempts,
                decision: "allow",
                message: nil,
                answers: nil
            )
        }
    }

    public func denyTool(session: CockpitSession, requestId: String, reason: String?) async {
        let key = ApprovalTombstoneKey.toolApproval(
            workItemId: session.workItemId,
            stageId: session.stageId,
            attempt: session.attempts,
            requestId: requestId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            let cleaned = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                requestId: requestId,
                attempt: session.attempts,
                decision: "deny",
                message: (cleaned?.isEmpty == false) ? cleaned : nil,
                answers: nil
            )
        }
    }

    public func approveDelegationTool(session: CockpitSession, approval: DelegationPendingApproval) async {
        if approval.isStartApproval {
            await resolveDelegationStartApproval(session: session, approval: approval, allow: true, reason: nil)
            return
        }
        let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
        let key = ApprovalTombstoneKey.childApproval(
            workItemId: session.workItemId,
            childStageId: targetStageId,
            attempt: approval.attempt,
            approvalId: approval.approvalId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: targetStageId,
                requestId: approval.approvalId,
                attempt: approval.attempt,
                decision: "allow",
                message: nil,
                answers: nil
            )
        }
    }

    public func denyDelegationTool(session: CockpitSession, approval: DelegationPendingApproval, reason: String?) async {
        if approval.isStartApproval {
            await resolveDelegationStartApproval(session: session, approval: approval, allow: false, reason: reason)
            return
        }
        let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
        let key = ApprovalTombstoneKey.childApproval(
            workItemId: session.workItemId,
            childStageId: targetStageId,
            attempt: approval.attempt,
            approvalId: approval.approvalId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            let cleaned = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: targetStageId,
                requestId: approval.approvalId,
                attempt: approval.attempt,
                decision: "deny",
                message: (cleaned?.isEmpty == false) ? cleaned : nil,
                answers: nil
            )
        }
    }

    /// Routes `delegation_start` / `write_delegation` approvals strictly by protocol version:
    /// - Requires a real non-empty server `delegationId` (never falls back to `approvalId`, which differs on V3).
    /// - V3 (`delegation.task != nil` or `kind == "delegation_start"`) MUST use `POST /api/v1/delegations/:id/control`.
    /// - Failed detail lookup MUST NOT silently fall back to legacy V2 endpoint.
    /// - Only a confirmed legacy V2 delegation (`delegation != nil && delegation.task == nil && kind != "delegation_start"`)
    ///   calls `POST /api/v1/delegations/:id/start-approval`.
    private func resolveDelegationStartApproval(
        session: CockpitSession,
        approval: DelegationPendingApproval,
        allow: Bool,
        reason: String?
    ) async {
        let startAuthGen = authGeneration
        guard let targetId = approval.delegationId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !targetId.isEmpty else {
            transientStatusNotice = t("协作审批缺少真实委派标识，正在重新同步…", "Delegation approval is missing a server ID. Resyncing…")
            dirtyAuthoritativeResyncWorkItemIds.insert(session.workItemId)
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            return
        }
        var delegation = session.collaboration?.delegations.first(where: { $0.id == targetId })
            ?? delegationDetailsById[targetId]?.delegation
        let initialPermMode = CollaborationV3Policy.resolvedPermissionMode(approval: approval, delegation: delegation)
        if delegation == nil || initialPermMode == .unknown {
            if case .updated(let detail) = await fetchDelegationDetailOutcome(delegationId: targetId) {
                delegation = detail.delegation
            }
            guard authGeneration == startAuthGen else { return }
        }
        guard let resolvedDelegation = delegation else {
            // Never assume V2 legacy protocol when detail lookup failed!
            transientStatusNotice = t("无法确认子任务协议版本，请重试同步。", "Unable to verify subtask protocol version. Please retry.")
            dirtyAuthoritativeResyncWorkItemIds.insert(session.workItemId)
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            return
        }
        let resolvedPermMode = CollaborationV3Policy.resolvedPermissionMode(approval: approval, delegation: resolvedDelegation)
        if allow {
            if resolvedPermMode == .unknown {
                transientStatusNotice = t("仍无法确认该委派是否为只读或可写，已拦截自动批准，请刷新后重试。", "Unable to verify readonly/write permission mode — approval blocked until details sync.")
                return
            }
            if initialPermMode != .write && resolvedPermMode == .write {
                transientStatusNotice = t("已同步委派详情：该子任务为可写权限，请重新核对并滑动批准。", "Synced details: this is a write delegation — please review and confirm again.")
                return
            }
        }
        if resolvedDelegation.task != nil {
            _ = await controlDelegation(
                session: session,
                delegation: resolvedDelegation,
                action: allow ? .approve : .deny,
                reason: reason
            )
            return
        }
        if approval.kind == "delegation_start" {
            // `delegation_start` is strictly Collaboration V3; missing `task` metadata means we must resync, never hit V2.
            transientStatusNotice = t("子任务版本信息同步中，请稍候重试。", "Syncing V3 subtask version metadata — please retry.")
            dirtyAuthoritativeResyncWorkItemIds.insert(session.workItemId)
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            return
        }
        let key = ApprovalTombstoneKey.delegationStart(
            workItemId: session.workItemId,
            delegationId: targetId,
            revision: nil,
            runNo: nil,
            attemptNo: nil
        )
        delegationMutationGen[targetId] = (delegationMutationGen[targetId] ?? 0) &+ 1
        await performApprovalMutation(
            session: session,
            key: key,
            request: { endpoint, token in
                try await self.api.resolveLegacyStartApproval(
                    endpoint: endpoint,
                    token: token,
                    delegationId: targetId,
                    allow: allow,
                    reason: reason
                )
            },
            onSuccess: { response in
                self.delegationMutationGen[targetId] = (self.delegationMutationGen[targetId] ?? 0) &+ 1
                if let existingDetail = self.delegationDetailsById[targetId], existingDetail.delegation.task == nil {
                    self.delegationDetailsById[targetId] = existingDetail.updating(
                        delegation: existingDetail.delegation.withStartApprovalResolved()
                    )
                }
                guard let collab = response.collaboration,
                      let latest = self.cachedSessionsById[session.workItemId] else {
                    return
                }
                let mergedCollab = self.mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                self.commitSessionUpdate(
                    latest.updating(collaborationPatch: (true, mergedCollab)),
                    mergeHistory: true,
                    persistDetail: false
                )
            }
        )
    }

    public func submitDelegationQuestionAnswers(session: CockpitSession, approval: DelegationPendingApproval, answers: [String: String]) async {
        let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
        let key = ApprovalTombstoneKey.childApproval(
            workItemId: session.workItemId,
            childStageId: targetStageId,
            attempt: approval.attempt,
            approvalId: approval.approvalId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: targetStageId,
                requestId: approval.approvalId,
                attempt: approval.attempt,
                decision: "allow",
                message: nil,
                answers: answers
            )
        }
    }

    public func skipDelegationQuestion(session: CockpitSession, approval: DelegationPendingApproval) async {
        let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
        let key = ApprovalTombstoneKey.childApproval(
            workItemId: session.workItemId,
            childStageId: targetStageId,
            attempt: approval.attempt,
            approvalId: approval.approvalId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: targetStageId,
                requestId: approval.approvalId,
                attempt: approval.attempt,
                decision: "deny",
                message: "Skipped from mobile",
                answers: nil
            )
        }
    }

    public func submitQuestionAnswers(session: CockpitSession, requestId: String, answers: [String: String]) async {
        let key = ApprovalTombstoneKey.question(
            workItemId: session.workItemId,
            stageId: session.stageId,
            attempt: session.attempts,
            requestId: requestId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                requestId: requestId,
                attempt: session.attempts,
                decision: "allow",
                message: nil,
                answers: answers
            )
        }
    }

    public func skipQuestion(session: CockpitSession, requestId: String) async {
        let key = ApprovalTombstoneKey.question(
            workItemId: session.workItemId,
            stageId: session.stageId,
            attempt: session.attempts,
            requestId: requestId
        )
        await performApprovalMutation(session: session, key: key) { endpoint, token in
            try await self.api.respondToApproval(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                requestId: requestId,
                attempt: session.attempts,
                decision: "deny",
                message: "Skipped from mobile",
                answers: nil
            )
        }
    }

    public func sendChatMessage(session: CockpitSession, body: String, attachments: [String] = []) async -> Bool {
        let startAuthGen = authGeneration
        var succeeded = false
        await performMutation({ endpoint, token in
            try await self.api.sendInput(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                body: body,
                attachments: attachments
            )
        }, onSuccess: { _ in
            succeeded = true
            self.bumpMutationGeneration(for: session.workItemId)
            _ = await self.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
        })
        return succeeded && authGeneration == startAuthGen
    }

    public func invokeSlashCommand(session: CockpitSession, name: String, args: String?) async -> Bool {
        let startAuthGen = authGeneration
        var succeeded = false
        await performMutation({ endpoint, token in
            try await self.api.invokeSlashCommand(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                name: name,
                args: args
            )
        }, onSuccess: { _ in
            succeeded = true
            self.bumpMutationGeneration(for: session.workItemId)
            _ = await self.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
        })
        return succeeded && authGeneration == startAuthGen
    }

    public func uploadAttachment(fileName: String, data: Data, mimeType: String? = nil) async -> AttachmentUploadResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token, !isMutatingDisabled else { return nil }
        let startAuthGen = authGeneration
        do {
            let uploaded = try await api.uploadAttachment(endpoint: endpoint, token: token, fileName: fileName, data: data)
            guard authGeneration == startAuthGen else { return nil }
            cacheAttachment(
                id: uploaded.id,
                attachment: DownloadedAttachment(
                    data: data,
                    contentType: mimeType ?? uploaded.mimeType,
                    suggestedFileName: uploaded.name
                )
            )
            return uploaded
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            handleAPIError(error)
            return nil
        } catch {
            guard authGeneration == startAuthGen else { return nil }
            transientStatusNotice = error.localizedDescription
            return nil
        }
    }

    public func cachedAttachment(for attachmentId: String) -> DownloadedAttachment? {
        attachmentCache[attachmentId]
    }

    public func loadAttachment(attachmentId: String) async -> DownloadedAttachment? {
        if let cached = attachmentCache[attachmentId] {
            return cached
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return nil }
        let startAuthGen = authGeneration
        do {
            let downloaded = try await api.downloadAttachment(endpoint: endpoint, token: token, attachmentId: attachmentId)
            guard authGeneration == startAuthGen else { return nil }
            cacheAttachment(id: attachmentId, attachment: downloaded)
            return downloaded
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            }
            return nil
        } catch {
            return nil
        }
    }

    private func cacheAttachment(id: String, attachment: DownloadedAttachment) {
        attachmentCache[id] = attachment
        attachmentCacheOrder.removeAll { $0 == id }
        attachmentCacheOrder.append(id)
        if attachmentCacheOrder.count > maxCachedAttachments {
            let evicted = attachmentCacheOrder.removeFirst()
            attachmentCache.removeValue(forKey: evicted)
        }
    }

    // MARK: - Per-Session Drafts & Quick Replies

    public func draftText(for workItemId: String) -> String {
        draftStore.draft(for: workItemId)
    }

    public func hasDraft(for workItemId: String) -> Bool {
        draftWorkItemIds.contains(workItemId)
    }

    public func saveDraft(_ text: String, for workItemId: String, authGen: UInt64? = nil) {
        if let authGen, authGen != authGeneration {
            return
        }
        guard credentials != nil, rootRoute == .cockpit else {
            return
        }
        draftStore.saveDraft(text, for: workItemId)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if draftWorkItemIds.contains(workItemId) {
                draftWorkItemIds.remove(workItemId)
            }
        } else {
            if !draftWorkItemIds.contains(workItemId) {
                draftWorkItemIds.insert(workItemId)
            }
        }
    }

    public func clearDraft(for workItemId: String, authGen: UInt64? = nil) {
        if let authGen, authGen != authGeneration {
            return
        }
        guard credentials != nil, rootRoute == .cockpit else {
            return
        }
        draftStore.clearDraft(for: workItemId)
        if draftWorkItemIds.contains(workItemId) {
            draftWorkItemIds.remove(workItemId)
        }
    }

    public func addQuickReply(title: String, prompt: String) {
        _ = quickReplyStore.addCustom(title: title, prompt: prompt)
        quickReplyItems = quickReplyStore.allItems(language: language)
    }

    public func removeQuickReply(id: String) {
        quickReplyStore.removeCustom(id: id)
        quickReplyItems = quickReplyStore.allItems(language: language)
    }

    // MARK: - Model Recents & Favorites

    public func recentModelIds(for agentId: String) -> [String] {
        _ = modelPreferenceRevision
        return modelPreferences.recentModelIds(for: agentId)
    }

    public func pinnedModelIds(for agentId: String) -> [String] {
        _ = modelPreferenceRevision
        return modelPreferences.pinnedModelIds(for: agentId)
    }

    public func recordRecentModel(_ modelId: String, for agentId: String) {
        modelPreferences.recordRecent(modelId: modelId, for: agentId)
        modelPreferenceRevision += 1
    }

    public func togglePinnedModel(_ modelId: String, for agentId: String) {
        modelPreferences.togglePinned(modelId: modelId, for: agentId)
        modelPreferenceRevision += 1
    }

    private func syncLocalAlertsAndBadge() {
        notificationManager.handleSnapshotUpdate(
            actionableQueue: actionableQueue,
            activeChatWorkItemId: selectedChatWorkItemId,
            redacted: pushRelaySettings?.redacted ?? true,
            language: language
        )
    }

    public func interruptSession(_ session: CockpitSession) async {
        await performMutation({ endpoint, token in
            try await self.api.interruptStage(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
        }, onSuccess: { _ in
            await self.refreshCockpitSnapshot()
        })
    }

    public func loadEarlierTurns(session: CockpitSession, beforeRound: Int? = nil) async -> SessionHistoryResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return nil }
        let startAuthGen = authGeneration
        let cursor = beforeRound ?? (session.turns.map(\.round).min() ?? 1)
        do {
            let res = try await api.fetchSessionHistory(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                beforeRound: cursor
            )
            guard authGeneration == startAuthGen else { return nil }
            return res
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            handleAPIError(error)
            return nil
        } catch {
            guard authGeneration == startAuthGen else { return nil }
            transientStatusNotice = error.localizedDescription
            return nil
        }
    }

    public func switchModel(session: CockpitSession, targetModel: ModelDescriptor) async {
        let adaptedEffort = SessionPolicy.adaptEffortForModel(
            currentEffort: session.effort,
            targetModel: targetModel
        )
        await performMutation({ endpoint, token in
            try await self.api.switchModel(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                model: targetModel.id,
                effort: adaptedEffort
            )
        }, onSuccess: { _ in
            self.recordRecentModel(targetModel.id, for: session.agentId)
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func switchEffort(session: CockpitSession, effort: String) async {
        await performMutation({ endpoint, token in
            try await self.api.switchEffort(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                effort: effort
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func switchServiceTier(session: CockpitSession, serviceTier: String) async {
        await performMutation({ endpoint, token in
            try await self.api.switchServiceTier(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                serviceTier: serviceTier
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func requestAgentHandoff(
        session: CockpitSession,
        targetAgentId: String,
        note: String?,
        attachments: [String]? = nil,
        stopActiveDelegations: Bool = false
    ) async -> AgentSwitchOutcome {
        guard SessionPolicy.canRequestSwitch(session: session, targetAgentId: targetAgentId).isAllowed else {
            return .failed
        }
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return .failed
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return .failed
        }
        let startAuthGen = authGeneration
        do {
            let response = try await api.requestAgentSwitch(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                requestId: UUID().uuidString.lowercased(),
                agentId: targetAgentId,
                note: note,
                attachments: attachments,
                stopActiveDelegations: stopActiveDelegations
            )
            guard authGeneration == startAuthGen else { return .failed }
            _ = await refreshSingleSession(workItemId: session.workItemId)
            guard authGeneration == startAuthGen else { return .failed }
            if !response.degradations.isEmpty {
                transientStatusNotice = response.degradations.joined(separator: " · ")
            }
            return .accepted(pending: response.pending)
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return .failed }
            if case .activeDelegationsConflict(let message, let delegations) = error {
                return .requiresStopActiveDelegations(message: message, delegations: delegations)
            }
            handleAPIError(error)
            return .failed
        } catch {
            guard authGeneration == startAuthGen else { return .failed }
            isOffline = true
            lastConnectionError = error.localizedDescription
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return .failed
        }
    }

    public func cancelAgentHandoff(session: CockpitSession) async {
        await performMutation({ endpoint, token in
            _ = try await self.api.cancelAgentSwitch(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                requestId: session.queuedHandoff?.requestId
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func setPermissionMode(session: CockpitSession, mode: PermissionMode) async {
        await performMutation({ endpoint, token in
            try await self.api.setPermissionMode(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                mode: mode
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func switchAccount(session: CockpitSession, account: String) async {
        await performMutation({ endpoint, token in
            try await self.api.switchAccount(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                account: account
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func startGoal(session: CockpitSession, objective: String, tokenBudget: Int?) async {
        let trimmed = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await performMutation({ endpoint, token in
            try await self.api.startGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                objective: trimmed,
                tokenBudget: tokenBudget
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func pauseGoal(session: CockpitSession) async {
        await performMutation({ endpoint, token in
            try await self.api.pauseGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func resumeGoal(session: CockpitSession) async {
        await performMutation({ endpoint, token in
            try await self.api.resumeGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func clearGoal(session: CockpitSession, confirmInterrupt: Bool) async {
        await performMutation({ endpoint, token in
            try await self.api.clearGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                confirmInterrupt: confirmInterrupt
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func setCollaboration(
        session: CockpitSession,
        enabled: Bool? = nil,
        strategy: CollaborationStrategy? = nil,
        strategyScope: String? = nil,
        reviewers: [CollaborationReviewerSpec]? = nil
    ) async {
        let isV3Session = (session.collaboration?.policy.isV3 == true) || supportsCollaborationV3
        if isV3Session {
            let current = session.collaboration?.policy
            // In V3, callers using legacy `setCollaboration` preserve orthogonal axes safely.
            let nextStrategy = strategy ?? current?.strategy ?? .auto
            let nextProcessEnabled: Bool
            if let enabled {
                if strategy == nil && reviewers == nil {
                    nextProcessEnabled = enabled
                } else {
                    nextProcessEnabled = current?.effectiveProcessEnabled ?? false
                }
            } else {
                nextProcessEnabled = current?.effectiveProcessEnabled ?? false
            }
            await patchCollaborationV3(
                session: session,
                processEnabled: nextProcessEnabled,
                strategy: nextStrategy,
                strategyScope: strategyScope,
                reviewers: reviewers
            )
            return
        }
        await performMutation({ endpoint, token in
            try await self.api.setCollaboration(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                enabled: enabled,
                strategy: strategy,
                strategyScope: strategyScope,
                reviewers: reviewers
            )
        }, onSuccess: { response in
            if let collab = response.collaboration,
               let latest = self.cachedSessionsById[session.workItemId] {
                let mergedCollab = self.mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                self.replaceSession(latest.updating(collaborationPatch: (true, mergedCollab)))
            }
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    /// Collaboration 3.0 versioned PATCH (`version: 3` + current `revision`).
    /// Strictly separates `processEnabled` (Axis 1: autonomous delegation) from `strategy / strategyScope / reviewers` (Axis 2: delivery review).
    /// Auto-refreshes the session on `409` revision conflict.
    public func patchCollaborationV3(
        session: CockpitSession,
        processEnabled: Bool? = nil,
        strategy: CollaborationStrategy? = nil,
        strategyScope: String? = nil,
        reviewers: [CollaborationReviewerSpec]? = nil,
        confirmation: CollaborationConfirmationMode? = nil,
        confirmModels: [String]? = nil,
        relayLimit: Int? = nil,
        maxRecoveries: Int? = nil
    ) async {
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return
        }

        let currentPolicy = session.collaboration?.policy
        let nextProcess = processEnabled ?? currentPolicy?.effectiveProcessEnabled ?? false
        let nextStrategy = strategy ?? currentPolicy?.strategy ?? .auto
        let nextEnabled = nextProcess || nextStrategy != .auto
        let currentRevision = currentPolicy?.revision ?? 0

        let patch = URLSessionAPIClient.CollaborationPatchBody(
            version: 3,
            revision: currentRevision,
            processEnabled: nextProcess,
            enabled: nextEnabled,
            strategy: strategy,
            strategyScope: strategyScope,
            reviewers: reviewers,
            confirmation: confirmation,
            confirmModels: confirmModels,
            relayLimit: relayLimit,
            maxRecoveries: maxRecoveries
        )

        let startAuthGen = authGeneration
        do {
            let response = try await api.patchCollaboration(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                patch: patch
            )
            guard authGeneration == startAuthGen else { return }
            if let collab = response.collaboration,
               let latest = cachedSessionsById[session.workItemId] {
                let mergedCollab = mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                replaceSession(latest.updating(collaborationPatch: (true, mergedCollab)))
            }
            _ = await refreshSingleSession(workItemId: session.workItemId)
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return }
            if error.isConflict {
                transientStatusNotice = t(
                    "协作设置已在其他端更新，已自动刷新最新状态，请重试。",
                    "Collaboration settings changed elsewhere. Refreshed — please retry."
                )
                _ = await refreshSingleSession(workItemId: session.workItemId)
            } else {
                handleAPIError(error)
            }
        } catch {
            guard authGeneration == startAuthGen else { return }
            isOffline = true
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
        }
    }

    public func openDelegationInspector(workItemId: String, delegationId: String) {
        inspectedDelegation = InspectedDelegationTarget(workItemId: workItemId, delegationId: delegationId)
        let startAuthGen = authGeneration
        Task {
            guard self.authGeneration == startAuthGen else { return }
            _ = await refreshDelegationDetail(delegationId: delegationId)
            guard self.authGeneration == startAuthGen else { return }
            if let stageId = session(by: workItemId)?.stageId {
                _ = await refreshCollaborationRoutes(stageId: stageId)
            }
        }
    }

    private func delegationVersion(_ delegation: CollaborationDelegation) -> (Int, Int, Int) {
        (delegation.task?.revision ?? 0, delegation.task?.runNo ?? 0, delegation.task?.attemptNo ?? 0)
    }

    private func delegationMatchesTask(_ delegation: CollaborationDelegation, task: CollaborationTask) -> Bool {
        guard let existing = delegation.task else { return false }
        return existing.revision == task.revision
            && existing.runNo == task.runNo
            && existing.attemptNo == task.attemptNo
    }

    private func isDelegationRegressive(existing: CollaborationDelegation, incoming: CollaborationDelegation) -> Bool {
        // Never downgrade a versioned V3 delegation to a partial versionless object.
        if existing.task != nil && incoming.task == nil {
            return true
        }
        if existing.task != nil && incoming.task != nil {
            return delegationVersion(incoming) < delegationVersion(existing)
        }
        return false
    }

    @discardableResult
    private func commitDelegationDetail(_ detail: DelegationDetailResponse) -> Bool {
        let delegationId = detail.delegation.id
        if let existing = delegationDetailsById[delegationId]?.delegation,
           isDelegationRegressive(existing: existing, incoming: detail.delegation) {
            return false
        }
        delegationDetailsById[delegationId] = detail
        return true
    }

    private func commitDelegationUpdate(_ updated: CollaborationDelegation) {
        guard let existingDetail = delegationDetailsById[updated.id] else { return }
        if isDelegationRegressive(existing: existingDetail.delegation, incoming: updated) {
            return
        }
        delegationDetailsById[updated.id] = existingDetail.updating(delegation: updated)
    }

    /// Merges a `/control` response's `collaboration` per-delegation without regressing or dropping
    /// newer sibling delegations (e.g. sibling B advanced to rev 4 via SSE while A's rev 2->3 POST was in flight).
    private func mergeControlCollaboration(
        existing: SessionCollaborationState?,
        incoming: SessionCollaborationState
    ) -> SessionCollaborationState {
        guard let existing else { return incoming }
        let existingById = Dictionary(existing.delegations.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var preservedSiblingIds = Set<String>()
        var preservedChildStageIds = Set<String>()
        var mergedDelegations: [CollaborationDelegation] = []
        var seenIds = Set<String>()

        for inc in incoming.delegations {
            seenIds.insert(inc.id)
            if let cur = existingById[inc.id], isDelegationRegressive(existing: cur, incoming: inc) {
                mergedDelegations.append(cur)
                preservedSiblingIds.insert(cur.id)
                if let cs = cur.childStageId, !cs.isEmpty { preservedChildStageIds.insert(cs) }
            } else {
                mergedDelegations.append(inc)
            }
        }
        // Keep any newer sibling delegations present in live state that were created after the stale control snapshot.
        for cur in existing.delegations where !seenIds.contains(cur.id) {
            mergedDelegations.append(cur)
            preservedSiblingIds.insert(cur.id)
            if let cs = cur.childStageId, !cs.isEmpty { preservedChildStageIds.insert(cs) }
        }

        // Preserve pending approvals belonging to any preserved newer/extra sibling delegations.
        var mergedApprovals = incoming.pendingApprovals.filter { item in
            let did = item.delegationId ?? (item.isStartApproval ? item.approvalId : nil)
            if let did, preservedSiblingIds.contains(did) { return false }
            if !item.childStageId.isEmpty, preservedChildStageIds.contains(item.childStageId) { return false }
            return true
        }
        let preservedApprovals = existing.pendingApprovals.filter { item in
            let did = item.delegationId ?? (item.isStartApproval ? item.approvalId : nil)
            if let did, preservedSiblingIds.contains(did) { return true }
            if !item.childStageId.isEmpty, preservedChildStageIds.contains(item.childStageId) { return true }
            return false
        }
        mergedApprovals = preservedApprovals + mergedApprovals

        return SessionCollaborationState(
            deliveryGap: incoming.deliveryGap,
            policy: incoming.policy,
            activeChainId: incoming.activeChainId,
            activeChainLimit: incoming.activeChainLimit,
            activeChainSummary: incoming.activeChainSummary,
            waitingForDelegations: incoming.waitingForDelegations || !preservedApprovals.isEmpty,
            envReady: incoming.envReady,
            pendingRestartNotice: incoming.pendingRestartNotice,
            paused: incoming.paused,
            limitReached: incoming.limitReached,
            blockedReason: incoming.blockedReason,
            blockedDetail: incoming.blockedDetail,
            chainDelegationsUsed: incoming.chainDelegationsUsed,
            delegations: mergedDelegations,
            pendingApprovals: mergedApprovals,
            hasUnidentifiedPendingItem: incoming.hasUnidentifiedPendingItem || existing.hasUnidentifiedPendingItem
        )
    }

    /// Reverse single-sided compensation: when parent session GET succeeded but detail GET failed,
    /// synchronize cached detail from the freshly fetched parent delegation so Inspector agrees with Queue.
    private func syncCachedDetailFromParent(
        workItemId: String,
        delegationId: String,
        submittedTask: CollaborationTask
    ) {
        guard let latestSession = cachedSessionsById[workItemId] else { return }
        if let freshParentDel = latestSession.collaboration?.delegations.first(where: { $0.id == delegationId }) {
            commitDelegationUpdate(freshParentDel)
        } else if let existingDetail = delegationDetailsById[delegationId],
                  delegationMatchesTask(existingDetail.delegation, task: submittedTask) {
            delegationDetailsById.removeValue(forKey: delegationId)
        }
    }

    /// Reconciles the parent session's delegation entry and `delegation_start` pending approval
    /// from an authoritative fresh detail response when the parent session GET failed.
    /// Enforces the SAME parent execution identity (`stageId`, `attempts`) and existing-delegation checks
    /// as `restoreOptimisticApproval` so stale detail compensation can never inject old approvals into a new execution.
    private func reconcileParentSession(
        workItemId: String,
        withFreshDelegation fresh: CollaborationDelegation,
        expectedParentStageId: String,
        expectedParentAttempts: Int,
        backup: ApprovalRollbackSnapshot?
    ) {
        var sessions = snapshot.sessions
        guard let idx = sessions.firstIndex(where: { $0.workItemId == workItemId }) else { return }
        let currentSession = sessions[idx]
        guard currentSession.stageId == expectedParentStageId,
              currentSession.attempts == expectedParentAttempts,
              currentSession.status != .accepted,
              currentSession.status != .interrupted,
              let currentCollab = currentSession.collaboration,
              let existing = currentCollab.delegations.first(where: { $0.id == fresh.id }) else {
            return
        }

        if isDelegationRegressive(existing: existing, incoming: fresh) {
            return
        }

        let nextDelegations = currentCollab.delegations.map { $0.id == fresh.id ? fresh : $0 }

        var nextApprovals = currentCollab.pendingApprovals.filter {
            !($0.isStartApproval && ($0.delegationId ?? $0.approvalId) == fresh.id)
        }
        if fresh.startApprovalStatus == "pending" {
            let backupMatchesFreshVersion: Bool = {
                guard let backupDel = backup?.collaboration?.delegations.first(where: { $0.id == fresh.id }) else {
                    return false
                }
                return delegationVersion(backupDel) == delegationVersion(fresh)
            }()
            let startItem: DelegationPendingApproval
            if backupMatchesFreshVersion,
               let backupItem = backup?.collaboration?.pendingApprovals.first(where: {
                   $0.isStartApproval && ($0.delegationId ?? $0.approvalId) == fresh.id
               }) {
                startItem = backupItem
            } else {
                startItem = DelegationPendingApproval(
                    approvalId: fresh.id,
                    childStageId: fresh.childStageId ?? "",
                    attempt: fresh.attempt ?? 1,
                    delegationId: fresh.id,
                    delegationTitle: fresh.title,
                    agentId: fresh.agentId,
                    engine: fresh.engine,
                    toolName: "delegation_start",
                    summary: fresh.startApprovalReason ?? fresh.triggerReason ?? fresh.title,
                    kind: "delegation_start"
                )
            }
            nextApprovals.insert(startItem, at: 0)
        }

        let nextCollab = SessionCollaborationState(
            deliveryGap: currentCollab.deliveryGap,
            policy: currentCollab.policy,
            activeChainId: currentCollab.activeChainId,
            activeChainLimit: currentCollab.activeChainLimit,
            activeChainSummary: currentCollab.activeChainSummary,
            waitingForDelegations: currentCollab.waitingForDelegations,
            envReady: currentCollab.envReady,
            pendingRestartNotice: currentCollab.pendingRestartNotice,
            paused: currentCollab.paused,
            limitReached: currentCollab.limitReached,
            blockedReason: currentCollab.blockedReason,
            blockedDetail: currentCollab.blockedDetail,
            chainDelegationsUsed: currentCollab.chainDelegationsUsed,
            delegations: nextDelegations,
            pendingApprovals: nextApprovals,
            hasUnidentifiedPendingItem: currentCollab.hasUnidentifiedPendingItem
        )
        sessionAuthoritativeEpoch[workItemId] = (sessionAuthoritativeEpoch[workItemId] ?? 0) &+ 1
        sessions[idx] = approvalGuard.sanitizing(currentSession.updating(collaborationPatch: (true, nextCollab)))
        snapshot = snapshot.replacingSessions(sessions)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    private func fetchDelegationDetailOutcome(delegationId: String) async -> DelegationDetailFetchOutcome {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return .failed }
        let startAuthGen = authGeneration
        let startMutGen = delegationMutationGen[delegationId] ?? 0
        do {
            let detail = try await api.fetchDelegationDetail(endpoint: endpoint, token: token, delegationId: delegationId)
            guard authGeneration == startAuthGen else { return .ignoredStale }
            if (delegationMutationGen[delegationId] ?? 0) > startMutGen {
                return .ignoredStale
            }
            guard commitDelegationDetail(detail) else {
                return .ignoredStale
            }
            return .updated(detail)
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return .ignoredStale }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            }
            return .failed
        } catch {
            return .failed
        }
    }

    public func refreshDelegationDetail(delegationId: String) async -> DelegationDetailResponse? {
        switch await fetchDelegationDetailOutcome(delegationId: delegationId) {
        case .updated(let detail):
            return detail
        case .ignoredStale:
            return delegationDetailsById[delegationId]
        case .failed:
            return nil
        }
    }

    public func refreshCollaborationRoutes(stageId: String) async -> [CollaborationRoute] {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return [] }
        let startAuthGen = authGeneration
        do {
            let response = try await api.fetchCollaborationRoutes(endpoint: endpoint, token: token, stageId: stageId, projectId: nil)
            guard authGeneration == startAuthGen else { return [] }
            collaborationRoutesByStageId[stageId] = response.routes
            return response.routes
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return [] }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            }
            return collaborationRoutesByStageId[stageId] ?? []
        } catch {
            return collaborationRoutesByStageId[stageId] ?? []
        }
    }

    /// Unified Collaboration 3.0 control endpoint (`POST /api/v1/delegations/:id/control`).
    /// Carries `{ requestId, revision, runNo, attemptNo, action, routeId?, reason? }` and auto-refreshes detail & session on 409 conflict.
    public func controlDelegation(
        session: CockpitSession,
        delegation: CollaborationDelegation,
        action: TaskCommandAction,
        routeId: String? = nil,
        reason: String? = nil,
        requestId: String? = nil
    ) async -> Bool {
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return false
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return false
        }
        guard !delegation.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        guard let task = delegation.task else {
            transientStatusNotice = t("该子任务不支持 V3 干预控制。", "This subtask does not support V3 control.")
            return false
        }
        guard !busyDelegationIds.contains(delegation.id) else { return false }
        busyDelegationIds.insert(delegation.id)
        defer { busyDelegationIds.remove(delegation.id) }

        let command = TaskCommand(
            requestId: requestId ?? UUID().uuidString,
            revision: task.revision,
            runNo: task.runNo,
            attemptNo: task.attemptNo,
            action: action,
            reason: reason,
            routeId: routeId
        )

        let startAuthGen = authGeneration
        let startApprovalKey: ApprovalTombstoneKey? = (action == .approve || action == .deny)
            ? .delegationStart(
                workItemId: session.workItemId,
                delegationId: delegation.id,
                revision: task.revision,
                runNo: task.runNo,
                attemptNo: task.attemptNo
            )
            : nil
        let backup = startApprovalKey != nil ? captureApprovalRollback(workItemId: session.workItemId) : nil
        let backupDetail: DelegationDetailResponse? = {
            guard startApprovalKey != nil,
                  let existing = delegationDetailsById[delegation.id],
                  delegationMatchesTask(existing.delegation, task: task) else { return nil }
            return existing
        }()

        func restoreDetailIfNeeded() {
            guard let backupDetail,
                  let currentDetail = delegationDetailsById[delegation.id],
                  delegationMatchesTask(currentDetail.delegation, task: task) else { return }
            delegationDetailsById[delegation.id] = backupDetail
        }

        func reconcileAfterUnconfirmedControl(
            detailOutcome: DelegationDetailFetchOutcome,
            sessionSynced: Bool,
            offlineMessage: String,
            bannerMessage: String
        ) {
            if sessionSynced {
                unconfirmedApprovalWorkItemIds.remove(session.workItemId)
                if case .updated = detailOutcome {
                    // Detail cache already refreshed authoritatively.
                } else {
                    syncCachedDetailFromParent(
                        workItemId: session.workItemId,
                        delegationId: delegation.id,
                        submittedTask: task
                    )
                }
                transientStatusNotice = nil
                return
            }
            if case .updated(let freshDetail) = detailOutcome {
                unconfirmedApprovalWorkItemIds.remove(session.workItemId)
                reconcileParentSession(
                    workItemId: session.workItemId,
                    withFreshDelegation: freshDetail.delegation,
                    expectedParentStageId: session.stageId,
                    expectedParentAttempts: session.attempts,
                    backup: backup
                )
                transientStatusNotice = nil
                return
            }
            if let key = startApprovalKey {
                restoreOptimisticApproval(workItemId: session.workItemId, key: key, backup: backup)
                restoreDetailIfNeeded()
            }
            unconfirmedApprovalWorkItemIds.insert(session.workItemId)
            isOffline = true
            lastConnectionError = offlineMessage
            offlineBannerMessage = bannerMessage
        }

        func handleUncertainControlDrop(_ message: String) async {
            if let key = startApprovalKey {
                transientStatusNotice = t("网络中断，正在确认审批结果…", "Connection lost — verifying approval result…")
                approvalGuard.cancelResolution(key)
                bumpMutationGeneration(for: session.workItemId)
                let detailOutcome = await fetchDelegationDetailOutcome(delegationId: delegation.id)
                let sessionSynced = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                guard authGeneration == startAuthGen else { return }
                reconcileAfterUnconfirmedControl(
                    detailOutcome: detailOutcome,
                    sessionSynced: sessionSynced,
                    offlineMessage: message,
                    bannerMessage: t("Mac 离线 · 审批结果待确认，重连后自动同步", "Mac offline · Approval pending confirmation")
                )
                return
            }
            isOffline = true
            lastConnectionError = message
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
        }

        do {
            delegationMutationGen[delegation.id] = (delegationMutationGen[delegation.id] ?? 0) &+ 1
            if let key = startApprovalKey {
                approvalGuard.beginResolution(key)
                bumpMutationGeneration(for: session.workItemId)
                applyOptimisticApprovalRemoval(workItemId: session.workItemId, key: key)
                if let existingDetail = delegationDetailsById[delegation.id],
                   delegationMatchesTask(existingDetail.delegation, task: task) {
                    delegationDetailsById[delegation.id] = existingDetail.updating(
                        delegation: existingDetail.delegation.withStartApprovalResolved()
                    )
                }
            }
            let response = try await api.controlDelegation(
                endpoint: endpoint,
                token: token,
                delegationId: delegation.id,
                command: command
            )
            guard authGeneration == startAuthGen else { return false }
            if let key = startApprovalKey {
                approvalGuard.confirmResolution(key)
            }
            delegationMutationGen[delegation.id] = (delegationMutationGen[delegation.id] ?? 0) &+ 1
            bumpMutationGeneration(for: session.workItemId)
            if let updatedDelegation = response.delegation {
                commitDelegationUpdate(updatedDelegation)
            } else if startApprovalKey != nil {
                // Only clear cached detail if it is still on the EXACT submitted execution version.
                if let existingDetail = delegationDetailsById[delegation.id],
                   delegationMatchesTask(existingDetail.delegation, task: task) {
                    delegationDetailsById[delegation.id] = existingDetail.updating(
                        delegation: existingDetail.delegation.withStartApprovalResolved()
                    )
                }
            }
            if let collab = response.collaboration,
               let latest = cachedSessionsById[session.workItemId] {
                let mergedCollab = mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                commitSessionUpdate(
                    latest.updating(collaborationPatch: (true, mergedCollab)),
                    mergeHistory: true,
                    persistDetail: false
                )
            }
            stopSessionStreamIfActive(workItemId: session.workItemId)
            _ = await fetchDelegationDetailOutcome(delegationId: delegation.id)
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            guard authGeneration == startAuthGen else { return true }
            restartSessionStreamIfViewing(workItemId: session.workItemId)
            return true
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return false }
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
                return false
            }
            if error.isOfflineOrUnreachable {
                await handleUncertainControlDrop(error.localizedDescription)
                return false
            }
            if let key = startApprovalKey {
                approvalGuard.cancelResolution(key)
                if !error.isConflict {
                    restoreOptimisticApproval(workItemId: session.workItemId, key: key, backup: backup)
                    restoreDetailIfNeeded()
                }
                bumpMutationGeneration(for: session.workItemId)
            }
            if error.isConflict {
                transientStatusNotice = t(
                    "子任务状态已变化，已自动刷新最新详情。",
                    "Subtask state changed. Refreshed latest detail."
                )
                let detailOutcome = await fetchDelegationDetailOutcome(delegationId: delegation.id)
                let sessionSynced = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                guard authGeneration == startAuthGen else { return false }
                reconcileAfterUnconfirmedControl(
                    detailOutcome: detailOutcome,
                    sessionSynced: sessionSynced,
                    offlineMessage: error.localizedDescription,
                    bannerMessage: t("Mac 离线 · 子任务状态待确认，重连后自动同步", "Mac offline · Subtask state pending confirmation")
                )
            } else {
                handleAPIError(error)
                _ = await fetchDelegationDetailOutcome(delegationId: delegation.id)
                _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            }
            return false
        } catch {
            guard authGeneration == startAuthGen else { return false }
            await handleUncertainControlDrop(error.localizedDescription)
            return false
        }
    }

    /// Sends versioned supplementary instructions to a V3 child stage (`POST /api/v1/stages/:childStageId/input`).
    /// Strictly attaches BOTH `clientMessageId` and `delegation: { revision, runNo, attemptNo }` for V3 tasks.
    public func sendDelegationSupplement(
        session: CockpitSession,
        delegation: CollaborationDelegation,
        body: String,
        clientMessageId: String
    ) async -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return false
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return false
        }
        guard let childStageId = delegation.childStageId, !childStageId.isEmpty else {
            transientStatusNotice = t("子任务尚未分配执行阶段。", "Subtask stage is not ready yet.")
            return false
        }
        let startAuthGen = authGeneration
        let childAttempt = delegationDetailsById[delegation.id]?.childSession?.attempts
            ?? delegation.execution?.stageAttempt
            ?? delegation.attempt
            ?? 1
        let delegationVersion = delegation.task.map {
            StageInputDelegationVersion(revision: $0.revision, runNo: $0.runNo, attemptNo: $0.attemptNo)
        }

        do {
            try await api.sendVersionedInput(
                endpoint: endpoint,
                token: token,
                stageId: childStageId,
                attempt: childAttempt,
                body: trimmed,
                attachments: [],
                clientMessageId: clientMessageId,
                delegation: delegationVersion
            )
            guard authGeneration == startAuthGen else { return false }
            _ = await refreshDelegationDetail(delegationId: delegation.id)
            _ = await refreshSingleSession(workItemId: session.workItemId)
            return true
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return false }
            if error.isConflict {
                transientStatusNotice = t(
                    "子任务执行版本已变化，已自动刷新最新状态，请核对后再补充指令。",
                    "Subtask execution version changed. Refreshed — please retry."
                )
                _ = await refreshDelegationDetail(delegationId: delegation.id)
                _ = await refreshSingleSession(workItemId: session.workItemId)
            } else {
                handleAPIError(error)
            }
            return false
        } catch {
            guard authGeneration == startAuthGen else { return false }
            isOffline = true
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return false
        }
    }

    public func setCollaborationPaused(session: CockpitSession, paused: Bool) async {
        await performMutation({ endpoint, token in
            try await self.api.setCollaborationPaused(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                paused: paused
            )
        }, onSuccess: { response in
            if let collab = response?.collaboration,
               let latest = self.cachedSessionsById[session.workItemId] {
                let mergedCollab = self.mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                self.replaceSession(latest.updating(collaborationPatch: (true, mergedCollab)))
            }
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func extendCollaborationLimit(session: CockpitSession) async {
        await performMutation({ endpoint, token in
            try await self.api.extendCollaborationLimit(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId
            )
        }, onSuccess: { response in
            if let collab = response?.collaboration,
               let latest = self.cachedSessionsById[session.workItemId] {
                let mergedCollab = self.mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                self.replaceSession(latest.updating(collaborationPatch: (true, mergedCollab)))
            }
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func dispatchDelegation(session: CockpitSession, strategy: CollaborationStrategy?) async {
        await performMutation({ endpoint, token in
            try await self.api.dispatchDelegation(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                strategy: strategy
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func cancelDelegation(session: CockpitSession, delegationId: String) async {
        // Strictly guard V3 tasks: calling legacy `/delegations/:id/cancel` returns 409 on Core.
        let known = session.collaboration?.delegations.first(where: { $0.id == delegationId })
            ?? delegationDetailsById[delegationId]?.delegation
        if let known, known.task != nil {
            _ = await controlDelegation(session: session, delegation: known, action: .cancel)
            return
        }
        await performMutation({ endpoint, token in
            try await self.api.cancelDelegation(
                endpoint: endpoint,
                token: token,
                delegationId: delegationId
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func fetchDiffs(session: CockpitSession) async -> StageDiffsResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return nil }
        let startAuthGen = authGeneration
        do {
            let diffs = try await api.fetchDiffs(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
            guard authGeneration == startAuthGen else { return nil }
            return diffs
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            handleAPIError(error)
            return nil
        } catch {
            guard authGeneration == startAuthGen else { return nil }
            isOffline = true
            offlineBannerMessage = "Mac offline · Reconnecting"
            return nil
        }
    }

    public func acceptSession(_ session: CockpitSession) async -> Bool {
        guard SessionPolicy.canAccept(session: session).isAllowed else { return false }
        guard !busyWorkItemIds.contains(session.workItemId) else { return false }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        var succeeded = false
        await performMutation({ endpoint, token in
            try await self.api.acceptStage(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
        }, onSuccess: { _ in
            succeeded = true
            self.conflictBannerMessage = nil
            self.bumpMutationGeneration(for: session.workItemId)
            self.stopSessionStreamIfActive(workItemId: session.workItemId)
            _ = await self.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            self.restartSessionStreamIfViewing(workItemId: session.workItemId)
        })
        return succeeded
    }

    public func applyWorktree(_ session: CockpitSession) async -> WorktreeApplyReceipt? {
        guard SessionPolicy.worktreeApplyGate(session: session) == .allowed else { return nil }
        return await performMutation({ endpoint, token in
            try await self.api.applyWorktree(
                endpoint: endpoint,
                token: token,
                workItemId: session.workItemId
            )
        }, onSuccess: { _ in
            _ = await self.refreshSingleSession(workItemId: session.workItemId)
        })
    }

    public func createNewTask(_ request: CreateWorkItemRequest) async -> CockpitSession? {
        await performMutation({ endpoint, token in
            try await self.api.createWorkItem(endpoint: endpoint, token: token, request: request)
        }, onSuccess: { session in
            if let devAgent = request.agents["develop"], !request.model.isEmpty {
                self.recordRecentModel(request.model, for: devAgent)
            }
            self.replaceSession(session)
            self.selectedChatWorkItemId = session.workItemId
        })
    }

    public func toggleKeepAwake(enabled: Bool) async {
        await performMutation({ endpoint, token in
            try await self.api.setKeepAwake(endpoint: endpoint, token: token, enabled: enabled)
        }, onSuccess: { status in
            self.keepAwakeStatus = status
        })
    }

    public func updatePushRelay(_ patch: PushRelayPatchRequest) async {
        await performMutation({ endpoint, token in
            try await self.api.updatePushRelay(endpoint: endpoint, token: token, patch: patch)
        }, onSuccess: { settings in
            self.pushRelaySettings = settings
        })
    }

    public func sendTestPushNotification() async {
        await performMutation({ endpoint, token in
            try await self.api.sendTestPush(endpoint: endpoint, token: token)
        }, onSuccess: { _ in
            self.transientStatusNotice = self.t("测试推送已发送。", "Test push sent.")
        })
    }

    public func unpairThisDevice() async {
        let endpoint = validatedEndpoint
        let token = credentials?.token
        // Immediately bump authGeneration, wipe local state/caches/keychain, and cancel in-flight tasks
        // before sending best-effort server revocation so no concurrent request can write back stale state.
        handleRevocation(message: t("当前设备已解绑。", "Device unpaired."))
        if let endpoint, let token {
            try? await api.unpairCurrentDevice(endpoint: endpoint, token: token)
        }
    }

    public func openFollowUpInChat(
        workItemId: String,
        filePath: String,
        lineNumber: Int? = nil,
        snippet: String? = nil
    ) {
        let quote = ChatDraftStore.formatDiffQuote(
            filePath: filePath,
            lineNumber: lineNumber,
            snippet: snippet,
            language: language
        )
        let merged = ChatDraftStore.mergedDraft(existing: draftText(for: workItemId), prefill: quote)
        saveDraft(merged, for: workItemId)
        chatDraftPrefill = quote
        openChat(workItemId: workItemId)
    }

    // MARK: - Private Helper

    @discardableResult
    private func performMutation<T>(
        _ request: (ValidatedEndpoint, String) async throws -> T,
        onSuccess: ((T) async -> Void)? = nil
    ) async -> T? {
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return nil
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return nil
        }
        let startAuthGen = authGeneration
        do {
            let value = try await request(endpoint, token)
            guard authGeneration == startAuthGen else { return nil }
            if let onSuccess {
                await onSuccess(value)
            }
            return value
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            handleAPIError(error)
            return nil
        } catch {
            guard authGeneration == startAuthGen else { return nil }
            isOffline = true
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return nil
        }
    }
}
#endif
