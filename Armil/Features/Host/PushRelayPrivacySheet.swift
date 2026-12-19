#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Push Relay, iPhone Local Alerts, Badge & Deep-Link Handoff Sheet (`docs/SPEC.md` M-IOS-07 & `docs/PROTOCOL.md` §5):
/// - Manages iOS notification authorization, Home Screen pending badge count, and local live alerts.
/// - Manages Mac Core Push Relay toggle, desktop-active suppression window, and Redacted vs. Full Preview
///   (disabling redaction requires explicit 2-step confirmation sending `confirmFullPreview: true`).
/// - Exposes the `armil://session/<workItemId>?event=<kind>` deep-link contract for Bark / ntfy / Feishu relays.
public struct PushRelayPrivacySheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var isSendingTest = false
    @State private var isSendingLocalTest = false
    @State private var copiedDeepLink = false

    private let suppressionOptions = [0, 30, 60, 180]
    private var deepLinkTemplate: String {
        if appState.supportsMultiHost {
            return "armil://session/<workItemId>?event=approval&host=<hostId>"
        }
        return "armil://session/<workItemId>?event=approval"
    }

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                let settings = appState.pushRelaySettings ?? PushRelaySettings()

                VStack(spacing: 0) {
                    if let notice = appState.transientStatusNotice {
                        ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                            appState.transientStatusNotice = nil
                        }
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                            // 1. iPhone Local Alerts & App Badge
                            iphoneAlertsSection(redacted: settings.redacted)

                            // 2. Mac Core Push Relay Summary & Controls
                            VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(appState.t("Mac 推送中继", "Mac Push Relay"))
                                            .font(ArmilTypography.bodyLgMedium)
                                            .foregroundStyle(ArmilColors.textPrimary)
                                        Text(appState.t(
                                            "离开电脑后由 Mac Core 经中继唤醒手机",
                                            "Mac Core relays alerts to wake your iPhone while away"
                                        ))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                    }
                                    Spacer()
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { settings.enabled },
                                            set: { enabled in
                                                Task {
                                                    await appState.updatePushRelay(
                                                        PushRelayPatchRequest(enabled: enabled)
                                                    )
                                                }
                                            }
                                        )
                                    )
                                    .labelsHidden()
                                    .tint(ArmilColors.accent)
                                    .disabled(appState.isMutatingDisabled)
                                }

                                Rectangle()
                                    .fill(ArmilColors.border)
                                    .frame(height: 1)

                                infoRow(label: appState.t("推送服务", "Provider"), value: settings.provider)
                                if let masked = settings.maskedTarget, !masked.isEmpty {
                                    infoRow(label: appState.t("目标地址", "Target"), value: masked)
                                }
                                infoRow(
                                    label: appState.t("通知内容模式", "Payload Mode"),
                                    value: settings.redacted
                                        ? appState.t("脱敏模式（默认）", "Redacted (Default)")
                                        : appState.t("完整预览", "Full Preview")
                                )

                                // Multi-Host Push Title Setting (`MH-IOS-04`):
                                // Strictly shown ONLY when `capabilities.multiHost == true` (never sent to legacy Cores!).
                                if appState.supportsMultiHost {
                                    Rectangle()
                                        .fill(ArmilColors.border)
                                        .frame(height: 1)

                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(appState.t("推送标题包含电脑名", "Include Mac Name in Push Title"))
                                                .font(ArmilTypography.bodyMedium)
                                                .foregroundStyle(ArmilColors.textPrimary)
                                            Text(appState.t(
                                                "多台 Mac 同时在线时区分通知来源（默认关闭）",
                                                "Distinguish which Mac sent the notification (off by default)"
                                            ))
                                            .font(ArmilTypography.body)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                        }
                                        Spacer()
                                        Toggle(
                                            "",
                                            isOn: Binding(
                                                get: { settings.includeHostName },
                                                set: { include in
                                                    Task {
                                                        await appState.updatePushRelay(
                                                            PushRelayPatchRequest(includeHostName: include)
                                                        )
                                                    }
                                                }
                                            )
                                        )
                                        .labelsHidden()
                                        .tint(ArmilColors.accent)
                                        .disabled(appState.isMutatingDisabled)
                                    }
                                }

                                // Desktop Active Suppression Selector
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(appState.t("桌面活跃静默窗口", "Desktop Active Suppression"))
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)

                                    HStack(spacing: ArmilSpacing.xs) {
                                        ForEach(suppressionOptions, id: \.self) { seconds in
                                            let isSelected = settings.suppressWhenDesktopActiveSeconds == seconds
                                            Button {
                                                Task {
                                                    await appState.updatePushRelay(
                                                        PushRelayPatchRequest(suppressWhenDesktopActiveSeconds: seconds)
                                                    )
                                                }
                                            } label: {
                                                Text(seconds == 0 ? appState.t("不静默", "Off") : "\(seconds)s")
                                                    .font(ArmilTypography.code)
                                                    .monospacedDigit()
                                                    .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                                    .frame(maxWidth: .infinity)
                                                    .frame(minHeight: 36)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                            .fill(isSelected ? ArmilColors.accent : ArmilColors.canvas)
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                            .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(appState.isMutatingDisabled)
                                        }
                                    }
                                }
                            }
                            .padding(ArmilSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )

                            // 3. Privacy Mode Controls
                            if settings.redacted {
                                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                                    Text(appState.t(
                                        "脱敏模式下，推送中继仅发送 4 位会话代号和事件类型，不泄露命令、提示词或代码改动。",
                                        "Redacted mode sends only the 4-character session callsign and event category over push relays."
                                    ))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)

                                    TwoStepConfirmButton(
                                        title: appState.t("关闭脱敏（启用完整预览）", "Disable Redaction (Full Preview)"),
                                        confirmTitle: appState.t("再次点击确认启用完整预览", "Confirm Full Preview Over Push Relay"),
                                        isDestructive: true,
                                        isDisabled: appState.isMutatingDisabled
                                    ) {
                                        Task {
                                            await appState.updatePushRelay(
                                                PushRelayPatchRequest(
                                                    redacted: false,
                                                    confirmFullPreview: true
                                                )
                                            )
                                        }
                                    }
                                }
                                .padding(ArmilSpacing.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                            } else {
                                VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
                                    Text(appState.t(
                                        "当前已开启完整预览。建议恢复脱敏模式，避免提示词和命令经过第三方推送中继。",
                                        "Full Preview is enabled. Re-enable redaction to keep prompts and commands off third-party push relays."
                                    ))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.stop)

                                    Button {
                                        Task {
                                            await appState.updatePushRelay(
                                                PushRelayPatchRequest(redacted: true)
                                            )
                                        }
                                    } label: {
                                        Text(appState.t("恢复脱敏模式", "Restore Redacted Mode"))
                                            .font(ArmilTypography.bodyLgMedium)
                                            .foregroundStyle(ArmilColors.onAccent)
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .fill(ArmilColors.accent)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(appState.isMutatingDisabled)
                                }
                                .padding(ArmilSpacing.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                            }

                            // 4. Test Mac Push Relay
                            Button {
                                isSendingTest = true
                                Task {
                                    defer { isSendingTest = false }
                                    await appState.sendTestPushNotification()
                                }
                            } label: {
                                HStack(spacing: ArmilSpacing.xs) {
                                    if isSendingTest {
                                        ProgressView().tint(ArmilColors.textPrimary)
                                    }
                                    Text(appState.t("发送 Mac 中继测试推送", "Send Mac Relay Test Push"))
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: ArmilSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .fill(ArmilColors.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(appState.isMutatingDisabled || isSendingTest)

                            // 5. Lock-Screen Deep-Link Handoff Guide (`$0` Self-Signing compatible)
                            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                Text(appState.t("锁屏直达深链（Bark / ntfy / 飞书）", "Lock-Screen Deep Link (Bark / ntfy / Feishu)"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)

                                Text(appState.t(
                                    "免费个人签名不含苹果 APNs；通过 Mac Core 推送中继（Bark / ntfy / 飞书）携带下方链接，点锁屏通知即可直达对应审批或验收卡片。",
                                    "Free personal signing excludes Apple APNs. Configure Mac Core Push Relay (Bark, ntfy, or Feishu) with this URL scheme to jump directly from lock-screen alerts."
                                ))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)

                                HStack(spacing: ArmilSpacing.xs) {
                                    Text(deepLinkTemplate)
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button {
                                        #if canImport(UIKit)
                                        UIPasteboard.general.string = deepLinkTemplate
                                        #endif
                                        copiedDeepLink = true
                                        Task {
                                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                                            copiedDeepLink = false
                                        }
                                    } label: {
                                        Text(copiedDeepLink ? appState.t("已复制", "Copied") : appState.t("复制", "Copy"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(ArmilColors.accent)
                                            .padding(.horizontal, 10)
                                            .frame(minHeight: 34)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                    .fill(ArmilColors.accentSoft)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(ArmilSpacing.xs)
                                .background(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .fill(ArmilColors.canvas)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                        .strokeBorder(ArmilColors.border, lineWidth: 1)
                                )
                            }
                            .padding(ArmilSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.md)
                        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                    }
                }
            }
            .navigationTitle(appState.t("提醒与推送中继", "Alerts & Push Relay"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .task {
                await appState.notificationManager.refreshAuthorizationStatus()
            }
        }
    }

    private func iphoneAlertsSection(redacted: Bool) -> some View {
        let auth = appState.notificationManager.authorizationState
        return VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            HStack {
                Text(appState.t("iPhone 通知与角标", "iPhone Alerts & Badge"))
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                ArmilTag(
                    authStatusLabel(auth),
                    tone: auth.isAllowed ? .accent : (auth == .denied ? .stop : .neutral)
                )
            }

            if auth == .notDetermined {
                Text(appState.t(
                    "开启后，App 图标会实时显示待处理蓝点角标，并支持新审批/待验收提醒点击直达。",
                    "Show live pending queue counts on the Home Screen badge and receive deep-linked alerts for new approvals & reviews."
                ))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)

                Button {
                    Task {
                        let granted = await appState.notificationManager.requestAuthorization()
                        if granted {
                            await appState.notificationManager.updateBadge(count: appState.actionableQueue.count)
                        }
                    }
                } label: {
                    Text(appState.t("开启 iPhone 提醒与角标", "Enable iPhone Alerts & Badge"))
                        .font(ArmilTypography.bodyLgMedium)
                        .foregroundStyle(ArmilColors.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.accent)
                        )
                }
                .buttonStyle(.plain)
            } else if auth == .denied {
                Text(appState.t(
                    "系统通知权限已关闭，请前往 iOS 设置开启以显示角标和提醒。",
                    "Notifications are disabled in iOS Settings. Open Settings to enable badges and alerts."
                ))
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.stop)

                Button {
                    #if canImport(UIKit)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                    #endif
                } label: {
                    Text(appState.t("前往 iOS 设置", "Open iOS Settings"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.accent)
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
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.t("角标与实时提醒", "Badge & Live Alerts"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
                        Text(appState.t(
                            "同步未处理队列角标（当前 \(appState.actionableQueue.count) 项）",
                            "Sync actionable badge count (\(appState.actionableQueue.count) pending)"
                        ))
                        .font(ArmilTypography.body)
                        .monospacedDigit()
                        .foregroundStyle(ArmilColors.textSecondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { appState.notificationManager.localAlertsEnabled },
                            set: { enabled in
                                appState.notificationManager.localAlertsEnabled = enabled
                                if enabled {
                                    Task { await appState.notificationManager.updateBadge(count: appState.actionableQueue.count) }
                                }
                            }
                        )
                    )
                    .labelsHidden()
                    .tint(ArmilColors.accent)
                }

                Button {
                    isSendingLocalTest = true
                    Task {
                        defer { isSendingLocalTest = false }
                        let sampleId = appState.actionableQueue.first?.workItemId ?? appState.snapshot.sessions.first?.workItemId
                        let ok = await appState.notificationManager.postLocalTestNotification(
                            sampleWorkItemId: sampleId,
                            redacted: redacted,
                            language: appState.language,
                            hostId: appState.activeHost?.hostId ?? appState.whoAmI?.hostId,
                            hostDisplayName: appState.activeHostDisplayName,
                            includeHostName: appState.supportsMultiHost && (appState.pushRelaySettings?.includeHostName == true)
                        )
                        appState.transientStatusNotice = ok
                            ? appState.t("已排入本机测试提醒（1 秒后弹出，点击可测深链）。", "Local test alert scheduled (fires in 1s — tap it to verify deep link).")
                            : appState.t("发送本机测试提醒失败。", "Failed to schedule local test alert.")
                    }
                } label: {
                    HStack(spacing: ArmilSpacing.xs) {
                        if isSendingLocalTest {
                            ProgressView().controlSize(.small)
                        }
                        Text(appState.t("测试本机提醒与深链跳转", "Test Local Alert & Deep Link"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.accent)
                    }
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
                .disabled(isSendingLocalTest)
            }
        }
        .padding(ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
    }

    private func authStatusLabel(_ state: NotificationAuthState) -> String {
        switch state {
        case .authorized, .provisional:
            return appState.t("已授权", "Enabled")
        case .denied:
            return appState.t("已关闭", "Denied")
        case .notDetermined:
            return appState.t("未开启", "Not Set")
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
            Spacer()
            Text(value)
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.textPrimary)
        }
        .frame(minHeight: 32)
    }
}
#endif
