#if canImport(SwiftUI)
import SwiftUI

/// Worktree-only **Apply to Local** confirmation & single-use receipt (`docs/SPEC.md` M-IOS-05):
/// - `Local` sessions NEVER render `HEAD..worktree` or Apply to Local.
/// - `Worktree` sessions expose Apply only when non-running, gated by inline 2-step confirmation.
public struct WorktreeApplyConfirm: View {
    @Environment(\.armilLanguage) private var lang
    public let session: CockpitSession
    public let isDisabled: Bool
    public let isApplying: Bool
    public let receipt: WorktreeApplyReceipt?
    public let onApply: () -> Void

    public init(
        session: CockpitSession,
        isDisabled: Bool,
        isApplying: Bool,
        receipt: WorktreeApplyReceipt?,
        onApply: @escaping () -> Void
    ) {
        self.session = session
        self.isDisabled = isDisabled
        self.isApplying = isApplying
        self.receipt = receipt
        self.onApply = onApply
    }

    public var body: some View {
        let gate = SessionPolicy.worktreeApplyGate(session: session)
        switch gate {
        case .hidden:
            EmptyView()

        case .alreadyApplied:
            HStack(spacing: ArmilSpacing.xs) {
                Reicon("checkmark.circle", color: ArmilColors.accent)
                Text(receipt?.message ?? lang.t("Worktree 改动已应用到本地仓库。", "Worktree changes applied to local repository."))
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
            }
            .padding(ArmilSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.accentSoft)
            )

        case .blocked(let reason):
            HStack(spacing: ArmilSpacing.xs) {
                ArmilTag("HEAD..worktree", tone: .neutral)
                Text(reason)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
            }
            .padding(ArmilSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )

        case .allowed:
            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                HStack {
                    ArmilTag("HEAD..worktree", tone: .neutral)
                    Spacer()
                }
                TwoStepConfirmButton(
                    title: lang.t("应用到本地", "Apply to Local"),
                    confirmTitle: lang.t("再次点击确认应用 Worktree 改动", "Tap Again to Apply Worktree Diff"),
                    isDestructive: false,
                    isDisabled: isDisabled,
                    isBusy: isApplying,
                    action: onApply
                )
            }
            .padding(ArmilSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(ArmilColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            )
        }
    }
}
#endif
