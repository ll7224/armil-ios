#if canImport(SwiftUI)
import SwiftUI

/// Swiss-editorial monochrome skeleton shown while a session's conversation turns are loading
/// (`DESIGN.md` compliant: zero gradients, zero drop shadows, 4pt grid, Reduce Motion aware).
/// Immediately displays known session metadata (title, project, latest preview) so tapping a
/// session NEVER presents a blank canvas or misleading "No turns yet" copy.
public struct ChatLoadingSkeletonView: View {
    @Environment(\.armilLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let session: CockpitSession?

    @State private var pulseDimmed = false
    @State private var showSlowHint = false

    public init(session: CockpitSession?) {
        self.session = session
    }

    public var body: some View {
        let opacity: Double = reduceMotion ? 0.72 : (pulseDimmed ? 0.42 : 0.85)

        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
            // 1. Immediate Session Context Card (zero blank screen even at frame 0)
            if let session {
                VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                    HStack(spacing: ArmilSpacing.xs) {
                        ArmilTag(session.callsign, tone: .neutral)
                        if !session.projectName.isEmpty {
                            Text(session.projectName)
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(lang.t("加载中", "Loading"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.accent)
                        }
                    }

                    Text(session.title)
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.textPrimary)
                        .lineLimit(2)

                    if let preview = session.latestAssistantPreview, !preview.isEmpty {
                        Text(ArmilMarkdownParser.plainSummary(preview))
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .lineLimit(3)
                            .padding(.top, 2)
                    }
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )
            } else {
                HStack(spacing: ArmilSpacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lang.t("正在从 Mac 加载会话…", "Loading session from Mac…"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            // 2. Conversational Turn Skeleton (matches FoldableTurnRow geometry)
            VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                // Round divider
                HStack(spacing: ArmilSpacing.xs) {
                    skeletonBar(width: 48, height: 12)
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)
                }

                // Right-aligned user message bubble placeholder
                HStack {
                    Spacer(minLength: 72)
                    VStack(alignment: .leading, spacing: 8) {
                        skeletonBar(width: 196, height: 14, tint: ArmilColors.accent.opacity(0.16))
                        skeletonBar(width: 132, height: 14, tint: ArmilColors.accent.opacity(0.12))
                    }
                    .padding(.horizontal, ArmilSpacing.sm)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.accentSoft)
                    )
                }

                // Collapsed steps crease placeholder
                HStack(spacing: ArmilSpacing.xs) {
                    skeletonBar(width: 16, height: 14)
                    skeletonBar(width: 112, height: 14)
                    Spacer()
                    skeletonBar(width: 16, height: 12)
                }
                .padding(.horizontal, ArmilSpacing.sm)
                .frame(minHeight: 40)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )

                // Assistant reply paragraph lines placeholder
                VStack(alignment: .leading, spacing: 10) {
                    skeletonBar(height: 15)
                    skeletonBar(height: 15)
                    skeletonBar(width: 240, height: 15)
                }
                .padding(.top, 4)

                // Assistant code block placeholder
                VStack(alignment: .leading, spacing: 8) {
                    skeletonBar(width: 68, height: 12)
                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)
                    skeletonBar(width: 220, height: 13)
                    skeletonBar(width: 168, height: 13)
                }
                .padding(ArmilSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                )
            }
            .opacity(opacity)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.95).repeatForever(autoreverses: true),
                value: pulseDimmed
            )

            // 3. Reassuring status cue (escalates gently if Mac Core takes > 2.5s on large history)
            HStack(spacing: ArmilSpacing.xs) {
                ProgressView()
                    .controlSize(.small)
                Text(
                    showSlowHint
                        ? lang.t("该会话轮次较多，正在拉取完整对话…", "Large session history — fetching full turns…")
                        : lang.t("正在从 Mac 同步对话记录…", "Syncing conversation from Mac…")
                )
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
                Spacer()
            }
            .padding(.top, 4)
        }
        .padding(.vertical, ArmilSpacing.xs)
        .onAppear {
            if !reduceMotion {
                pulseDimmed = true
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled {
                showSlowHint = true
            }
        }
    }

    private func skeletonBar(
        width: CGFloat? = nil,
        height: CGFloat,
        tint: Color = ArmilColors.surfaceHover
    ) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(tint)
            .frame(maxWidth: width ?? .infinity, alignment: .leading)
            .frame(width: width, height: height)
    }
}
#endif
