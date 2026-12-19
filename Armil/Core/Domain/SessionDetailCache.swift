import Foundation

/// Pure merging helpers that preserve richer cached turns when lightweight cockpit summary snapshots
/// (`GET /api/v1/cockpit?history=summary&limit=2`) arrive over SSE.
public enum SessionTurnMerger {
    /// Merges a lightweight summary `CockpitSession` with a richer cached version of the same stage & attempt.
    /// Live metadata (status, attempts, pendingApproval/Question, collaboration, updatedAt, etc.)
    /// ALWAYS comes from `summary`; only `turns` and `hasMoreHistory` preserve richer cached history.
    public static func mergeSummary(
        _ summary: CockpitSession,
        preservingRicher cached: CockpitSession?
    ) -> CockpitSession {
        guard let cached,
              !cached.turns.isEmpty,
              cached.stageId == summary.stageId,
              cached.attempts == summary.attempts else {
            return summary
        }

        // If summary carries no turns (common for archived/hibernated/older sessions in summary snapshots),
        // keep all cached turns so opening the session renders immediately without blanking out.
        if summary.turns.isEmpty {
            return summary.updating(
                turns: cached.turns,
                hasMoreHistory: cached.hasMoreHistory || summary.hasMoreHistory
            )
        }

        var byRound: [Int: SessionTurn] = [:]
        for turn in cached.turns {
            byRound[turn.round] = turn
        }
        for turn in summary.turns {
            if let existing = byRound[turn.round] {
                byRound[turn.round] = richerTurn(existing: existing, incoming: turn)
            } else {
                byRound[turn.round] = turn
            }
        }

        let mergedTurns = byRound.values.sorted { $0.round < $1.round }
        let cachedMinRound = cached.turns.map(\.round).min() ?? Int.max
        let summaryMinRound = summary.turns.map(\.round).min() ?? Int.max
        let mergedHasMore: Bool
        if cachedMinRound < summaryMinRound {
            mergedHasMore = cached.hasMoreHistory
        } else if summaryMinRound < cachedMinRound {
            mergedHasMore = summary.hasMoreHistory
        } else {
            mergedHasMore = cached.hasMoreHistory && summary.hasMoreHistory
        }

        return summary.updating(
            turns: mergedTurns,
            hasMoreHistory: mergedHasMore
        )
    }

    private static func richerTurn(existing: SessionTurn, incoming: SessionTurn) -> SessionTurn {
        if incoming.events.isEmpty && !existing.events.isEmpty {
            return existing
        }
        if incoming.events.count > existing.events.count {
            return incoming
        }
        if existing.events.count > incoming.events.count {
            return existing
        }
        let incomingNarratives = incoming.events.filter { $0.kind == "commentary" || $0.kind == "assistant" }.count
        let existingNarratives = existing.events.filter { $0.kind == "commentary" || $0.kind == "assistant" }.count
        if incomingNarratives != existingNarratives {
            return incomingNarratives > existingNarratives ? incoming : existing
        }
        let incomingChars = incoming.events.reduce(0) { $0 + $1.text.count }
        let existingChars = existing.events.reduce(0) { $0 + $1.text.count }
        return incomingChars >= existingChars ? incoming : existing
    }

    /// Detects either an internal missing round gap (e.g. turns `[1..10, 12..21]` missing round 11)
    /// or standard earlier-page history, returning the `beforeRound` cursor to fetch next.
    public static func nextBeforeRoundForGapOrEarlier(
        turns: [SessionTurn],
        hasMoreHistory: Bool
    ) -> Int? {
        let sortedRounds = Array(Set(turns.map(\.round))).sorted()
        guard let earliest = sortedRounds.first else {
            return hasMoreHistory ? 1 : nil
        }
        // Check from newest downward so any sliding-window gap (e.g. 10 -> 12) is repaired first.
        if sortedRounds.count >= 2 {
            for idx in stride(from: sortedRounds.count - 1, through: 1, by: -1) {
                let current = sortedRounds[idx]
                let previous = sortedRounds[idx - 1]
                if current - previous > 1 {
                    return current
                }
            }
        }
        if hasMoreHistory && earliest > 1 {
            return earliest
        }
        return nil
    }
}

/// Fast in-memory LRU + lightweight disk cache for per-session full detail payloads (`workItemId`),
/// strictly bucketed by `hostKey` (`SavedHost.id`) so multi-host sessions never leak across Macs.
public final class SessionDetailCache: @unchecked Sendable {
    private let directoryURL: URL
    private let maxMemoryEntries: Int
    private let ioQueue = DispatchQueue(label: "dev.armil.session-detail-cache", qos: .utility)
    private let lock = NSLock()
    private var clearGenerationByBucket: [String: UInt64] = [:]
    private var globalClearGeneration: UInt64 = 0
    private var memory: [String: CockpitSession] = [:]
    private var lruOrder: [String] = []

    private static let defaultBucketKey = "__default__"

    public init(directoryURL: URL? = nil, maxMemoryEntries: Int = 24) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = caches.appendingPathComponent("armil_sessions_v2", isDirectory: true)
        }
        self.maxMemoryEntries = maxMemoryEntries
    }

    public func memorySession(for workItemId: String, hostKey: String? = nil) -> CockpitSession? {
        let memKey = compositeKey(workItemId: workItemId, hostKey: hostKey)
        lock.lock()
        defer { lock.unlock() }
        guard let hit = memory[memKey] else { return nil }
        touchLocked(memKey)
        return hit
    }

    public func load(for workItemId: String, hostKey: String? = nil) -> CockpitSession? {
        if let hit = memorySession(for: workItemId, hostKey: hostKey) {
            return hit
        }
        let bucket = normalizedBucket(hostKey)
        let memKey = compositeKey(workItemId: workItemId, hostKey: hostKey)
        let (globalGen, bucketGen) = lock.withLock {
            (globalClearGeneration, clearGenerationByBucket[bucket] ?? 0)
        }
        let fileURL = fileURL(for: workItemId, hostKey: hostKey)
        let decoded: CockpitSession? = ioQueue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return nil }
            return try? JSONDecoder().decode(CockpitSession.self, from: data)
        }
        guard let decoded else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard globalClearGeneration == globalGen,
              (clearGenerationByBucket[bucket] ?? 0) == bucketGen else { return nil }
        memory[memKey] = decoded
        touchLocked(memKey)
        return decoded
    }

    public func save(_ session: CockpitSession, hostKey: String? = nil) {
        guard !session.workItemId.isEmpty, !session.turns.isEmpty else { return }
        let bucket = normalizedBucket(hostKey)
        let memKey = compositeKey(workItemId: session.workItemId, hostKey: hostKey)
        lock.lock()
        let globalGen = globalClearGeneration
        let bucketGen = clearGenerationByBucket[bucket] ?? 0
        memory[memKey] = session
        touchLocked(memKey)
        lock.unlock()

        let targetURL = fileURL(for: session.workItemId, hostKey: hostKey)
        let dir = targetURL.deletingLastPathComponent()
        ioQueue.async { [weak self] in
            guard let self else { return }
            let stillValid = self.lock.withLock {
                self.globalClearGeneration == globalGen && (self.clearGenerationByBucket[bucket] ?? 0) == bucketGen
            }
            guard stillValid else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(session) else { return }
            let stillValidBeforeWrite = self.lock.withLock {
                self.globalClearGeneration == globalGen && (self.clearGenerationByBucket[bucket] ?? 0) == bucketGen
            }
            guard stillValidBeforeWrite else { return }
            try? data.write(to: targetURL, options: [.atomic])
        }
    }

    /// Clears ONLY the specified host's cached session details without touching other hosts.
    public func clear(hostKey: String) {
        let bucket = normalizedBucket(hostKey)
        let prefix = "\(bucket)|"
        lock.lock()
        clearGenerationByBucket[bucket] = (clearGenerationByBucket[bucket] ?? 0) &+ 1
        memory = memory.filter { !$0.key.hasPrefix(prefix) }
        lruOrder.removeAll { $0.hasPrefix(prefix) }
        lock.unlock()

        let dir = bucketDirectoryURL(for: hostKey)
        ioQueue.sync {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    public func clearAll() {
        lock.lock()
        globalClearGeneration &+= 1
        clearGenerationByBucket.removeAll()
        memory.removeAll()
        lruOrder.removeAll()
        lock.unlock()
        let dir = directoryURL
        ioQueue.sync {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func normalizedBucket(_ hostKey: String?) -> String {
        guard let hostKey, !hostKey.isEmpty else { return Self.defaultBucketKey }
        return hostKey
    }

    private func compositeKey(workItemId: String, hostKey: String?) -> String {
        "\(normalizedBucket(hostKey))|\(workItemId)"
    }

    private func bucketDirectoryURL(for hostKey: String?) -> URL {
        guard let hostKey, !hostKey.isEmpty else {
            return directoryURL
        }
        let safeHost = hostKey
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return directoryURL.appendingPathComponent("host_\(safeHost)", isDirectory: true)
    }

    private func fileURL(for workItemId: String, hostKey: String?) -> URL {
        let safe = workItemId.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return bucketDirectoryURL(for: hostKey).appendingPathComponent("\(safe).json")
    }

    private func touchLocked(_ id: String) {
        lruOrder.removeAll { $0 == id }
        lruOrder.append(id)
        if lruOrder.count > maxMemoryEntries {
            let evicted = lruOrder.removeFirst()
            memory.removeValue(forKey: evicted)
        }
    }
}
