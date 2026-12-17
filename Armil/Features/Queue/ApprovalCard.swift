#if canImport(SwiftUI)
import SwiftUI

/// Pending Tool Approval card (`docs/SPEC.md` M-IOS-02):
/// - Stop-red tag + monospace command block + Center-Origin Slide-to-Confirm Rail.
/// - Right slide approves (`decision: "allow"`).
/// - Left slide reveals inline Deny composer with optional rejection reason (rejecting keeps session running).
public struct ApprovalCard: View {
    @Environment(\.armilLanguage) private var lang
    public let session: CockpitSession
    public let approval: PendingApproval
    public let tagLabel: String?
    public let contextSubtitle: String?
    public let showOpenChatButton: Bool
    public let isDisabled: Bool
    public let isBusy: Bool
    public let onApprove: () -> Void
    public let onDeny: (String?) -> Void
    public let onOpenChat: () -> Void

    @State private var showDenyComposer = false
    @State private var denyReason = ""

    public init(
        session: CockpitSession,
        approval: PendingApproval,
        tagLabel: String? = nil,
        contextSubtitle: String? = nil,
        showOpenChatButton: Bool = true,
        isDisabled: Bool,
        isBusy: Bool = false,
        onApprove: @escaping () -> Void,
        onDeny: @escaping (String?) -> Void,
        onOpenChat: @escaping () -> Void
    ) {
        self.session = session
        self.approval = approval
        self.tagLabel = tagLabel
        self.contextSubtitle = contextSubtitle
        self.showOpenChatButton = showOpenChatButton
        self.isDisabled = isDisabled
        self.isBusy = isBusy
        self.onApprove = onApprove
        self.onDeny = onDeny
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
            HStack(spacing: ArmilSpacing.xs) {
                ArmilTag(tagLabel ?? lang.t("待审批", "Approval"), tone: .stop)
                ArmilTag(session.callsign, tone: .neutral)
                Spacer()
                if showOpenChatButton {
                    Button(action: onOpenChat) {
                        HStack(spacing: 4) {
                            Text(lang.t("对话", "Chat"))
                                .font(ArmilTypography.bodyMedium)
                            Reicon("arrow.up.right", color: ArmilColors.textSecondary)
                        }
                        .foregroundStyle(ArmilColors.textSecondary)
                        .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)

                Text(contextSubtitle ?? "\(session.projectName) · \(approval.toolName)")
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }

            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                        if let summary = approval.summary, !summary.isEmpty {
                            Text(summary)
                                .font(ArmilTypography.bodyLg)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !approval.safetyHits.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(approval.safetyHits.enumerated()), id: \.offset) { _, hit in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            ArmilTag(hit.label.isEmpty ? hit.code : hit.label, tone: .stop)
                                            if let target = hit.matchedTarget, !target.isEmpty {
                                                Text(target)
                                                    .font(ArmilTypography.code)
                                                    .foregroundStyle(ArmilColors.stop)
                                                    .lineLimit(1)
                                            }
                                        }
                                        if !hit.reason.isEmpty {
                                            Text(hit.reason)
                                                .font(ArmilTypography.body)
                                                .foregroundStyle(ArmilColors.textPrimary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                            .padding(ArmilSpacing.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                        }

                        if let command = approval.command, !command.isEmpty {
                            Text(command)
                                .font(ArmilTypography.code)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(ArmilSpacing.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(ArmilSpacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.canvas)
            )

            if showDenyComposer {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    Text(lang.t("拒绝原因（可选 — 拒绝后会话会继续运行）", "Rejection reason (optional — session stays running)"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)

                    TextField(lang.t("说明希望 Agent 改做什么…", "Explain what to do instead…"), text: $denyReason, axis: .vertical)
                        .font(ArmilTypography.body)
                        .lineLimit(2...4)
                        .padding(ArmilSpacing.sm)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )

                    HStack(spacing: ArmilSpacing.sm) {
                        Button {
                            showDenyComposer = false
                            denyReason = ""
                        } label: {
                            Text(lang.t("取消", "Cancel"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            let reason = denyReason
                            showDenyComposer = false
                            denyReason = ""
                            onDeny(reason)
                        } label: {
                            Text(lang.t("确认拒绝", "Confirm Deny"))
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.onStop)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.stop)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isDisabled)
                    }
                }
            } else {
                ConfirmRail(
                    leftLabel: lang.t("拒绝", "Deny"),
                    rightLabel: lang.t("批准", "Approve"),
                    leftIsDestructive: true,
                    isDisabled: isDisabled,
                    isBusy: isBusy,
                    onRightConfirm: onApprove,
                    onLeftConfirm: {
                        showDenyComposer = true
                    }
                )
            }
        }
        .padding(ArmilSpacing.md)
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
