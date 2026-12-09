#if canImport(SwiftUI)
import SwiftUI

/// Center-Origin Bidirectional Slide-to-Confirm Rail (`DESIGN.md` §5 & `docs/SPEC.md` M-IOS-02/05).
/// - Knob rests at horizontal center (50%).
/// - Full travel right (>= 84%) triggers `onApproveOrAccept`.
/// - Full travel left (<= 16%) triggers `onDenyOrFollowUp`.
/// - Fires a crisp mechanical Taptic detent the instant the threshold is crossed.
/// - Early release springs back to center (or instant reset when Reduce Motion is enabled).
/// - VoiceOver / keyboard users get an explicit two-step confirm action with a 2-second timeout.
public struct ConfirmRail: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.armilLanguage) private var lang

    public let leftLabel: String
    public let rightLabel: String
    public let leftIsDestructive: Bool
    public let isDisabled: Bool
    public let isBusy: Bool
    public let onRightConfirm: () -> Void
    public let onLeftConfirm: () -> Void

    @State private var normalizedPosition: Double = ConfirmRailLogic.restPosition
    @State private var isDragging: Bool = false
    @State private var activeDetent: ConfirmRailOutcome = .none
    @State private var pendingAccessibleAction: ConfirmRailOutcome = .none
    @State private var accessibleTimeoutTask: Task<Void, Never>?

    private let railHeight: CGFloat = 56
    private let knobSize: CGFloat = 48
    private let paddingInset: CGFloat = 4

    public init(
        leftLabel: String,
        rightLabel: String,
        leftIsDestructive: Bool = false,
        isDisabled: Bool = false,
        isBusy: Bool = false,
        onRightConfirm: @escaping () -> Void,
        onLeftConfirm: @escaping () -> Void
    ) {
        self.leftLabel = leftLabel
        self.rightLabel = rightLabel
        self.leftIsDestructive = leftIsDestructive
        self.isDisabled = isDisabled
        self.isBusy = isBusy
        self.onRightConfirm = onRightConfirm
        self.onLeftConfirm = onLeftConfirm
    }

    private var interactionLocked: Bool {
        isDisabled || isBusy
    }

    public var body: some View {
        GeometryReader { geo in
            let travelWidth = max(1, geo.size.width - knobSize - paddingInset * 2)
            let knobCenterX = paddingInset + knobSize / 2 + CGFloat(normalizedPosition) * travelWidth
            let progressRight = max(0, (normalizedPosition - 0.5) * 2.0)
            let progressLeft = max(0, (0.5 - normalizedPosition) * 2.0)
            let crossedRight = normalizedPosition >= ConfirmRailLogic.approveThreshold
            let crossedLeft = normalizedPosition <= ConfirmRailLogic.denyThreshold
            let crossedAny = crossedRight || crossedLeft

            ZStack {
                // Base flat surface rail (zero gradient, zero shadow)
                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                    .fill(ArmilColors.canvas)
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                            .strokeBorder(
                                crossedRight
                                    ? ArmilColors.accent.opacity(0.6)
                                    : (crossedLeft ? (leftIsDestructive ? ArmilColors.stop.opacity(0.6) : ArmilColors.textPrimary.opacity(0.35)) : ArmilColors.border),
                                lineWidth: 1
                            )
                    )

                // Directional solid track progress expanding cleanly from center
                if progressRight > 0.02 {
                    let barWidth = max(knobSize / 2, knobCenterX - geo.size.width / 2 + knobSize / 2)
                    HStack(spacing: 0) {
                        Spacer(minLength: geo.size.width / 2)
                        RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                            .fill(ArmilColors.accentSoft.opacity(min(1, 0.45 + progressRight * 0.85)))
                            .frame(width: min(geo.size.width / 2, barWidth))
                        Spacer(minLength: 0)
                    }
                } else if progressLeft > 0.02 {
                    let barWidth = max(knobSize / 2, geo.size.width / 2 - knobCenterX + knobSize / 2)
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                            .fill((leftIsDestructive ? ArmilColors.stopSoft : ArmilColors.surfaceHover).opacity(min(1, 0.45 + progressLeft * 0.85)))
                            .frame(width: min(geo.size.width / 2, barWidth))
                        Spacer(minLength: geo.size.width / 2)
                    }
                }

                // Left & right labels
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text(leftLabel)
                            .font(ArmilTypography.bodyMedium)
                            .lineLimit(1)
                    }
                    .foregroundStyle(leftIsDestructive ? ArmilColors.stop : ArmilColors.textSecondary)
                    .opacity(max(0.2, 1.0 - progressRight * 1.15))
                    .padding(.leading, ArmilSpacing.md)

                    Spacer()

                    HStack(spacing: 4) {
                        Text(rightLabel)
                            .font(ArmilTypography.bodyMedium)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(ArmilColors.accent)
                    .opacity(max(0.2, 1.0 - progressLeft * 1.15))
                    .padding(.trailing, ArmilSpacing.md)
                }

                // Center-origin knob (or locked busy indicator while mutation is in flight)
                if isBusy {
                    HStack(spacing: ArmilSpacing.xs) {
                        ProgressView()
                            .tint(ArmilColors.accent)
                        Text(lang.t("提交中…", "Submitting…"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                            .fill(ArmilColors.accentSoft)
                    )
                } else {
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(knobFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(crossedAny ? Color.clear : ArmilColors.border, lineWidth: 1)
                        )
                        .overlay(
                            Image(systemName: knobIcon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(knobIconColor)
                        )
                        .frame(width: knobSize, height: knobSize)
                        .scaleEffect(reduceMotion ? 1.0 : (crossedAny ? 1.05 : (isDragging ? 0.96 : 1.0)))
                        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.72), value: crossedAny)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isDragging)
                        .position(x: knobCenterX, y: railHeight / 2)
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    guard !interactionLocked else { return }
                                    if !isDragging {
                                        isDragging = true
                                        ArmilHaptics.prepareInteractive()
                                        ArmilHaptics.tap()
                                    }
                                    let rawX = value.location.x - paddingInset - knobSize / 2
                                    let clamped = min(1.0, max(0.0, Double(rawX / travelWidth)))
                                    normalizedPosition = clamped

                                    let currentThreshold = ConfirmRailLogic.evaluateRelease(normalizedPosition: clamped)
                                    if currentThreshold != activeDetent {
                                        if currentThreshold != .none {
                                            ArmilHaptics.detent()
                                        }
                                        activeDetent = currentThreshold
                                    }
                                }
                                .onEnded { _ in
                                    guard !interactionLocked else { return }
                                    isDragging = false
                                    activeDetent = .none
                                    let outcome = ConfirmRailLogic.evaluateRelease(normalizedPosition: normalizedPosition)
                                    resetKnob()
                                    switch outcome {
                                    case .approveOrAccept:
                                        ArmilHaptics.success()
                                        onRightConfirm()
                                    case .denyOrFollowUp:
                                        if leftIsDestructive {
                                            ArmilHaptics.warning()
                                        } else {
                                            ArmilHaptics.commit()
                                        }
                                        onLeftConfirm()
                                    case .none:
                                        break
                                    }
                                }
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous))
        }
        .frame(height: railHeight)
        .opacity(isDisabled ? 0.45 : 1.0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(leftLabel) or \(rightLabel)")
        .accessibilityHint("Slide right to \(rightLabel), or slide left to \(leftLabel).")
        .accessibilityAction(named: Text(pendingAccessibleAction == .approveOrAccept ? "Confirm \(rightLabel)" : rightLabel)) {
            guard !interactionLocked else { return }
            handleAccessibleTwoStep(.approveOrAccept)
        }
        .accessibilityAction(named: Text(pendingAccessibleAction == .denyOrFollowUp ? "Confirm \(leftLabel)" : leftLabel)) {
            guard !interactionLocked else { return }
            handleAccessibleTwoStep(.denyOrFollowUp)
        }
    }

    private var knobFill: Color {
        if normalizedPosition >= ConfirmRailLogic.approveThreshold {
            return ArmilColors.accent
        }
        if normalizedPosition <= ConfirmRailLogic.denyThreshold {
            return leftIsDestructive ? ArmilColors.stop : ArmilColors.textPrimary
        }
        return ArmilColors.surface
    }

    private var knobIcon: String {
        if normalizedPosition >= ConfirmRailLogic.approveThreshold {
            return "checkmark"
        }
        if normalizedPosition <= ConfirmRailLogic.denyThreshold {
            return leftIsDestructive ? "xmark" : "arrow.uturn.left"
        }
        return "line.3.horizontal"
    }

    private var knobIconColor: Color {
        if normalizedPosition >= ConfirmRailLogic.approveThreshold {
            return ArmilColors.onAccent
        }
        if normalizedPosition <= ConfirmRailLogic.denyThreshold {
            return leftIsDestructive ? ArmilColors.onStop : ArmilColors.textInverse
        }
        return ArmilColors.textPrimary
    }

    private func resetKnob() {
        if reduceMotion {
            normalizedPosition = ConfirmRailLogic.restPosition
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                normalizedPosition = ConfirmRailLogic.restPosition
            }
        }
    }

    private func handleAccessibleTwoStep(_ target: ConfirmRailOutcome) {
        if pendingAccessibleAction == target {
            accessibleTimeoutTask?.cancel()
            pendingAccessibleAction = .none
            switch target {
            case .approveOrAccept:
                ArmilHaptics.success()
                onRightConfirm()
            case .denyOrFollowUp:
                ArmilHaptics.commit()
                onLeftConfirm()
            case .none:
                break
            }
            return
        }

        ArmilHaptics.tap()
        pendingAccessibleAction = target
        accessibleTimeoutTask?.cancel()
        accessibleTimeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(ConfirmRailLogic.voiceOverConfirmTimeoutSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            pendingAccessibleAction = .none
        }
    }
}
#endif
