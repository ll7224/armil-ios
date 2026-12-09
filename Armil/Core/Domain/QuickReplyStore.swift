import Foundation

public struct QuickReplyItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let prompt: String
    public let isBuiltIn: Bool

    public init(id: String = UUID().uuidString, title: String, prompt: String, isBuiltIn: Bool = false) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.isBuiltIn = isBuiltIn
    }
}

/// Manages one-tap mobile quick-reply templates (built-in bilingual defaults + user-customizable presets).
public final class QuickReplyStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "armil.chat.quickReplies.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public static func builtInItems(language: ArmilLanguage) -> [QuickReplyItem] {
        [
            QuickReplyItem(
                id: "builtin-test-summary",
                title: language.t("跑测试再总结", "Run tests & summarize"),
                prompt: language.t("先运行相关测试确认通过，然后用要点总结本次改动。", "Run the relevant tests to verify everything passes, then summarize the changes in bullets."),
                isBuiltIn: true
            ),
            QuickReplyItem(
                id: "builtin-minimal-diff",
                title: language.t("只改最小范围", "Keep diff minimal"),
                prompt: language.t("请把改动控制在最小必要范围，不要顺手重构无关代码。", "Keep the diff strictly minimal and avoid refactoring unrelated code."),
                isBuiltIn: true
            ),
            QuickReplyItem(
                id: "builtin-proceed",
                title: language.t("按推荐方案做", "Proceed as recommended"),
                prompt: language.t("同意你的推荐方案，请直接落地并做好验证。", "Proceed with your recommended approach and verify the result."),
                isBuiltIn: true
            ),
            QuickReplyItem(
                id: "builtin-edge-cases",
                title: language.t("检查边界与报错", "Check edge cases"),
                prompt: language.t("请再排查一下边界条件、并发和错误恢复路径。", "Please double-check edge cases, concurrency, and error recovery paths."),
                isBuiltIn: true
            ),
            QuickReplyItem(
                id: "builtin-ready-review",
                title: language.t("整理准备验收", "Prepare for review"),
                prompt: language.t("请整理好最终改动和验证结果，准备验收。", "Finalize the changes and verification summary so I can review and accept."),
                isBuiltIn: true
            ),
        ]
    }

    public func customItems() -> [QuickReplyItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuickReplyItem].self, from: data) else {
            return []
        }
        return decoded
    }

    public func allItems(language: ArmilLanguage) -> [QuickReplyItem] {
        customItems() + Self.builtInItems(language: language)
    }

    @discardableResult
    public func addCustom(title: String, prompt: String) -> QuickReplyItem? {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return nil }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty
            ? String(trimmedPrompt.prefix(16))
            : trimmedTitle
        let item = QuickReplyItem(title: resolvedTitle, prompt: trimmedPrompt, isBuiltIn: false)

        lock.lock()
        defer { lock.unlock() }
        var current = unlockedCustomItems()
        current.insert(item, at: 0)
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: storageKey)
        }
        return item
    }

    public func removeCustom(id: String) {
        lock.lock()
        defer { lock.unlock() }
        var current = unlockedCustomItems()
        current.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func unlockedCustomItems() -> [QuickReplyItem] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuickReplyItem].self, from: data) else {
            return []
        }
        return decoded
    }
}
