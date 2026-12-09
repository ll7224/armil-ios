#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private final class AttributedStringCacheBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) {
        self.value = value
    }
}

private final class InlineMarkdownRenderCache: @unchecked Sendable {
    static let shared = InlineMarkdownRenderCache()
    private let cache: NSCache<NSString, AttributedStringCacheBox> = {
        let c = NSCache<NSString, AttributedStringCacheBox>()
        c.countLimit = 512
        return c
    }()

    func value(forKey key: String) -> AttributedString? {
        cache.object(forKey: key as NSString)?.value
    }

    func store(_ value: AttributedString, forKey key: String) {
        cache.setObject(AttributedStringCacheBox(value), forKey: key as NSString)
    }
}

/// Native Swiss-editorial Markdown renderer for Armil iOS (`DESIGN.md` compliant):
/// - Strictly 90/10 monochrome + `#1F5FAE` accent, zero gradients, zero shadows.
/// - Renders headings, paragraphs, ordered/unordered lists, fenced code blocks with copy,
///   blockquotes, GFM tables, and inline bold/italic/code/links.
/// - Rewrites Mac-local `file://` links into crisp inline code badges so raw host paths never leak.
public struct ArmilMarkdownView: View, Equatable {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    public let markdown: String
    public let compact: Bool

    public init(_ markdown: String, compact: Bool = false) {
        self.markdown = markdown
        self.compact = compact
    }

    public nonisolated static func == (lhs: ArmilMarkdownView, rhs: ArmilMarkdownView) -> Bool {
        lhs.markdown == rhs.markdown && lhs.compact == rhs.compact
    }

    public var body: some View {
        let blocks = ArmilMarkdownParser.parseBlocks(markdown)
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: ArmilMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineMarkdownText(
                text,
                baseFont: level <= 2 ? ArmilTypography.title : ArmilTypography.bodyLgMedium,
                baseColor: ArmilColors.textPrimary
            )
            .padding(.top, compact ? (level <= 2 ? 6 : 4) : (level <= 2 ? 10 : 6))

        case .paragraph(let text):
            inlineMarkdownText(
                text,
                baseFont: compact ? ArmilTypography.body : ArmilTypography.bodyLg,
                baseColor: ArmilColors.textPrimary
            )

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(compact ? ArmilTypography.bodyMedium : ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(width: 12, alignment: .center)

                        inlineMarkdownText(
                            item,
                            baseFont: compact ? ArmilTypography.body : ArmilTypography.bodyLg,
                            baseColor: ArmilColors.textPrimary
                        )
                    }
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text(item.marker)
                            .font(compact ? ArmilTypography.bodyMedium : ArmilTypography.bodyLgMedium)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minWidth: 20, alignment: .leading)

                        inlineMarkdownText(
                            item.text,
                            baseFont: compact ? ArmilTypography.body : ArmilTypography.bodyLg,
                            baseColor: ArmilColors.textPrimary
                        )
                    }
                }
            }

        case .codeBlock(let language, let code):
            MarkdownCodeBlockView(language: language, code: code)

        case .blockquote(let text):
            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(ArmilColors.border)
                    .frame(width: 3)
                inlineMarkdownText(
                    text,
                    baseFont: compact ? ArmilTypography.body : ArmilTypography.bodyLg,
                    baseColor: ArmilColors.textSecondary
                )
            }
            .padding(.vertical, 2)

        case .table(let headers, let rows):
            MarkdownTableBlockView(headers: headers, rows: rows)

        case .divider:
            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func inlineMarkdownText(_ raw: String, baseFont: Font, baseColor: Color) -> some View {
        let cacheKey = "\(dynamicTypeSize)|\(raw)"
        let styled: AttributedString
        if let cached = InlineMarkdownRenderCache.shared.value(forKey: cacheKey) {
            styled = cached
        } else {
            let sanitized = ArmilMarkdownParser.sanitizeInlineMarkdown(raw)
            let built = Self.makeAttributedString(sanitized)
            InlineMarkdownRenderCache.shared.store(built, forKey: cacheKey)
            styled = built
        }
        return Text(styled)
            .font(baseFont)
            .foregroundStyle(baseColor)
            .tint(ArmilColors.accent)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func makeAttributedString(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var attributed = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }

        // Style inline code spans cleanly with optically-matched monospace font & subtle neutral pill background
        for run in attributed.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attributed[run.range].font = ArmilTypography.codeInline
                attributed[run.range].backgroundColor = ArmilColors.surface
                attributed[run.range].foregroundColor = ArmilColors.accent
            }
            if run.link != nil {
                attributed[run.range].foregroundColor = ArmilColors.accent
                attributed[run.range].underlineStyle = .single
            }
        }
        return attributed
    }
}

private struct MarkdownCodeBlockView: View {
    @Environment(\.armilLanguage) private var lang
    let language: String?
    let code: String

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ArmilSpacing.xs) {
                Text((language?.isEmpty == false ? language! : "code").lowercased())
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
                Button {
                    ArmilHaptics.tap()
                    #if canImport(UIKit)
                    UIPasteboard.general.string = code
                    #endif
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(copied ? lang.t("已复制", "Copied") : lang.t("复制", "Copy"))
                            .font(ArmilTypography.body)
                    }
                    .foregroundStyle(copied ? ArmilColors.accent : ArmilColors.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.armilPress)
            }
            .padding(.horizontal, ArmilSpacing.sm)
            .padding(.vertical, 6)
            .background(ArmilColors.surfaceHover)

            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(ArmilTypography.code)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .textSelection(.enabled)
                    .padding(ArmilSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(ArmilColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }
}

private struct MarkdownTableBlockView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        Text(ArmilMarkdownParser.plainSummary(header))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .frame(minWidth: 96, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                .background(ArmilColors.surfaceHover)

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    HStack(spacing: 0) {
                        ForEach(0..<max(headers.count, row.count), id: \.self) { col in
                            let cell = col < row.count ? row[col] : ""
                            Text(ArmilMarkdownParser.plainSummary(cell))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .frame(minWidth: 96, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                        }
                    }
                    .background(rowIdx.isMultiple(of: 2) ? Color.clear : ArmilColors.canvas.opacity(0.65))
                }
            }
            .background(ArmilColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
        }
    }
}
#endif
