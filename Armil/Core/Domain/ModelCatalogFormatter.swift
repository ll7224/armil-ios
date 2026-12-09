import Foundation

/// Structured, human-readable presentation metadata parsed from raw Mac Core `ModelDescriptor` entries
/// (e.g. `"Gemini 3.5 Flash Lite · https://cheesecat.yanfuti.com/ (https-cheesecat-duckdns-org/gemini-3.5-flash-lite[1m])"`
/// -> displayName: `"Gemini 3.5 Flash Lite"`, providerLabel: `"cheesecat.yanfuti.com"`, contextBadge: `"1M"`).
/// Never mutates `model.id` so protocol payloads remain 100% intact.
public struct ParsedModelDisplay: Equatable, Identifiable, Sendable {
    public let model: ModelDescriptor
    public let displayName: String
    public let providerLabel: String?
    public let contextBadge: String?
    public let defaultDetail: String?
    public let isDefault: Bool
    public let searchableText: String

    public var id: String { model.id }

    public var groupKey: String {
        if isDefault { return "__default" }
        if let providerLabel, !providerLabel.isEmpty {
            return providerLabel.lowercased()
        }
        return "__standard"
    }

    public func groupTitle(language: ArmilLanguage) -> String {
        if isDefault {
            return language.t("默认", "Default")
        }
        if let providerLabel, !providerLabel.isEmpty {
            return providerLabel
        }
        return language.t("内置模型", "Built-In Models")
    }
}

public struct ModelDisplayGroup: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let items: [ParsedModelDisplay]

    public init(id: String, title: String, items: [ParsedModelDisplay]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public enum ModelCatalogFormatter {
    private static let trailingParenRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\s*\(([^()]+)\)\s*$"#
    )
    private static let contextBracketRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[([0-9]+(?:\.[0-9]+)?[kKmM])\]"#
    )
    private static let cnDefaultDetailRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"[（(]\s*(?:当前|current)\s+([^）)]+)[）)]"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ model: ModelDescriptor) -> ParsedModelDisplay {
        let rawLabel = model.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawId = model.id.trimmingCharacters(in: .whitespacesAndNewlines)

        // Extract context window badge like `[1m]` or `[200k]` from label or id
        let contextBadge = extractContextBadge(from: rawLabel) ?? extractContextBadge(from: rawId)

        // Detect "Follow CLI default" entries
        let lowerLabel = rawLabel.lowercased()
        let lowerId = rawId.lowercased()
        let isDefault = lowerId.isEmpty
            || lowerId == "default"
            || lowerId == "cli-default"
            || lowerLabel.hasPrefix("跟随 cli 默认")
            || lowerLabel.hasPrefix("follow cli default")
            || lowerLabel.hasPrefix("cli default")

        if isDefault {
            let detail = extractDefaultDetail(from: rawLabel)
            let cleanTitle: String
            if let idx = rawLabel.firstIndex(where: { $0 == "（" || $0 == "(" }) {
                cleanTitle = String(rawLabel[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                cleanTitle = rawLabel.isEmpty ? armilText("跟随 CLI 默认", "Follow CLI Default") : rawLabel
            }
            return ParsedModelDisplay(
                model: model,
                displayName: cleanTitle.isEmpty ? rawLabel : cleanTitle,
                providerLabel: nil,
                contextBadge: contextBadge,
                defaultDetail: detail,
                isDefault: true,
                searchableText: "\(rawLabel) \(rawId) default 默认 \(detail ?? "")".lowercased()
            )
        }

        // Strip trailing parenthetical raw id ` (auto/gpt-6.1-sol)` from label
        var working = rawLabel
        var parentheticalSlug: String?
        if let regex = trailingParenRegex {
            let ns = working as NSString
            if let match = regex.firstMatch(in: working, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1 {
                parentheticalSlug = ns.substring(with: match.range(at: 1))
                working = ns.replacingCharacters(in: match.range, with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Split `<Model Name> · <Provider / Route>`
        let parts = working.components(separatedBy: " · ")
        let rawName: String
        var rawProvider: String?
        if parts.count >= 2 {
            rawName = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = parts.dropFirst().joined(separator: " · ").trimmingCharacters(in: .whitespacesAndNewlines)
            rawProvider = rest.isEmpty ? nil : rest
        } else {
            rawName = working.isEmpty ? rawId : working
            rawProvider = nil
        }

        // Normalize provider (strip `https://.../` into clean hostname like `cheesecat.yanfuti.com`)
        let normalizedProvider = normalizeProviderLabel(
            rawProvider: rawProvider,
            fallbackSlug: parentheticalSlug ?? rawId
        )

        // Strip trailing `[1m]` from visible model name since it renders as a crisp badge
        let cleanName = stripContextBracket(from: rawName)
        let finalName = cleanName.isEmpty ? (rawName.isEmpty ? rawId : rawName) : cleanName

        let searchBag = [
            finalName,
            normalizedProvider ?? "",
            rawProvider ?? "",
            parentheticalSlug ?? "",
            rawId,
            contextBadge ?? "",
        ].joined(separator: " ").lowercased()

        return ParsedModelDisplay(
            model: model,
            displayName: finalName,
            providerLabel: normalizedProvider,
            contextBadge: contextBadge,
            defaultDetail: nil,
            isDefault: false,
            searchableText: searchBag
        )
    }

    /// Resolves a concise human-readable display name for a model ID (e.g. for Chat header pills).
    public static func compactDisplayName(modelId: String, agentModels: [ModelDescriptor]) -> String {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let matched = agentModels.first(where: { $0.id == trimmed }) {
            let parsed = parse(matched)
            if parsed.isDefault, let detail = parsed.defaultDetail, !detail.isEmpty {
                return detail
            }
            return parsed.displayName
        }
        guard !trimmed.isEmpty else { return "" }
        let afterSlash = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        return stripContextBracket(from: afterSlash)
    }

    /// Groups parsed models by provider/route preserving server order, with CLI Default separated first.
    public static func grouped(
        _ models: [ModelDescriptor],
        language: ArmilLanguage
    ) -> [ModelDisplayGroup] {
        let parsed = models.map(parse)
        var order: [String] = []
        var titles: [String: String] = [:]
        var buckets: [String: [ParsedModelDisplay]] = [:]

        for item in parsed {
            let key = item.groupKey
            if buckets[key] == nil {
                order.append(key)
                titles[key] = item.groupTitle(language: language)
            }
            buckets[key, default: []].append(item)
        }

        // Ensure `__default` always appears first when present
        if let idx = order.firstIndex(of: "__default"), idx > 0 {
            order.remove(at: idx)
            order.insert("__default", at: 0)
        }

        return order.compactMap { key in
            guard let items = buckets[key], !items.isEmpty else { return nil }
            return ModelDisplayGroup(
                id: key,
                title: titles[key] ?? key,
                items: items
            )
        }
    }

    /// Builds a compact quick-pick list (max `limit` items): Current + CLI Default + Pinned + Recent + top fallback.
    public static func quickPickItems(
        from models: [ModelDescriptor],
        selectedModelId: String,
        pinnedIds: [String],
        recentIds: [String],
        limit: Int = 5
    ) -> [ParsedModelDisplay] {
        let parsed = models.map(parse)
        let byId = Dictionary(uniqueKeysWithValues: parsed.map { ($0.id, $0) })
        var ordered: [ParsedModelDisplay] = []
        var seen: Set<String> = []

        func appendIfPresent(_ item: ParsedModelDisplay?) {
            guard let item, ordered.count < limit else { return }
            if seen.insert(item.id).inserted {
                ordered.append(item)
            }
        }

        // 1. CLI Default always accessible in 1 tap
        appendIfPresent(parsed.first(where: \.isDefault))
        // 2. Currently selected model
        appendIfPresent(byId[selectedModelId])
        // 3. User-pinned favorites
        for id in pinnedIds {
            appendIfPresent(byId[id])
        }
        // 4. Recently used models
        for id in recentIds {
            appendIfPresent(byId[id])
        }
        // 5. Fill remaining slots with top models from distinct groups first for variety
        var usedGroups: Set<String> = Set(ordered.map(\.groupKey))
        for item in parsed where ordered.count < limit {
            if !usedGroups.contains(item.groupKey) {
                usedGroups.insert(item.groupKey)
                appendIfPresent(item)
            }
        }
        for item in parsed where ordered.count < limit {
            appendIfPresent(item)
        }

        return ordered
    }

    private static func normalizeProviderLabel(rawProvider: String?, fallbackSlug: String?) -> String? {
        if let raw = rawProvider?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://"),
               let host = URL(string: raw)?.host, !host.isEmpty {
                return host
            }
            return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let slug = fallbackSlug, slug.contains("/") {
            let prefix = String(slug.split(separator: "/").first ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty && prefix.lowercased() != "default" {
                return prefix
            }
        }
        return nil
    }

    private static func extractContextBadge(from text: String) -> String? {
        guard let regex = contextBracketRegex else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1)).uppercased()
    }

    private static func stripContextBracket(from text: String) -> String {
        guard let regex = contextBracketRegex else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractDefaultDetail(from text: String) -> String? {
        guard let regex = cnDefaultDetailRegex else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        let raw = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = stripContextBracket(from: raw)
        return cleaned.isEmpty ? nil : cleaned
    }
}

/// Persists per-agent recently used models and user-pinned favorite models locally on device.
public final class ModelPreferenceStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let recentKey: String
    private let pinnedKey: String
    private let maxRecentPerAgent: Int
    private let lock = NSLock()

    public init(
        defaults: UserDefaults = .standard,
        recentKey: String = "armil.models.recentByAgent.v1",
        pinnedKey: String = "armil.models.pinnedByAgent.v1",
        maxRecentPerAgent: Int = 6
    ) {
        self.defaults = defaults
        self.recentKey = recentKey
        self.pinnedKey = pinnedKey
        self.maxRecentPerAgent = maxRecentPerAgent
    }

    public func recentModelIds(for agentId: String) -> [String] {
        guard !agentId.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        let map = defaults.dictionary(forKey: recentKey) as? [String: [String]] ?? [:]
        return map[agentId] ?? []
    }

    public func recordRecent(modelId: String, for agentId: String) {
        guard !agentId.isEmpty, !modelId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var map = defaults.dictionary(forKey: recentKey) as? [String: [String]] ?? [:]
        var list = map[agentId] ?? []
        list.removeAll { $0 == modelId }
        list.insert(modelId, at: 0)
        if list.count > maxRecentPerAgent {
            list = Array(list.prefix(maxRecentPerAgent))
        }
        map[agentId] = list
        defaults.set(map, forKey: recentKey)
    }

    public func pinnedModelIds(for agentId: String) -> [String] {
        guard !agentId.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        let map = defaults.dictionary(forKey: pinnedKey) as? [String: [String]] ?? [:]
        return map[agentId] ?? []
    }

    @discardableResult
    public func togglePinned(modelId: String, for agentId: String) -> Bool {
        guard !agentId.isEmpty, !modelId.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        var map = defaults.dictionary(forKey: pinnedKey) as? [String: [String]] ?? [:]
        var list = map[agentId] ?? []
        let nowPinned: Bool
        if let idx = list.firstIndex(of: modelId) {
            list.remove(at: idx)
            nowPinned = false
        } else {
            list.insert(modelId, at: 0)
            nowPinned = true
        }
        map[agentId] = list
        defaults.set(map, forKey: pinnedKey)
        return nowPinned
    }
}
