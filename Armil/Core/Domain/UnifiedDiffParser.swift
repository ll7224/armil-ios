import Foundation

/// Pure-Swift unified diff parser (`git diff` & single-file patch formats).
/// Allows `StageDiffsResponse` & `DiffFileEntry` to render both pre-structured hunks
/// and raw unified diff strings returned by Mac Core (`GET /api/v1/stages/:stageId/diffs`).
public enum UnifiedDiffParser {
    /// Parses a multi-file `git diff` / unified diff string into `[DiffFileEntry]`.
    public static func parseMultiFileDiff(_ raw: String) -> [DiffFileEntry] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var entries: [DiffFileEntry] = []
        var currentPath: String?
        var currentStatus = "modified"
        var currentLines: [String] = []

        func flushCurrent() {
            guard let path = currentPath, !path.isEmpty else { return }
            let parsed = parseSingleFileHunks(from: currentLines)
            entries.append(
                DiffFileEntry(
                    path: path,
                    status: currentStatus,
                    insertions: parsed.insertions,
                    deletions: parsed.deletions,
                    hunks: parsed.hunks
                )
            )
            currentPath = nil
            currentStatus = "modified"
            currentLines = []
        }

        for line in lines {
            if line.hasPrefix("diff --git ") {
                flushCurrent()
                currentPath = extractPathFromDiffGitHeader(line)
                continue
            }
            if line.hasPrefix("new file mode ") {
                currentStatus = "added"
                continue
            }
            if line.hasPrefix("deleted file mode ") {
                currentStatus = "deleted"
                continue
            }
            if line.hasPrefix("rename to ") {
                currentStatus = "renamed"
                let renamed = String(line.dropFirst("rename to ".count)).trimmingCharacters(in: .whitespaces)
                if !renamed.isEmpty { currentPath = renamed }
                continue
            }
            if line.hasPrefix("--- ") {
                if currentPath == nil {
                    let oldPath = cleanHeaderPath(String(line.dropFirst(4)))
                    if oldPath != "/dev/null" { currentPath = oldPath }
                }
                continue
            }
            if line.hasPrefix("+++ ") {
                let newPath = cleanHeaderPath(String(line.dropFirst(4)))
                if newPath == "/dev/null" {
                    currentStatus = "deleted"
                } else if !newPath.isEmpty {
                    currentPath = newPath
                }
                continue
            }
            if currentPath != nil {
                currentLines.append(line)
            }
        }
        flushCurrent()

        return entries
    }

    /// Parses a single-file unified patch string (containing one or more `@@ ... @@` hunks).
    public static func parseSingleFileHunks(_ rawPatch: String) -> (hunks: [DiffHunk], insertions: Int, deletions: Int) {
        let normalized = rawPatch
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return parseSingleFileHunks(from: normalized.components(separatedBy: "\n"))
    }

    public static func parseSingleFileHunks(from lines: [String]) -> (hunks: [DiffHunk], insertions: Int, deletions: Int) {
        var hunks: [DiffHunk] = []
        var totalInsertions = 0
        var totalDeletions = 0

        var currentHeader: String?
        var currentDiffLines: [DiffLine] = []
        var oldLine = 1
        var newLine = 1
        var hunkIndex = 0
        var lineCounter = 0

        func flushHunk() {
            guard let header = currentHeader else { return }
            hunks.append(
                DiffHunk(
                    id: "hunk-\(hunkIndex)-\(header)",
                    header: header,
                    lines: currentDiffLines
                )
            )
            hunkIndex += 1
            currentHeader = nil
            currentDiffLines = []
        }

        for line in lines {
            if line.hasPrefix("@@") {
                flushHunk()
                currentHeader = line
                let starts = parseHunkStartNumbers(line)
                oldLine = starts.oldStart
                newLine = starts.newStart
                continue
            }

            // Skip git metadata headers before first hunk
            guard currentHeader != nil else { continue }

            if line.hasPrefix("\\ No newline at end of file") {
                continue
            }
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                let content = String(line.dropFirst())
                currentDiffLines.append(
                    DiffLine(
                        id: "l-\(hunkIndex)-\(lineCounter)",
                        kind: .addition,
                        oldLineNumber: nil,
                        newLineNumber: newLine,
                        content: content
                    )
                )
                newLine += 1
                totalInsertions += 1
                lineCounter += 1
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                let content = String(line.dropFirst())
                currentDiffLines.append(
                    DiffLine(
                        id: "l-\(hunkIndex)-\(lineCounter)",
                        kind: .deletion,
                        oldLineNumber: oldLine,
                        newLineNumber: nil,
                        content: content
                    )
                )
                oldLine += 1
                totalDeletions += 1
                lineCounter += 1
            } else if line.hasPrefix(" ") {
                let content = String(line.dropFirst())
                currentDiffLines.append(
                    DiffLine(
                        id: "l-\(hunkIndex)-\(lineCounter)",
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        content: content
                    )
                )
                oldLine += 1
                newLine += 1
                lineCounter += 1
            } else if line.isEmpty {
                // Trailing empty split line at end of patch — ignore unless inside an active hunk with more lines
                continue
            } else {
                currentDiffLines.append(
                    DiffLine(
                        id: "l-\(hunkIndex)-\(lineCounter)",
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        content: line
                    )
                )
                oldLine += 1
                newLine += 1
                lineCounter += 1
            }
        }
        flushHunk()

        return (hunks, totalInsertions, totalDeletions)
    }

    /// Normalizes short git status codes (`M`, `A`, `D`, `R`) into readable status strings.
    public static func normalizeFileStatus(_ raw: String?) -> String {
        switch (raw ?? "modified").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "a", "add", "added", "new", "created": return "added"
        case "d", "del", "delete", "deleted", "removed": return "deleted"
        case "r", "ren", "rename", "renamed": return "renamed"
        default: return "modified"
        }
    }

    private static func extractPathFromDiffGitHeader(_ line: String) -> String? {
        // Format: `diff --git a/path/to/file b/path/to/file`
        let rest = String(line.dropFirst("diff --git ".count))
        if let range = rest.range(of: " b/") {
            return String(rest[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        let parts = rest.split(separator: " ", omittingEmptySubsequences: true)
        if let last = parts.last {
            return cleanHeaderPath(String(last))
        }
        return nil
    }

    private static func cleanHeaderPath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let tabIdx = s.firstIndex(of: "\t") {
            s = String(s[..<tabIdx])
        }
        if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        if s.hasPrefix("a/") || s.hasPrefix("b/") {
            s = String(s.dropFirst(2))
        }
        return s
    }

    private static func parseHunkStartNumbers(_ header: String) -> (oldStart: Int, newStart: Int) {
        // Format: `@@ -12,5 +14,7 @@ optional context`
        let pattern = #"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(location: 0, length: (header as NSString).length)),
              match.numberOfRanges >= 3,
              let oldRange = Range(match.range(at: 1), in: header),
              let newRange = Range(match.range(at: 2), in: header),
              let oldNum = Int(header[oldRange]),
              let newNum = Int(header[newRange]) else {
            return (1, 1)
        }
        return (oldNum, newNum)
    }
}
