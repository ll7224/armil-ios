#if canImport(SwiftUI)
import SwiftUI

/// Manual Pairing view (`docs/SPEC.md` M-IOS-01 & §1.3):
/// - Strict `EndpointValidator` enforcement.
/// - One-time pairing code uses `SecureField`, disables autocorrect/autocapitalization,
///   is held strictly in transient view memory, and is wiped on navigation back, backgrounding, or completion.
/// - Dedicated pairing error banners for 503 unreachable, 409 expired/used, 401 invalid code, 429 rate limit.
public struct ManualPairView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    public let rePairTargetHost: SavedHost?
    public let isModalSheet: Bool

    @State private var hostEndpoint: String
    @State private var oneTimeCode: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorBanner: String?

    public init(rePairTargetHost: SavedHost? = nil, isModalSheet: Bool = false) {
        self.rePairTargetHost = rePairTargetHost
        self.isModalSheet = isModalSheet
        _hostEndpoint = State(initialValue: rePairTargetHost?.endpoint ?? "")
    }

    public var body: some View {
        Group {
            if isModalSheet {
                NavigationStack {
                    formContent
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(appState.t("关闭", "Close")) { dismiss() }
                                    .font(ArmilTypography.bodyMedium)
                            }
                        }
                }
            } else {
                formContent
            }
        }
    }

    private var formContent: some View {
        ZStack {
            ArmilColors.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: ArmilSpacing.md) {
                    if let errorBanner {
                        Text(errorBanner)
                            .font(ArmilTypography.body)
                            .foregroundStyle(ArmilColors.stop)
                            .padding(ArmilSpacing.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .fill(ArmilColors.stopSoft)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.md, style: .continuous)
                                    .strokeBorder(ArmilColors.stop, lineWidth: 1)
                            )
                    }

                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                        Text(appState.t("主机地址", "Host Endpoint"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)

                        TextField("https://mac-studio.tail1234.ts.net", text: $hostEndpoint)
                            .font(ArmilTypography.code)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .padding(ArmilSpacing.sm)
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

                    VStack(alignment: .leading, spacing: ArmilSpacing.xs) {
                        Text(appState.t("一次性配对码", "One-Time Pairing Code"))
                            .font(ArmilTypography.bodyMedium)
                            .foregroundStyle(ArmilColors.textSecondary)

                        SecureField("K7M4-9X2Q", text: $oneTimeCode)
                            .font(ArmilTypography.code)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .textContentType(.oneTimeCode)
                            .padding(ArmilSpacing.sm)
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

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: ArmilSpacing.xs) {
                            if isSubmitting {
                                ProgressView()
                                    .tint(ArmilColors.onAccent)
                            }
                            Text(isSubmitting ? appState.t("配对中…", "Pairing…") : appState.t("连接并保存到钥匙串", "Connect & Save to Keychain"))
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
                    .disabled(isSubmitting || hostEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || oneTimeCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity((isSubmitting || hostEndpoint.isEmpty || oneTimeCode.isEmpty) ? 0.5 : 1.0)
                    .padding(.top, ArmilSpacing.xs)
                }
                .padding(.horizontal, ArmilSpacing.lg)
                .padding(.top, ArmilSpacing.md)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
        }
        .navigationTitle(
            rePairTargetHost != nil
                ? appState.t("重新配对", "Re-pair Mac")
                : appState.t("手动配对", "Pair Manually")
        )
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            wipeTransientCode()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                wipeTransientCode()
            }
        }
    }

    private func wipeTransientCode() {
        oneTimeCode = ""
    }

    private func submit() {
        errorBanner = nil
        let rawEndpoint = hostEndpoint
        let code = oneTimeCode

        isSubmitting = true
        Task {
            defer {
                isSubmitting = false
                wipeTransientCode()
            }
            do {
                _ = try await appState.completePairing(
                    rawEndpoint: rawEndpoint,
                    code: code,
                    rePairTargetHostId: rePairTargetHost?.id
                )
                if isModalSheet {
                    dismiss()
                }
            } catch let error as ArmilAPIError {
                errorBanner = Self.formatPairingError(error, endpoint: rawEndpoint)
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    public static func formatPairingError(_ error: ArmilAPIError, endpoint: String? = nil) -> String {
        PairingErrorFormatter.format(error, endpoint: endpoint)
    }
}
#endif
