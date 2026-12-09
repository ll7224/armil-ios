#if canImport(SwiftUI)
import SwiftUI

/// Single-screen First-Run Pairing (`docs/SPEC.md` M-IOS-01 & `DESIGN.md` §2/§4).
/// - Zero marketing carousel and zero taglines.
/// - Level IV Six-Bar Keystone (`72 × 72pt`) + `Armil` wordmark + 3 readiness rows (`Tailscale`, `Mac Core`, `Keychain`)
///   + two full-width actions (`Scan Mac QR Code`, `Pair Manually`).
public struct FirstRunPairingView: View {
    @Environment(AppState.self) private var appState
    public let revocationBanner: String?

    @State private var showQRScanner = false
    @State private var showManualPair = false

    public init(revocationBanner: String? = nil) {
        self.revocationBanner = revocationBanner
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let revocationBanner, !revocationBanner.isEmpty {
                        ArmilAlertBanner(message: revocationBanner, isStopTone: true)
                    }

                    // Top-right quick language toggle (中文 / EN)
                    HStack {
                        Spacer()
                        HStack(spacing: 2) {
                            ForEach(ArmilLanguage.allCases, id: \.self) { option in
                                let isSelected = appState.language == option
                                Button {
                                    appState.language = option
                                } label: {
                                    Text(option.shortCode)
                                        .font(ArmilTypography.bodyMedium)
                                        .foregroundStyle(isSelected ? ArmilColors.onAccent : ArmilColors.textSecondary)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 32)
                                        .background(
                                            RoundedRectangle(cornerRadius: ArmilRadius.sm, style: .continuous)
                                                .fill(isSelected ? ArmilColors.accent : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .fill(ArmilColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                .strokeBorder(ArmilColors.border, lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, ArmilSpacing.lg)
                    .padding(.top, ArmilSpacing.sm)

                    Spacer(minLength: ArmilSpacing.md)

                    VStack(spacing: ArmilSpacing.md) {
                        KeystoneMarkView(level: .level4, size: 72)

                        Text("Armil")
                            .font(ArmilTypography.titleStrong)
                            .foregroundStyle(ArmilColors.textPrimary)
                    }

                    Spacer(minLength: ArmilSpacing.lg)

                    // 3 readiness rows: Tailscale, Mac Core, Keychain
                    VStack(spacing: ArmilSpacing.xs) {
                        readinessRow(
                            icon: "network",
                            title: "Tailscale",
                            detail: appState.t("端到端 TLS 直连你的 Mac", "Direct P2P TLS to your Mac")
                        )
                        readinessRow(
                            icon: "desktopcomputer",
                            title: "Mac Core",
                            detail: appState.t("协议 v1 · /api/v1/*", "Protocol v1 · /api/v1/*")
                        )
                        readinessRow(
                            icon: "key",
                            title: appState.t("钥匙串", "Keychain"),
                            detail: appState.t("单设备独立可吊销令牌", "Per-device revocable token")
                        )
                    }
                    .padding(.horizontal, ArmilSpacing.lg)

                    Spacer(minLength: ArmilSpacing.lg)

                    VStack(spacing: ArmilSpacing.sm) {
                        Button {
                            showQRScanner = true
                        } label: {
                            HStack(spacing: ArmilSpacing.xs) {
                                Reicon("qrcode.viewfinder", color: ArmilColors.onAccent)
                                Text(appState.t("扫描 Mac 二维码", "Scan Mac QR Code"))
                                    .font(ArmilTypography.bodyLgMedium)
                            }
                            .foregroundStyle(ArmilColors.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 52)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.accent)
                            )
                        }
                        .buttonStyle(.plain)

                        Button {
                            showManualPair = true
                        } label: {
                            HStack(spacing: ArmilSpacing.xs) {
                                Reicon("keyboard", color: ArmilColors.textPrimary)
                                Text(appState.t("手动配对", "Pair Manually"))
                                    .font(ArmilTypography.bodyLgMedium)
                            }
                            .foregroundStyle(ArmilColors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 52)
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
                    .padding(.horizontal, ArmilSpacing.lg)
                    .padding(.bottom, ArmilSpacing.bottomSafeClearance)
                }
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerView()
                    .environment(appState)
            }
            .navigationDestination(isPresented: $showManualPair) {
                ManualPairView()
                    .environment(appState)
            }
        }
    }

    private func readinessRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: ArmilSpacing.sm) {
            Reicon(icon, color: ArmilColors.textPrimary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ArmilTypography.bodyLgMedium)
                    .foregroundStyle(ArmilColors.textPrimary)
                Text(detail)
                    .font(ArmilTypography.body)
                    .foregroundStyle(ArmilColors.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, ArmilSpacing.md)
        .padding(.vertical, ArmilSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                .fill(ArmilColors.surface)
        )
    }
}
#endif
