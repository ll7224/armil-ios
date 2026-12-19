#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Conversational turn row modeled after Mac Desktop's interleaved timeline:
/// - Renders each round in strict chronological order so intermediate agent commentary/narration
///   reads naturally between compact collapsible action summaries (e.g. `读取了文件、运行了命令 ›`).
/// - Consecutive tool/system/thinking events fold per group by default and expand cleanly on tap
///   along an indented hairline rail without visual box clutter.
/// - Supports inline attachment previews, whole-message copy, and quote-reply into composer.
public struct FoldableTurnRow: View, Equatable {
    @Environment(\.armilLanguage) private var lang
    public let turn: SessionTurn
    public let isLatest: Bool
    public let isRunning: Bool
    public let actorLabels: [String: String]
    public let hostBucketKey: String
    public let onLoadAttachment: ((String) async -> DownloadedAttachment?)?
    public let onQuoteReply: ((String) -> Void)?

    @State private var expandedGroupIds: Set<String> = []
    @State private var copiedEventId: String?

    public nonisolated static func == (lhs: FoldableTurnRow, rhs: FoldableTurnRow) -> Bool {
        lhs.turn == rhs.turn
            && lhs.isLatest == rhs.isLatest
            && lhs.isRunning == rhs.isRunning
            && lhs.actorLabels == rhs.actorLabels
            && lhs.hostBucketKey == rhs.hostBucketKey
    }

    public init(
        turn: SessionTurn,
        isLatest: Bool,
        isRunning: Bool = false,
        actorLabels: [String: String] = [:],
        hostBucketKey: String = "default",
        onLoadAttachment: ((String) async -> DownloadedAttachment?)? = nil,
        onQuoteReply: ((String) -> Void)? = nil
    ) {
        self.turn = turn
        self.isLatest = isLatest
        self.isRunning = isRunning
        self.actorLabels = actorLabels
        self.hostBucketKey = hostBucketKey
        self.onLoadAttachment = onLoadAttachment
        self.onQuoteReply = onQuoteReply
    }

    public var body: some View {
        let segments = TurnTimelineBuilder.buildSegments(from: turn.events)
        let hasFinalAssistant = segments.contains {
            if case .assistant = $0 { return true }
            return false
        }
        let lastCommentaryId: String? = segments.reversed().compactMap {
            if case .commentary(let event) = $0 { return event.id }
            return nil
        }.first

        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            // Subtle Round Divider
            HStack(spacing: ArmilSpacing.xs) {
                Text(lang.t("第 \(turn.round) 轮", "Round \(turn.round)"))
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
                Rectangle()
                    .fill(ArmilColors.border)
                    .frame(height: 1)
            }
            .padding(.top, 4)

            // Chronologically interleaved user messages, collapsible action groups,
            // intermediate agent commentary, errors, and final Markdown reply.
            ForEach(segments) { segment in
                switch segment {
                case .user(let event):
                    userSegmentView(event)

                case .actionGroup(let group):
                    actionGroupView(group)

                case .commentary(let event):
                    let showTrailingActions = !hasFinalAssistant && !isRunning && event.id == lastCommentaryId
                    narrativeSegmentView(event, showActionBar: showTrailingActions)

                case .error(let event):
                    errorSegmentView(event)

                case .assistant(let event):
                    narrativeSegmentView(event, showActionBar: true)
                }
            }

            // Fallback if turn has no structured events (only summary string)
            if turn.events.isEmpty && !turn.summary.isEmpty {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    ArmilMarkdownView(turn.summary)
                        .padding(.vertical, 2)
                    messageActionRow(text: turn.summary, eventId: "summary-\(turn.round)")
                }
            }
        }
    }

    // MARK: - Segment Views

    @ViewBuilder
    private func userSegmentView(_ event: TurnEventItem) -> some View {
        let attachments = AttachmentLinkExtractor.resolvedAttachments(for: event)
        let sourceDeviceLabel: String? = {
            guard let actor = event.actor?.trimmingCharacters(in: .whitespacesAndNewlines), !actor.isEmpty else {
                return nil
            }
            if let mapped = actorLabels[actor]?.trimmingCharacters(in: .whitespacesAndNewlines), !mapped.isEmpty {
                return mapped
            }
            return nil
        }()
        VStack(alignment: .trailing, spacing: 6) {
            if let sourceDeviceLabel {
                HStack {
                    Spacer(minLength: ArmilSpacing.lg)
                    Text(lang.t("来自 \(sourceDeviceLabel)", "From \(sourceDeviceLabel)"))
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textSecondary)
                }
            }
            if !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack {
                    Spacer(minLength: ArmilSpacing.lg)
                    Text(event.text)
                        .font(ArmilTypography.bodyLg)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .textSelection(.enabled)
                        .padding(.horizontal, ArmilSpacing.sm)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.accentSoft)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.accent.opacity(0.18), lineWidth: 1)
                        )
                        .contextMenu {
                            Button {
                                copyText(event.text, eventId: event.id)
                            } label: {
                                Label(lang.t("复制", "Copy"), systemImage: "doc.on.doc")
                            }
                            if let onQuoteReply {
                                Button {
                                    onQuoteReply(event.text)
                                } label: {
                                    Label(lang.t("引用回复", "Quote Reply"), systemImage: "arrowshape.turn.up.left")
                                }
                            }
                        }
                }
            }

            if !attachments.isEmpty, let onLoadAttachment {
                InlineAttachmentStripView(
                    attachments: attachments,
                    alignTrailing: true,
                    hostBucketKey: hostBucketKey,
                    onLoadAttachment: onLoadAttachment
                )
            }
        }
    }

    @ViewBuilder
    private func actionGroupView(_ group: TurnActionGroup) -> some View {
        let isExpanded = expandedGroupIds.contains(group.id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                ArmilHaptics.selection()
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isExpanded {
                        expandedGroupIds.remove(group.id)
                    } else {
                        expandedGroupIds.insert(group.id)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: group.leadIconName)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(width: 16, alignment: .center)

                    Text(group.summaryTitle(language: lang))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)

                    if group.events.count >= 2 {
                        Text("· \(group.events.count)")
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.textSecondary.opacity(0.72))
                    }

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ArmilColors.textSecondary.opacity(0.75))

                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.summaryTitle(language: lang))

            if isExpanded {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(width: 1)
                        .padding(.leading, 7)
                        .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.events) { event in
                            expandedStepRow(event)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 4)
            }
        }
    }

    @ViewBuilder
    private func expandedStepRow(_ event: TurnEventItem) -> some View {
        let step = TurnTimelineBuilder.formattedStep(for: event, language: lang)
        let lowerKind = event.kind.lowercased()
        let isThinking = lowerKind == "thinking" || lowerKind == "thought" || lowerKind == "reasoning"

        HStack(alignment: .top, spacing: 8) {
            Image(systemName: step.icon)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ArmilColors.textSecondary)
                .frame(width: 14, alignment: .center)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = step.detail, !detail.isEmpty {
                    Text(detail)
                        .font(isThinking ? ArmilTypography.body : ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(isThinking ? 8 : 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func narrativeSegmentView(_ event: TurnEventItem, showActionBar: Bool) -> some View {
        let attachments = AttachmentLinkExtractor.resolvedAttachments(for: event)
        let hasText = !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
            if hasText {
                ArmilMarkdownView(event.text)
                    .equatable()
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button {
                            copyText(event.text, eventId: event.id)
                        } label: {
                            Label(lang.t("复制全文", "Copy Reply"), systemImage: "doc.on.doc")
                        }
                        if let onQuoteReply {
                            Button {
                                onQuoteReply(event.text)
                            } label: {
                                Label(lang.t("引用回复", "Quote Reply"), systemImage: "arrowshape.turn.up.left")
                            }
                        }
                    }
            }

            if !attachments.isEmpty, let onLoadAttachment {
                InlineAttachmentStripView(
                    attachments: attachments,
                    alignTrailing: false,
                    hostBucketKey: hostBucketKey,
                    onLoadAttachment: onLoadAttachment
                )
            }

            if showActionBar && hasText {
                messageActionRow(text: event.text, eventId: event.id)
            }
        }
    }

    @ViewBuilder
    private func errorSegmentView(_ event: TurnEventItem) -> some View {
        Text(event.text)
            .font(ArmilTypography.body)
            .foregroundStyle(ArmilColors.stop)
            .textSelection(.enabled)
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.stopSoft)
            )
    }

    // MARK: - Actions

    private func messageActionRow(text: String, eventId: String) -> some View {
        let isCopied = copiedEventId == eventId
        return HStack(spacing: ArmilSpacing.sm) {
            Button {
                copyText(text, eventId: eventId)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isCopied ? lang.t("已复制", "Copied") : lang.t("复制", "Copy"))
                        .font(ArmilTypography.body)
                }
                .foregroundStyle(isCopied ? ArmilColors.accent : ArmilColors.textSecondary)
                .frame(minHeight: 32)
            }
            .buttonStyle(.plain)

            if let onQuoteReply {
                Button {
                    ArmilHaptics.tap()
                    onQuoteReply(text)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowshape.turn.up.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(lang.t("引用", "Quote"))
                            .font(ArmilTypography.body)
                    }
                    .foregroundStyle(ArmilColors.textSecondary)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
    }

    private func copyText(_ text: String, eventId: String) {
        ArmilHaptics.tap()
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        copiedEventId = eventId
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedEventId == eventId {
                copiedEventId = nil
            }
        }
    }
}
#endif
