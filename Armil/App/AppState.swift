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

public enum PairingConflictKind: Equatable, Sendable {
    /// Newly paired `hostId` matches an existing `SavedHost` at a different endpoint.
    case sameHostIdDifferentEndpoint(existingHost: SavedHost, newEndpoint: String)
    /// Existing `SavedHost` at the same endpoint now reports a different `hostId`.
    case endpointHostIdMismatch(existingHost: SavedHost, incomingHostId: String, incomingHostName: String)
}

public struct PendingPairingConflict: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: PairingConflictKind
    public let endpoint: ValidatedEndpoint
    public let credentials: StoredCredentials
    public let whoAmI: WhoAmIResponse?
    public let healthCapabilities: HealthCapabilities?
    public let snapshot: CockpitSnapshot
    public let incomingHostId: String?
    public let incomingHostName: String
    public let actor: String

    public init(
        id: UUID = UUID(),
        kind: PairingConflictKind,
        endpoint: ValidatedEndpoint,
        credentials: StoredCredentials,
        whoAmI: WhoAmIResponse?,
        healthCapabilities: HealthCapabilities?,
        snapshot: CockpitSnapshot,
        incomingHostId: String?,
        incomingHostName: String,
        actor: String
    ) {
        self.id = id
        self.kind = kind
        self.endpoint = endpoint
        self.credentials = credentials
        self.whoAmI = whoAmI
        self.healthCapabilities = healthCapabilities
        self.snapshot = snapshot
        self.incomingHostId = incomingHostId
        self.incomingHostName = incomingHostName
        self.actor = actor
    }
}

public enum PairingCompletionResult: Equatable, Sendable {
    case completed
    case requiresConfirmation(PendingPairingConflict)
}

public enum PairingConflictResolution: Equatable, Sendable {
    /// Update the existing host's endpoint & token (best-effort unbind old endpoint).
    case updateExistingEndpointAndUnbindOld
    /// Keep the newly paired host as a separate `SavedHost` entry.
    case keepAsNewHost
    /// Confirm replacing the host at the same endpoint with the new `hostId` (clears old caches).
    case replaceMismatchedHost
    /// Cancel pairing and best-effort unbind the newly minted token.
    case cancel
}

public enum HostUnbindOutcome: Equatable, Sendable {
    case removed
    case remoteUnbindFailed(reason: String)
}

public struct HostIdentityMismatchState: Equatable, Sendable {
    public let host: SavedHost
    public let expectedHostId: String
    public let reportedHostId: String

    public init(host: SavedHost, expectedHostId: String, reportedHostId: String) {
        self.host = host
        self.expectedHostId = expectedHostId
        self.reportedHostId = reportedHostId
    }
}

@Observable
@MainActor
public final class AppState {
    // Dependencies
    public let api: ArmilAPIClientProtocol
    public let keychain: KeychainStoreProtocol
    public let hostStore: HostRegistryStore
    public let sseClient: SSEClient
    public let snapshotCache: SnapshotCacheStore
    public let sessionDetailCache: SessionDetailCache
    public let draftStore: ChatDraftStore
    public let pendingAttachmentStore: PendingAttachmentDraftStore
    public let quickReplyStore: QuickReplyStore
    public let modelPreferences: ModelPreferenceStore
    public let notificationManager: ArmilNotificationManager

    // Root Routing & Launch
    public var rootRoute: AppRootRoute = .coldLaunch
    public var coldLaunchState: ColdLaunchDisplayState = .handshaking

    // Multi-Host Registry & Switching (`MH-IOS-01 ~ MH-IOS-04`)
    public var savedHosts: [SavedHost] = []
    public var activeHostId: UUID?
    public var hostSwitchGeneration: UInt64 = 0
    public var hostProbesById: [UUID: HostLiveProbeState] = [:]
    public var isProbingHosts: Bool = false
    public var showHostSwitcherSheet: Bool = false
    public var showAddHostQRScanner: Bool = false
    public var showAddHostManualPair: Bool = false
    public var rePairTargetHost: SavedHost?
    public var activeHostRevokedMessage: String?
    public var activeHostIdentityMismatch: HostIdentityMismatchState?
    public var pendingPairingConflict: PendingPairingConflict?

    public var activeHost: SavedHost? {
        guard let activeHostId else { return savedHosts.first }
        return savedHosts.first(where: { $0.id == activeHostId }) ?? savedHosts.first
    }

    public var activeHostBucketKey: String? {
        activeHost?.bucketKey
    }

    public var activeSSEHostKey: String {
        activeHost?.bucketKey ?? "default"
    }

    public var activeHostKeychainAccount: String {
        activeHost?.keychainAccount ?? KeychainStore.legacyPrimaryAccount
    }

    public var activeHostCredentialRevision: Int {
        activeHost?.credentialRevision ?? 1
    }

    public var activeHostDisplayName: String {
        if let activeHost {
            return activeHost.displayName
        }
        if let name = whoAmI?.hostName, !name.isEmpty {
            return name
        }
        if let name = credentials?.hostName, !name.isEmpty {
            return name
        }
        return "Mac Core"
    }

    /// Strictly `true` only when the active host's Core advertises `capabilities.multiHost == true`.
    /// Once validated in the current session, relies strictly on live `/health` capabilities (never stale cache).
    public var supportsMultiHost: Bool {
        if hasValidatedCurrentSession {
            return healthCapabilities?.supportsMultiHost ?? false
        }
        if let live = healthCapabilities?.multiHost {
            return live
        }
        return activeHost?.supportsMultiHost ?? false
    }

    /// Merged `actorLabels` (`mobile:<id>` / `desktop:<id>` -> device display name) from `/cockpit` and `/cockpit/sessions/:id`.
    public func effectiveActorLabels(for session: CockpitSession? = nil) -> [String: String] {
        var merged = snapshot.actorLabels
        if let sessionLabels = session?.actorLabels {
            for (k, v) in sessionLabels {
                merged[k] = v
            }
        }
        return merged
    }

    public func captureAsyncToken() -> HostAsyncToken? {
        guard let host = activeHost else { return nil }
        return HostAsyncToken(
            hostId: host.id,
            switchGeneration: hostSwitchGeneration,
            credentialRevision: host.credentialRevision
        )
    }

    public func isAsyncTokenCurrent(_ token: HostAsyncToken) -> Bool {
        token.matches(
            activeHostId: activeHostId,
            currentSwitchGeneration: hostSwitchGeneration,
            currentCredentialRevision: activeHost?.credentialRevision
        )
    }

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
    /// Per-host, per-session locally collapsed collaboration notice fingerprints (`×` button).
    /// Key format: `"\(hostBucketKey)::\(workItemId)"`.
    public var dismissedCollaborationFingerprintsByKey: [String: Set<String>] = [:]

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
        hostStore: HostRegistryStore? = nil,
        sseClient: SSEClient = SSEClient(),
        snapshotCache: SnapshotCacheStore = SnapshotCacheStore(),
        sessionDetailCache: SessionDetailCache = SessionDetailCache(),
        draftStore: ChatDraftStore = ChatDraftStore(),
        pendingAttachmentStore: PendingAttachmentDraftStore = PendingAttachmentDraftStore(),
        quickReplyStore: QuickReplyStore = QuickReplyStore(),
        modelPreferences: ModelPreferenceStore = ModelPreferenceStore(),
        notificationManager: ArmilNotificationManager = ArmilNotificationManager()
    ) {
        self.api = api
        self.keychain = keychain
        // Use an isolated ephemeral HostRegistryStore when tests inject an InMemoryKeychainStore
        // without passing an explicit HostRegistryStore, preventing cross-test UserDefaults bleed.
        let resolvedHostStore: HostRegistryStore = {
            if let hostStore { return hostStore }
            if keychain is InMemoryKeychainStore {
                let suiteName = "dev.armil.test.hosts.\(UUID().uuidString)"
                let suite = UserDefaults(suiteName: suiteName) ?? .standard
                return HostRegistryStore(defaults: suite, storageKey: "hosts")
            }
            return HostRegistryStore()
        }()
        self.hostStore = resolvedHostStore
        self.sseClient = sseClient
        self.snapshotCache = snapshotCache
        self.sessionDetailCache = sessionDetailCache
        self.draftStore = draftStore
        self.pendingAttachmentStore = pendingAttachmentStore
        self.quickReplyStore = quickReplyStore
        self.modelPreferences = modelPreferences
        self.notificationManager = notificationManager

        // Zero-friction legacy single-host upgrade (`MH-IOS-01`)
        if let migrated = resolvedHostStore.migrateLegacyCredentialsIfNeeded(keychain: keychain) {
            snapshotCache.migrateLegacySnapshotIfNeeded(toHostKey: migrated.bucketKey)
            draftStore.migrateLegacyDraftsIfNeeded(toHostKey: migrated.bucketKey)
        }
        self.savedHosts = resolvedHostStore.hosts
        self.activeHostId = resolvedHostStore.activeHost?.id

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

        self.draftWorkItemIds = draftStore.allDraftWorkItemIds(hostKey: self.activeHost?.bucketKey)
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
        let stored = credentials ?? (try? keychain.loadCredentials(account: activeHostKeychainAccount))
        guard let stored, let endpoint = try? EndpointValidator.validateStoredEndpoint(stored.endpointOrigin) else {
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
        let hostKey = activeHostBucketKey
        if let mem = sessionDetailCache.memorySession(for: workItemId, hostKey: hostKey) {
            mergeCachedDetailIntoSnapshot(mem)
            return
        }
        // Load from disk cache off the main thread so tapping never hitches UI
        let cache = sessionDetailCache
        let startAuthGen = authGeneration
        Task { [weak self] in
            let diskSession = await Task.detached(priority: .userInitiated) {
                let loaded = cache.load(for: workItemId, hostKey: hostKey)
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

    // MARK: - Cold Launch & Stale-While-Revalidate Handshake (M-IOS-01 & MH-IOS-01/03)

    private func syncHostRegistrySnapshot() {
        savedHosts = hostStore.hosts
        activeHostId = hostStore.activeHost?.id
    }

    private func backfillActiveHostMetadata(
        hostId: UUID?,
        reportedCoreHostId: String?,
        hostName: String?,
        deviceId: String?,
        actor: String?,
        capabilities: HealthCapabilities?,
        hasFreshCapabilities: Bool = false
    ) -> Bool {
        guard let hostId, let current = hostStore.host(by: hostId) else { return true }
        let verification = HostTrustAnchor.verifyPinnedHostId(host: current, reportedHostId: reportedCoreHostId)
        if case .mismatch(let expected, let actual) = verification {
            handleHostIdentityMismatch(host: current, expectedHostId: expected, reportedHostId: actual)
            return false
        }
        _ = hostStore.mutateHost(id: hostId) { host in
            if case .needsBackfill(let newCoreId) = verification {
                host.hostId = newCoreId
            }
            if let hostName, !hostName.isEmpty {
                host.hostName = hostName
            }
            if let deviceId, !deviceId.isEmpty {
                host.deviceId = deviceId
            }
            if let actor, !actor.isEmpty {
                host.actor = actor
            }
            if hasFreshCapabilities {
                host.capabilitiesCache = capabilities
            } else if let capabilities {
                host.capabilitiesCache = capabilities
            }
            host.status = .active
            host.lastConnectedAt = Date()
        }
        syncHostRegistrySnapshot()
        return true
    }

    private func handleHostIdentityMismatch(host: SavedHost, expectedHostId: String, reportedHostId: String) {
        authGeneration &+= 1
        hostSwitchGeneration &+= 1
        stopSSE()
        resyncDebounceTask?.cancel()
        deferredAuxiliaryTask?.cancel()
        isValidatingCachedSession = false
        hasValidatedCurrentSession = false
        snapshot = CockpitSnapshot()
        activeHostIdentityMismatch = HostIdentityMismatchState(
            host: host,
            expectedHostId: expectedHostId,
            reportedHostId: reportedHostId
        )
        rootRoute = .cockpit
    }

    public func performColdLaunchHandshake(resetConnections: Bool = false) async {
        guard !isHandshaking else { return }
        isHandshaking = true
        defer { isHandshaking = false }

        if resetConnections {
            api.resetConnections(cancelInFlight: true)
            await sseClient.resetConnections(cancelInFlight: true)
        }

        if savedHosts.isEmpty {
            if let migrated = hostStore.migrateLegacyCredentialsIfNeeded(keychain: keychain) {
                snapshotCache.migrateLegacySnapshotIfNeeded(toHostKey: migrated.bucketKey)
                draftStore.migrateLegacyDraftsIfNeeded(toHostKey: migrated.bucketKey)
            }
            syncHostRegistrySnapshot()
        }

        // If a deep link targeting another bound Mac launched the app, switch to that host
        // before attempting handshake so an offline default host cannot block the deep link.
        if let pending = pendingDeepLink,
           case .switchToHost(let targetHost, _) = DeepLinkHostResolutionPolicy.resolve(
               link: pending,
               savedHosts: savedHosts,
               activeHostId: activeHostId
           ) {
            _ = hostStore.setActiveHost(id: targetHost.id)
            syncHostRegistrySnapshot()
            draftWorkItemIds = draftStore.allDraftWorkItemIds(hostKey: targetHost.bucketKey)
        }

        let startAuthGen = authGeneration
        let currentActiveHost = activeHost
        let targetAccount = activeHostKeychainAccount
        let targetBucketKey = activeHostBucketKey
        let targetSSEHostKey = activeSSEHostKey
        let capturedHostId = currentActiveHost?.id
        let capturedRevision = currentActiveHost?.credentialRevision ?? 1

        // If an active SavedHost is already locally marked `.revoked`, stay inside cockpit
        // and present the local host recovery view instead of dumping to first-run onboarding.
        if let currentActiveHost, currentActiveHost.status == .revoked {
            credentials = nil
            validatedEndpoint = try? EndpointValidator.validateStoredEndpoint(currentActiveHost.endpoint)
            healthCapabilities = currentActiveHost.capabilitiesCache
            snapshot = CockpitSnapshot()
            hasValidatedCurrentSession = false
            isValidatingCachedSession = false
            activeHostRevokedMessage = t(
                "该设备在「\(currentActiveHost.displayName)」上的授权已失效，请重新配对或切换至其他已绑定 Mac。",
                "Authorization on \(currentActiveHost.displayName) was revoked. Pair again or switch to another bound Mac."
            )
            rootRoute = .cockpit
            consumePendingDeepLinkIfReady()
            return
        }

        // Fast Stale-While-Revalidate path: returning paired devices with a cached snapshot enter Cockpit
        // immediately (< 50ms) in read-only validating mode while verifying health/whoami and fetching fresh state
        // in arrival order. Fast 401 revocation or health failure cancels slow remaining probes immediately.
        if !resetConnections,
           let stored = try? keychain.loadCredentials(account: targetAccount),
           let endpoint = try? EndpointValidator.validateStoredEndpoint(stored.endpointOrigin),
           (currentActiveHost == nil || (try? HostTrustAnchor.verifyTokenBinding(host: currentActiveHost!, credentials: stored, targetEndpoint: endpoint)) != nil),
           let cached = snapshotCache.load(hostKey: targetBucketKey),
           (!cached.sessions.isEmpty || !cached.projects.isEmpty) {
            guard authGeneration == startAuthGen else { return }
            credentials = stored
            validatedEndpoint = endpoint
            healthCapabilities = currentActiveHost?.capabilitiesCache
            activeHostRevokedMessage = nil
            activeHostIdentityMismatch = nil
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
            var bufferedCockpit: (CockpitSnapshot, Int)?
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
                            guard self.backfillActiveHostMetadata(
                                hostId: capturedHostId,
                                reportedCoreHostId: identity.hostId,
                                hostName: identity.hostName,
                                deviceId: identity.deviceId,
                                actor: identity.actor,
                                capabilities: nil,
                                hasFreshCapabilities: false
                            ) else {
                                group.cancelAll()
                                terminatedEarly = true
                                return
                            }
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
                                if let (fresh, elapsedMs) = bufferedCockpit {
                                    bufferedCockpit = nil
                                    await self.commitCockpitSnapshot(
                                        fresh,
                                        elapsedMs: elapsedMs,
                                        requestOrder: swrCockpitOrder,
                                        startedMutationGens: startedMutationGens,
                                        startedSessionEpochs: startedSessionEpochs,
                                        startAuthGen: startAuthGen
                                    )
                                }
                                if self.sseTask == nil {
                                    self.startSSE()
                                }
                            }
                        case .failure(let err):
                            group.cancelAll()
                            terminatedEarly = true
                            self.isValidatingCachedSession = false
                            self.hasValidatedCurrentSession = false
                            if let apiErr = err as? ArmilAPIError, apiErr.isConfirmedTokenInvalidation {
                                self.handleScopedAuthError(apiErr, hostId: capturedHostId, credentialRevision: capturedRevision)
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
                            guard self.backfillActiveHostMetadata(
                                hostId: capturedHostId,
                                reportedCoreHostId: health.response.hostId,
                                hostName: nil,
                                deviceId: nil,
                                actor: nil,
                                capabilities: health.response.capabilities,
                                hasFreshCapabilities: true
                            ) else {
                                group.cancelAll()
                                terminatedEarly = true
                                return
                            }
                            healthValidated = true
                            self.latencyMs = health.latencyMs
                            self.healthCapabilities = health.response.capabilities
                            if whoAmIValidated {
                                self.hasValidatedCurrentSession = true
                                self.isValidatingCachedSession = false
                                if let (fresh, elapsedMs) = bufferedCockpit {
                                    bufferedCockpit = nil
                                    await self.commitCockpitSnapshot(
                                        fresh,
                                        elapsedMs: elapsedMs,
                                        requestOrder: swrCockpitOrder,
                                        startedMutationGens: startedMutationGens,
                                        startedSessionEpochs: startedSessionEpochs,
                                        startAuthGen: startAuthGen
                                    )
                                }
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
                            // Hold cockpit commit until BOTH /health and /whoami verify pinned hostId
                            // so a mismatched host can never merge into or overwrite old caches.
                            if healthValidated && whoAmIValidated {
                                await self.commitCockpitSnapshot(
                                    fresh,
                                    elapsedMs: elapsedMs,
                                    requestOrder: swrCockpitOrder,
                                    startedMutationGens: startedMutationGens,
                                    startedSessionEpochs: startedSessionEpochs,
                                    startAuthGen: startAuthGen
                                )
                            } else {
                                bufferedCockpit = (fresh, elapsedMs)
                            }
                        case .failure(let err):
                            if let apiErr = err as? ArmilAPIError, apiErr.isConfirmedTokenInvalidation {
                                group.cancelAll()
                                terminatedEarly = true
                                self.isValidatingCachedSession = false
                                self.hasValidatedCurrentSession = false
                                self.handleScopedAuthError(apiErr, hostId: capturedHostId, credentialRevision: capturedRevision)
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
                try? keychain.saveCredentials(updatedCreds, account: targetAccount)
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
        let initialStoredCreds = try? keychain.loadCredentials(account: targetAccount)
        let cached = snapshotCache.load(hostKey: targetBucketKey)
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let outcome = await machine.run(
            cachedSnapshot: cached,
            persistKeychainChanges: false,
            keychainAccount: targetAccount
        )
        guard authGeneration == startAuthGen else { return }

        switch outcome {
        case .unpaired:
            if let currentActiveHost {
                // Host exists in registry but its Keychain token is missing -> local recovery view, never wipe other hosts.
                _ = hostStore.mutateHost(id: currentActiveHost.id) { $0.status = .revoked }
                syncHostRegistrySnapshot()
                credentials = nil
                validatedEndpoint = try? EndpointValidator.validateStoredEndpoint(currentActiveHost.endpoint)
                snapshot = CockpitSnapshot()
                hasValidatedCurrentSession = false
                isValidatingCachedSession = false
                activeHostRevokedMessage = t(
                    "「\(currentActiveHost.displayName)」的钥匙串凭据不可用，请重新配对或切换主机。",
                    "Keychain credentials for \(currentActiveHost.displayName) are unavailable. Pair again or switch hosts."
                )
                rootRoute = .cockpit
                return
            }
            authGeneration &+= 1
            hostSwitchGeneration &+= 1
            stopSSE()
            // Do NOT clear Keychain on `.unpaired`: a transient Keychain read error must never destroy a stored token.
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
            handleScopedRevocation(
                hostId: capturedHostId,
                expectedCredentialRevision: capturedRevision,
                message: message
            )

        case .offline(let stored, let reason, let cachedSnapshot):
            print("[Armil] ColdLaunch offline for \(stored.endpointOrigin): \(reason)")
            credentials = stored
            validatedEndpoint = try? EndpointValidator.validateStoredEndpoint(stored.endpointOrigin)
            if let capturedHostId {
                _ = hostStore.mutateHost(id: capturedHostId) { $0.status = .unreachable }
                syncHostRegistrySnapshot()
            }
            isOffline = true
            isValidatingCachedSession = false
            hasValidatedCurrentSession = false
            lastConnectionError = reason
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            if let cachedSnapshot {
                snapshot = cachedSnapshot
            }
            coldLaunchState = .offline(reason: reason, hasCachedSnapshot: cachedSnapshot != nil)

        case .authenticated(let stored, let identity, let freshSnapshot, let latency, let capabilities, let healthHostId):
            // Verify BOTH /health hostId and /whoami hostId against pinned hostId (and against each other).
            if let hId = healthHostId?.trimmingCharacters(in: .whitespacesAndNewlines), !hId.isEmpty {
                guard backfillActiveHostMetadata(
                    hostId: capturedHostId,
                    reportedCoreHostId: hId,
                    hostName: nil,
                    deviceId: nil,
                    actor: nil,
                    capabilities: capabilities,
                    hasFreshCapabilities: true
                ) else {
                    return
                }
            }
            guard backfillActiveHostMetadata(
                hostId: capturedHostId,
                reportedCoreHostId: identity.hostId,
                hostName: identity.hostName,
                deviceId: identity.deviceId,
                actor: identity.actor,
                capabilities: capabilities,
                hasFreshCapabilities: true
            ) else {
                return
            }
            if stored != initialStoredCreds {
                try? keychain.saveCredentials(stored, account: targetAccount)
            }
            credentials = stored
            validatedEndpoint = try? EndpointValidator.validateStoredEndpoint(stored.endpointOrigin)
            whoAmI = identity
            latencyMs = latency
            healthCapabilities = capabilities
            activeHostRevokedMessage = nil
            activeHostIdentityMismatch = nil
            let usedCachedFallback = (cached != nil && freshSnapshot == cached)
            let sanitizedSessions = freshSnapshot.sessions.map { approvalGuard.sanitizing($0) }
            let cleanSnapshot = CockpitSnapshot(
                projects: freshSnapshot.projects,
                agents: freshSnapshot.agents,
                engines: freshSnapshot.engines,
                sessions: sanitizedSessions,
                latestEventSeq: freshSnapshot.latestEventSeq,
                actorLabels: freshSnapshot.actorLabels
            )
            snapshot = cleanSnapshot
            snapshotCache.save(cleanSnapshot, hostKey: targetBucketKey)
            if !usedCachedFallback {
                lastCockpitRefreshAt = Date()
            }
            if let seq = cleanSnapshot.latestEventSeq {
                await sseClient.seedLastEventId(String(seq), for: "/api/v1/events", hostKey: targetSSEHostKey)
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
        guard let cached = snapshotCache.load(hostKey: activeHostBucketKey) else { return }
        snapshot = cached
        isOffline = true
        isReadOnlyCacheMode = true
        hasValidatedCurrentSession = false
        offlineBannerMessage = t("离线只读缓存 · 重连中", "Offline read-only cache · Reconnecting")
        rootRoute = .cockpit
        startSSE()
    }

    // MARK: - Pairing Completion & Multi-Host Management (`MH-IOS-01 ~ MH-IOS-03`)

    /// Pairs a Mac Core endpoint using an independent unauthenticated, non-redirecting `POST /api/v1/auth/pair`.
    /// Never wipes or disturbs other already-bound hosts if pairing fails!
    @discardableResult
    public func completePairing(
        rawEndpoint: String,
        code: String,
        rePairTargetHostId: UUID? = nil
    ) async throws -> PairingCompletionResult {
        let endpoint: ValidatedEndpoint
        do {
            endpoint = try EndpointValidator.normalizeHostEndpoint(rawEndpoint)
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

        // Independent pairing & verification BEFORE mutating existing host state or caches.
        let pairResponse = try await api.pairDevice(endpoint: endpoint, request: pairRequest)

        let freshSnapshot = try await api.fetchCockpit(endpoint: endpoint, token: pairResponse.token, limit: 2)

        let identity: WhoAmIResponse?
        do {
            identity = try await api.whoAmI(endpoint: endpoint, token: pairResponse.token)
        } catch let error as ArmilAPIError where error.isConfirmedTokenInvalidation {
            throw error
        } catch {
            identity = nil
        }

        let healthResult = try await api.checkHealth(endpoint: endpoint)
        try HealthValidationPolicy.validate(healthResult.response)

        let resolvedHostId = pairResponse.hostId ?? identity?.hostId ?? healthResult.response.hostId
        let resolvedHostName: String = {
            if let name = pairResponse.hostName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
            if let name = identity?.hostName.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
            return endpoint.host
        }()

        let finalCreds = StoredCredentials(
            endpointOrigin: endpoint.origin,
            token: pairResponse.token,
            deviceId: pairResponse.deviceId,
            deviceName: pairResponse.deviceName,
            hostName: resolvedHostName
        )

        let decision = HostPairingReconciliationPolicy.evaluate(
            existingHosts: hostStore.hosts,
            normalizedEndpoint: endpoint.origin,
            incomingHostId: resolvedHostId,
            incomingHostName: resolvedHostName,
            rePairTargetHostId: rePairTargetHostId
        )

        switch decision {
        case .confirmSameHostIdDifferentEndpoint(let existingHost, let newEndpoint):
            let conflict = PendingPairingConflict(
                kind: .sameHostIdDifferentEndpoint(existingHost: existingHost, newEndpoint: newEndpoint),
                endpoint: endpoint,
                credentials: finalCreds,
                whoAmI: identity,
                healthCapabilities: healthResult.response.capabilities,
                snapshot: freshSnapshot,
                incomingHostId: resolvedHostId,
                incomingHostName: resolvedHostName,
                actor: pairResponse.actor
            )
            pendingPairingConflict = conflict
            return .requiresConfirmation(conflict)

        case .confirmEndpointHostIdMismatch(let existingHost, let incomingHostId, let incomingHostName):
            let conflict = PendingPairingConflict(
                kind: .endpointHostIdMismatch(
                    existingHost: existingHost,
                    incomingHostId: incomingHostId,
                    incomingHostName: incomingHostName
                ),
                endpoint: endpoint,
                credentials: finalCreds,
                whoAmI: identity,
                healthCapabilities: healthResult.response.capabilities,
                snapshot: freshSnapshot,
                incomingHostId: incomingHostId,
                incomingHostName: incomingHostName,
                actor: pairResponse.actor
            )
            pendingPairingConflict = conflict
            return .requiresConfirmation(conflict)

        case .updateExisting(let existingId):
            guard let updatedHost = try hostStore.updateHostCredentials(
                id: existingId,
                newEndpoint: endpoint.origin,
                hostId: resolvedHostId,
                hostName: resolvedHostName,
                deviceId: pairResponse.deviceId,
                actor: pairResponse.actor,
                capabilities: healthResult.response.capabilities,
                overwriteCapabilities: true,
                credentials: finalCreds,
                keychain: keychain,
                makeActive: true
            ) else {
                return .completed
            }
            await activatePairedHost(
                updatedHost,
                endpoint: endpoint,
                credentials: finalCreds,
                whoAmI: identity,
                capabilities: healthResult.response.capabilities,
                snapshot: freshSnapshot
            )
            return .completed

        case .createNew:
            let newHost = SavedHost(
                hostId: resolvedHostId,
                endpoint: endpoint.origin,
                hostName: resolvedHostName,
                deviceId: pairResponse.deviceId,
                actor: pairResponse.actor,
                credentialRevision: 1,
                status: .active,
                capabilitiesCache: healthResult.response.capabilities,
                lastConnectedAt: Date()
            )
            let saved = try hostStore.addHost(
                newHost,
                credentials: finalCreds,
                keychain: keychain,
                makeActive: true
            )
            await activatePairedHost(
                saved,
                endpoint: endpoint,
                credentials: finalCreds,
                whoAmI: identity,
                capabilities: healthResult.response.capabilities,
                snapshot: freshSnapshot
            )
            return .completed
        }
    }

    public func resolvePairingConflict(_ resolution: PairingConflictResolution) async throws {
        guard let conflict = pendingPairingConflict else { return }
        pendingPairingConflict = nil

        switch resolution {
        case .cancel:
            // Best-effort unbind the unused newly minted token on the remote host.
            let apiClient = self.api
            let ep = conflict.endpoint
            let tok = conflict.credentials.token
            Task {
                try? await apiClient.unpairCurrentDevice(endpoint: ep, token: tok, timeoutSeconds: 2.0)
            }

        case .keepAsNewHost:
            let newHost = SavedHost(
                hostId: conflict.incomingHostId,
                endpoint: conflict.endpoint.origin,
                hostName: conflict.incomingHostName,
                deviceId: conflict.credentials.deviceId,
                actor: conflict.actor,
                credentialRevision: 1,
                status: .active,
                capabilitiesCache: conflict.healthCapabilities,
                lastConnectedAt: Date()
            )
            let saved = try hostStore.addHost(
                newHost,
                credentials: conflict.credentials,
                keychain: keychain,
                makeActive: true
            )
            await activatePairedHost(
                saved,
                endpoint: conflict.endpoint,
                credentials: conflict.credentials,
                whoAmI: conflict.whoAmI,
                capabilities: conflict.healthCapabilities,
                snapshot: conflict.snapshot
            )

        case .updateExistingEndpointAndUnbindOld:
            guard case .sameHostIdDifferentEndpoint(let existingHost, _) = conflict.kind else { return }
            let oldEndpoint = try? EndpointValidator.validateStoredEndpoint(existingHost.endpoint)
            let oldCreds = try? keychain.loadCredentials(account: existingHost.keychainAccount)
            let verifiedOldUnbindToken: String?
            if let oldEndpoint,
               let oldCreds,
               (try? HostTrustAnchor.verifyTokenBinding(host: existingHost, credentials: oldCreds, targetEndpoint: oldEndpoint)) != nil {
                verifiedOldUnbindToken = oldCreds.token
            } else {
                verifiedOldUnbindToken = nil
            }

            guard let updatedHost = try hostStore.updateHostCredentials(
                id: existingHost.id,
                newEndpoint: conflict.endpoint.origin,
                hostId: conflict.incomingHostId,
                hostName: conflict.incomingHostName,
                deviceId: conflict.credentials.deviceId,
                actor: conflict.actor,
                capabilities: conflict.healthCapabilities,
                overwriteCapabilities: true,
                credentials: conflict.credentials,
                keychain: keychain,
                makeActive: true
            ) else { return }

            if let oldEndpoint, let oldToken = verifiedOldUnbindToken {
                let apiClient = self.api
                Task {
                    try? await apiClient.unpairCurrentDevice(endpoint: oldEndpoint, token: oldToken, timeoutSeconds: 2.0)
                }
            }

            await activatePairedHost(
                updatedHost,
                endpoint: conflict.endpoint,
                credentials: conflict.credentials,
                whoAmI: conflict.whoAmI,
                capabilities: conflict.healthCapabilities,
                snapshot: conflict.snapshot
            )

        case .replaceMismatchedHost:
            guard case .endpointHostIdMismatch(let existingHost, let incomingHostId, let incomingHostName) = conflict.kind else { return }
            // Refuse reusing ANY old cache when endpoint now serves a different hostId!
            clearBucketedCaches(forHostKey: existingHost.bucketKey)
            await sseClient.resetLastEventId(hostKey: existingHost.bucketKey)

            guard let updatedHost = try hostStore.updateHostCredentials(
                id: existingHost.id,
                newEndpoint: conflict.endpoint.origin,
                hostId: incomingHostId,
                hostName: incomingHostName,
                deviceId: conflict.credentials.deviceId,
                actor: conflict.actor,
                capabilities: conflict.healthCapabilities,
                overwriteCapabilities: true,
                credentials: conflict.credentials,
                keychain: keychain,
                makeActive: true
            ) else { return }

            await activatePairedHost(
                updatedHost,
                endpoint: conflict.endpoint,
                credentials: conflict.credentials,
                whoAmI: conflict.whoAmI,
                capabilities: conflict.healthCapabilities,
                snapshot: conflict.snapshot
            )
        }
    }

    private func activatePairedHost(
        _ host: SavedHost,
        endpoint: ValidatedEndpoint,
        credentials finalCreds: StoredCredentials,
        whoAmI identity: WhoAmIResponse?,
        capabilities: HealthCapabilities?,
        snapshot freshSnapshot: CockpitSnapshot
    ) async {
        resetInMemoryActiveHostRuntime(cancelConnections: true)
        syncHostRegistrySnapshot()
        rePairTargetHost = nil
        activeHostRevokedMessage = nil
        activeHostIdentityMismatch = nil

        let pairingAuthGen = authGeneration
        if let seq = freshSnapshot.latestEventSeq {
            await sseClient.seedLastEventId(String(seq), for: "/api/v1/events", hostKey: host.bucketKey)
            guard authGeneration == pairingAuthGen else { return }
        }

        self.credentials = finalCreds
        self.validatedEndpoint = endpoint
        self.whoAmI = identity
        self.healthCapabilities = capabilities
        self.snapshot = freshSnapshot
        self.snapshotCache.save(freshSnapshot, hostKey: host.bucketKey)
        self.draftWorkItemIds = draftStore.allDraftWorkItemIds(hostKey: host.bucketKey)
        self.lastCockpitRefreshAt = Date()
        self.isOffline = false
        self.isReadOnlyCacheMode = false
        self.isValidatingCachedSession = false
        self.hasValidatedCurrentSession = true
        self.lastCommittedCockpitSeq = freshSnapshot.latestEventSeq
        self.lastCommittedCockpitRequestOrder = nextCockpitRequestOrder()
        self.offlineBannerMessage = nil
        self.lastConnectionError = nil
        self.diagnosticReport = nil
        self.conflictBannerMessage = nil
        self.selectedChatWorkItemId = nil
        self.selectedDiffWorkItemId = nil
        self.activeQueueIndex = 0
        self.rootRoute = .cockpit
        syncLocalAlertsAndBadge()

        startSSE()
        scheduleDeferredAuxiliaryRefresh()
        consumePendingDeepLinkIfReady()
    }

    /// Resets ONLY active in-memory view/runtime state and cancels in-flight SSE & HTTP tasks.
    /// Does NOT delete other hosts' or previous host's bucketed disk caches, drafts, or `Last-Event-ID`.
    private func resetInMemoryActiveHostRuntime(cancelConnections: Bool) {
        authGeneration &+= 1
        hostSwitchGeneration &+= 1
        stopSSE()
        resyncDebounceTask?.cancel()
        resyncDebounceTask = nil
        deferredAuxiliaryTask?.cancel()
        deferredAuxiliaryTask = nil
        pathReconnectDebounceTask?.cancel()
        pathReconnectDebounceTask = nil
        for task in inFlightSessionTasks.values { task.cancel() }
        inFlightSessionTasks.removeAll()
        inFlightSessionTaskTokens.removeAll()
        cockpitFetchToken = nil
        isRefreshingCockpit = false
        needsAnotherCockpitRefresh = false
        lastCommittedCockpitSeq = nil
        lastCommittedCockpitRequestOrder = 0
        hasValidatedCurrentSession = false
        isValidatingCachedSession = false
        sessionStreamRevision.removeAll()
        sessionAuthoritativeEpoch.removeAll()
        dirtyAuthoritativeResyncWorkItemIds.removeAll()
        unconfirmedApprovalWorkItemIds.removeAll()
        sessionMutationGen.removeAll()
        delegationMutationGen.removeAll()
        approvalGuard.clearAll()
        loadingSessionIds.removeAll()
        hydratedSessionIds.removeAll()
        busyWorkItemIds.removeAll()
        busyDelegationIds.removeAll()
        lastFullFetchAt.removeAll()
        lastCockpitRefreshAt = nil
        lastAuxiliaryRefreshAt = nil
        attachmentCache.removeAll()
        attachmentCacheOrder.removeAll()
        engineFullViews = []
        collaborationPresets = []
        slashCatalog = SlashCatalogResponse()
        slashCatalogError = nil
        keepAwakeStatus = nil
        pushRelaySettings = nil
        inspectedDelegation = nil
        delegationDetailsById = [:]
        collaborationRoutesByStageId = [:]
        chatDraftPrefill = ""
        selectedChatWorkItemId = nil
        selectedDiffWorkItemId = nil
        activeQueueIndex = 0
        queueFilter = .all
        latencyMs = nil
        isOffline = false
        isReadOnlyCacheMode = false
        offlineBannerMessage = nil
        lastConnectionError = nil
        diagnosticReport = nil
        conflictBannerMessage = nil
        notificationManager.resetTracking()
        if cancelConnections {
            api.resetConnections(cancelInFlight: true)
            Task { await sseClient.resetConnections(cancelInFlight: true) }
        }
    }

    public static func safeHostFileComponent(_ hostKey: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let sanitized = hostKey.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(sanitized)
        return result.isEmpty ? "default" : result
    }

    private func clearBucketedCaches(forHostKey hostKey: String?) {
        snapshotCache.clear(hostKey: hostKey)
        let tmpDir = FileManager.default.temporaryDirectory
        if let hostKey {
            sessionDetailCache.clear(hostKey: hostKey)
            draftStore.clearAll(hostKey: hostKey)
            pendingAttachmentStore.clearHost(hostKey: hostKey)
            let prefix = "\(hostKey)::"
            dismissedCollaborationFingerprintsByKey = dismissedCollaborationFingerprintsByKey.filter { !$0.key.hasPrefix(prefix) }
            let previewDir = tmpDir.appendingPathComponent(
                "armil-preview-\(Self.safeHostFileComponent(hostKey))",
                isDirectory: true
            )
            try? FileManager.default.removeItem(at: previewDir)
        } else {
            sessionDetailCache.clearAll()
            draftStore.clearAll()
            pendingAttachmentStore.clearAll()
            dismissedCollaborationFingerprintsByKey.removeAll()
            if let contents = try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil) {
                for url in contents where url.lastPathComponent.hasPrefix("armil-preview-") {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    /// Unified single-active SSE host switch (`MH-IOS-03`):
    /// Immediately bumps `hostSwitchGeneration`, cancels all in-flight SSE & HTTP work on the old host,
    /// loads the target host's bucketed cache/drafts/Keychain credentials, and activates single-active SSE.
    public func switchHost(to targetHostId: UUID, force: Bool = false) async {
        guard let target = hostStore.host(by: targetHostId) else { return }
        if !force,
           activeHostId == targetHostId,
           rootRoute == .cockpit,
           activeHostRevokedMessage == nil,
           activeHostIdentityMismatch == nil,
           credentials != nil,
           validatedEndpoint?.origin == target.endpoint {
            consumePendingDeepLinkIfReady()
            return
        }

        resetInMemoryActiveHostRuntime(cancelConnections: true)
        _ = hostStore.setActiveHost(id: targetHostId)
        syncHostRegistrySnapshot()

        let startAuthGen = authGeneration
        let capturedRevision = target.credentialRevision
        let targetBucket = target.bucketKey
        draftWorkItemIds = draftStore.allDraftWorkItemIds(hostKey: targetBucket)
        healthCapabilities = target.capabilitiesCache
        whoAmI = nil
        activeHostIdentityMismatch = nil

        guard let endpoint = try? EndpointValidator.validateStoredEndpoint(target.endpoint) else {
            credentials = nil
            validatedEndpoint = nil
            snapshot = CockpitSnapshot()
            activeHostRevokedMessage = t("该主机的地址无效，请重新配对。", "Invalid host endpoint. Please pair again.")
            rootRoute = .cockpit
            return
        }
        validatedEndpoint = endpoint

        let storedCreds = try? keychain.loadCredentials(account: target.keychainAccount)
        guard target.status != .revoked,
              let storedCreds,
              (try? HostTrustAnchor.verifyTokenBinding(host: target, credentials: storedCreds, targetEndpoint: endpoint)) != nil else {
            credentials = nil
            snapshot = CockpitSnapshot()
            activeHostRevokedMessage = t(
                "「\(target.displayName)」的授权已吊销或凭据缺失，请重新扫码配对或切换至其他已绑定 Mac。",
                "Authorization on \(target.displayName) was revoked. Pair again or switch to another bound Mac."
            )
            rootRoute = .cockpit
            return
        }

        activeHostRevokedMessage = nil
        credentials = storedCreds
        if let cached = snapshotCache.load(hostKey: targetBucket) {
            snapshot = cached
        } else {
            snapshot = CockpitSnapshot()
        }
        isValidatingCachedSession = true
        hasValidatedCurrentSession = false
        rootRoute = .cockpit
        syncLocalAlertsAndBadge()

        let validated = await revalidateCachedSessionIfNeeded(authGen: startAuthGen)
        guard authGeneration == startAuthGen else { return }

        if validated {
            await refreshCockpitSnapshot()
            guard authGeneration == startAuthGen else { return }
            startSSE()
            scheduleDeferredAuxiliaryRefresh()
            consumePendingDeepLinkIfReady()
        } else if activeHostRevokedMessage == nil && activeHostIdentityMismatch == nil {
            // Host is offline: show cached snapshot for this host with retry option.
            _ = hostStore.mutateHost(id: targetHostId) { $0.status = .unreachable }
            syncHostRegistrySnapshot()
            isOffline = true
            isReadOnlyCacheMode = true
            offlineBannerMessage = t("「\(target.displayName)」离线 · 显示缓存，重连中", "\(target.displayName) offline · Showing cache")
            startSSE()
            consumePendingDeepLinkIfReady()
        }
        _ = capturedRevision
    }

    /// Concurrently probes all bound hosts (2s timeout) obeying legacy Core compatibility:
    /// NEVER calls `/api/v1/host/summary` when `capabilities.multiHost != true`.
    /// Non-active host failures or `401`s only update that host's status row without disturbing the active cockpit.
    public func probeAllSavedHosts() async {
        let hostsSnapshot = hostStore.hosts
        guard !hostsSnapshot.isEmpty else { return }
        guard !isProbingHosts else { return }
        isProbingHosts = true
        defer { isProbingHosts = false }

        for host in hostsSnapshot {
            if hostProbesById[host.id] == nil {
                hostProbesById[host.id] = HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: .probing
                )
            }
        }

        let coordinator = HostProbeCoordinator(api: api, keychain: keychain, timeoutSeconds: 2.0)
        let outcomes = await coordinator.probeAll(hosts: hostsSnapshot)

        for (hostId, outcome) in outcomes {
            // Discard stale probe results if the host was deleted or re-paired while the probe was in flight.
            guard let currentHost = hostStore.host(by: hostId),
                  currentHost.credentialRevision == outcome.capturedCredentialRevision else {
                continue
            }

            hostProbesById[hostId] = outcome.state

            if outcome.shouldMarkRevoked {
                // Only revoke that specific host if its credentialRevision still matches;
                // never disturb the active host if this was a background probe of another host.
                if hostId == activeHostId {
                    handleScopedRevocation(
                        hostId: hostId,
                        expectedCredentialRevision: outcome.capturedCredentialRevision,
                        message: outcome.state.errorMessage ?? t("该设备已被吊销，请重新配对。", "Device token revoked.")
                    )
                } else {
                    _ = hostStore.revokeHost(
                        id: hostId,
                        expectedCredentialRevision: outcome.capturedCredentialRevision,
                        keychain: keychain
                    )
                    syncHostRegistrySnapshot()
                }
                continue
            }

            if outcome.state.reachability == .online {
                _ = hostStore.mutateHost(id: hostId) { host in
                    if outcome.state.hasFreshCapabilities {
                        // Overwrite (including nil) so a downgraded Core never keeps stale multiHost=true.
                        host.capabilitiesCache = outcome.state.discoveredCapabilities
                    } else if let caps = outcome.state.discoveredCapabilities {
                        host.capabilitiesCache = caps
                    }
                    if let discoveredId = outcome.state.discoveredHostId, !discoveredId.isEmpty,
                       (host.hostId == nil || host.hostId?.isEmpty == true) {
                        host.hostId = discoveredId
                    }
                    if let summaryName = outcome.state.summary?.hostName, !summaryName.isEmpty {
                        host.hostName = summaryName
                    }
                    if host.status != .revoked {
                        host.status = .active
                    }
                }
                if hostId == activeHostId && outcome.state.hasFreshCapabilities {
                    healthCapabilities = outcome.state.discoveredCapabilities
                }
                syncHostRegistrySnapshot()
            }
        }
    }

    public func renameHostAlias(hostId: UUID, alias: String?) {
        _ = hostStore.renameAlias(id: hostId, alias: alias)
        syncHostRegistrySnapshot()
    }

    /// Best-effort unbinds a target host (`DELETE /api/v1/auth/devices/me`, 2s timeout) before removing it locally.
    /// If the remote host is offline or times out and `forceLocalOnFailure == false`, returns `.remoteUnbindFailed`
    /// so UI can prompt secondary confirmation and remind the user to revoke the device on that Mac.
    public func unbindHost(id targetHostId: UUID, forceLocalOnFailure: Bool = false) async -> HostUnbindOutcome {
        guard let target = hostStore.host(by: targetHostId) else {
            return .removed
        }
        let capturedRevision = target.credentialRevision

        if target.status != .revoked,
           let endpoint = try? EndpointValidator.validateStoredEndpoint(target.endpoint),
           let creds = try? keychain.loadCredentials(account: target.keychainAccount),
           (try? HostTrustAnchor.verifyTokenBinding(host: target, credentials: creds, targetEndpoint: endpoint)) != nil {
            do {
                try await api.unpairCurrentDevice(endpoint: endpoint, token: creds.token, timeoutSeconds: 2.0)
            } catch let apiErr as ArmilAPIError where apiErr.isConfirmedTokenInvalidation {
                // Already revoked on Mac — safe to remove locally without extra warning.
            } catch {
                if !forceLocalOnFailure {
                    return .remoteUnbindFailed(reason: error.localizedDescription)
                }
            }
        }

        let wasActive = (activeHostId == targetHostId)
        let (removed, nextActive) = hostStore.removeHost(
            id: targetHostId,
            expectedCredentialRevision: capturedRevision,
            keychain: keychain
        )
        guard removed != nil else {
            if hostStore.host(by: targetHostId) != nil {
                return .remoteUnbindFailed(
                    reason: t("该主机已重新配对，已取消旧解绑操作。", "Host was re-paired; cancelled stale unbind.")
                )
            }
            return .removed
        }

        clearBucketedCaches(forHostKey: target.bucketKey)
        await sseClient.resetLastEventId(hostKey: target.bucketKey)
        hostProbesById.removeValue(forKey: targetHostId)
        syncHostRegistrySnapshot()

        if wasActive {
            if let nextActive {
                await switchHost(to: nextActive.id, force: true)
            } else {
                // Last host removed -> return cleanly to first-run pairing onboarding
                resetInMemoryActiveHostRuntime(cancelConnections: true)
                credentials = nil
                validatedEndpoint = nil
                whoAmI = nil
                healthCapabilities = nil
                activeHostRevokedMessage = nil
                activeHostIdentityMismatch = nil
                snapshot = CockpitSnapshot()
                draftWorkItemIds = []
                showHostSwitcherSheet = false
                showHostStatusSheet = false
                showSessionsDrawer = false
                showNewTaskSheet = false
                rootRoute = .pairing(revocationBanner: nil)
            }
        }
        return .removed
    }

    public func confirmReplaceMismatchedActiveHost() async {
        guard let mismatch = activeHostIdentityMismatch else { return }
        activeHostIdentityMismatch = nil
        clearBucketedCaches(forHostKey: mismatch.host.bucketKey)
        await sseClient.resetLastEventId(hostKey: mismatch.host.bucketKey)
        _ = hostStore.mutateHost(id: mismatch.host.id) { host in
            host.hostId = mismatch.reportedHostId
        }
        syncHostRegistrySnapshot()
        await switchHost(to: mismatch.host.id, force: true)
    }

    public func stagedAttachments(for workItemId: String) -> [AttachmentUploadResponse] {
        guard let hostKey = activeHostBucketKey else { return [] }
        return pendingAttachmentStore.stagedAttachments(for: workItemId, hostKey: hostKey)
    }

    public func setStagedAttachments(_ items: [AttachmentUploadResponse], for workItemId: String) {
        guard let hostKey = activeHostBucketKey else { return }
        pendingAttachmentStore.setStagedAttachments(items, for: workItemId, hostKey: hostKey)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        let targetAccount = activeHostKeychainAccount
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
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
        var revokedError: ArmilAPIError?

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
                        if let apiErr = err as? ArmilAPIError, apiErr.isConfirmedTokenInvalidation {
                            revokedError = apiErr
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
        if let revokedError {
            handleScopedAuthError(revokedError, hostId: capturedHostId, credentialRevision: capturedRevision)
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

        if let hId = health.response.hostId?.trimmingCharacters(in: .whitespacesAndNewlines), !hId.isEmpty {
            guard backfillActiveHostMetadata(
                hostId: capturedHostId,
                reportedCoreHostId: hId,
                hostName: nil,
                deviceId: nil,
                actor: nil,
                capabilities: health.response.capabilities,
                hasFreshCapabilities: true
            ) else {
                return false
            }
        }
        guard backfillActiveHostMetadata(
            hostId: capturedHostId,
            reportedCoreHostId: identity.hostId,
            hostName: identity.hostName,
            deviceId: identity.deviceId,
            actor: identity.actor,
            capabilities: health.response.capabilities,
            hasFreshCapabilities: true
        ) else {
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
            try? keychain.saveCredentials(updated, account: targetAccount)
        }
        hasValidatedCurrentSession = true
        isReadOnlyCacheMode = false
        return true
    }

    public func startSSE() {
        guard let endpoint = validatedEndpoint, let stored = credentials else { return }
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
            return
        }
        let token = stored.token
        let streamAuthGen = authGeneration
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        let sseHostKey = activeSSEHostKey
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.sseClient.stream(
                endpoint: endpoint,
                token: token,
                path: "/api/v1/events",
                hostKey: sseHostKey,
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
                    self.handleScopedRevocation(
                        hostId: capturedHostId,
                        expectedCredentialRevision: capturedRevision,
                        message: msg
                    )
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
        guard let endpoint = validatedEndpoint, let stored = credentials else { return }
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
            return
        }
        let token = stored.token
        if activeStreamWorkItemId == workItemId, sessionStreamTask != nil { return }
        stopSessionStream()
        activeStreamWorkItemId = workItemId
        sessionStreamRevision[workItemId] = nil
        let streamAuthGen = authGeneration
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        let sseHostKey = activeSSEHostKey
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
                hostKey: sseHostKey,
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
                    self.handleScopedRevocation(
                        hostId: capturedHostId,
                        expectedCredentialRevision: capturedRevision,
                        message: msg
                    )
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
                if savedHosts.count > 1 {
                    await probeAllSavedHosts()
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

        let targetBucketKey = activeHostBucketKey
        let targetSSEHostKey = activeSSEHostKey
        latencyMs = elapsedMs
        lastCockpitRefreshAt = Date()
        lastCommittedCockpitRequestOrder = max(lastCommittedCockpitRequestOrder, requestOrder)
        if let seq = fresh.latestEventSeq {
            lastCommittedCockpitSeq = max(lastCommittedCockpitSeq ?? seq, seq)
            await sseClient.seedLastEventId(String(seq), for: "/api/v1/events", hostKey: targetSSEHostKey)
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
                ?? sessionDetailCache.memorySession(for: incoming.workItemId, hostKey: targetBucketKey)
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
            latestEventSeq: fresh.latestEventSeq ?? snapshot.latestEventSeq,
            actorLabels: fresh.actorLabels.isEmpty ? snapshot.actorLabels : fresh.actorLabels
        )
        snapshot = mergedSnapshot
        snapshotCache.save(mergedSnapshot, hostKey: targetBucketKey)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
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
            handleAPIError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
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
                if error.isConfirmedTokenInvalidation {
                    self.handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
                } else if !silent {
                    self.handleAPIError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        isLoadingSlashCatalog = true
        defer { isLoadingSlashCatalog = false }
        do {
            let catalog = try await api.fetchSlashCatalog(endpoint: endpoint, token: token)
            guard authGeneration == startAuthGen else { return }
            slashCatalog = catalog
            slashCatalogError = nil
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return }
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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

        let targetBucketKey = activeHostBucketKey
        let merged: CockpitSession
        if mergeHistory {
            let existingMem = cachedSessionsById[withProject.workItemId]
            let existingCache = sessionDetailCache.memorySession(for: withProject.workItemId, hostKey: targetBucketKey)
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
            sessionDetailCache.save(normalized, hostKey: targetBucketKey)
            ArmilMarkdownParser.prewarm(turns: normalized.turns)
        }
        snapshot = snapshot.replacingSessions(sessions)
        snapshotCache.save(snapshot, hostKey: targetBucketKey)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    private func replaceSession(_ updated: CockpitSession, persistDetail: Bool = false) {
        commitSessionUpdate(updated, mergeHistory: persistDetail, persistDetail: persistDetail)
    }

    // MARK: - Revocation & Error Handling (SPEC §1.3 & MH-IOS-03)

    /// Strict scoped `401` guard (`MH-IOS-03`):
    /// Only revokes `hostId` when Core returns `401` with `DEVICE_TOKEN_REVOKED` or `INVALID_TOKEN`
    /// AND `credentialRevision` matches the host's current revision.
    public func handleScopedAuthError(
        _ error: ArmilAPIError,
        hostId: UUID?,
        credentialRevision: Int
    ) {
        guard error.isConfirmedTokenInvalidation else {
            // Proxy 401 or non-revocation auth error MUST NEVER clear saved host tokens.
            isOffline = true
            lastConnectionError = error.localizedDescription
            offlineBannerMessage = error.localizedDescription
            return
        }
        handleScopedRevocation(
            hostId: hostId,
            expectedCredentialRevision: credentialRevision,
            message: error.localizedDescription
        )
    }

    public func handleScopedRevocation(
        hostId: UUID?,
        expectedCredentialRevision: Int,
        message: String
    ) {
        let targetHost: SavedHost
        if let hostId {
            guard let found = hostStore.host(by: hostId) else {
                // Late 401 for an already-unbound/deleted host MUST be ignored so it never revokes the next active host!
                return
            }
            targetHost = found
        } else {
            // Legacy single-host fallback ONLY when no SavedHost exists yet.
            guard hostStore.hosts.isEmpty else { return }
            handleRevocation(message: message)
            return
        }

        // Reject stale 401 from a superseded token revision!
        guard targetHost.credentialRevision == expectedCredentialRevision else {
            return
        }

        // Clear ONLY this host's Keychain item and mark ONLY this host `.revoked`.
        _ = hostStore.revokeHost(
            id: targetHost.id,
            expectedCredentialRevision: expectedCredentialRevision,
            keychain: keychain
        )
        syncHostRegistrySnapshot()
        hostProbesById[targetHost.id] = HostLiveProbeState(
            hostLocalId: targetHost.id,
            reachability: .revoked,
            errorMessage: message
        )

        // If a non-active host was revoked, NEVER disturb the active cockpit!
        guard targetHost.id == activeHostId else { return }

        // Active host revoked: stop SSE/in-flight tasks, wipe active host view & its bucketed caches,
        // and display the local recovery view inside `.cockpit` (never dump to first-run onboarding while hosts exist).
        resetInMemoryActiveHostRuntime(cancelConnections: true)
        clearBucketedCaches(forHostKey: targetHost.bucketKey)
        Task { await sseClient.resetLastEventId(hostKey: targetHost.bucketKey) }
        credentials = nil
        whoAmI = nil
        snapshot = CockpitSnapshot()
        draftWorkItemIds = []
        activeHostRevokedMessage = message.isEmpty
            ? t("该设备在「\(targetHost.displayName)」上已被吊销，请重新配对或切换主机。", "This device was revoked on \(targetHost.displayName). Pair again or switch hosts.")
            : message
        showSessionsDrawer = false
        showNewTaskSheet = false
        showHostStatusSheet = false
        rootRoute = .cockpit
    }

    public func handleRevocation(message: String) {
        if let active = activeHost {
            handleScopedRevocation(
                hostId: active.id,
                expectedCredentialRevision: active.credentialRevision,
                message: message
            )
            return
        }
        resetInMemoryActiveHostRuntime(cancelConnections: true)
        try? keychain.clearCredentials(account: KeychainStore.legacyPrimaryAccount)
        snapshot = CockpitSnapshot()
        clearBucketedCaches(forHostKey: nil)
        Task { await sseClient.resetLastEventId() }
        draftWorkItemIds = []
        credentials = nil
        validatedEndpoint = nil
        whoAmI = nil
        healthCapabilities = nil
        activeHostRevokedMessage = nil
        activeHostIdentityMismatch = nil
        showSessionsDrawer = false
        showNewTaskSheet = false
        showHostStatusSheet = false
        rootRoute = .pairing(revocationBanner: message)
    }

    public func handleAPIError(
        _ error: ArmilAPIError,
        hostId: UUID? = nil,
        credentialRevision: Int? = nil
    ) {
        if error.isConfirmedTokenInvalidation {
            handleScopedAuthError(
                error,
                hostId: hostId ?? activeHost?.id,
                credentialRevision: credentialRevision ?? activeHostCredentialRevision
            )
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

    // MARK: - Deep Link Routing (`armil://`, M-IOS-07 & MH-IOS-04)

    public func handleDeepLink(_ url: URL) {
        guard let link = DeepLinkRouter.parse(url) else { return }
        pendingDeepLink = link
        if rootRoute == .coldLaunch, case .offline = coldLaunchState {
            let resolution = DeepLinkHostResolutionPolicy.resolve(
                link: link,
                savedHosts: savedHosts,
                activeHostId: activeHostId
            )
            switch resolution {
            case .switchToHost(let targetHost, _):
                Task { @MainActor in
                    await self.switchHost(to: targetHost.id)
                    self.consumePendingDeepLinkIfReady()
                }
                return
            case .unknownHost:
                pendingDeepLink = nil
                transientStatusNotice = t(
                    "未找到对应 Mac，请先绑定该电脑。",
                    "Matching Mac not found. Please pair that Mac first."
                )
                return
            default:
                break
            }
        }
        consumePendingDeepLinkIfReady()
    }

    public func consumePendingDeepLinkIfReady() {
        guard rootRoute == .cockpit, let link = pendingDeepLink else { return }

        let resolution = DeepLinkHostResolutionPolicy.resolve(
            link: link,
            savedHosts: savedHosts,
            activeHostId: activeHostId
        )

        switch resolution {
        case .unknownHost:
            // Explicit `host` parameter not found locally -> warn user and NEVER silently open current host!
            pendingDeepLink = nil
            transientStatusNotice = t(
                "未找到对应 Mac，请先绑定该电脑。",
                "Matching Mac not found. Please pair that Mac first."
            )

        case .switchToHost(let targetHost, let targetLink):
            // Consume after unified host switch finishes (re-store pending link for post-switch landing).
            pendingDeepLink = targetLink
            Task { @MainActor in
                await self.switchHost(to: targetHost.id)
                self.consumePendingDeepLinkIfReady()
            }

        case .targetHostRevoked(let revokedHost, _):
            pendingDeepLink = nil
            activeHostRevokedMessage = t(
                "「\(revokedHost.displayName)」授权已失效，请重新配对后再打开通知对应会话。",
                "Authorization on \(revokedHost.displayName) was revoked. Pair again to open that session."
            )
            selectedChatWorkItemId = nil
            selectedDiffWorkItemId = nil

        case .useActiveHost(let targetLink):
            pendingDeepLink = nil
            if targetLink.isHostOnly {
                selectedChatWorkItemId = nil
                selectedDiffWorkItemId = nil
                return
            }
            if targetLink.prefersQueueLanding,
               let queueIdx = actionableQueue.firstIndex(where: { $0.workItemId == targetLink.workItemId }) {
                selectedChatWorkItemId = nil
                selectedDiffWorkItemId = nil
                activeQueueIndex = queueIdx
                prefetchSessionIfNeeded(workItemId: targetLink.workItemId)
            } else {
                // Opens chat immediately and fetches `GET /api/v1/cockpit/sessions/<id>` if not in homepage snapshot.
                openChat(workItemId: targetLink.workItemId)
            }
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
                blockedDelegationIds: currentCollab.blockedDelegationIds,
                consecutiveFailures: currentCollab.consecutiveFailures,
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
                blockedDelegationIds: currentCollab.blockedDelegationIds,
                consecutiveFailures: currentCollab.consecutiveFailures,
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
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
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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

    public func uploadAttachment(
        fileName: String,
        data: Data,
        mimeType: String? = nil,
        expectedHostId: UUID? = nil,
        expectedSwitchGeneration: UInt64? = nil,
        expectedAuthGeneration: UInt64? = nil
    ) async -> AttachmentUploadResponse? {
        if let expectedHostId, activeHostId != expectedHostId {
            return nil
        }
        if let expectedSwitchGeneration, hostSwitchGeneration != expectedSwitchGeneration {
            return nil
        }
        if let expectedAuthGeneration, authGeneration != expectedAuthGeneration {
            return nil
        }
        guard let endpoint = validatedEndpoint, let stored = credentials, !isMutatingDisabled else { return nil }
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
            return nil
        }
        let startAuthGen = authGeneration
        let startSwitchGen = hostSwitchGeneration
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        do {
            let uploaded = try await api.uploadAttachment(endpoint: endpoint, token: stored.token, fileName: fileName, data: data)
            guard authGeneration == startAuthGen,
                  hostSwitchGeneration == startSwitchGen,
                  activeHost?.id == capturedHostId else {
                return nil
            }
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
            guard authGeneration == startAuthGen,
                  hostSwitchGeneration == startSwitchGen else {
                return nil
            }
            handleAPIError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
            return nil
        } catch {
            guard authGeneration == startAuthGen,
                  hostSwitchGeneration == startSwitchGen else {
                return nil
            }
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        do {
            let downloaded = try await api.downloadAttachment(endpoint: endpoint, token: token, attachmentId: attachmentId)
            guard authGeneration == startAuthGen else { return nil }
            cacheAttachment(id: attachmentId, attachment: downloaded)
            return downloaded
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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

    // MARK: - Per-Session Drafts & Quick Replies (Host-Bucketed)

    public func draftText(for workItemId: String) -> String {
        draftStore.draft(for: workItemId, hostKey: activeHostBucketKey)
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
        draftStore.saveDraft(text, for: workItemId, hostKey: activeHostBucketKey)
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
        draftStore.clearDraft(for: workItemId, hostKey: activeHostBucketKey)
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
            language: language,
            hostId: activeHost?.hostId ?? whoAmI?.hostId,
            hostDisplayName: activeHostDisplayName,
            includeHostName: supportsMultiHost && (pushRelaySettings?.includeHostName == true)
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
            blockedDelegationIds: incoming.blockedDelegationIds,
            consecutiveFailures: incoming.consecutiveFailures,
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
            blockedDelegationIds: currentCollab.blockedDelegationIds,
            consecutiveFailures: currentCollab.consecutiveFailures,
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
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
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        do {
            let response = try await api.fetchCollaborationRoutes(endpoint: endpoint, token: token, stageId: stageId, projectId: nil)
            guard authGeneration == startAuthGen else { return [] }
            collaborationRoutesByStageId[stageId] = response.routes
            return response.routes
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return [] }
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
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
            if error.isConfirmedTokenInvalidation {
                handleScopedAuthError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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

    private func collaborationDismissKey(for workItemId: String) -> String {
        "\(activeHostBucketKey ?? "default")::\(workItemId)"
    }

    public func dismissedCollaborationFingerprints(for workItemId: String) -> Set<String> {
        dismissedCollaborationFingerprintsByKey[collaborationDismissKey(for: workItemId)] ?? []
    }

    public func dismissCollaborationNoticeLocally(workItemId: String, fingerprint: String) {
        let key = collaborationDismissKey(for: workItemId)
        var set = dismissedCollaborationFingerprintsByKey[key] ?? []
        set.insert(fingerprint)
        dismissedCollaborationFingerprintsByKey[key] = set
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

    /// One-tap dismiss / close-out of abnormal collaboration termination states
    /// (`POST /api/v1/stages/{stageId}/collaboration/dismiss`).
    /// Strictly refuses `stop_unconfirmed` safety redlines, handles `409 Conflict` by refreshing state,
    /// and gracefully falls back on legacy Cores (`404`/`405`) by hinting upgrade and opening the collaboration overview.
    @discardableResult
    public func dismissCollaboration(
        session: CockpitSession,
        kind: CollaborationDismissKind?,
        delegationIds: [String],
        reason: String? = nil,
        resumeParent: Bool? = nil,
        onFallbackOpenOverview: (() -> Void)? = nil
    ) async -> Bool {
        // Safety redline: NEVER call `/dismiss` when `stop_unconfirmed` is active.
        if session.collaboration?.blockedReason == "stop_unconfirmed"
            || session.collaboration?.delegations.contains(where: { $0.status.lowercased() == "stop_unconfirmed" && $0.task?.waived != true }) == true {
            transientStatusNotice = t(
                "存在停止未确认的子任务，请先确认停止后再继续。",
                "A subtask stop is unconfirmed. Confirm stop before dismissing."
            )
            return false
        }
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return false
        }
        guard let endpoint = validatedEndpoint, let stored = credentials else {
            if activeHost == nil {
                rootRoute = .pairing(revocationBanner: nil)
            }
            return false
        }
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
            return false
        }
        guard !busyWorkItemIds.contains(session.workItemId) else { return false }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }

        let startAuthGen = authGeneration
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        let effectiveResumeParent: Bool? = {
            if let explicit = resumeParent {
                if let kind {
                    return explicit && CollaborationDismissRequest.shouldResumeParent(kind: kind, parentStatus: session.status)
                }
                return explicit && session.status != .running
            }
            if let kind {
                return CollaborationDismissRequest.shouldResumeParent(kind: kind, parentStatus: session.status)
            }
            return nil
        }()

        let payload = CollaborationDismissRequest(
            kind: kind,
            delegationIds: delegationIds,
            reason: reason,
            resumeParent: effectiveResumeParent
        )

        do {
            let response = try await api.dismissCollaboration(
                endpoint: endpoint,
                token: stored.token,
                stageId: session.stageId,
                request: payload
            )
            guard authGeneration == startAuthGen else { return false }
            bumpMutationGeneration(for: session.workItemId)
            if let collab = response.collaboration,
               let latest = cachedSessionsById[session.workItemId] {
                let mergedCollab = mergeControlCollaboration(existing: latest.collaboration, incoming: collab)
                replaceSession(latest.updating(collaborationPatch: (true, mergedCollab)))
            }
            _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            return true
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return false }
            switch error {
            case .httpError(let statusCode, _, _) where statusCode == 404 || statusCode == 405:
                transientStatusNotice = t(
                    "当前 Mac Core 版本暂不支持一键结案，请升级 Core 或在协作详情页中处理。",
                    "This Mac Core version does not support one-tap dismiss. Upgrade Core or manage subtasks in the overview."
                )
                onFallbackOpenOverview?()
                return false
            case .conflict(let message, _):
                transientStatusNotice = message.isEmpty
                    ? t("当前存在待审批或安全红线，无法一键结案，已刷新最新状态。", "Cannot dismiss due to safety guard or pending approval. Refreshed state.")
                    : message
                _ = await refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
                return false
            default:
                handleAPIError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
                return false
            }
        } catch {
            guard authGeneration == startAuthGen else { return false }
            isOffline = true
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return false
        }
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
            if let devAgent = request.agents["develop"], let model = request.model, !model.isEmpty {
                self.recordRecentModel(model, for: devAgent)
            }
            self.replaceSession(session)
            self.selectedChatWorkItemId = session.workItemId
            Task {
                _ = await self.refreshSingleSession(workItemId: session.workItemId, silent: true, forceFresh: true)
            }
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
        // Legacy Core compatibility iron rule: NEVER send `includeHostName` when `capabilities.multiHost != true`.
        let safePatch = patch.sanitized(supportsMultiHost: supportsMultiHost)
        await performMutation({ endpoint, token in
            try await self.api.updatePushRelay(endpoint: endpoint, token: token, patch: safePatch)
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
        if let activeId = activeHost?.id {
            _ = await unbindHost(id: activeId, forceLocalOnFailure: true)
            return
        }
        let endpoint = validatedEndpoint
        let token = credentials?.token
        // Immediately bump authGeneration, wipe local state/caches/keychain, and cancel in-flight tasks
        // before sending best-effort server revocation so no concurrent request can write back stale state.
        handleRevocation(message: t("当前设备已解绑。", "Device unpaired."))
        if let endpoint, let token {
            try? await api.unpairCurrentDevice(endpoint: endpoint, token: token, timeoutSeconds: 2.0)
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
        guard let endpoint = validatedEndpoint, let stored = credentials else {
            if activeHost == nil {
                rootRoute = .pairing(revocationBanner: nil)
            }
            return nil
        }
        if let host = activeHost,
           (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: stored, targetEndpoint: endpoint)) == nil {
            return nil
        }
        let token = stored.token
        let startAuthGen = authGeneration
        let capturedHostId = activeHost?.id
        let capturedRevision = activeHostCredentialRevision
        do {
            let value = try await request(endpoint, token)
            guard authGeneration == startAuthGen else { return nil }
            if let onSuccess {
                await onSuccess(value)
            }
            return value
        } catch let error as ArmilAPIError {
            guard authGeneration == startAuthGen else { return nil }
            handleAPIError(error, hostId: capturedHostId, credentialRevision: capturedRevision)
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
