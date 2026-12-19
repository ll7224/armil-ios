#if canImport(SwiftUI)
import SwiftUI

/// Host Status & App Language Screen (`docs/SPEC.md` M-IOS-07):
/// - Normalized `host.endpoint`, TLS P2P latency, device actor identity (`mobile:<deviceId>`).
/// - Bilingual Language Switcher (`简体中文` / `English`) with instant runtime updates.
/// - AC power + `caffeinate -i -s` toggle (`GET/PATCH /api/v1/host/keep-awake`).
/// - Push Relay summary & Redacted/Full Preview controls (`PushRelayPrivacySheet`).
/// - 7-day Free Personal Signing countdown & re-sign reminder.
/// - **Unpair This Device** (`DELETE /api/v1/auth/devices/me` + immediate Keychain wipe).
public struct HostStatusView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var showPushPrivacySheet = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let notice = appState.transientStatusNotice {
                        ArmilAlertBanner(message: notice, actionTitle: appState.t("关闭", "Dismiss"), isStopTone: false) {
                            appState.transientStatusNotice = nil
                        }
                    }

                    ScrollView {
                    VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                        // 1. Host Connection Card
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            HStack {
                                Text(appState.activeHostDisplayName)
                                    .font(ArmilTypography.title)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                Spacer()
                                ArmilTag(
                                    appState.isOffline ? appState.t("离线", "Offline") : "TLS P2P",
                                    tone: appState.isOffline ? .stop : .accent
                                )
                            }

                            if let endpoint = appState.validatedEndpoint?.origin {
                                Text(endpoint)
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .textSelection(.enabled)
                            }

                            HStack(spacing: ArmilSpacing.xs) {
                                ArmilTag(
                                    appState.networkPath.summaryLabel(language: appState.language),
                                    tone: appState.networkPath.isReachable ? .neutral : .stop
                                )
                                if let latency = appState.latencyMs {
                                    Text(appState.t("延迟：\(latency)ms", "Latency: \(latency)ms"))
                                        .font(ArmilTypography.code)
                                        .monospacedDigit()
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                if let actor = appState.whoAmI?.actor {
                                    Text(actor)
                                        .font(ArmilTypography.code)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            if let lastError = appState.lastConnectionError, !lastError.isEmpty {
                                Text(lastError)
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.stop)
                                    .textSelection(.enabled)
                                    .padding(.top, 2)
                            }

                            HStack(spacing: ArmilSpacing.sm) {
                                Button {
                                    Task { await appState.runConnectionDiagnostics() }
                                } label: {
                                    HStack(spacing: 6) {
                                        if appState.isRunningDiagnostics {
                                            ProgressView()
                                                .controlSize(.small)
                                        } else {
                                            Image(systemName: "stethoscope")
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        Text(appState.isRunningDiagnostics
                                             ? appState.t("诊断中…", "Diagnosing…")
                                             : appState.t("连接诊断", "Run Diagnostics"))
                                            .font(ArmilTypography.bodyMedium)
                                    }
                                    .foregroundStyle(ArmilColors.accent)
                                    .padding(.horizontal, ArmilSpacing.sm)
                                    .frame(minHeight: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                            .fill(ArmilColors.accentSoft)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(appState.isRunningDiagnostics)

                                if appState.isOffline {
                                    Button {
                                        Task { await appState.manualReconnect() }
                                    } label: {
                                        Text(appState.t("重置并重连", "Reset & Reconnect"))
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(ArmilColors.onAccent)
                                            .padding(.horizontal, ArmilSpacing.sm)
                                            .frame(minHeight: 36)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                    .fill(ArmilColors.accent)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.top, 4)

                            if let report = appState.diagnosticReport {
                                VStack(alignment: .leading, spacing: 6) {
                                    Rectangle()
                                        .fill(ArmilColors.border)
                                        .frame(height: 1)
                                        .padding(.vertical, 4)

                                    ForEach(report.steps) { step in
                                        HStack(alignment: .top, spacing: 6) {
                                            Image(systemName: step.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(step.succeeded ? ArmilColors.accent : ArmilColors.stop)
                                                .padding(.top, 2)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack {
                                                    Text(step.label)
                                                        .font(ArmilTypography.code)
                                                        .foregroundStyle(ArmilColors.textPrimary)
                                                    Spacer()
                                                    Text("\(step.latencyMs)ms")
                                                        .font(ArmilTypography.code)
                                                        .monospacedDigit()
                                                        .foregroundStyle(ArmilColors.textSecondary)
                                                }
                                                Text(step.detail)
                                                    .font(ArmilTypography.body)
                                                    .foregroundStyle(step.succeeded ? ArmilColors.textSecondary : ArmilColors.stop)
                                                    .textSelection(.enabled)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(ArmilSpacing.md)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )

                        // 1.5 Multi-Host Management Entry (`MH-IOS-02`)
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                appState.showHostSwitcherSheet = true
                            }
                        } label: {
                            HStack(spacing: ArmilSpacing.sm) {
                                KeystoneMarkView(level: .level2, size: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(appState.t("已绑定 Mac", "Bound Macs"))
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    Text(appState.t(
                                        "共 \(max(1, appState.savedHosts.count)) 台主机 · 一键切换或添加新 Mac",
                                        "\(max(1, appState.savedHosts.count)) bound host(s) · Switch or add a Mac"
                                    ))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                }
                                Spacer()
                                Reicon("chevron.right", color: ArmilColors.textSecondary)
                            }
                            .padding(ArmilSpacing.md)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }
                        .buttonStyle(.plain)

                        // 2. Bilingual Language Mode (`简体中文` / `English`)
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            Text(appState.t("显示语言", "Display Language"))
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(ArmilColors.textPrimary)

                            HStack(spacing: ArmilSpacing.xs) {
                                ForEach(ArmilLanguage.allCases, id: \.self) { option in
                                    let isSelected = appState.language == option
                                    Button {
                                        appState.language = option
                                    } label: {
                                        Text(option.nativeName)
                                            .font(ArmilTypography.bodyMedium)
                                            .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textPrimary)
                                            .frame(maxWidth: .infinity)
                                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                                            .background(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .fill(isSelected ? ArmilColors.accent : ArmilColors.canvas)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                                    .strokeBorder(isSelected ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(ArmilSpacing.md)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )

                        // 3. Keep Awake (`caffeinate -i -s`) + AC Power
                        if let keepAwake = appState.keepAwakeStatus {
                            VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(appState.t("保持 Mac 唤醒", "Keep Mac Awake"))
                                            .font(ArmilTypography.bodyLgMedium)
                                            .foregroundStyle(ArmilColors.textPrimary)
                                        Text(
                                            "caffeinate -i -s · \(keepAwake.acPower ? appState.t("外接电源", "AC Power") : appState.t("电池供电", "Battery")) · \(keepAwake.active ? appState.t("运行中", "Active") : appState.t("空闲", "Idle"))"
                                        )
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                    }
                                    Spacer()
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { keepAwake.enabled },
                                            set: { enabled in
                                                Task { await appState.toggleKeepAwake(enabled: enabled) }
                                            }
                                        )
                                    )
                                    .labelsHidden()
                                    .tint(ArmilColors.accent)
                                    .disabled(!keepAwake.supported || appState.isMutatingDisabled)
                                }
                            }
                            .padding(ArmilSpacing.md)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }

                        // 4. Push Relay Summary
                        Button {
                            showPushPrivacySheet = true
                        } label: {
                            HStack(spacing: ArmilSpacing.sm) {
                                Reicon("bell", color: ArmilColors.textPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(appState.t("提醒与推送中继", "Alerts & Push Relay"))
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    let push = appState.pushRelaySettings
                                    let providerLabel = push?.provider ?? appState.t("未配置", "Not configured")
                                    let modeLabel = (push?.redacted ?? true)
                                        ? appState.t("脱敏模式", "Redacted")
                                        : appState.t("完整预览", "Full Preview")
                                    let alertLabel = (appState.notificationManager.authorizationState.isAllowed && appState.notificationManager.localAlertsEnabled)
                                        ? appState.t("本机提醒已开", "Alerts On")
                                        : appState.t("本机提醒未开", "Alerts Off")
                                    Text("\(alertLabel) · \(providerLabel) · \(modeLabel)")
                                        .font(ArmilTypography.body)
                                        .foregroundStyle(ArmilColors.textSecondary)
                                }
                                Spacer()
                                Reicon("chevron.right", color: ArmilColors.textSecondary)
                            }
                            .padding(ArmilSpacing.md)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }
                        .buttonStyle(.plain)

                        // 4.5 Read-Only Engines & Accounts Overview (`accountPool`-adaptive; admin writes Desktop-only)
                        if !enabledEngineRows.isEmpty {
                            enginesOverviewSection
                        }

                        // 5. 7-Day Free Personal Signing Countdown
                        if appState.signingExpiry.isFreeTier {
                            HStack(spacing: ArmilSpacing.sm) {
                                Reicon("signature", color: appState.signingExpiry.shouldShowBanner ? ArmilColors.stop : ArmilColors.textPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(appState.t("免费个人签名（$0）", "Personal Signing ($0)"))
                                        .font(ArmilTypography.bodyLgMedium)
                                        .foregroundStyle(ArmilColors.textPrimary)
                                    Text(appState.t(
                                        "剩余 \(appState.signingExpiry.daysRemaining) / 7 天，到期前需用 Xcode 重签",
                                        "\(appState.signingExpiry.daysRemaining) of 7 days remaining before Xcode re-sign"
                                    ))
                                        .font(ArmilTypography.body)
                                        .monospacedDigit()
                                        .foregroundStyle(appState.signingExpiry.shouldShowBanner ? ArmilColors.stop : ArmilColors.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(ArmilSpacing.md)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }

                        // 6. Unpair This Device (2-step confirmation)
                        TwoStepConfirmButton(
                            title: appState.t("解绑当前设备", "Unpair This Device"),
                            confirmTitle: appState.t("再次点击确认吊销并清空钥匙串", "Tap Again to Revoke & Wipe Keychain"),
                            isDestructive: true,
                            isDisabled: false
                        ) {
                            Task {
                                await appState.unpairThisDevice()
                                dismiss()
                            }
                        }

                        // 7. About Footer with Level IV Keystone
                        HStack(spacing: ArmilSpacing.sm) {
                            KeystoneMarkView(level: .level4, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Armil \(appState.currentAppVersion())")
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                Text(appState.t("协议 v1 · MIT 许可", "Protocol v1 · MIT License"))
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(.top, ArmilSpacing.sm)
                    }
                    .padding(.horizontal, ArmilSpacing.md)
                    .padding(.top, ArmilSpacing.md)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
                }
            }
            .navigationTitle(appState.t("主机状态", "Host Status"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .sheet(isPresented: $showPushPrivacySheet) {
                PushRelayPrivacySheet()
                    .environment(appState)
            }
            .task {
                await appState.refreshAuxiliaryMetadata()
            }
        }
    }

    // MARK: - Read-Only Engines & Accounts Overview (IOS-MA-02)

    private struct EngineOverviewRow: Identifiable {
        let id: String
        let engine: String
        let displayName: String
        let iconKey: String
        let safetyTier: EngineSafetyTier?
        let routeLabel: String?
        let accountPool: AccountPoolCapability?
        let quota: CockpitEngineQuota?
        let accounts: [EngineAccountPreview]
        let activeAccountId: String?
        let activeAccountName: String?
    }

    private var enabledEngineRows: [EngineOverviewRow] {
        if !appState.engineFullViews.isEmpty {
            return appState.engineFullViews
                .filter { $0.enabled != false }
                .sorted { ($0.sortOrder ?? Int.max) < ($1.sortOrder ?? Int.max) }
                .map { view in
                    EngineOverviewRow(
                        id: view.engine,
                        engine: view.engine,
                        displayName: view.shortName ?? view.displayName ?? view.engine,
                        iconKey: view.iconKey ?? view.engine,
                        safetyTier: view.safetyTier ?? view.capabilities?.collaboration.safetyTier,
                        routeLabel: view.status?.routeLabel,
                        accountPool: view.capabilities?.accountPool,
                        quota: view.status?.quota,
                        accounts: view.accounts,
                        activeAccountId: view.accounts.first(where: { $0.active })?.id,
                        activeAccountName: view.accounts.first(where: { $0.active })?.label
                    )
                }
        }
        return appState.snapshot.engines
            .filter { $0.enabled != false }
            .sorted { ($0.sortOrder ?? Int.max) < ($1.sortOrder ?? Int.max) }
            .map { status in
                EngineOverviewRow(
                    id: status.engine,
                    engine: status.engine,
                    displayName: status.shortName ?? status.displayName ?? status.engine,
                    iconKey: status.iconKey ?? status.engine,
                    safetyTier: status.safetyTier ?? status.capabilities?.collaboration.safetyTier,
                    routeLabel: status.routeLabel,
                    accountPool: status.capabilities?.accountPool,
                    quota: status.quota,
                    accounts: status.accountsPreview,
                    activeAccountId: status.activeAccountId,
                    activeAccountName: status.activeAccountName
                )
            }
    }

    private var enginesOverviewSection: some View {
        VStack(alignment: .leading, spacing: ArmilSpacing.sm) {
            HStack {
                Text(appState.t("已接入引擎（只读）", "Connected Engines (Read-Only)"))
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Spacer()
                Text("\(enabledEngineRows.count)")
                    .font(ArmilTypography.code)
                    .monospacedDigit()
                    .foregroundStyle(ArmilColors.textSecondary)
            }

            VStack(spacing: ArmilSpacing.xs) {
                ForEach(enabledEngineRows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: ArmilSpacing.xs) {
                            AgentBrandIconView(iconKey: row.iconKey, size: 16, color: ArmilColors.textPrimary)
                            Text(row.displayName)
                                .font(ArmilTypography.bodyMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .lineLimit(1)
                            if let tier = row.safetyTier {
                                ArmilTag(tier.badgeTitle(language: appState.language), tone: .neutral)
                            }
                            Spacer()
                            if let route = row.routeLabel, !route.isEmpty {
                                Text(route)
                                    .font(ArmilTypography.code)
                                    .foregroundStyle(ArmilColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }

                        // Adaptive Account Pool summary: 5H/7D bars ONLY for `full-isolated`
                        if SessionCapabilityPolicy.shouldShowQuotaBars(accountPool: row.accountPool, quota: row.quota),
                           let windows = row.quota?.windows {
                            VStack(spacing: 4) {
                                ForEach(windows, id: \.label) { win in
                                    HStack(spacing: ArmilSpacing.xs) {
                                        Text(win.label)
                                            .font(ArmilTypography.code)
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .frame(width: 34, alignment: .leading)
                                        GeometryReader { geo in
                                            let fraction = min(1.0, max(0.0, win.usedPercent / 100.0))
                                            ZStack(alignment: .leading) {
                                                Capsule()
                                                    .fill(ArmilColors.border)
                                                Capsule()
                                                    .fill(fraction >= 0.9 ? ArmilColors.stop : ArmilColors.accent)
                                                    .frame(width: max(2, geo.size.width * fraction))
                                            }
                                        }
                                        .frame(height: 5)
                                        Text("\(Int(win.usedPercent.rounded()))%")
                                            .font(ArmilTypography.code)
                                            .monospacedDigit()
                                            .foregroundStyle(ArmilColors.textSecondary)
                                            .frame(width: 36, alignment: .trailing)
                                    }
                                }
                            }
                        } else if row.accountPool == .envProfiles {
                            let names = row.accounts.map(\.label).filter { !$0.isEmpty }
                            Text(names.isEmpty
                                 ? appState.t("环境配置（Env Profiles）", "Env Profiles")
                                 : "\(appState.t("环境配置", "Profiles")) · \(names.joined(separator: " / "))")
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(2)
                        } else {
                            let hostInfo = row.activeAccountName ?? row.accounts.first?.label
                            Text(hostInfo.map { "\(appState.t("本机凭据", "Host Default")) · \($0)" }
                                 ?? appState.t("沿用本机凭据", "Host Default"))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(ArmilSpacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .fill(ArmilColors.canvas)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                    )
                }
            }

            Text(appState.t(
                "引擎增删、自定义接入与排序请在 Mac 桌面端管理。",
                "Add, remove, or reorder engines on Mac Desktop."
            ))
            .font(ArmilTypography.body)
            .foregroundStyle(ArmilColors.textSecondary)
        }
        .padding(ArmilSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
    }
}
#endif
