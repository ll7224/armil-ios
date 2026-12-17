#if canImport(SwiftUI)
import SwiftUI

/// Structured Multi-Question Card (`docs/SPEC.md` M-IOS-02 & M-IOS-03, `DESIGN.md` §1):
/// - Strictly neutral surface — NEVER warning red.
/// - Multi-question step pager, single-select chips, custom text override taking precedence over selected chip.
/// - Skip action and Submit calling `POST /api/v1/stages/:stageId/approvals/:requestId?attempt=N` with `answers`.
public struct QuestionCard: View {
    @Environment(\.armilLanguage) private var lang
    public let session: CockpitSession
    public let question: PendingQuestion
    public let isDisabled: Bool
    public let compactInline: Bool
    public let embedInDock: Bool
    public let onSubmit: ([String: String]) -> Void
    public let onSkip: () -> Void
    public let onOpenChat: (() -> Void)?

    @State private var stepIndex: Int = 0
    @State private var selectedChips: [String: String] = [:]
    @State private var customTexts: [String: String] = [:]
    @State private var measuredBodyHeight: CGFloat = 0

    public init(
        session: CockpitSession,
        question: PendingQuestion,
        isDisabled: Bool,
        compactInline: Bool = false,
        embedInDock: Bool = false,
        onSubmit: @escaping ([String: String]) -> Void,
        onSkip: @escaping () -> Void,
        onOpenChat: (() -> Void)? = nil
    ) {
        self.session = session
        self.question = question
        self.isDisabled = isDisabled
        self.compactInline = compactInline
        self.embedInDock = embedInDock
        self.onSubmit = onSubmit
        self.onSkip = onSkip
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        let items = question.questions
        let safeIndex = min(max(0, stepIndex), max(0, items.count - 1))

        VStack(alignment: .leading, spacing: embedInDock ? ArmilSpacing.sm : ArmilSpacing.md) {
            if !embedInDock {
                HStack(spacing: ArmilSpacing.xs) {
                    ArmilTag(lang.t("待回答", "Question"), tone: .neutral)
                    if !compactInline {
                        ArmilTag(session.callsign, tone: .neutral)
                    }
                    if items.count > 1 {
                        Text("\(safeIndex + 1) / \(items.count)")
                            .font(ArmilTypography.code)
                            .monospacedDigit()
                            .foregroundStyle(ArmilColors.textSecondary)
                    }
                    Spacer()
                    if let onOpenChat, !compactInline {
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
            } else if items.count > 1 {
                HStack {
                    Text(lang.t("问题 \(safeIndex + 1) / \(items.count)", "Question \(safeIndex + 1) of \(items.count)"))
                        .font(ArmilTypography.code)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                    Spacer()
                }
            }

            if !compactInline {
                Text(question.title ?? session.title)
                    .font(ArmilTypography.title)
                    .foregroundStyle(ArmilColors.textPrimary)
                    .lineLimit(2)
            }

            if !items.isEmpty {
                let current = items[safeIndex]
                ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                        if let header = current.header, !header.isEmpty, header != current.prompt {
                            Text(header)
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textSecondary)
                        }
                        Text(current.prompt)
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        if !current.options.isEmpty {
                            VStack(spacing: ArmilSpacing.xs) {
                                ForEach(current.options) { option in
                                    let isSelected = selectedChips[current.id] == option.label
                                        && (customTexts[current.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                                    Button {
                                        selectedChips[current.id] = option.label
                                        customTexts[current.id] = ""
                                    } label: {
                                        HStack(spacing: ArmilSpacing.sm) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(option.label)
                                                    .font(ArmilTypography.bodyMedium)
                                                    .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textPrimary)
                                                    .multilineTextAlignment(.leading)
                                                if let desc = option.description, !desc.isEmpty {
                                                    Text(desc)
                                                        .font(ArmilTypography.body)
                                                        .foregroundStyle(ArmilColors.textSecondary)
                                                        .multilineTextAlignment(.leading)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(isSelected ? ArmilColors.accent : ArmilColors.textSecondary)
                                        }
                                        .padding(.horizontal, ArmilSpacing.sm)
                                        .padding(.vertical, ArmilSpacing.xs)
                                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                                        .background(
                                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                .fill(isSelected ? ArmilColors.accentSoft : ArmilColors.canvas)
                                        )
                                        .overlay {
                                            if isSelected {
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .strokeBorder(ArmilColors.accent, lineWidth: 1)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isDisabled)
                                }
                            }
                        }

                        if current.allowCustomText || current.options.isEmpty {
                            let placeholder = current.options.isEmpty
                                ? lang.t("请输入回答…", "Type your answer…")
                                : lang.t("或输入自定义回答（优先生效）…", "Or type a custom answer (overrides chip)…")
                            let textBinding = Binding(
                                get: { customTexts[current.id] ?? "" },
                                set: { customTexts[current.id] = $0 }
                            )
                            Group {
                                if current.isSecret {
                                    SecureField(placeholder, text: textBinding)
                                } else {
                                    TextField(placeholder, text: textBinding, axis: .vertical)
                                        .lineLimit(1...4)
                                }
                            }
                            .font(ArmilTypography.body)
                            .padding(ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                            .disabled(isDisabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { measuredBodyHeight = proxy.size.height }
                                .onChange(of: proxy.size.height) { _, newHeight in
                                    measuredBodyHeight = newHeight
                                }
                        }
                    )
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: embedInDock ? (measuredBodyHeight > 0 ? min(measuredBodyHeight, 168) : nil) : nil)
                .frame(maxHeight: embedInDock ? 168 : .infinity)
            }

            HStack(spacing: ArmilSpacing.xs) {
                Button(action: onSkip) {
                    Text(lang.t("跳过", "Skip"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .padding(.horizontal, ArmilSpacing.md)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.canvas)
                        )
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)

                if items.count > 1 && safeIndex > 0 {
                    Button {
                        stepIndex = max(0, safeIndex - 1)
                    } label: {
                        Text(lang.t("上一题", "Back"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                            .padding(.horizontal, ArmilSpacing.sm)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.canvas)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if safeIndex < items.count - 1 {
                    Button {
                        stepIndex = min(items.count - 1, safeIndex + 1)
                    } label: {
                        Text(lang.t("下一题", "Next"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.onAccent)
                            .padding(.horizontal, ArmilSpacing.lg)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        onSubmit(resolvedAnswers(items: items))
                    } label: {
                        Text(lang.t("提交", "Submit"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.onAccent)
                            .padding(.horizontal, ArmilSpacing.lg)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled || resolvedAnswers(items: items).isEmpty)
                    .opacity((isDisabled || resolvedAnswers(items: items).isEmpty) ? 0.5 : 1.0)
                }
            }
        }
        .padding(embedInDock ? 0 : ArmilSpacing.md)
        .background {
            if !embedInDock {
                RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                    .fill(ArmilColors.surface)
            }
        }
        .overlay {
            if !embedInDock {
                RoundedRectangle(cornerRadius: ArmilRadius.focusSheet, style: .continuous)
                    .strokeBorder(ArmilColors.border, lineWidth: 1)
            }
        }
    }

    /// Custom text override takes strict precedence over selected chip (`docs/SPEC.md` M-IOS-02).
    private func resolvedAnswers(items: [StructuredQuestionItem]) -> [String: String] {
        var result: [String: String] = [:]
        for item in items {
            let custom = customTexts[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !custom.isEmpty {
                result[item.id] = custom
            } else if let chip = selectedChips[item.id], !chip.isEmpty {
                result[item.id] = chip
            }
        }
        return result
    }
}
#endif
