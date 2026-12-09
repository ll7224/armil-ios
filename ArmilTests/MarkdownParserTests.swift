import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

final class MarkdownParserTests: XCTestCase {
    func testParsesHeadingsListsCodeQuotesTablesAndDividers() {
        let md = """
        ### 本次改动

        这是第一段说明。

        1. **回复正文被一起折进去了**（[FoldableTurnRow.swift](file:///Users/Apple/.agent-os/worktrees/armil/Armil/Features/Chat/FoldableTurnRow.swift)）
        2. **发送中 / 报错不可见**

        - 第一条要点
        - 第二条要点

        > 引用提示

        ---

        ```swift
        let x = 1
        print(x)
        ```

        | 字段 | 说明 |
        | --- | --- |
        | `canAccept` | 服务端验收许可 |
        """

        let blocks = ArmilMarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 8)
        XCTAssertEqual(blocks[0], .heading(level: 3, text: "本次改动"))
        XCTAssertEqual(blocks[1], .paragraph(text: "这是第一段说明。"))
        XCTAssertEqual(
            blocks[2],
            .orderedList(items: [
                ArmilOrderedListItem(
                    marker: "1.",
                    text: "**回复正文被一起折进去了**（[FoldableTurnRow.swift](file:///Users/Apple/.agent-os/worktrees/armil/Armil/Features/Chat/FoldableTurnRow.swift)）"
                ),
                ArmilOrderedListItem(marker: "2.", text: "**发送中 / 报错不可见**")
            ])
        )
        XCTAssertEqual(blocks[3], .bulletList(items: ["第一条要点", "第二条要点"]))
        XCTAssertEqual(blocks[4], .blockquote(text: "引用提示"))
        XCTAssertEqual(blocks[5], .divider)
        XCTAssertEqual(blocks[6], .codeBlock(language: "swift", code: "let x = 1\nprint(x)"))
        XCTAssertEqual(blocks[7], .table(headers: ["字段", "说明"], rows: [["`canAccept`", "服务端验收许可"]]))
    }

    func testSanitizesMacFileLinksIntoInlineCodeWhileKeepingWebLinks() {
        let input = "修改了 [LiveChatView.swift](file:///Users/Apple/code/LiveChatView.swift#L10-L20) 与 [文档](https://example.com/docs)。"
        let sanitized = ArmilMarkdownParser.sanitizeInlineMarkdown(input)
        XCTAssertEqual(sanitized, "修改了 `LiveChatView.swift` 与 [文档](https://example.com/docs)。")
    }

    func testPlainSummaryStripsMarkdownNoiseForSingleLinePreviews() {
        let input = """
        ### 验证结果
        1. **全部通过**（[AppState.swift](file:///Users/Apple/AppState.swift)）
        - 已安装 `Armil.app`
        """
        let summary = ArmilMarkdownParser.plainSummary(input)
        XCTAssertEqual(summary, "验证结果 1. 全部通过（AppState.swift） 已安装 Armil.app")
        // Second call hits NSCache and returns identical normalized summary
        XCTAssertEqual(ArmilMarkdownParser.plainSummary(input), summary)

        // Prewarm parses recent narrative blocks safely without mutating turn content
        let turn = SessionTurn(round: 1, summary: "R1", events: [
            TurnEventItem(id: "c1", kind: "commentary", text: "### 进度\n正在执行测试"),
            TurnEventItem(id: "a1", kind: "assistant", text: input)
        ])
        ArmilMarkdownParser.prewarm(turns: [turn])
        XCTAssertEqual(ArmilMarkdownParser.parseBlocks(input).count, 3)
    }
}
