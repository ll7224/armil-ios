#if canImport(SwiftUI)
import SwiftUI

private struct ArmilLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue: ArmilLanguage = ArmilLanguageStore.current
}

public extension EnvironmentValues {
    var armilLanguage: ArmilLanguage {
        get { self[ArmilLanguageEnvironmentKey.self] }
        set { self[ArmilLanguageEnvironmentKey.self] = newValue }
    }
}

/// Inline 2-step confirmation button for destructive / risky actions:
/// Interrupt, Bypass Permissions, Worktree Apply, agy Goal Clear, Full Push Preview.
public struct TwoStepConfirmButton: View {
    public let title: String
    public let confirmTitle: String
    public let isDestructive: Bool
    public let isDisabled: Bool
    public let isBusy: Bool
    public let compact: Bool
    public let action: () -> Void

    @State private var armed = false
    @State private var resetTask: Task<Void, Never>?

    public init(
        title: String,
        confirmTitle: String,
        isDestructive: Bool = true,
        isDisabled: Bool = false,
        isBusy: Bool = false,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.confirmTitle = confirmTitle
        self.isDestructive = isDestructive
        self.isDisabled = isDisabled
        self.isBusy = isBusy
        self.compact = compact
        self.action = action
    }

    public var body: some View {
        Button {
            guard !isDisabled, !isBusy else { return }
            if armed {
                resetTask?.cancel()
                armed = false
                if isDestructive {
                    ArmilHaptics.warning()
                } else {
                    ArmilHaptics.commit()
                }
                action()
            } else {
                ArmilHaptics.tap()
                withAnimation(.easeOut(duration: 0.14)) {
                    armed = true
                }
                resetTask?.cancel()
                resetTask = Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        armed = false
                    }
                }
            }
        } label: {
            HStack(spacing: ArmilSpacing.xs) {
                if isBusy {
                    ProgressView()
                        .tint(foregroundColor)
                }
                Text(armed ? confirmTitle : title)
                    .font(compact ? ArmilTypography.bodyMedium : ArmilTypography.bodyLgMedium)
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.horizontal, compact ? ArmilSpacing.sm : ArmilSpacing.md)
            .frame(minHeight: ArmilSpacing.minTouchTarget)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.armilPress)
        .disabled(isDisabled || isBusy)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onDisappear {
            resetTask?.cancel()
            armed = false
        }
    }

    private var foregroundColor: Color {
        if armed {
            return isDestructive ? ArmilColors.onStop : ArmilColors.onAccent
        }
        return isDestructive ? ArmilColors.stop : ArmilColors.accent
    }

    private var backgroundColor: Color {
        if armed {
            return isDestructive ? ArmilColors.stop : ArmilColors.accent
        }
        return isDestructive ? ArmilColors.stopSoft : ArmilColors.accentSoft
    }

    private var borderColor: Color {
        if armed {
            return isDestructive ? ArmilColors.stop : ArmilColors.accent
        }
        return ArmilColors.border
    }
}

/// Reusable status pill tag adhering to 90/10 monochrome + functional stop-red rules.
public struct ArmilTag: View {
    public enum Tone {
        case neutral
        case accent
        case stop
    }

    public let text: String
    public let tone: Tone

    public init(_ text: String, tone: Tone = .neutral) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        Text(text)
            .font(ArmilTypography.bodyMedium)
            .foregroundStyle(foreground)
            .padding(.horizontal, ArmilSpacing.xs)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                    .fill(background)
            )
    }

    private var foreground: Color {
        switch tone {
        case .neutral: return ArmilColors.textSecondary
        case .accent: return ArmilColors.accent
        case .stop: return ArmilColors.stop
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: return ArmilColors.surfaceHover
        case .accent: return ArmilColors.accentSoft
        case .stop: return ArmilColors.stopSoft
        }
    }
}

/// Top resilience banner for Offline / 409 Conflict / 7-day Signing Expiry.
public struct ArmilAlertBanner: View {
    public let message: String
    public let actionTitle: String?
    public let isStopTone: Bool
    public let onAction: (() -> Void)?

    public init(
        message: String,
        actionTitle: String? = nil,
        isStopTone: Bool = true,
        onAction: (() -> Void)? = nil
    ) {
        self.message = message
        self.actionTitle = actionTitle
        self.isStopTone = isStopTone
        self.onAction = onAction
    }

    public var body: some View {
        HStack(spacing: ArmilSpacing.sm) {
            Text(message)
                .font(ArmilTypography.body)
                .foregroundStyle(isStopTone ? ArmilColors.stop : ArmilColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: ArmilSpacing.xs)

            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .font(ArmilTypography.bodyMedium)
                    .foregroundStyle(isStopTone ? ArmilColors.stop : ArmilColors.accent)
                    .frame(minWidth: ArmilSpacing.minTouchTarget, minHeight: ArmilSpacing.minTouchTarget)
            }
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.vertical, ArmilSpacing.xs)
        .background(isStopTone ? ArmilColors.stopSoft : ArmilColors.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(ArmilColors.border)
                .frame(height: 1)
        }
    }
}
#endif
