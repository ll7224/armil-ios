#if canImport(SwiftUI)
import SwiftUI

/// Multi-host bottom sheet（「已绑定 Mac」 / Bound Macs, `MH-IOS-02`):
/// - Triggers concurrent 2s capability-aware lightweight probes on appear.
/// - Shows status indicator, display name (`alias ?? hostName`), compact domain + latency,
///   `attentionCount` badge & `runningCount` (for multiHost Cores; online + latency for legacy Cores).
/// - Tap a non-active host to immediately switch and dismiss.
/// - Per-host actions: Rename Local Alias, Re-pair, Unbind & Remove (with 2s remote unbind + offline force confirm).
/// - Footer actions: Scan QR Code to Add Mac, Enter Endpoint & Pairing Code.
public struct HostSwitcherSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var renamingHost: SavedHost?
    @State private var aliasDraft: String = ""
    @State private var unbindingHostId: UUID?
    @State private var forceRemovePrompt: (host: SavedHost, reason: String)?

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: ArmilSpacing.xs) {
                            ForEach(appState.savedHosts) { host in
                                hostRow(host)
                            }
                        }
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.sm)
                        .padding(.bottom, ArmilSpacing.md)
                    }
                    .refreshable {
                        await appState.probeAllSavedHosts()
                    }

                    Rectangle()
                        .fill(ArmilColors.border)
                        .frame(height: 1)

                    footerActions
                        .padding(.horizontal, ArmilSpacing.md)
                        .padding(.top, ArmilSpacing.sm)
                        .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
            }
            .navigationTitle(appState.t("已绑定 Mac", "Bound Macs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("完成", "Done")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await appState.probeAllSavedHosts() }
                    } label: {
                        if appState.isProbingHosts {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Reicon("arrow.clockwise", color: ArmilColors.textPrimary)
                        }
                    }
                    .disabled(appState.isProbingHosts)
                    .accessibilityLabel(appState.t("刷新主机状态", "Refresh host status"))
                }
            }
            .task {
                await appState.probeAllSavedHosts()
            }
            .alert(
                appState.t("重命名本地别名", "Rename Local Alias"),
                isPresented: Binding(
                    get: { renamingHost != nil },
                    set: { if !$0 { renamingHost = nil } }
                )
            ) {
                TextField(
                    renamingHost?.hostName ?? "Mac",
                    text: $aliasDraft
                )
                Button(appState.t("保存", "Save")) {
                    if let host = renamingHost {
                        appState.renameHostAlias(hostId: host.id, alias: aliasDraft)
                    }
                    renamingHost = nil
                }
                Button(appState.t("恢复默认", "Reset"), role: .destructive) {
                    if let host = renamingHost {
                        appState.renameHostAlias(hostId: host.id, alias: nil)
                    }
                    renamingHost = nil
                }
                Button(appState.t("取消", "Cancel"), role: .cancel) {
                    renamingHost = nil
                }
            } message: {
                Text(appState.t(
                    "仅影响本机显示名，不会修改 Mac 端主机名称。",
                    "Only updates the display label on this iPhone without modifying the Mac."
                ))
            }
            .alert(
                appState.t("无法通知目标 Mac 解绑", "Unable to Reach Mac for Unbind"),
                isPresented: Binding(
                    get: { forceRemovePrompt != nil },
                    set: { if !$0 { forceRemovePrompt = nil } }
                )
            ) {
                Button(appState.t("强制本地移除", "Force Remove Locally"), role: .destructive) {
                    if let target = forceRemovePrompt?.host {
                        forceRemovePrompt = nil
                        Task {
                            unbindingHostId = target.id
                            defer { unbindingHostId = nil }
                            _ = await appState.unbindHost(id: target.id, forceLocalOnFailure: true)
                            if appState.savedHosts.isEmpty {
                                dismiss()
                            }
                        }
                    }
                }
                Button(appState.t("取消", "Cancel"), role: .cancel) {
                    forceRemovePrompt = nil
                }
            } message: {
                if let prompt = forceRemovePrompt {
                    Text(appState.t(
                        "目标 Mac「\(prompt.host.displayName)」离线或超时（\(prompt.reason)）。强制移除仅清除本机钥匙串与缓存，请记得在目标 Mac 桌面端吊销此设备。",
                        "\(prompt.host.displayName) is offline or timed out (\(prompt.reason)). Forced removal only wipes local Keychain & cache — remember to revoke this device on that Mac."
                    ))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func hostRow(_ host: SavedHost) -> some View {
        let isActive = host.id == appState.activeHostId
        let probe = appState.hostProbesById[host.id]
        let isUnbinding = unbindingHostId == host.id

        HStack(spacing: ArmilSpacing.sm) {
            Button {
                ArmilHaptics.selection()
                if !isActive {
                    Task { await appState.switchHost(to: host.id) }
                }
                dismiss()
            } label: {
                HStack(spacing: ArmilSpacing.sm) {
                    statusIndicator(host: host, probe: probe)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: ArmilSpacing.xs) {
                            Text(host.displayName)
                                .font(ArmilTypography.bodyLgMedium)
                                .foregroundStyle(ArmilColors.textPrimary)
                                .lineLimit(1)

                            if isActive {
                                ArmilTag(appState.t("当前", "Active"), tone: .accent)
                            }
                            if host.status == .revoked || probe?.reachability == .revoked {
                                ArmilTag(appState.t("授权失效", "Revoked"), tone: .stop)
                            } else if probe?.reachability == .hostIdMismatch {
                                ArmilTag(appState.t("身份不匹配", "ID Mismatch"), tone: .stop)
                            }
                        }

                        HStack(spacing: ArmilSpacing.xs) {
                            Text(host.compactEndpointDisplay)
                                .font(ArmilTypography.code)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if let latency = probe?.latencyMs ?? (isActive ? appState.latencyMs : nil) {
                                Text("· \(latency)ms")
                                    .font(ArmilTypography.code)
                                    .monospacedDigit()
                                    .foregroundStyle(ArmilColors.textSecondary)
                            } else if probe?.reachability == .offline {
                                Text("· \(appState.t("离线", "Offline"))")
                                    .font(ArmilTypography.body)
                                    .foregroundStyle(ArmilColors.stop)
                            }
                        }

                        if let summary = probe?.summary {
                            HStack(spacing: ArmilSpacing.xs) {
                                if summary.attentionCount > 0 {
                                    ArmilTag(
                                        appState.t("待处理 \(summary.attentionCount)", "\(summary.attentionCount) attention"),
                                        tone: .stop
                                    )
                                }
                                if summary.runningCount > 0 {
                                    ArmilTag(
                                        appState.t("运行中 \(summary.runningCount)", "\(summary.runningCount) running"),
                                        tone: .accent
                                    )
                                } else if summary.attentionCount == 0 {
                                    Text(appState.t(
                                        "\(summary.activeSessionCount) 条活跃会话",
                                        "\(summary.activeSessionCount) active"
                                    ))
                                    .font(ArmilTypography.body)
                                    .monospacedDigit()
                                    .foregroundStyle(ArmilColors.textSecondary)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isUnbinding {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
            } else {
                Menu {
                    Button {
                        aliasDraft = host.alias ?? ""
                        renamingHost = host
                    } label: {
                        Label(appState.t("重命名本地别名", "Rename Local Alias"), systemImage: "pencil")
                    }

                    Button {
                        appState.rePairTargetHost = host
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            appState.showAddHostQRScanner = true
                        }
                    } label: {
                        Label(appState.t("扫码重新配对", "Re-pair via QR"), systemImage: "qrcode.viewfinder")
                    }

                    Button {
                        appState.rePairTargetHost = host
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            appState.showAddHostManualPair = true
                        }
                    } label: {
                        Label(appState.t("手动重新配对", "Re-pair Manually"), systemImage: "keyboard")
                    }

                    Divider()

                    Button(role: .destructive) {
                        triggerUnbind(host)
                    } label: {
                        Label(appState.t("解绑并移除", "Unbind & Remove"), systemImage: "trash")
                    }
                } label: {
                    Reicon("ellipsis", color: ArmilColors.textSecondary)
                        .frame(width: ArmilSpacing.minTouchTarget, height: ArmilSpacing.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(appState.t("更多操作", "Host actions"))
            }
        }
        .padding(.leading, ArmilSpacing.md)
        .padding(.trailing, ArmilSpacing.xs)
        .padding(.vertical, ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .strokeBorder(isActive ? ArmilColors.accent : ArmilColors.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func statusIndicator(host: SavedHost, probe: HostLiveProbeState?) -> some View {
        if host.status == .revoked || probe?.reachability == .revoked || probe?.reachability == .hostIdMismatch {
            Circle()
                .fill(ArmilColors.stop)
                .frame(width: 10, height: 10)
        } else if probe?.reachability == .probing {
            ProgressView()
                .controlSize(.mini)
                .frame(width: 12, height: 12)
        } else if probe?.reachability == .offline {
            Circle()
                .strokeBorder(ArmilColors.stop, lineWidth: 1.5)
                .frame(width: 10, height: 10)
        } else if probe?.reachability == .online || (host.id == appState.activeHostId && !appState.isOffline) {
            Circle()
                .fill(ArmilColors.accent)
                .frame(width: 10, height: 10)
        } else {
            Circle()
                .fill(ArmilColors.border)
                .frame(width: 10, height: 10)
        }
    }

    private var footerActions: some View {
        VStack(spacing: ArmilSpacing.xs) {
            Button {
                appState.rePairTargetHost = nil
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    appState.showAddHostQRScanner = true
                }
            } label: {
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("qrcode.viewfinder", color: ArmilColors.onAccent)
                    Text(appState.t("扫描二维码添加 Mac", "Scan QR Code to Add Mac"))
                        .font(ArmilTypography.bodyLgMedium)
                }
                .foregroundStyle(ArmilColors.onAccent)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                        .fill(ArmilColors.accent)
                )
            }
            .buttonStyle(.plain)

            Button {
                appState.rePairTargetHost = nil
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    appState.showAddHostManualPair = true
                }
            } label: {
                HStack(spacing: ArmilSpacing.xs) {
                    Reicon("keyboard", color: ArmilColors.textPrimary)
                    Text(appState.t("手动输入地址与配对码", "Enter Endpoint & Pairing Code"))
                        .font(ArmilTypography.bodyMedium)
                }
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
    }

    private func triggerUnbind(_ host: SavedHost) {
        Task {
            unbindingHostId = host.id
            defer { unbindingHostId = nil }
            let outcome = await appState.unbindHost(id: host.id, forceLocalOnFailure: false)
            switch outcome {
            case .removed:
                if appState.savedHosts.isEmpty {
                    dismiss()
                }
            case .remoteUnbindFailed(let reason):
                forceRemovePrompt = (host: host, reason: reason)
            }
        }
    }
}

/// Explicit confirmation sheet for multi-host trust-anchor conflicts during pairing (`MH-IOS-01`).
public struct PairingConflictSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let conflict: PendingPairingConflict
    @State private var isResolving = false
    @State private var errorMessage: String?

    public init(conflict: PendingPairingConflict) {
        self.conflict = conflict
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                    if let errorMessage {
                        ArmilAlertBanner(message: errorMessage, isStopTone: true)
                    }

                    switch conflict.kind {
                    case .sameHostIdDifferentEndpoint(let existingHost, let newEndpoint):
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            ArmilTag(appState.t("同一台 Mac 的新地址", "Same Mac, New Endpoint"), tone: .accent)
                            Text(appState.t(
                                "新配对的「\(conflict.incomingHostName)」与已绑定的「\(existingHost.displayName)」拥有相同的核心主机标识。",
                                "The newly paired \"\(conflict.incomingHostName)\" matches the host identity of \"\(existingHost.displayName)\"."
                            ))
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textPrimary)

                            VStack(alignment: .leading, spacing: 6) {
                                endpointRow(label: appState.t("原地址", "Previous"), value: existingHost.endpoint)
                                endpointRow(label: appState.t("新地址", "New"), value: newEndpoint)
                            }
                            .padding(ArmilSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.surface)
                            )
                        }

                        Spacer()

                        VStack(spacing: ArmilSpacing.xs) {
                            Button {
                                resolve(.updateExistingEndpointAndUnbindOld)
                            } label: {
                                Text(appState.t("更新原主机地址（并尽力解绑旧地址）", "Update Host Endpoint & Unbind Old"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.onAccent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 48)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.accent)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isResolving)

                            Button {
                                resolve(.keepAsNewHost)
                            } label: {
                                Text(appState.t("作为新主机保留", "Keep as Separate Host"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 48)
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
                            .disabled(isResolving)
                        }

                    case .endpointHostIdMismatch(let existingHost, _, let incomingHostName):
                        VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                            ArmilTag(appState.t("主机身份变更", "Host Identity Changed"), tone: .stop)
                            Text(appState.t(
                                "地址 \(existingHost.compactEndpointDisplay) 返回了与原记录「\(existingHost.displayName)」不同的主机身份（\(incomingHostName)）。为防止串台，已拒绝沿用旧缓存。",
                                "\(existingHost.compactEndpointDisplay) now reports a different Mac identity (\(incomingHostName)) than \"\(existingHost.displayName)\". Old caches will not be reused."
                            ))
                            .font(ArmilTypography.bodyLg)
                            .foregroundStyle(ArmilColors.textPrimary)
                        }

                        Spacer()

                        VStack(spacing: ArmilSpacing.xs) {
                            Button {
                                resolve(.replaceMismatchedHost)
                            } label: {
                                Text(appState.t("清空旧缓存并替换为新主机", "Clear Old Cache & Replace Host"))
                                    .font(ArmilTypography.bodyLgMedium)
                                    .foregroundStyle(ArmilColors.onStop)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 48)
                                    .background(
                                        RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                            .fill(ArmilColors.stop)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isResolving)
                        }
                    }
                }
                .padding(.horizontal, ArmilSpacing.md)
                .padding(.top, ArmilSpacing.md)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
            .navigationTitle(appState.t("确认主机绑定", "Confirm Host Binding"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("取消", "Cancel")) {
                        resolve(.cancel)
                    }
                    .font(ArmilTypography.bodyMedium)
                    .disabled(isResolving)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func endpointRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(ArmilTypography.body)
                .foregroundStyle(ArmilColors.textSecondary)
            Text(value)
                .font(ArmilTypography.code)
                .foregroundStyle(ArmilColors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func resolve(_ action: PairingConflictResolution) {
        isResolving = true
        Task {
            defer { isResolving = false }
            do {
                try await appState.resolvePairingConflict(action)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
#endif
