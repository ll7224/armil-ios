import Foundation

// MARK: - SavedHost Non-Secret Metadata Model (`MH-IOS-01`)

public enum SavedHostStatus: String, Codable, Equatable, Sendable {
    case active
    case revoked
    case unreachable
}

/// Non-secret metadata for a paired Mac Core host stored in `UserDefaults`.
/// Bearer tokens (`aos_dev_*`) are NEVER stored here — they live strictly in Keychain
/// under `keychainAccount` and are bound exclusively to `endpoint`.
public struct SavedHost: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var hostId: String?
    public var endpoint: String
    public var hostName: String
    public var alias: String?
    public var deviceId: String?
    public var actor: String?
    public let keychainAccount: String
    public var credentialRevision: Int
    public var status: SavedHostStatus
    public var capabilitiesCache: HealthCapabilities?
    public var lastConnectedAt: Date?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        hostId: String? = nil,
        endpoint: String,
        hostName: String,
        alias: String? = nil,
        deviceId: String? = nil,
        actor: String? = nil,
        keychainAccount: String? = nil,
        credentialRevision: Int = 1,
        status: SavedHostStatus = .active,
        capabilitiesCache: HealthCapabilities? = nil,
        lastConnectedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.hostId = hostId
        self.endpoint = endpoint
        self.hostName = hostName
        self.alias = alias
        self.deviceId = deviceId
        self.actor = actor
        self.keychainAccount = keychainAccount ?? "host-\(id.uuidString.lowercased())"
        self.credentialRevision = max(1, credentialRevision)
        self.status = status
        self.capabilitiesCache = capabilitiesCache
        self.lastConnectedAt = lastConnectedAt
        self.createdAt = createdAt
    }

    /// Preferred user-facing title (`alias ?? hostName`), falling back to compact endpoint host.
    public var displayName: String {
        if let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedAlias.isEmpty {
            return trimmedAlias
        }
        let trimmedHost = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHost.isEmpty {
            return trimmedHost
        }
        return compactEndpointDisplay
    }

    public var compactEndpointDisplay: String {
        if let validated = try? EndpointValidator.validateStoredEndpoint(endpoint) {
            return validated.compactDisplayHost
        }
        return endpoint
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    /// Strictly `true` only when `/api/v1/health` advertised `capabilities.multiHost == true`.
    public var supportsMultiHost: Bool {
        capabilitiesCache?.multiHost == true
    }

    public var bucketKey: String {
        id.uuidString.lowercased()
    }
}

// MARK: - Trust Anchor & Endpoint-Token Binding Redlines (`MH-IOS-01`)

public enum HostTrustAnchorError: Error, Equatable, LocalizedError, Sendable {
    case endpointMismatch(boundEndpoint: String, attemptedEndpoint: String)
    case hostIdMismatch(endpoint: String, expectedHostId: String, reportedHostId: String)

    public var errorDescription: String? {
        switch self {
        case .endpointMismatch(let bound, let attempted):
            return "Refused to send saved token bound to \(bound) toward \(attempted)."
        case .hostIdMismatch(let endpoint, let expected, let reported):
            return "Host at \(endpoint) reported hostId \(reported) instead of pinned \(expected)."
        }
    }
}

public enum HostIdentityVerification: Equatable, Sendable {
    case matched
    case needsBackfill(hostId: String)
    case mismatch(expectedHostId: String, actualHostId: String)
}

public enum HostTrustAnchor {
    /// Enforces that a saved bearer token is ONLY ever sent to the exact normalized `endpoint`
    /// bound to its `SavedHost` record. Never permits redirecting a token to another URL even
    /// if the other URL claims the same public `hostId`.
    public static func verifyTokenBinding(
        host: SavedHost,
        credentials: StoredCredentials,
        targetEndpoint: ValidatedEndpoint
    ) throws {
        let normalizedHost = (try? EndpointValidator.validateStoredEndpoint(host.endpoint).origin) ?? host.endpoint
        let normalizedCred = (try? EndpointValidator.validateStoredEndpoint(credentials.endpointOrigin).origin) ?? credentials.endpointOrigin
        guard normalizedHost == targetEndpoint.origin else {
            throw HostTrustAnchorError.endpointMismatch(boundEndpoint: normalizedHost, attemptedEndpoint: targetEndpoint.origin)
        }
        guard normalizedCred == targetEndpoint.origin else {
            throw HostTrustAnchorError.endpointMismatch(boundEndpoint: normalizedCred, attemptedEndpoint: targetEndpoint.origin)
        }
    }

    /// Checks whether a reported `hostId` conflicts with an already-pinned `SavedHost.hostId` on the same endpoint.
    public static func verifyPinnedHostId(
        host: SavedHost,
        reportedHostId: String?
    ) -> HostIdentityVerification {
        let cleaned = reportedHostId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleaned.isEmpty else {
            return .matched
        }
        guard let existing = host.hostId?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty else {
            return .needsBackfill(hostId: cleaned)
        }
        if existing == cleaned {
            return .matched
        }
        return .mismatch(expectedHostId: existing, actualHostId: cleaned)
    }
}

// MARK: - Pairing Reconciliation Policy (`MH-IOS-01`)

public enum HostPairingDecision: Equatable, Sendable {
    case createNew
    case updateExisting(hostId: UUID)
    /// Newly paired `hostId` matches an existing `SavedHost` at a DIFFERENT endpoint.
    /// UI must explicitly ask user: "Update original host endpoint (best-effort unbind old)" or "Keep as new host".
    case confirmSameHostIdDifferentEndpoint(existingHost: SavedHost, newEndpoint: String)
    /// Same endpoint now reports a DIFFERENT `hostId` than the pinned host record.
    /// Must refuse reusing old caches and require explicit user confirmation.
    case confirmEndpointHostIdMismatch(existingHost: SavedHost, incomingHostId: String, incomingHostName: String)
}

public enum HostPairingReconciliationPolicy {
    public static func evaluate(
        existingHosts: [SavedHost],
        normalizedEndpoint: String,
        incomingHostId: String?,
        incomingHostName: String,
        rePairTargetHostId: UUID? = nil
    ) -> HostPairingDecision {
        let cleanedIncomingHostId = incomingHostId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyHostId = (cleanedIncomingHostId?.isEmpty == false) ? cleanedIncomingHostId : nil

        // 1. Check exact endpoint match first (same endpoint returning a DIFFERENT hostId must NEVER reuse old cache)
        if let sameEndpointHost = existingHosts.first(where: { $0.endpoint == normalizedEndpoint }) {
            if let existingHostId = sameEndpointHost.hostId, !existingHostId.isEmpty,
               let nonEmptyHostId,
               existingHostId != nonEmptyHostId {
                return .confirmEndpointHostIdMismatch(
                    existingHost: sameEndpointHost,
                    incomingHostId: nonEmptyHostId,
                    incomingHostName: incomingHostName
                )
            }
            return .updateExisting(hostId: sameEndpointHost.id)
        }

        // 2. Different endpoint, but same Core `hostId` -> ALWAYS require explicit user confirmation
        // (even if initiated via re-pair of a host whose address changed!).
        if let nonEmptyHostId,
           let sameCoreHost = existingHosts.first(where: { $0.hostId == nonEmptyHostId && $0.endpoint != normalizedEndpoint }) {
            return .confirmSameHostIdDifferentEndpoint(
                existingHost: sameCoreHost,
                newEndpoint: normalizedEndpoint
            )
        }

        // 3. If user explicitly initiated re-pair on a specific host whose `hostId` was previously unknown or changed
        if let targetId = rePairTargetHostId,
           let targetHost = existingHosts.first(where: { $0.id == targetId }) {
            if let existingHostId = targetHost.hostId, !existingHostId.isEmpty,
               let nonEmptyHostId,
               existingHostId != nonEmptyHostId {
                return .confirmEndpointHostIdMismatch(
                    existingHost: targetHost,
                    incomingHostId: nonEmptyHostId,
                    incomingHostName: incomingHostName
                )
            }
            return .updateExisting(hostId: targetHost.id)
        }

        return .createNew
    }
}

// MARK: - Scoped 401 Revocation Guard & Async Generation Token (`MH-IOS-03`)

public struct HostAsyncToken: Equatable, Sendable {
    public let hostId: UUID
    public let switchGeneration: UInt64
    public let credentialRevision: Int

    public init(hostId: UUID, switchGeneration: UInt64, credentialRevision: Int) {
        self.hostId = hostId
        self.switchGeneration = switchGeneration
        self.credentialRevision = credentialRevision
    }

    public func matches(
        activeHostId: UUID?,
        currentSwitchGeneration: UInt64,
        currentCredentialRevision: Int?
    ) -> Bool {
        activeHostId == hostId
            && currentSwitchGeneration == switchGeneration
            && currentCredentialRevision == credentialRevision
    }
}

public enum HostRevocationAction: Equatable, Sendable {
    case revokeHost(hostId: UUID, message: String)
    case ignoreStaleRevision
    case doNotRevoke
}

public enum HostRevocationPolicy {
    /// Strict `MH-IOS-03` scoped `401` guard:
    /// ONLY clears a host's Keychain token and marks `.revoked` when:
    /// 1. Core returned HTTP `401` with machine code `DEVICE_TOKEN_REVOKED` or `INVALID_TOKEN`.
    /// 2. The failing request's `credentialRevision` matches the host's current `credentialRevision`.
    /// Network errors, reverse-proxy `401`s without those codes, pairing errors, or stale revisions NEVER delete tokens.
    public static func evaluate(
        error: ArmilAPIError,
        targetHostId: UUID,
        capturedCredentialRevision: Int,
        currentHost: SavedHost?
    ) -> HostRevocationAction {
        guard error.isConfirmedTokenInvalidation else {
            return .doNotRevoke
        }
        guard let currentHost, currentHost.id == targetHostId else {
            return .ignoreStaleRevision
        }
        guard currentHost.credentialRevision == capturedCredentialRevision else {
            return .ignoreStaleRevision
        }
        return .revokeHost(hostId: targetHostId, message: error.localizedDescription)
    }
}

// MARK: - Host Registry Store & Lossless Single-Host Migration (`MH-IOS-01`)

/// Persists non-secret `[SavedHost]` records and `activeHostId` in `UserDefaults`.
/// Handles zero-friction migration from legacy single-host Keychain (`primary-device`).
public final class HostRegistryStore: @unchecked Sendable {
    private struct PersistedPayload: Codable {
        var hosts: [SavedHost]
        var activeHostId: UUID?
        var legacyMigrationCompleted: Bool
    }

    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()
    private var payload: PersistedPayload

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "armil.multiHost.registry.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PersistedPayload.self, from: data) {
            self.payload = decoded
        } else {
            self.payload = PersistedPayload(hosts: [], activeHostId: nil, legacyMigrationCompleted: false)
        }
    }

    public var hosts: [SavedHost] {
        lock.withLock { payload.hosts }
    }

    public var activeHostId: UUID? {
        lock.withLock { payload.activeHostId }
    }

    public var activeHost: SavedHost? {
        lock.withLock {
            guard let id = payload.activeHostId else { return payload.hosts.first }
            return payload.hosts.first(where: { $0.id == id }) ?? payload.hosts.first
        }
    }

    public func host(by id: UUID) -> SavedHost? {
        lock.withLock { payload.hosts.first(where: { $0.id == id }) }
    }

    public func host(matchingCoreHostId coreHostId: String) -> SavedHost? {
        let needle = coreHostId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        return lock.withLock {
            if let activeId = payload.activeHostId,
               let active = payload.hosts.first(where: { $0.id == activeId && $0.hostId == needle }) {
                return active
            }
            let matches = payload.hosts.filter { $0.hostId == needle }
            if let activeReachable = matches
                .filter({ $0.status == .active })
                .sorted(by: { ($0.lastConnectedAt ?? .distantPast) > ($1.lastConnectedAt ?? .distantPast) })
                .first {
                return activeReachable
            }
            return matches.first
        }
    }

    /// Zero-friction upgrade from legacy single-host Keychain (`primary-device`):
    /// If no `SavedHost` records exist yet and Keychain holds legacy credentials, creates the initial
    /// `SavedHost` reusing the exact `"primary-device"` Keychain account without touching the token.
    /// Returns the migrated host if migration occurred.
    @discardableResult
    public func migrateLegacyCredentialsIfNeeded(keychain: KeychainStoreProtocol) -> SavedHost? {
        lock.lock()
        let shouldAttempt = payload.hosts.isEmpty && !payload.legacyMigrationCompleted
        lock.unlock()

        guard shouldAttempt else { return nil }

        // Strictly distinguish a genuine "not found" (`nil`) from a transient Keychain read error
        // (e.g. device locked before first unlock). On read error, NEVER mark migration completed!
        let legacyCreds: StoredCredentials?
        do {
            legacyCreds = try keychain.loadCredentials(account: KeychainStore.legacyPrimaryAccount)
        } catch {
            return nil
        }

        guard let legacyCreds else {
            lock.withLock {
                payload.legacyMigrationCompleted = true
                persistLocked()
            }
            return nil
        }

        let normalizedEndpoint = (try? EndpointValidator.validateStoredEndpoint(legacyCreds.endpointOrigin).origin)
            ?? legacyCreds.endpointOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackHostName: String = {
            if let saved = legacyCreds.hostName?.trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
                return saved
            }
            if let ep = try? EndpointValidator.validateStoredEndpoint(normalizedEndpoint) {
                return ep.host
            }
            return "Mac"
        }()

        let migrated = SavedHost(
            id: UUID(),
            hostId: nil, // Automatically backfilled via GET /api/v1/auth/whoami on launch
            endpoint: normalizedEndpoint,
            hostName: fallbackHostName,
            alias: nil,
            deviceId: legacyCreds.deviceId.isEmpty ? nil : legacyCreds.deviceId,
            actor: legacyCreds.deviceId.isEmpty ? nil : "mobile:\(legacyCreds.deviceId)",
            keychainAccount: KeychainStore.legacyPrimaryAccount,
            credentialRevision: 1,
            status: .active,
            capabilitiesCache: nil,
            lastConnectedAt: nil,
            createdAt: Date()
        )

        lock.withLock {
            guard payload.hosts.isEmpty else { return }
            payload.hosts = [migrated]
            payload.activeHostId = migrated.id
            payload.legacyMigrationCompleted = true
            persistLocked()
        }
        return migrated
    }

    @discardableResult
    public func setActiveHost(id: UUID?) -> SavedHost? {
        lock.withLock {
            guard let id else {
                payload.activeHostId = nil
                persistLocked()
                return nil
            }
            guard let host = payload.hosts.first(where: { $0.id == id }) else {
                return nil
            }
            payload.activeHostId = id
            persistLocked()
            return host
        }
    }

    /// Adds a brand-new host record and persists its credentials in its dedicated Keychain account.
    @discardableResult
    public func addHost(
        _ host: SavedHost,
        credentials: StoredCredentials,
        keychain: KeychainStoreProtocol,
        makeActive: Bool = true
    ) throws -> SavedHost {
        try keychain.saveCredentials(credentials, account: host.keychainAccount)
        return lock.withLock {
            payload.hosts.append(host)
            if makeActive || payload.activeHostId == nil {
                payload.activeHostId = host.id
            }
            payload.legacyMigrationCompleted = true
            persistLocked()
            return host
        }
    }

    /// Updates an existing host's credentials and atomically increments `credentialRevision`.
    /// Passing `overwriteCapabilities: true` replaces `capabilitiesCache` even when `capabilities` is `nil`
    /// so downgraded/legacy Cores never retain stale `multiHost == true`.
    @discardableResult
    public func updateHostCredentials(
        id: UUID,
        newEndpoint: String? = nil,
        hostId: String? = nil,
        hostName: String? = nil,
        deviceId: String? = nil,
        actor: String? = nil,
        capabilities: HealthCapabilities? = nil,
        overwriteCapabilities: Bool = false,
        credentials: StoredCredentials,
        keychain: KeychainStoreProtocol,
        makeActive: Bool = true
    ) throws -> SavedHost? {
        guard let existing = host(by: id) else { return nil }
        try keychain.saveCredentials(credentials, account: existing.keychainAccount)

        return lock.withLock {
            guard let idx = payload.hosts.firstIndex(where: { $0.id == id }) else { return nil }
            var updated = payload.hosts[idx]
            if let newEndpoint { updated.endpoint = newEndpoint }
            if let hostId, !hostId.isEmpty { updated.hostId = hostId }
            if let hostName, !hostName.isEmpty { updated.hostName = hostName }
            if let deviceId, !deviceId.isEmpty { updated.deviceId = deviceId }
            if let actor, !actor.isEmpty { updated.actor = actor }
            if overwriteCapabilities {
                updated.capabilitiesCache = capabilities
            } else if let capabilities {
                updated.capabilitiesCache = capabilities
            }
            updated.credentialRevision += 1
            updated.status = .active
            updated.lastConnectedAt = Date()
            payload.hosts[idx] = updated
            if makeActive {
                payload.activeHostId = updated.id
            }
            persistLocked()
            return updated
        }
    }

    /// Updates non-secret metadata (e.g. backfilling `hostId`/`hostName` from `/whoami`, capabilities, status, or alias).
    @discardableResult
    public func mutateHost(id: UUID, _ transform: (inout SavedHost) -> Void) -> SavedHost? {
        lock.withLock {
            guard let idx = payload.hosts.firstIndex(where: { $0.id == id }) else { return nil }
            transform(&payload.hosts[idx])
            let updated = payload.hosts[idx]
            persistLocked()
            return updated
        }
    }

    /// Marks ONLY the specified host as `.revoked` and clears ONLY its Keychain item,
    /// strictly verifying `expectedCredentialRevision` so stale `401`s never wipe a newer token.
    @discardableResult
    public func revokeHost(
        id: UUID,
        expectedCredentialRevision: Int,
        keychain: KeychainStoreProtocol
    ) -> SavedHost? {
        let accountToClear: String? = lock.withLock {
            guard let idx = payload.hosts.firstIndex(where: { $0.id == id }) else { return nil }
            guard payload.hosts[idx].credentialRevision == expectedCredentialRevision else { return nil }
            payload.hosts[idx].status = .revoked
            persistLocked()
            return payload.hosts[idx].keychainAccount
        }
        guard let accountToClear else { return nil }
        try? keychain.clearCredentials(account: accountToClear)
        return host(by: id)
    }

    /// Removes a host from the registry and wipes its Keychain item.
    /// When `expectedCredentialRevision` is supplied, the removal & Keychain wipe execute atomically
    /// ONLY if the host's `credentialRevision` still matches (preventing an in-flight unbind from
    /// deleting a concurrently re-paired token).
    @discardableResult
    public func removeHost(
        id: UUID,
        expectedCredentialRevision: Int? = nil,
        keychain: KeychainStoreProtocol
    ) -> (removed: SavedHost?, nextActive: SavedHost?) {
        lock.lock()
        defer { lock.unlock() }

        guard let idx = payload.hosts.firstIndex(where: { $0.id == id }) else {
            let current = payload.hosts.first(where: { $0.id == payload.activeHostId }) ?? payload.hosts.first
            return (nil, current)
        }
        if let expectedCredentialRevision, payload.hosts[idx].credentialRevision != expectedCredentialRevision {
            let current = payload.hosts.first(where: { $0.id == payload.activeHostId }) ?? payload.hosts.first
            return (nil, current)
        }
        let removed = payload.hosts.remove(at: idx)
        if payload.activeHostId == id {
            payload.activeHostId = payload.hosts.first?.id
        }
        let next = payload.activeHostId.flatMap { aid in payload.hosts.first(where: { $0.id == aid }) }
        persistLocked()
        try? keychain.clearCredentials(account: removed.keychainAccount)
        return (removed, next)
    }

    public func renameAlias(id: UUID, alias: String?) -> SavedHost? {
        let cleaned = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        return mutateHost(id: id) { host in
            host.alias = (cleaned?.isEmpty == false) ? cleaned : nil
        }
    }

    private func persistLocked() {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

// MARK: - Capability-Aware Lightweight Multi-Host Probe Coordinator (`MH-IOS-02`)

public enum HostProbeReachability: Equatable, Sendable {
    case idle
    case probing
    case online
    case offline
    case revoked
    case hostIdMismatch
}

public struct HostLiveProbeState: Equatable, Sendable {
    public let hostLocalId: UUID
    public let reachability: HostProbeReachability
    public let latencyMs: Int?
    public let summary: HostSummaryResponse?
    public let discoveredHostId: String?
    public let discoveredCapabilities: HealthCapabilities?
    /// `true` when this probe observed a fresh `/api/v1/health` response, so `discoveredCapabilities`
    /// (including `nil`) must overwrite any stale cached `capabilitiesCache`.
    public let hasFreshCapabilities: Bool
    public let errorMessage: String?
    public let probedAt: Date

    public init(
        hostLocalId: UUID,
        reachability: HostProbeReachability,
        latencyMs: Int? = nil,
        summary: HostSummaryResponse? = nil,
        discoveredHostId: String? = nil,
        discoveredCapabilities: HealthCapabilities? = nil,
        hasFreshCapabilities: Bool = false,
        errorMessage: String? = nil,
        probedAt: Date = Date()
    ) {
        self.hostLocalId = hostLocalId
        self.reachability = reachability
        self.latencyMs = latencyMs
        self.summary = summary
        self.discoveredHostId = discoveredHostId
        self.discoveredCapabilities = discoveredCapabilities
        self.hasFreshCapabilities = hasFreshCapabilities
        self.errorMessage = errorMessage
        self.probedAt = probedAt
    }
}

public struct HostProbeOutcome: Equatable, Sendable {
    public let state: HostLiveProbeState
    public let shouldMarkRevoked: Bool
    public let capturedCredentialRevision: Int

    public init(state: HostLiveProbeState, shouldMarkRevoked: Bool = false, capturedCredentialRevision: Int) {
        self.state = state
        self.shouldMarkRevoked = shouldMarkRevoked
        self.capturedCredentialRevision = capturedCredentialRevision
    }
}

/// Concurrent 2-second lightweight host prober (`MH-IOS-02`):
/// - Strictly obeys legacy Core compatibility iron rule:
///   NEVER calls `GET /api/v1/host/summary` unless `capabilities.multiHost == true`.
/// - Failures / `401`s on non-active hosts are completely isolated to that host's `HostProbeOutcome`.
public struct HostProbeCoordinator: Sendable {
    private let api: ArmilAPIClientProtocol
    private let keychain: KeychainStoreProtocol
    private let timeoutSeconds: TimeInterval

    public init(
        api: ArmilAPIClientProtocol,
        keychain: KeychainStoreProtocol,
        timeoutSeconds: TimeInterval = 2.0
    ) {
        self.api = api
        self.keychain = keychain
        self.timeoutSeconds = timeoutSeconds
    }

    public func probeAll(hosts: [SavedHost]) async -> [UUID: HostProbeOutcome] {
        await withTaskGroup(of: (UUID, HostProbeOutcome).self, returning: [UUID: HostProbeOutcome].self) { group in
            for host in hosts {
                group.addTask {
                    let outcome = await probe(host: host)
                    return (host.id, outcome)
                }
            }
            var results: [UUID: HostProbeOutcome] = [:]
            for await (id, outcome) in group {
                results[id] = outcome
            }
            return results
        }
    }

    public func probe(host: SavedHost) async -> HostProbeOutcome {
        let capturedRevision = host.credentialRevision

        guard let endpoint = try? EndpointValidator.validateStoredEndpoint(host.endpoint) else {
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: .offline,
                    errorMessage: "Invalid host endpoint."
                ),
                capturedCredentialRevision: capturedRevision
            )
        }

        // If host is already locally revoked or has no Keychain token, still probe unauthenticated /health
        // so user sees whether the Mac is online while preserving `.revoked` status.
        let creds = try? keychain.loadCredentials(account: host.keychainAccount)
        let hasUsableToken: Bool = {
            guard host.status != .revoked, let creds else { return false }
            return (try? HostTrustAnchor.verifyTokenBinding(host: host, credentials: creds, targetEndpoint: endpoint)) != nil
        }()

        // Fast path: known multiHost Core with valid bound token -> single lightweight GET /api/v1/host/summary (2s timeout)
        if host.capabilitiesCache?.multiHost == true, hasUsableToken, let token = creds?.token {
            return await probeSummary(
                host: host,
                endpoint: endpoint,
                token: token,
                capturedRevision: capturedRevision,
                discoveredCapabilities: host.capabilitiesCache,
                hasFreshCapabilities: false,
                allowLegacyFallbackOnForbidden: true
            )
        }

        // Otherwise (legacy Core or unknown capabilities or revoked): probe GET /api/v1/health (2s timeout)
        return await probeHealth(
            host: host,
            endpoint: endpoint,
            creds: creds,
            hasUsableToken: hasUsableToken,
            capturedRevision: capturedRevision
        )
    }

    private func probeHealth(
        host: SavedHost,
        endpoint: ValidatedEndpoint,
        creds: StoredCredentials?,
        hasUsableToken: Bool,
        capturedRevision: Int
    ) async -> HostProbeOutcome {
        do {
            let health = try await api.checkHealth(endpoint: endpoint, timeoutSeconds: timeoutSeconds)
            let verification = HostTrustAnchor.verifyPinnedHostId(host: host, reportedHostId: health.response.hostId)
            if case .mismatch(let expected, let actual) = verification {
                return HostProbeOutcome(
                    state: HostLiveProbeState(
                        hostLocalId: host.id,
                        reachability: .hostIdMismatch,
                        latencyMs: health.latencyMs,
                        discoveredHostId: actual,
                        discoveredCapabilities: health.response.capabilities,
                        hasFreshCapabilities: true,
                        errorMessage: HostTrustAnchorError.hostIdMismatch(
                            endpoint: host.endpoint,
                            expectedHostId: expected,
                            reportedHostId: actual
                        ).localizedDescription
                    ),
                    capturedCredentialRevision: capturedRevision
                )
            }

            // If /health newly revealed multiHost == true and we have a bound token, follow up with /host/summary
            if health.response.capabilities?.multiHost == true, hasUsableToken, let token = creds?.token {
                return await probeSummary(
                    host: host,
                    endpoint: endpoint,
                    token: token,
                    capturedRevision: capturedRevision,
                    discoveredCapabilities: health.response.capabilities,
                    hasFreshCapabilities: true,
                    allowLegacyFallbackOnForbidden: false,
                    fallbackLatencyMs: health.latencyMs,
                    fallbackHostId: health.response.hostId
                )
            }

            // Legacy Core (`multiHost != true`) or revoked host: NEVER call /api/v1/host/summary!
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: host.status == .revoked ? .revoked : .online,
                    latencyMs: health.latencyMs,
                    summary: nil,
                    discoveredHostId: health.response.hostId,
                    discoveredCapabilities: health.response.capabilities,
                    hasFreshCapabilities: true
                ),
                capturedCredentialRevision: capturedRevision
            )
        } catch {
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: host.status == .revoked ? .revoked : .offline,
                    errorMessage: error.localizedDescription
                ),
                capturedCredentialRevision: capturedRevision
            )
        }
    }

    private func probeSummary(
        host: SavedHost,
        endpoint: ValidatedEndpoint,
        token: String,
        capturedRevision: Int,
        discoveredCapabilities: HealthCapabilities?,
        hasFreshCapabilities: Bool,
        allowLegacyFallbackOnForbidden: Bool,
        fallbackLatencyMs: Int? = nil,
        fallbackHostId: String? = nil
    ) async -> HostProbeOutcome {
        let start = Date()
        do {
            let summary = try await api.fetchHostSummary(
                endpoint: endpoint,
                token: token,
                timeoutSeconds: timeoutSeconds
            )
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000.0))
            let verification = HostTrustAnchor.verifyPinnedHostId(host: host, reportedHostId: summary.hostId)
            if case .mismatch(let expected, let actual) = verification {
                return HostProbeOutcome(
                    state: HostLiveProbeState(
                        hostLocalId: host.id,
                        reachability: .hostIdMismatch,
                        latencyMs: latencyMs,
                        discoveredHostId: actual,
                        discoveredCapabilities: discoveredCapabilities,
                        hasFreshCapabilities: hasFreshCapabilities,
                        errorMessage: HostTrustAnchorError.hostIdMismatch(
                            endpoint: host.endpoint,
                            expectedHostId: expected,
                            reportedHostId: actual
                        ).localizedDescription
                    ),
                    capturedCredentialRevision: capturedRevision
                )
            }
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: .online,
                    latencyMs: latencyMs,
                    summary: summary,
                    discoveredHostId: summary.hostId,
                    discoveredCapabilities: discoveredCapabilities,
                    hasFreshCapabilities: hasFreshCapabilities
                ),
                capturedCredentialRevision: capturedRevision
            )
        } catch let apiErr as ArmilAPIError {
            // If a previously multiHost Core downgraded to legacy (403 DESKTOP_ONLY on /host/summary),
            // re-probe /api/v1/health so stale `capabilitiesCache` is overwritten cleanly.
            if allowLegacyFallbackOnForbidden, case .forbidden = apiErr {
                return await probeHealth(
                    host: host,
                    endpoint: endpoint,
                    creds: nil,
                    hasUsableToken: false,
                    capturedRevision: capturedRevision
                )
            }
            if apiErr.isConfirmedTokenInvalidation {
                return HostProbeOutcome(
                    state: HostLiveProbeState(
                        hostLocalId: host.id,
                        reachability: .revoked,
                        latencyMs: fallbackLatencyMs,
                        discoveredHostId: fallbackHostId,
                        discoveredCapabilities: discoveredCapabilities,
                        hasFreshCapabilities: hasFreshCapabilities,
                        errorMessage: apiErr.localizedDescription
                    ),
                    shouldMarkRevoked: true,
                    capturedCredentialRevision: capturedRevision
                )
            }
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: .offline,
                    latencyMs: fallbackLatencyMs,
                    discoveredHostId: fallbackHostId,
                    discoveredCapabilities: discoveredCapabilities,
                    hasFreshCapabilities: hasFreshCapabilities,
                    errorMessage: apiErr.localizedDescription
                ),
                capturedCredentialRevision: capturedRevision
            )
        } catch {
            return HostProbeOutcome(
                state: HostLiveProbeState(
                    hostLocalId: host.id,
                    reachability: .offline,
                    latencyMs: fallbackLatencyMs,
                    discoveredHostId: fallbackHostId,
                    discoveredCapabilities: discoveredCapabilities,
                    hasFreshCapabilities: hasFreshCapabilities,
                    errorMessage: error.localizedDescription
                ),
                capturedCredentialRevision: capturedRevision
            )
        }
    }
}
