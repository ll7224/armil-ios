import Foundation

/// High-level human action category for grouping consecutive tool executions
/// into Mac-aligned readable disclosure summaries (e.g. `读取了文件、运行了命令`).
public enum TurnActionCategory: String, Equatable, Hashable, Sendable {
    case read
    case edit
    case command
    case search
    case delegate
    case thinking
    case tool

    public func phrase(language: ArmilLanguage) -> String {
        switch self {
        case .read: return language.t("读取了文件", "Read files")
        case .edit: return language.t("编辑了文件", "Edited files")
        case .command: return language.t("运行了命令", "Ran commands")
        case .search: return language.t("搜索了内容", "Searched")
        case .delegate: return language.t("委派了协作", "Delegated")
        case .thinking: return language.t("思考过程", "Thinking")
        case .tool: return language.t("调用了工具", "Used tools")
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .read: return "doc.text"
        case .edit: return "pencil"
        case .command: return "terminal"
        case .search: return "magnifyingglass"
        case .delegate: return "person.2"
        case .thinking: return "sparkles"
        case .tool: return "wrench"
        }
    }

    public static func classify(event: TurnEventItem) -> TurnActionCategory {
        let kind = event.kind.lowercased()
        if kind == "thinking" || kind == "thought" || kind == "reasoning" {
            return .thinking
        }
        let rawTool = (event.toolName ?? "").lowercased()
        if rawTool.isEmpty {
            return .tool
        }

        // Non-file-edit control/todo tools stay `.tool`
        if rawTool.contains("todowrite")
            || rawTool.contains("update_steps")
            || rawTool.contains("update_plan") {
            return .tool
        }

        // Shell / command execution (check write_stdin before file-write matching)
        if rawTool.contains("command")
            || rawTool == "bash"
            || rawTool.contains("shell")
            || rawTool.contains("exec")
            || rawTool.contains("terminal")
            || rawTool.contains("process")
            || rawTool.contains("write_stdin") {
            return .command
        }

        // File edits / writes
        if rawTool.contains("edit")
            || rawTool.contains("write")
            || rawTool.contains("patch")
            || rawTool.contains("replace")
            || rawTool.contains("create_file")
            || rawTool.contains("delete_file")
            || rawTool.contains("notebook") {
            return .edit
        }

        // File reads / listing
        if rawTool.contains("read")
            || rawTool.contains("view_file")
            || rawTool.contains("view_code")
            || rawTool.contains("view_image")
            || rawTool.contains("list_dir")
            || rawTool == "cat"
            || rawTool == "ls" {
            return .read
        }

        // Search / web / grep / glob
        if rawTool.contains("search")
            || rawTool.contains("grep")
            || rawTool.contains("glob")
            || rawTool.contains("find")
            || rawTool.contains("fetch")
            || rawTool.contains("browse") {
            return .search
        }

        // Subagents / collaboration delegation
        if rawTool.contains("subagent")
            || rawTool.contains("collab")
            || rawTool.contains("delegate")
            || rawTool.contains("swarm")
            || rawTool == "task"
            || rawTool == "agent" {
            return .delegate
        }

        return .tool
    }
}

/// A contiguous run of non-narrative execution steps collapsed into a single Mac-style disclosure row.
public struct TurnActionGroup: Equatable, Identifiable, Sendable {
    public let id: String
    public let events: [TurnEventItem]
    public let categories: [TurnActionCategory]

    public init(id: String, events: [TurnEventItem], categories: [TurnActionCategory]) {
        self.id = id
        self.events = events
        self.categories = categories
    }

    /// Lead icon chosen by visual priority (edit/command/read/search/delegate/thinking/tool).
    public var leadIconName: String {
        if categories.contains(.command) { return TurnActionCategory.command.sfSymbolName }
        if categories.contains(.edit) { return TurnActionCategory.edit.sfSymbolName }
        if categories.contains(.read) { return TurnActionCategory.read.sfSymbolName }
        if categories.contains(.search) { return TurnActionCategory.search.sfSymbolName }
        if categories.contains(.delegate) { return TurnActionCategory.delegate.sfSymbolName }
        return categories.first?.sfSymbolName ?? TurnActionCategory.tool.sfSymbolName
    }

    /// Human-readable Mac-aligned summary such as `读取了文件、运行了命令` or `Read files, ran commands`.
    public func summaryTitle(language: ArmilLanguage) -> String {
        let displayCats = Array(categories.prefix(3))
        if displayCats.isEmpty {
            return language.t("执行了操作", "Performed actions")
        }
        let separator = language == .zhHans ? "、" : ", "
        let joined = displayCats.map { $0.phrase(language: language) }.joined(separator: separator)
        if language == .en {
            // Sentence-case only the first word for clean English prose
            return joined.prefix(1).uppercased() + joined.dropFirst().lowercased()
        }
        return joined
    }
}

/// Chronological render segment within a single conversation round, interleaving
/// user bubbles, compact action groups, intermediate agent narratives, errors, and final conclusions.
public enum TurnTimelineSegment: Equatable, Identifiable, Sendable {
    case user(TurnEventItem)
    case actionGroup(TurnActionGroup)
    case commentary(TurnEventItem)
    case assistant(TurnEventItem)
    case error(TurnEventItem)

    public var id: String {
        switch self {
        case .user(let e): return "u-\(e.id)"
        case .actionGroup(let g): return "g-\(g.id)"
        case .commentary(let e): return "c-\(e.id)"
        case .assistant(let e): return "a-\(e.id)"
        case .error(let e): return "e-\(e.id)"
        }
    }
}

public enum TurnTimelineBuilder {
    /// Builds chronologically interleaved segments from `turn.events`:
    /// - Consecutive tool/system/thinking events merge into one compact `TurnActionGroup`.
    /// - User messages, intermediate commentary texts, errors, and final assistant conclusions
    ///   stay in their exact chronological positions between action groups.
    public static func buildSegments(from events: [TurnEventItem]) -> [TurnTimelineSegment] {
        var segments: [TurnTimelineSegment] = []
        var pendingActions: [TurnEventItem] = []

        func flushActions() {
            guard !pendingActions.isEmpty else { return }
            var uniqueCategories: [TurnActionCategory] = []
            for item in pendingActions {
                let cat = TurnActionCategory.classify(event: item)
                if !uniqueCategories.contains(cat) {
                    uniqueCategories.append(cat)
                }
            }
            let groupId = pendingActions.first?.id ?? UUID().uuidString
            segments.append(
                .actionGroup(
                    TurnActionGroup(
                        id: groupId,
                        events: pendingActions,
                        categories: uniqueCategories
                    )
                )
            )
            pendingActions.removeAll()
        }

        for event in events {
            let kind = event.kind.lowercased()
            switch kind {
            case "user":
                flushActions()
                segments.append(.user(event))

            case "tool", "system", "thinking", "thought", "reasoning":
                pendingActions.append(event)

            case "error":
                flushActions()
                segments.append(.error(event))

            case "commentary", "narrative", "narration", "note", "progress", "text":
                flushActions()
                segments.append(.commentary(event))

            default:
                flushActions()
                segments.append(.assistant(event))
            }
        }

        flushActions()
        return segments
    }

    /// Formats a single expanded step row into a clean human-readable title + optional detail
    /// (e.g. `读取 LiveChatView.swift` instead of raw `/Users/Apple/.../LiveChatView.swift`).
    public static func formattedStep(
        for event: TurnEventItem,
        language: ArmilLanguage
    ) -> (icon: String, title: String, detail: String?) {
        let category = TurnActionCategory.classify(event: event)
        let rawText = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDetail = event.detail?.trimmingCharacters(in: .whitespacesAndNewlines)

        if category == .thinking {
            let body = rawText.isEmpty ? rawDetail : rawText
            return (category.sfSymbolName, category.phrase(language: language), body)
        }

        // Shorten Mac absolute file paths to crisp basenames when used as the primary display title
        let primaryText = simplifyPathIfNeeded(rawText)
        let detailText: String? = {
            guard let rawDetail, !rawDetail.isEmpty, rawDetail != rawText else { return nil }
            let simplified = simplifyPathIfNeeded(rawDetail)
            return simplified == primaryText ? nil : simplified
        }()

        if let toolName = event.toolName, !toolName.isEmpty {
            let actionPrefix = shortActionVerb(for: category, toolName: toolName, language: language)
            if primaryText.isEmpty || primaryText.lowercased() == toolName.lowercased() {
                return (category.sfSymbolName, actionPrefix, detailText)
            }
            // If primaryText already reads like a descriptive sentence (e.g. toolSummary), show it directly
            if primaryText.count <= 48 && !primaryText.contains("/") && !primaryText.contains("--") {
                return (category.sfSymbolName, "\(actionPrefix) · \(primaryText)", detailText)
            }
            return (category.sfSymbolName, actionPrefix, primaryText)
        }

        if primaryText.isEmpty {
            return (category.sfSymbolName, category.phrase(language: language), detailText)
        }
        return (category.sfSymbolName, primaryText, detailText)
    }

    private static func shortActionVerb(
        for category: TurnActionCategory,
        toolName: String,
        language: ArmilLanguage
    ) -> String {
        switch category {
        case .read: return language.t("读取", "Read")
        case .edit: return language.t("编辑", "Edit")
        case .command: return language.t("命令", "Run")
        case .search: return language.t("搜索", "Search")
        case .delegate: return language.t("协作", "Delegate")
        case .thinking: return language.t("思考", "Think")
        case .tool:
            let cleaned = toolName.replacingOccurrences(of: "default_api:", with: "")
            return cleaned
        }
    }

    private static func simplifyPathIfNeeded(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // If the entire string looks like a single absolute local file path, display the basename
        if (trimmed.hasPrefix("/Users/") || trimmed.hasPrefix("/private/") || trimmed.hasPrefix("/var/")),
           !trimmed.contains(" "),
           !trimmed.contains("\n") {
            let base = (trimmed as NSString).lastPathComponent
            if !base.isEmpty {
                return base
            }
        }
        return trimmed
    }
}
