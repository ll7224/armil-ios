#if canImport(SwiftUI)
import SwiftUI

/// Relative/compact time formatter shared across Queue, Sidebar, and Archive cards.
/// Reuses static `ISO8601DateFormatter` / `DateFormatter` instances and a bounded parsed-Date cache
/// so scrolling long session lists performs zero formatter allocations.
@MainActor
public enum ArmilDateFormatting {
    private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let hhmmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let mmddFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()

    private static var parsedDateCache: [String: Date] = [:]

    private static func parseISO(_ isoString: String) -> Date? {
        if let cached = parsedDateCache[isoString] {
            return cached
        }
        guard let date = isoWithFraction.date(from: isoString) ?? isoStandard.date(from: isoString) else {
            return nil
        }
        if parsedDateCache.count >= 256 {
            parsedDateCache.removeAll(keepingCapacity: true)
        }
        parsedDateCache[isoString] = date
        return date
    }

    public static func shortLabel(from isoString: String?, language: ArmilLanguage = ArmilLanguageStore.current) -> String? {
        guard let isoString, !isoString.isEmpty else { return nil }
        guard let date = parseISO(isoString) else {
            return nil
        }
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 60 { return language.t("刚刚", "Just now") }
        if elapsed < 3600 {
            let mins = Int(elapsed / 60)
            return language.t("\(mins)m 前", "\(mins)m ago")
        }
        if Calendar.current.isDateInToday(date) {
            let t = hhmmFormatter.string(from: date)
            return language.t("今天 \(t)", "Today \(t)")
        }
        if Calendar.current.isDateInYesterday(date) {
            let t = hhmmFormatter.string(from: date)
            return language.t("昨天 \(t)", "Yesterday \(t)")
        }
        return mmddFormatter.string(from: date)
    }
}

/// Ready for Review Focus Card (`docs/SPEC.md` M-IOS-02 & `DESIGN.md` §3 flat single-layer discipline):
/// - Clean outer Focus surface with borderless inset conclusion pane (no double-nested bordered boxes).
/// - Single-row Diff strip with tabular accent/stop stats and bottom-anchored `ConfirmRail` guarded by `canAccept`.
public struct ReviewCard: View {
    @Environment(\.armilLanguage) private var lang
    public let session: CockpitSession
    public let isDisabled: Bool
    public let isBusy: Bool
    public let onOpenChat: () -> Void
    public let onOpenDiff: () -> Void
    public let onAccept: () -> Void
    public let onFollowUp: () -> Void

    public init(
        session: CockpitSession,
        isDisabled: Bool,
        isBusy: Bool = false,
        onOpenChat: @escaping () -> Void = {},
        onOpenDiff: @escaping () -> Void,
        onAccept: @escaping () -> Void,
        onFollowUp: @escaping () -> Void
    ) {
        self.session = session
        self.isDisabled = isDisabled
        self.isBusy = isBusy
        self.onOpenChat = onOpenChat
        self.onOpenDiff = onOpenDiff
        self.onAccept = onAccept
        self.onFollowUp = onFollowUp
    }

    public var body: some View {
        let gate = SessionPolicy.canAccept(session: session)
        let summary = session.diffSummary ?? DiffSummary()
        let timeLabel = ArmilDateFormatting.shortLabel(from: session.updatedAt, language: lang)

        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            // Top Meta Row
            HStack(spacing: ArmilSpacing.xs) {
                ArmilTag(lang.t("待验收", "Review"), tone: .accent)
                ArmilTag(session.callsign, tone: .neutral)
                Spacer()
                let rightMeta = [session.workspaceMode.displayTitle, timeLabel]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                Text(rightMeta)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                    .lineLimit(1)
            }

            // Title & Project / Model
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)

                let subMeta = [session.projectName, session.model]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !subMeta.isEmpty {
                    Text(subMeta)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                }
            }

            // Latest Conclusion Reading Pane (flat borderless canvas inset inside surface card)
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                HStack {
                    let roundNum = session.turns.last?.round ?? session.turns.count
                    Text(session.turns.isEmpty
                         ? lang.t("最新结论", "Latest Conclusion")
                         : lang.t("最新结论 · 第 \(roundNum) 轮", "Conclusion · Round \(roundNum)"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Spacer()
                    let turnCount = max(1, session.turns.count)
                    Text(lang.t("共 \(turnCount) 轮", "\(turnCount) \(turnCount == 1 ? "turn" : "turns")"))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                }

                ScrollView {
                    ArmilMarkdownView(
                        session.latestAssistantPreview ?? lang.t(
                            "本轮任务已完成，点击下方查看完整对话或改动详情。",
                            "This turn is complete. Open full chat or diff details below."
                        ),
                        compact: true
                    )
                    .equatable()
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)

                HStack {
                    Spacer()
                    Button {
                        ArmilHaptics.tap()
                        onOpenChat()
                    } label: {
                        HStack(spacing: 4) {
                            Text(lang.t("查看完整对话", "Open Full Chat"))
                                .font(ArmilTypography.bodyMedium)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(ArmilColors.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                .fill(ArmilColors.accentSoft)
                        )
                    }
                    .buttonStyle(.armilPress)
                }
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.canvas)
            )

            // Compact Single-Row Diff Strip (flat inset without redundant double border)
            Button {
                ArmilHaptics.tap()
                onOpenDiff()
            } label: {
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("doc.text.magnifyingglass", color: ArmilColors.textPrimary)
                    Text(lang.t("\(summary.filesChanged) 个文件改动", "\(summary.filesChanged) files changed"))
                        .font(ArmilTypography.bodyMedium)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textPrimary)

                    HStack(spacing: 6) {
                        Text("+\(summary.insertions)")
                            .foregroundStyle(summary.insertions > 0 ? ArmilColors.accent : ArmilColors.textSecondary)
                        Text("-\(summary.deletions)")
                            .foregroundStyle(summary.deletions > 0 ? ArmilColors.stop : ArmilColors.textSecondary)
                    }
                    .font(ArmilTypography.code)
                    .monospacedDigit()

                    Spacer()
                    Text(lang.t("改动", "Diff"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.accent)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ArmilColors.accent)
                }
                .padding(.horizontal, ArmilSpacing.sm)
                .frame(minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.canvas)
                )
            }
            .buttonStyle(.armilPress)

            // Pinned Bottom ConfirmRail or Exact Block Reason
            switch gate {
            case .allowed:
                ConfirmRail(
                    leftLabel: lang.t("继续追问", "Follow up"),
                    rightLabel: lang.t("接受", "Accept"),
                    leftIsDestructive: false,
                    isDisabled: isDisabled,
                    isBusy: isBusy,
                    onRightConfirm: onAccept,
                    onLeftConfirm: onFollowUp
                )
            case .blocked(let reason):
                let isDeliveryGap = session.collaboration?.hasDeliveryGap == true
                VStack(alignment: .leading, spacing: 6) {
                    if isDeliveryGap {
                        ArmilTag(lang.t("交付缺口 · 暂不可验收", "Delivery Gap · Cannot Accept"), tone: .stop)
                    }
                    Text(reason)
                        .font(ArmilTypography.body)
                        .foregroundStyle(isDeliveryGap ? ArmilColors.stop : ArmilColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(isDeliveryGap ? ArmilColors.stopSoft : ArmilColors.canvas)
                )
            }
        }
        .padding(ArmilSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }
}

/// Waiting Reply Focus Card (for `waiting_question` sessions without structured chip options).
/// Uses strictly neutral surface — never warning red (`DESIGN.md` §1).
public struct WaitingReplyCard: View {
    @Environment(\.armilLanguage) private var lang
    public let session: CockpitSession
    public let onReplyInChat: () -> Void

    public init(session: CockpitSession, onReplyInChat: @escaping () -> Void) {
        self.session = session
        self.onReplyInChat = onReplyInChat
    }

    public var body: some View {
        let timeLabel = ArmilDateFormatting.shortLabel(from: session.updatedAt, language: lang)

        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            HStack(spacing: ArmilSpacing.xs) {
                ArmilTag(lang.t("待回答", "Reply Needed"), tone: .neutral)
                ArmilTag(session.callsign, tone: .neutral)
                Spacer()
                let rightMeta = [session.workspaceMode.displayTitle, timeLabel]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                Text(rightMeta)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)

                let subMeta = [session.projectName, session.model]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !subMeta.isEmpty {
                    Text(subMeta)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                }
            }

            // Latest Question / Prompt Preview Pane (borderless canvas inset)
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                Text(lang.t("等待你的回复", "Waiting for your reply"))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textSecondary)

                ScrollView {
                    ArmilMarkdownView(
                        session.latestAssistantPreview ?? lang.t(
                            "Agent 正在等待你的进一步回复或确认。",
                            "Agent is waiting for your reply or confirmation."
                        ),
                        compact: true
                    )
                    .equatable()
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.canvas)
            )

            Button {
                ArmilHaptics.tap()
                onReplyInChat()
            } label: {
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("bubble.left.and.text.bubble.right", color: ArmilColors.onAccent)
                    Text(lang.t("进入对话回复", "Reply in Chat"))
                        .font(ArmilTypography.bodyLgMedium)
                }
                .foregroundStyle(ArmilColors.onAccent)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.accent)
                )
            }
            .buttonStyle(.armilPress)
        }
        .padding(ArmilSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                .strokeBorder(ArmilColors.border, lineWidth: 1)
        )
    }
}
#endif
