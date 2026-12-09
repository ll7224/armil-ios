import Foundation

public enum ArmilMarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case bulletList(items: [String])
    case orderedList(items: [ArmilOrderedListItem])
    case codeBlock(language: String?, code: String)
    case blockquote(text: String)
    case table(headers: [String], rows: [[String]])
    case divider
}

public struct ArmilOrderedListItem: Equatable, Sendable {
    public let marker: String
    public let text: String

    public init(marker: String, text: String) {
        self.marker = marker
        self.text = text
    }
}

/// Thread-safe bounded cache for parsed Markdown blocks to keep SwiftUI scroll & typing butter-smooth.
private final class MarkdownBlockCacheBox: NSObject {
    let blocks: [ArmilMarkdownBlock]
    init(_ blocks: [ArmilMarkdownBlock]) {
        self.blocks = blocks
    }
}

private final class MarkdownParserCache: @unchecked Sendable {
    static let shared = MarkdownParserCache()
    private let blocksCache: NSCache<NSString, MarkdownBlockCacheBox> = {
        let c = NSCache<NSString, MarkdownBlockCacheBox>()
        c.countLimit = 256
        return c
    }()
    private let summaryCache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 512
        return c
    }()
    let fileLinkRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[([^\[\]]+)\]\((file://[^)\s]+)\)"#
    )
    let markdownLinkRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[([^\[\]]+)\]\(([^)\s]+)\)"#
    )

    func blocks(for raw: String) -> [ArmilMarkdownBlock]? {
        blocksCache.object(forKey: raw as NSString)?.blocks
    }

    func store(_ blocks: [ArmilMarkdownBlock], for raw: String) {
        blocksCache.setObject(MarkdownBlockCacheBox(blocks), forKey: raw as NSString)
    }

    func summary(for raw: String) -> String? {
        summaryCache.object(forKey: raw as NSString) as String?
    }

    func storeSummary(_ value: String, for raw: String) {
        summaryCache.setObject(value as NSString, forKey: raw as NSString)
    }
}

/// Lightweight, deterministic Markdown block parser + inline preprocessor for Armil iOS.
/// Lives in `ArmilCore` so every edge case (headings, lists, fenced code, GFM tables,
/// and Mac-local `file://` links) is covered by `swift test`.
public enum ArmilMarkdownParser {
    /// Parses Markdown text into structured renderable blocks (cached for instant SwiftUI re-renders).
    public static func parseBlocks(_ raw: String) -> [ArmilMarkdownBlock] {
        if let cached = MarkdownParserCache.shared.blocks(for: raw) {
            return cached
        }
        let parsed = parseBlocksUncached(raw)
        MarkdownParserCache.shared.store(parsed, for: raw)
        return parsed
    }

    private static func parseBlocksUncached(_ raw: String) -> [ArmilMarkdownBlock] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [ArmilMarkdownBlock] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~)
            if let fence = openingFence(in: trimmed) {
                let language = fence.language
                let fenceChar = fence.char
                let fenceLen = fence.length
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if isClosingFence(candidate, char: fenceChar, minLength: fenceLen) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal rule (---, ***, ___)
            if isDivider(trimmed) {
                blocks.append(.divider)
                i += 1
                continue
            }

            // 3. ATX Heading (# .. ######)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            // 4. GFM Table (header row + separator row like | --- | --- |)
            if i + 1 < lines.count,
               line.contains("|"),
               isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowLine.contains("|") {
                        break
                    }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(headers: headers, rows: rows))
                    continue
                }
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var content = String(qTrimmed.dropFirst())
                    if content.hasPrefix(" ") {
                        content.removeFirst()
                    }
                    quoteLines.append(content)
                    i += 1
                }
                blocks.append(.blockquote(text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. Unordered bullet list (-, *, +, •)
            if let firstItem = parseBulletItem(trimmed) {
                var items: [String] = [firstItem]
                i += 1
                while i < lines.count {
                    let nextTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty { break }
                    if let nextItem = parseBulletItem(nextTrimmed) {
                        items.append(nextItem)
                        i += 1
                    } else if isIndentedContinuation(lines[i]), !isBlockStart(nextTrimmed) {
                        items[items.count - 1] += "\n" + nextTrimmed
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items: items))
                continue
            }

            // 7. Ordered list (1. ..., 2) ...)
            if let firstOrdered = parseOrderedItem(trimmed) {
                var items: [ArmilOrderedListItem] = [firstOrdered]
                i += 1
                while i < lines.count {
                    let nextTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty { break }
                    if let nextOrdered = parseOrderedItem(nextTrimmed) {
                        items.append(nextOrdered)
                        i += 1
                    } else if isIndentedContinuation(lines[i]), !isBlockStart(nextTrimmed) {
                        let prev = items[items.count - 1]
                        items[items.count - 1] = ArmilOrderedListItem(
                            marker: prev.marker,
                            text: prev.text + "\n" + nextTrimmed
                        )
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items: items))
                continue
            }

            // 8. Paragraph (accumulates contiguous plain lines until blank or next block)
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty || isBlockStart(nextTrimmed) {
                    break
                }
                if i + 1 < lines.count, nextLine.contains("|"), isTableSeparator(lines[i + 1]) {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }
            blocks.append(.paragraph(text: paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    /// Rewrites Mac-local `[File.swift](file:///Users/...)` links into clean inline code
    /// (`` `File.swift` ``) so mobile never prints raw local Mac file paths or broken `file://` URLs.
    /// Keeps `http://` and `https://` links intact for native tappable rendering.
    public static func sanitizeInlineMarkdown(_ text: String) -> String {
        guard text.contains("](") else { return text }

        // Match `[label](file://...)` (non-greedy inside brackets and parens)
        guard let regex = MarkdownParserCache.shared.fileLinkRegex else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let fullRange = Range(match.range(at: 0), in: result),
                  let labelRange = Range(match.range(at: 1), in: result) else {
                continue
            }
            let rawLabel = String(result[labelRange]).trimmingCharacters(in: .whitespaces)
            let cleanedLabel = rawLabel.replacingOccurrences(of: "`", with: "")
            result.replaceSubrange(fullRange, with: "`\(cleanedLabel)`")
        }
        return result
    }

    /// Strips Markdown syntax for compact 1-line card previews (Expanded Queue, Sidebar, Tables).
    /// Cached in `NSCache` with a precompiled link regex so scrolling never recompiles regexes.
    public static func plainSummary(_ raw: String) -> String {
        if let cached = MarkdownParserCache.shared.summary(for: raw) {
            return cached
        }
        var text = sanitizeInlineMarkdown(raw)
        // Replace remaining `[label](url)` with `label`
        if text.contains("]("), let linkRegex = MarkdownParserCache.shared.markdownLinkRegex {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = linkRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        // Remove fenced code markers, heading hashes, bold/italic/code markers
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") && !$0.hasPrefix("~~~") && !isDivider($0) }
            .map { line -> String in
                var s = line
                while s.hasPrefix("#") { s.removeFirst() }
                if s.hasPrefix(">") { s.removeFirst() }
                s = s.trimmingCharacters(in: .whitespaces)
                if let bullet = parseBulletItem(s) {
                    s = bullet
                } else if let ordered = parseOrderedItem(s) {
                    s = "\(ordered.marker) \(ordered.text)"
                }
                return s
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "__", with: "")
                    .replacingOccurrences(of: "`", with: "")
            }
        let result = lines.joined(separator: " ")
        MarkdownParserCache.shared.storeSummary(result, for: raw)
        return result
    }

    /// Pre-parses recent narrative blocks off the main thread so opening a prefetched chat renders at 0ms parse cost.
    public static func prewarm(turns: [SessionTurn], maxTurns: Int = 8) {
        let recent = Array(turns.suffix(maxTurns))
        guard !recent.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for turn in recent {
                for event in turn.events where event.kind == "assistant" || event.kind == "commentary" {
                    let trimmed = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        _ = parseBlocks(event.text)
                    }
                }
            }
        }
    }

    // MARK: - Line Matchers

    private static func openingFence(in trimmed: String) -> (char: Character, length: Int, language: String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let rest = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
        // A single-line inline code span like ```foo``` is not a fenced block
        if first == "`" && rest.contains("`") { return nil }
        let lang = rest.isEmpty ? nil : rest.split(separator: " ").first.map(String.init)
        return (first, count, lang)
    }

    private static func isClosingFence(_ trimmed: String, char: Character, minLength: Int) -> Bool {
        guard trimmed.count >= minLength else { return false }
        return trimmed.allSatisfy { $0 == char }
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3, let first = stripped.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return stripped.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard hashes >= 1 && hashes <= 6 else { return nil }
        let after = trimmed.dropFirst(hashes)
        guard after.first == " " || after.first == "\t" else { return nil }
        let text = after.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    private static func parseBulletItem(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ ", "• "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func parseOrderedItem(_ trimmed: String) -> ArmilOrderedListItem? {
        let digits = trimmed.prefix(while: { $0.isNumber })
        guard !digits.isEmpty && digits.count <= 3 else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard let delim = rest.first, delim == "." || delim == ")" else { return nil }
        let afterDelim = rest.dropFirst()
        guard afterDelim.first == " " || afterDelim.first == "\t" else { return nil }
        let content = afterDelim.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return ArmilOrderedListItem(marker: "\(digits).", text: content)
    }

    private static func isIndentedContinuation(_ rawLine: String) -> Bool {
        rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t")
    }

    private static func isBlockStart(_ trimmed: String) -> Bool {
        if openingFence(in: trimmed) != nil { return true }
        if isDivider(trimmed) { return true }
        if parseHeading(trimmed) != nil { return true }
        if trimmed.hasPrefix(">") { return true }
        if parseBulletItem(trimmed) != nil { return true }
        if parseOrderedItem(trimmed) != nil { return true }
        return false
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard c.contains("-") else { return false }
            return c.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
