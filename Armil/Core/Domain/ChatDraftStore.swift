import Foundation

/// Persists unsent chat composer drafts per session (`workItemId`) locally on device,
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

    public func draft(for workItemId: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        let dict = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        return dict[workItemId] ?? ""
    }

    public func hasDraft(for workItemId: String) -> Bool {
        !draft(for: workItemId).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func allDraftWorkItemIds() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let dict = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        return Set(dict.compactMap { key, val in
            val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : key
        })
    }

    public func saveDraft(_ text: String, for workItemId: String) {
        guard !workItemId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var dict = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dict.removeValue(forKey: workItemId)
        } else {
            dict[workItemId] = text
            if dict.count > maxDraftEntries {
                let overflow = dict.count - maxDraftEntries
                for key in dict.keys.sorted().prefix(overflow) where key != workItemId {
                    dict.removeValue(forKey: key)
                }
            }
        }
        defaults.set(dict, forKey: storageKey)
    }

    public func clearDraft(for workItemId: String) {
        saveDraft("", for: workItemId)
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: storageKey)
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
