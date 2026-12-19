import Foundation

/// Persists unsent chat composer drafts per `(hostKey, workItemId)` locally on device,
/// and provides pure formatting helpers for Diff line quotes & message quote-replies.
public final class ChatDraftStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let maxDraftEntries: Int
    private let lock = NSLock()

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "armil.chat.drafts.v1",
        maxDraftEntries: Int = 40
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.maxDraftEntries = maxDraftEntries
    }

    private func resolvedKey(hostKey: String?) -> String {
        guard let hostKey, !hostKey.isEmpty else { return storageKey }
        return "\(storageKey).host.\(hostKey)"
    }

    public func draft(for workItemId: String, hostKey: String? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let dict = defaults.dictionary(forKey: resolvedKey(hostKey: hostKey)) as? [String: String] ?? [:]
        return dict[workItemId] ?? ""
    }

    public func hasDraft(for workItemId: String, hostKey: String? = nil) -> Bool {
        !draft(for: workItemId, hostKey: hostKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func allDraftWorkItemIds(hostKey: String? = nil) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let dict = defaults.dictionary(forKey: resolvedKey(hostKey: hostKey)) as? [String: String] ?? [:]
        return Set(dict.compactMap { key, val in
            val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : key
        })
    }

    public func saveDraft(_ text: String, for workItemId: String, hostKey: String? = nil) {
        guard !workItemId.isEmpty else { return }
        let key = resolvedKey(hostKey: hostKey)
        lock.lock()
        defer { lock.unlock() }
        var dict = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dict.removeValue(forKey: workItemId)
        } else {
            dict[workItemId] = text
            if dict.count > maxDraftEntries {
                let overflow = dict.count - maxDraftEntries
                for existingKey in dict.keys.sorted().prefix(overflow) where existingKey != workItemId {
                    dict.removeValue(forKey: existingKey)
                }
            }
        }
        defaults.set(dict, forKey: key)
    }

    public func clearDraft(for workItemId: String, hostKey: String? = nil) {
        saveDraft("", for: workItemId, hostKey: hostKey)
    }

    public func clearAll(hostKey: String? = nil) {
        let key = resolvedKey(hostKey: hostKey)
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: key)
    }

    /// Migrates legacy unbucketed drafts into the first migrated host's bucket once.
    public func migrateLegacyDraftsIfNeeded(toHostKey hostKey: String) {
        let targetKey = resolvedKey(hostKey: hostKey)
        lock.lock()
        defer { lock.unlock() }
        if defaults.dictionary(forKey: targetKey) != nil { return }
        if let legacy = defaults.dictionary(forKey: storageKey) as? [String: String], !legacy.isEmpty {
            defaults.set(legacy, forKey: targetKey)
        }
    }

    // MARK: - Quote & Prefill Helpers

    /// Merges a prefill snippet (such as a Diff quote or reply quote) with an existing draft without losing unsent text.
    public static func mergedDraft(existing: String, prefill: String) -> String {
        let trimmedPrefill = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrefill.isEmpty else { return existing }
        let trimmedExisting = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedExisting.isEmpty {
            return prefill
        }
        if existing.contains(trimmedPrefill) {
            return existing
        }
        let separator = existing.hasSuffix("\n") ? "\n" : "\n\n"
        return existing + separator + prefill
    }

    /// Formats a Diff file or file:line quote ready to drop into the chat composer.
    public static func formatDiffQuote(
        filePath: String,
        lineNumber: Int? = nil,
        snippet: String? = nil,
        language: ArmilLanguage = ArmilLanguageStore.current
    ) -> String {
        let location = lineNumber.map { "\(filePath):\($0)" } ?? filePath
        let header = language.t("关于 `\(location)`：", "Regarding `\(location)`: ")
        guard let rawSnippet = snippet?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSnippet.isEmpty else {
            return header
        }
        let clipped = rawSnippet.count > 160 ? String(rawSnippet.prefix(160)) + "…" : rawSnippet
        return "\(header)\n> `\(clipped)`\n"
    }

    /// Formats an excerpt from a prior chat message for quote-reply.
    public static func formatMessageQuote(text: String) -> String {
        let cleaned = ArmilMarkdownParser.plainSummary(text)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        let clipped = cleaned.count > 140 ? String(cleaned.prefix(140)) + "…" : cleaned
        return "> \(clipped)\n\n"
    }
}

/// Host-bucketed storage for pending attachment temporary files and staged upload receipts (`MH-IOS-03`).
/// Ensures staged attachments from Host A can NEVER leak into or upload toward Host B across host switches.
public final class PendingAttachmentDraftStore: @unchecked Sendable {
    private let baseDirectoryURL: URL
    private let lock = NSLock()
    private var stagedByHostAndWorkItem: [String: [AttachmentUploadResponse]] = [:]

    public init(baseDirectoryURL: URL? = nil) {
        if let baseDirectoryURL {
            self.baseDirectoryURL = baseDirectoryURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectoryURL = caches.appendingPathComponent("armil_pending_attachments_v1", isDirectory: true)
        }
    }

    private func mapKey(hostKey: String, workItemId: String) -> String {
        "\(hostKey)|\(workItemId)"
    }

    public func tempDirectory(for hostKey: String) -> URL {
        let safeHost = hostKey
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return baseDirectoryURL.appendingPathComponent("host_\(safeHost)", isDirectory: true)
    }

    public func writeTempFile(data: Data, fileName: String, hostKey: String) throws -> URL {
        let dir = tempDirectory(for: hostKey)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = fileName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let url = dir.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
        try data.write(to: url, options: [.atomic])
        return url
    }

    public func stagedAttachments(for workItemId: String, hostKey: String) -> [AttachmentUploadResponse] {
        lock.withLock { stagedByHostAndWorkItem[mapKey(hostKey: hostKey, workItemId: workItemId)] ?? [] }
    }

    public func setStagedAttachments(_ items: [AttachmentUploadResponse], for workItemId: String, hostKey: String) {
        let key = mapKey(hostKey: hostKey, workItemId: workItemId)
        lock.withLock {
            if items.isEmpty {
                stagedByHostAndWorkItem.removeValue(forKey: key)
            } else {
                stagedByHostAndWorkItem[key] = items
            }
        }
    }

    public func clearHost(hostKey: String) {
        let prefix = "\(hostKey)|"
        lock.withLock {
            stagedByHostAndWorkItem = stagedByHostAndWorkItem.filter { !$0.key.hasPrefix(prefix) }
        }
        let dir = tempDirectory(for: hostKey)
        try? FileManager.default.removeItem(at: dir)
    }

    public func clearAll() {
        lock.withLock {
            stagedByHostAndWorkItem.removeAll()
        }
        try? FileManager.default.removeItem(at: baseDirectoryURL)
    }
}
