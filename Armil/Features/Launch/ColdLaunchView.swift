#if canImport(SwiftUI)
import SwiftUI

/// Pixel-matched Cold Launch screen (`DESIGN.md` §5 & `docs/SPEC.md` M-IOS-01).
///
/// Layout invariants:
/// - `96 × 96pt` Level III Keystone is locked at exact geometric screen center `(centerX, centerY)`
///   matching `LaunchScreen.storyboard` (`dx = 0, dy = 0`).
/// - Top banners and bottom status/offline controls float independently in ZStack layers so the
///   Keystone mark never shifts by even 1pt.
/// - Center `key` bar translates `Y: -112pt -> 0pt` over `420ms` with `cubic-bezier(0.22, 1, 0.36, 1)`
///   (`0ms` when Reduce Motion is enabled).
public struct ColdLaunchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var keyOffsetY: CGFloat = -112
    @State private var hasTriggeredLaunch = false

    public init() {}

    public var body: some View {
        @Bindable var state = appState

        ZStack {
            ArmilColors.canvas
                .ignoresSafeArea()

            // Exact geometric center lock (pixel-matched to UILaunchScreen)
            KeystoneMarkView(level: .level3, size: 96, keyOffsetY: keyOffsetY)
                .ignoresSafeArea()

            // Independent floating bottom status & offline recovery controls
            VStack {
                Spacer()
                bottomContent
                    .padding(.horizontal, ArmilSpacing.lg)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
        }
        .sheet(isPresented: $state.showHostSwitcherSheet) {
            HostSwitcherSheet()
                .environment(appState)
        }
        .sheet(isPresented: $state.showAddHostQRScanner) {
            QRScannerView(rePairTargetHost: appState.rePairTargetHost)
                .environment(appState)
        }
        .sheet(isPresented: $state.showAddHostManualPair) {
            ManualPairView(rePairTargetHost: appState.rePairTargetHost, isModalSheet: true)
                .environment(appState)
        }
        .sheet(item: $state.pendingPairingConflict) { conflict in
            PairingConflictSheet(conflict: conflict)
                .environment(appState)
        }
        .onAppear {
            if reduceMotion {
                keyOffsetY = 0
            } else {
                keyOffsetY = -112
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.42)) {
                    keyOffsetY = 0
                }
            }
            guard !hasTriggeredLaunch else { return }
            hasTriggeredLaunch = true
            Task {
                await appState.performColdLaunchHandshake()
            }
        }
    }

    @ViewBuilder
    private var bottomContent: some View {
        switch appState.coldLaunchState {
        case .handshaking:
            HStack(spacing: ArmilSpacing.xs) {
                ProgressView()
                    .tint(ArmilColors.textSecondary)
                Text(appState.t("正在连接 Mac…", "Connecting to Mac…"))
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            .frame(minHeight: ArmilSpacing.minTouchTarget)

        case .readyBeat(let latencyMs, let pendingCount):
            Text(appState.t(
                "TLS P2P · \(latencyMs)ms · \(pendingCount) 条待办",
                "TLS P2P · \(latencyMs)ms · \(pendingCount) pending"
            ))
                .font(ArmilTypography.code)
                .monospacedDigit()
                .foregroundStyle(ArmilColors.accent)
                .padding(.horizontal, ArmilSpacing.sm)
                .padding(.vertical, ArmilSpacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                        .fill(ArmilColors.accentSoft)
                )

        case .offline(let reason, let hasCachedSnapshot):
            VStack(spacing: ArmilSpacing.sm) {
                HStack(spacing: ArmilSpacing.xs) {
                    Text(appState.t("Mac 离线 · 重连中", "Mac offline · Reconnecting"))
                        .font(ArmilTypography.bodyMedium)
                        .foregroundStyle(ArmilColors.stop)

                    ArmilTag(
                        appState.networkPath.summaryLabel(language: appState.language),
                        tone: appState.networkPath.isReachable ? .neutral : .stop
                    )
                }

                if let origin = appState.credentials?.endpointOrigin {
                    Text(origin)
                        .font(ArmilTypography.code)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if !reason.isEmpty {
                    Text(reason)
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }

                if let report = appState.diagnosticReport {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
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
                                            .lineLimit(3)
                                    }
                                }
                            }
                        }
                        .padding(ArmilSpacing.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 155)
                    .background(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .fill(ArmilColors.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                            .strokeBorder(ArmilColors.border, lineWidth: 1)
                    )
                }

                Button {
                    Task {
                        await appState.performColdLaunchHandshake(resetConnections: true)
                    }
                } label: {
                    Text(appState.t("重试连接", "Retry Connection"))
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

                if hasCachedSnapshot {
                    Button {
                        appState.enterOfflineCachedQueue()
                    } label: {
                        Text(appState.t("查看离线缓存", "View Cached Queue"))
                            .font(ArmilTypography.bodyLgMedium)
                            .foregroundStyle(ArmilColors.textPrimary)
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
                }

                HStack(spacing: ArmilSpacing.lg) {
                    Button {
                        Task { await appState.runConnectionDiagnostics() }
                    } label: {
                        HStack(spacing: 6) {
                            if appState.isRunningDiagnostics {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "stethoscope")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            Text(appState.isRunningDiagnostics
                                 ? appState.t("诊断中…", "Diagnosing…")
                                 : appState.t("连接诊断", "Diagnose"))
                                .font(ArmilTypography.bodyMedium)
                        }
                        .foregroundStyle(ArmilColors.accent)
                        .frame(minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.isRunningDiagnostics)

                    Button {
                        if !appState.savedHosts.isEmpty {
                            appState.showHostSwitcherSheet = true
                        } else {
                            appState.showAddHostQRScanner = true
                        }
                    } label: {
                        Text(appState.savedHosts.count > 1
                             ? appState.t("切换其他 Mac", "Switch Mac")
                             : appState.t("绑定其他主机", "Add Another Host"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)
                            .frame(minHeight: ArmilSpacing.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
#endif
