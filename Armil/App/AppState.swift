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
    public var signingExpiry: SigningExpiryStatus
    public var busyWorkItemIds: Set<String> = []

    // In-memory attachment cache (avoids refetching thumbnails while scrolling)
    private var attachmentCache: [String: DownloadedAttachment] = [:]
    private var attachmentCacheOrder: [String] = []
    private let maxCachedAttachments = 48

    // In-flight single-session request deduplication & recency throttle
    private var inFlightSessionTasks: [String: Task<Bool, Never>] = [:]
    private var lastFullFetchAt: [String: Date] = [:]

    // Internal Tasks & Path Monitor
    private let networkMonitor = LiveNetworkPathMonitor()
    private var pathReconnectDebounceTask: Task<Void, Never>?
    private var isHandshaking: Bool = false
    private var sseTask: Task<Void, Never>?
    private var sessionStreamTask: Task<Void, Never>?
    private var activeStreamWorkItemId: String?
    private var sessionResyncDebounceTask: Task<Void, Never>?
    private var resyncDebounceTask: Task<Void, Never>?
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
        api.resetConnections(cancelInFlight: true)
        await sseClient.resetConnections(cancelInFlight: true)

        switch rootRoute {
        case .coldLaunch:
            if case .offline = coldLaunchState {
                await performColdLaunchHandshake(resetConnections: false)
            }
        case .cockpit:
            await refreshCockpitSnapshot()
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
        api.resetConnections(cancelInFlight: true)
        await sseClient.resetConnections(cancelInFlight: true)
        await refreshCockpitSnapshot()
        startSSE()
        if let openChatId = selectedChatWorkItemId {
            await refreshSingleSession(workItemId: openChatId)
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
        isRunningDiagnostics = true
        defer { isRunningDiagnostics = false }

        let report = await ConnectionDiagnosticsRunner.run(
            api: api,
            endpoint: endpoint,
            token: stored.token,
            networkPath: networkPath
        )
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
        isOffline || isReadOnlyCacheMode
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
            guard let self, let diskSession else { return }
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
                snapshot = CockpitSnapshot(projects: snapshot.projects, agents: snapshot.agents, sessions: sessions)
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

    // MARK: - Cold Launch & Two-Step Handshake (M-IOS-01)

    public func performColdLaunchHandshake(resetConnections: Bool = false) async {
        guard !isHandshaking else { return }
        isHandshaking = true
        defer { isHandshaking = false }

        if resetConnections {
            api.resetConnections(cancelInFlight: true)
            await sseClient.resetConnections(cancelInFlight: true)
        }

        coldLaunchState = .handshaking
        let cached = snapshotCache.load()
        let machine = ColdLaunchHandshakeMachine(api: api, keychain: keychain)
        let outcome = await machine.run(cachedSnapshot: cached)

        switch outcome {
        case .unpaired:
            stopSSE()
            credentials = nil
            validatedEndpoint = nil
            whoAmI = nil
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
            lastConnectionError = reason
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            if let cachedSnapshot {
                snapshot = cachedSnapshot
            }
            coldLaunchState = .offline(reason: reason, hasCachedSnapshot: cachedSnapshot != nil)

        case .authenticated(let stored, let identity, let freshSnapshot, let latency):
            credentials = stored
            validatedEndpoint = try? EndpointValidator.validate(stored.endpointOrigin)
            whoAmI = identity
            latencyMs = latency
            let usedCachedFallback = (cached != nil && freshSnapshot == cached)
            snapshot = freshSnapshot
            snapshotCache.save(freshSnapshot)
            isOffline = false
            isReadOnlyCacheMode = false
            offlineBannerMessage = nil
            lastConnectionError = nil
            diagnosticReport = nil
            conflictBannerMessage = nil

            let pendingCount = SessionPolicy.actionableQueue(from: freshSnapshot.sessions).count
            coldLaunchState = .readyBeat(latencyMs: latency, pendingCount: pendingCount)
            syncLocalAlertsAndBadge()

            // Brief launch confirmation beat (`TLS P2P · <ms> · <N> pending`) before entering Queue
            try? await Task.sleep(nanoseconds: 550_000_000)
            rootRoute = .cockpit
            startSSE()
            if usedCachedFallback {
                Task { await self.refreshCockpitSnapshot() }
            }
            Task { await refreshAuxiliaryMetadata() }
            if let topWorkItemId = SessionPolicy.actionableQueue(from: freshSnapshot.sessions).first?.workItemId {
                prefetchSessionIfNeeded(workItemId: topWorkItemId)
            }
            consumePendingDeepLinkIfReady()
        }
    }

    public func enterOfflineCachedQueue() {
        guard let cached = snapshotCache.load() else { return }
        snapshot = cached
        isOffline = true
        isReadOnlyCacheMode = true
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

        let pairResponse = try await api.pairDevice(endpoint: endpoint, request: pairRequest)

        let stored = StoredCredentials(
            endpointOrigin: endpoint.origin,
            token: pairResponse.token,
            deviceId: pairResponse.deviceId,
            deviceName: pairResponse.deviceName,
            hostName: nil
        )
        try keychain.saveCredentials(stored)

        // Immediately verify authenticated cockpit snapshot load (limit=2 for fast mobile pairing)
        let freshSnapshot: CockpitSnapshot
        do {
            freshSnapshot = try await api.fetchCockpit(endpoint: endpoint, token: stored.token, limit: 2)
        } catch {
            try? keychain.clearCredentials()
            throw error
        }
        let identity = try? await api.whoAmI(endpoint: endpoint, token: stored.token)

        let finalCreds = StoredCredentials(
            endpointOrigin: endpoint.origin,
            token: stored.token,
            deviceId: stored.deviceId,
            deviceName: stored.deviceName,
            hostName: identity?.hostName
        )
        try? keychain.saveCredentials(finalCreds)

        credentials = finalCreds
        validatedEndpoint = endpoint
        whoAmI = identity
        snapshot = freshSnapshot
        snapshotCache.save(freshSnapshot)
        isOffline = false
        isReadOnlyCacheMode = false
        offlineBannerMessage = nil
        lastConnectionError = nil
        diagnosticReport = nil
        conflictBannerMessage = nil
        activeQueueIndex = 0
        rootRoute = .cockpit
        syncLocalAlertsAndBadge()

        startSSE()
        Task { await refreshAuxiliaryMetadata() }
        consumePendingDeepLinkIfReady()
    }

    // MARK: - SSE & Foreground Resilience (M-IOS-02 & M-IOS-06)

    public func startSSE() {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.sseClient.stream(endpoint: endpoint, token: token, path: "/api/v1/events")
            for await message in stream {
                if Task.isCancelled { break }
                switch message {
                case .connected:
                    self.isOffline = false
                    self.isReadOnlyCacheMode = false
                    self.offlineBannerMessage = nil
                    self.lastConnectionError = nil
                    await self.refreshCockpitSnapshot()
                case .event(let sse):
                    self.applyIncrementalSSEPatchIfApplicable(sse)
                    self.scheduleSnapshotResync()
                case .revoked(let msg):
                    self.handleRevocation(message: msg)
                case .disconnected(let reason):
                    self.isOffline = true
                    self.lastConnectionError = reason
                    self.offlineBannerMessage = self.t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
                }
            }
        }
    }

    public func stopSSE() {
        sseTask?.cancel()
        sseTask = nil
        stopSessionStream()
    }

    /// Subscribes to single-session SSE stream (`GET /api/v1/cockpit/sessions/:workItemId/stream`)
    /// while the user is actively viewing a session in Live Chat (`docs/PROTOCOL.md` §3).
    public func startSessionStream(workItemId: String) {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        if activeStreamWorkItemId == workItemId, sessionStreamTask != nil { return }
        stopSessionStream()
        activeStreamWorkItemId = workItemId
        let encodedId = workItemId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? workItemId
        let path = "/api/v1/cockpit/sessions/\(encodedId)/stream"

        sessionStreamTask = Task { [weak self] in
            guard let self else { return }
            var hasConnectedOnce = false
            let stream = await self.sseClient.stream(endpoint: endpoint, token: token, path: path)
            for await message in stream {
                if Task.isCancelled { break }
                switch message {
                case .connected:
                    let recentlyFetched = self.lastFullFetchAt[workItemId]
                        .map { Date().timeIntervalSince($0) < 2.0 } ?? false
                    if hasConnectedOnce || (!recentlyFetched && self.inFlightSessionTasks[workItemId] == nil) {
                        await self.refreshSingleSession(workItemId: workItemId, silent: true)
                    }
                    hasConnectedOnce = true
                case .event(let sse):
                    self.applyIncrementalSSEPatchIfApplicable(sse)
                    self.scheduleSingleSessionResync(workItemId: workItemId)
                case .revoked(let msg):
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
        activeStreamWorkItemId = nil
    }

    private func scheduleSingleSessionResync(workItemId: String) {
        sessionResyncDebounceTask?.cancel()
        sessionResyncDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshSingleSession(workItemId: workItemId)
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
            Task {
                await notificationManager.refreshAuthorizationStatus()
                if isOffline {
                    api.resetConnections(cancelInFlight: true)
                    await sseClient.resetConnections(cancelInFlight: true)
                }
                await refreshCockpitSnapshot()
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
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshCockpitSnapshot()
        }
    }

    public func refreshCockpitSnapshot() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        if isRefreshingCockpit {
            needsAnotherCockpitRefresh = true
            return
        }
        isRefreshingCockpit = true
        defer {
            isRefreshingCockpit = false
            if needsAnotherCockpitRefresh {
                needsAnotherCockpitRefresh = false
                Task { await self.refreshCockpitSnapshot() }
            }
        }

        do {
            let start = Date()
            let fresh = try await api.fetchCockpit(endpoint: endpoint, token: token, limit: 2)
            latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
            let previousById = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.workItemId, $0) })
            let mergedSessions = fresh.sessions.map { incoming in
                let richer = previousById[incoming.workItemId]
                    ?? sessionDetailCache.memorySession(for: incoming.workItemId)
                return SessionTurnMerger.mergeSummary(incoming, preservingRicher: richer)
            }
            let mergedSnapshot = CockpitSnapshot(
                projects: fresh.projects,
                agents: fresh.agents,
                sessions: mergedSessions
            )
            snapshot = mergedSnapshot
            snapshotCache.save(mergedSnapshot)
            isOffline = false
            isReadOnlyCacheMode = false
            offlineBannerMessage = nil
            lastConnectionError = nil
            conflictBannerMessage = nil
            clampQueueIndex()
            syncLocalAlertsAndBadge()
        } catch let error as ArmilAPIError {
            handleAPIError(error)
        } catch {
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

    public func refreshSingleSession(workItemId: String, silent: Bool = false) async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }

        // Deduplicate concurrent fetches for the exact same session so onAppear + SSE never double-hit Mac Core
        if let existingTask = inFlightSessionTasks[workItemId] {
            let succeeded = await existingTask.value
            if succeeded || silent {
                return
            }
            // A silent background prefetch failed while the user actively opened this session — retry visibly.
        }

        loadingSessionIds.insert(workItemId)
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer {
                self.loadingSessionIds.remove(workItemId)
                self.inFlightSessionTasks.removeValue(forKey: workItemId)
            }
            do {
                let updated = try await self.api.fetchSession(endpoint: endpoint, token: token, workItemId: workItemId)
                self.replaceSession(updated, persistDetail: true)
                self.hydratedSessionIds.insert(workItemId)
                self.lastFullFetchAt[workItemId] = Date()
                return true
            } catch let error as ArmilAPIError {
                if error.isRevokedOrUnauthorized {
                    self.handleRevocation(message: error.localizedDescription)
                } else if !silent {
                    self.handleAPIError(error)
                }
                return false
            } catch {
                if !silent {
                    self.isOffline = true
                    self.lastConnectionError = error.localizedDescription
                    self.offlineBannerMessage = self.t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
                }
                return false
            }
        }
        inFlightSessionTasks[workItemId] = task
        _ = await task.value
    }

    public func slashCommands(for session: CockpitSession) -> (commands: [SlashCommandDescriptor], isFallback: Bool) {
        let resolved = slashCatalog.commands(forAgentId: session.agentId)
        if !resolved.isEmpty {
            return (resolved, false)
        }
        return (SlashCatalogResponse.fallbackCommands(forAgentId: session.agentId), true)
    }

    public func refreshSlashCatalog() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        guard !isLoadingSlashCatalog else { return }
        isLoadingSlashCatalog = true
        defer { isLoadingSlashCatalog = false }
        do {
            slashCatalog = try await api.fetchSlashCatalog(endpoint: endpoint, token: token)
            slashCatalogError = nil
        } catch let error as ArmilAPIError {
            if error.isRevokedOrUnauthorized {
                handleRevocation(message: error.localizedDescription)
            } else {
                slashCatalogError = error.localizedDescription
            }
        } catch {
            slashCatalogError = error.localizedDescription
        }
    }

    public func refreshAuxiliaryMetadata() async {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return }
        async let slashTask: Void = refreshSlashCatalog()
        async let keepAwakeTask = try? api.fetchKeepAwake(endpoint: endpoint, token: token)
        async let pushTask = try? api.fetchPushRelay(endpoint: endpoint, token: token)
        _ = await slashTask
        if let keepAwake = await keepAwakeTask {
            keepAwakeStatus = keepAwake
        }
        if let push = await pushTask {
            pushRelaySettings = push
        }
    }

    private func applyIncrementalSSEPatchIfApplicable(_ sse: SSEEvent) {
        guard sse.event == "session.patch", let data = sse.data.data(using: .utf8) else {
            return
        }
        guard let patch = try? JSONDecoder().decode(SessionPatchEventPayload.self, from: data) else {
            return
        }
        guard patch.hasCollaborationPatch || patch.hasPendingSwitchPatch else { return }

        var sessions = snapshot.sessions
        guard let idx = sessions.firstIndex(where: { s in
            if let wi = patch.workItemId, !wi.isEmpty, s.workItemId == wi { return true }
            if let st = patch.stageId, !st.isEmpty, s.stageId == st { return true }
            return false
        }) else {
            return
        }

        sessions[idx] = sessions[idx].updating(
            collaborationPatch: (patch.hasCollaborationPatch, patch.collaboration),
            pendingSwitchPatch: (patch.hasPendingSwitchPatch, patch.pendingSwitch)
        )
        snapshot = CockpitSnapshot(projects: snapshot.projects, agents: snapshot.agents, sessions: sessions)
    }

    private func replaceSession(_ updated: CockpitSession, persistDetail: Bool = false) {
        let projectName = snapshot.projects.first(where: { $0.id == updated.projectId })?.name ?? updated.projectName
        let normalized = projectName == updated.projectName ? updated : updated.updating(projectName: projectName)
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
        snapshot = CockpitSnapshot(projects: snapshot.projects, agents: snapshot.agents, sessions: sessions)
        snapshotCache.save(snapshot)
        clampQueueIndex()
        syncLocalAlertsAndBadge()
    }

    // MARK: - Revocation & Error Handling (SPEC §1.3)

    public func handleRevocation(message: String) {
        stopSSE()
        try? keychain.clearCredentials()
        snapshotCache.clear()
        sessionDetailCache.clearAll()
        for task in inFlightSessionTasks.values { task.cancel() }
        inFlightSessionTasks.removeAll()
        lastFullFetchAt.removeAll()
        loadingSessionIds.removeAll()
        hydratedSessionIds.removeAll()
        draftStore.clearAll()
        draftWorkItemIds = []
        attachmentCache.removeAll()
        attachmentCacheOrder.removeAll()
        notificationManager.resetTracking()
        credentials = nil
        validatedEndpoint = nil
        whoAmI = nil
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

    public func approveTool(session: CockpitSession, requestId: String) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func denyTool(session: CockpitSession, requestId: String, reason: String?) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func approveDelegationTool(session: CockpitSession, approval: DelegationPendingApproval) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
            let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func denyDelegationTool(session: CockpitSession, approval: DelegationPendingApproval, reason: String?) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
            let targetStageId = approval.childStageId.isEmpty ? session.stageId : approval.childStageId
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func submitQuestionAnswers(session: CockpitSession, requestId: String, answers: [String: String]) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func skipQuestion(session: CockpitSession, requestId: String) async {
        guard !busyWorkItemIds.contains(session.workItemId) else { return }
        busyWorkItemIds.insert(session.workItemId)
        defer { busyWorkItemIds.remove(session.workItemId) }
        await performMutation { endpoint, token in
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
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func sendChatMessage(session: CockpitSession, body: String, attachments: [String] = []) async -> Bool {
        var succeeded = false
        await performMutation { endpoint, token in
            try await self.api.sendInput(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                body: body,
                attachments: attachments
            )
            succeeded = true
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
        return succeeded
    }

    public func invokeSlashCommand(session: CockpitSession, name: String, args: String?) async -> Bool {
        var succeeded = false
        await performMutation { endpoint, token in
            try await self.api.invokeSlashCommand(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                name: name,
                args: args
            )
            succeeded = true
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
        return succeeded
    }

    public func uploadAttachment(fileName: String, data: Data, mimeType: String? = nil) async -> AttachmentUploadResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token, !isMutatingDisabled else { return nil }
        do {
            let uploaded = try await api.uploadAttachment(endpoint: endpoint, token: token, fileName: fileName, data: data)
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
            handleAPIError(error)
            return nil
        } catch {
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
        do {
            let downloaded = try await api.downloadAttachment(endpoint: endpoint, token: token, attachmentId: attachmentId)
            cacheAttachment(id: attachmentId, attachment: downloaded)
            return downloaded
        } catch let error as ArmilAPIError {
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

    public func saveDraft(_ text: String, for workItemId: String) {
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

    public func clearDraft(for workItemId: String) {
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
        await performMutation { endpoint, token in
            try await self.api.interruptStage(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
            await self.refreshCockpitSnapshot()
        }
    }

    public func loadEarlierTurns(session: CockpitSession, beforeRound: Int? = nil) async -> SessionHistoryResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return nil }
        let cursor = beforeRound ?? (session.turns.map(\.round).min() ?? 1)
        do {
            return try await api.fetchSessionHistory(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                beforeRound: cursor
            )
        } catch let error as ArmilAPIError {
            handleAPIError(error)
            return nil
        } catch {
            transientStatusNotice = error.localizedDescription
            return nil
        }
    }

    public func switchModel(session: CockpitSession, targetModel: ModelDescriptor) async {
        let adaptedEffort = SessionPolicy.adaptEffortForModel(
            currentEffort: session.effort,
            targetModel: targetModel
        )
        await performMutation { endpoint, token in
            try await self.api.switchModel(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                model: targetModel.id,
                effort: adaptedEffort
            )
            self.recordRecentModel(targetModel.id, for: session.agentId)
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func switchEffort(session: CockpitSession, effort: String) async {
        await performMutation { endpoint, token in
            try await self.api.switchEffort(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                effort: effort
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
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
            await refreshSingleSession(workItemId: session.workItemId)
            return .accepted(pending: response.pending)
        } catch let error as ArmilAPIError {
            if case .activeDelegationsConflict(let message, let delegations) = error {
                return .requiresStopActiveDelegations(message: message, delegations: delegations)
            }
            handleAPIError(error)
            return .failed
        } catch {
            isOffline = true
            lastConnectionError = error.localizedDescription
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
            return .failed
        }
    }

    public func cancelAgentHandoff(session: CockpitSession) async {
        await performMutation { endpoint, token in
            _ = try await self.api.cancelAgentSwitch(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                requestId: session.queuedHandoff?.requestId
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func setPermissionMode(session: CockpitSession, mode: PermissionMode) async {
        await performMutation { endpoint, token in
            try await self.api.setPermissionMode(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                mode: mode
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func switchAccount(session: CockpitSession, account: String) async {
        await performMutation { endpoint, token in
            try await self.api.switchAccount(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                account: account
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func startGoal(session: CockpitSession, objective: String, tokenBudget: Int?) async {
        let trimmed = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await performMutation { endpoint, token in
            try await self.api.startGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                objective: trimmed,
                tokenBudget: tokenBudget
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func pauseGoal(session: CockpitSession) async {
        await performMutation { endpoint, token in
            try await self.api.pauseGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func resumeGoal(session: CockpitSession) async {
        await performMutation { endpoint, token in
            try await self.api.resumeGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func clearGoal(session: CockpitSession, confirmInterrupt: Bool) async {
        await performMutation { endpoint, token in
            try await self.api.clearGoal(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts,
                confirmInterrupt: confirmInterrupt
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func setCollaboration(
        session: CockpitSession,
        enabled: Bool? = nil,
        strategy: CollaborationStrategy? = nil
    ) async {
        await performMutation { endpoint, token in
            let response = try await self.api.setCollaboration(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                enabled: enabled,
                strategy: strategy
            )
            let patched = session.updating(collaborationPatch: (true, response.collaboration))
            self.replaceSession(patched)
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func setCollaborationPaused(session: CockpitSession, paused: Bool) async {
        await performMutation { endpoint, token in
            if let response = try await self.api.setCollaborationPaused(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                paused: paused
            ), response.collaboration != nil {
                let patched = session.updating(collaborationPatch: (true, response.collaboration))
                self.replaceSession(patched)
            }
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func extendCollaborationLimit(session: CockpitSession) async {
        await performMutation { endpoint, token in
            if let response = try await self.api.extendCollaborationLimit(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId
            ), response.collaboration != nil {
                let patched = session.updating(collaborationPatch: (true, response.collaboration))
                self.replaceSession(patched)
            }
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func dispatchDelegation(session: CockpitSession, strategy: CollaborationStrategy?) async {
        await performMutation { endpoint, token in
            try await self.api.dispatchDelegation(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                strategy: strategy
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func cancelDelegation(session: CockpitSession, delegationId: String) async {
        await performMutation { endpoint, token in
            try await self.api.cancelDelegation(
                endpoint: endpoint,
                token: token,
                delegationId: delegationId
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
    }

    public func fetchDiffs(session: CockpitSession) async -> StageDiffsResponse? {
        guard let endpoint = validatedEndpoint, let token = credentials?.token else { return nil }
        do {
            return try await api.fetchDiffs(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
        } catch let error as ArmilAPIError {
            handleAPIError(error)
            return nil
        } catch {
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
        await performMutation { endpoint, token in
            try await self.api.acceptStage(
                endpoint: endpoint,
                token: token,
                stageId: session.stageId,
                attempt: session.attempts
            )
            succeeded = true
            self.conflictBannerMessage = nil
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
        return succeeded
    }

    public func applyWorktree(_ session: CockpitSession) async -> WorktreeApplyReceipt? {
        guard SessionPolicy.worktreeApplyGate(session: session) == .allowed else { return nil }
        var receipt: WorktreeApplyReceipt?
        await performMutation { endpoint, token in
            receipt = try await self.api.applyWorktree(
                endpoint: endpoint,
                token: token,
                workItemId: session.workItemId
            )
            await self.refreshSingleSession(workItemId: session.workItemId)
        }
        return receipt
    }

    public func createNewTask(_ request: CreateWorkItemRequest) async -> CockpitSession? {
        var created: CockpitSession?
        await performMutation { endpoint, token in
            let session = try await self.api.createWorkItem(endpoint: endpoint, token: token, request: request)
            created = session
            if let devAgent = request.agents["develop"], !request.model.isEmpty {
                self.recordRecentModel(request.model, for: devAgent)
            }
            self.replaceSession(session)
            self.selectedChatWorkItemId = session.workItemId
        }
        return created
    }

    public func toggleKeepAwake(enabled: Bool) async {
        await performMutation { endpoint, token in
            self.keepAwakeStatus = try await self.api.setKeepAwake(endpoint: endpoint, token: token, enabled: enabled)
        }
    }

    public func updatePushRelay(_ patch: PushRelayPatchRequest) async {
        await performMutation { endpoint, token in
            self.pushRelaySettings = try await self.api.updatePushRelay(endpoint: endpoint, token: token, patch: patch)
        }
    }

    public func sendTestPushNotification() async {
        await performMutation { endpoint, token in
            try await self.api.sendTestPush(endpoint: endpoint, token: token)
            self.transientStatusNotice = self.t("测试推送已发送。", "Test push sent.")
        }
    }

    public func unpairThisDevice() async {
        if let endpoint = validatedEndpoint, let token = credentials?.token {
            try? await api.unpairCurrentDevice(endpoint: endpoint, token: token)
        }
        handleRevocation(message: t("当前设备已解绑。", "Device unpaired."))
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

    private func performMutation(_ work: (ValidatedEndpoint, String) async throws -> Void) async {
        guard !isMutatingDisabled else {
            offlineBannerMessage = t("当前离线，重连后可继续操作。", "Offline — reconnect to send changes.")
            return
        }
        guard let endpoint = validatedEndpoint, let token = credentials?.token else {
            rootRoute = .pairing(revocationBanner: nil)
            return
        }
        do {
            try await work(endpoint, token)
        } catch let error as ArmilAPIError {
            handleAPIError(error)
        } catch {
            isOffline = true
            offlineBannerMessage = t("Mac 离线 · 重连中", "Mac offline · Reconnecting")
        }
    }
}
#endif
