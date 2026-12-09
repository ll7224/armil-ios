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

    @State private var hostEndpoint: String = ""
    @State private var oneTimeCode: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorBanner: String?

    public init() {}

    public var body: some View {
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
        .navigationTitle(appState.t("手动配对", "Pair Manually"))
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
                try await appState.completePairing(rawEndpoint: rawEndpoint, code: code)
            } catch let error as ArmilAPIError {
                errorBanner = Self.formatPairingError(error, endpoint: rawEndpoint)
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    public static func formatPairingError(_ error: ArmilAPIError, endpoint: String? = nil) -> String {
        switch error {
        case .invalidEndpoint(let validationError):
            return validationError.localizedDescription
        case .serviceUnavailable(let message, _):
            return armilText("主机返回 503 服务不可用：\(message)", "Host returned 503 Service Unavailable: \(message)")
        case .networkUnavailable(let detail):
            let trimmedEndpoint = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let validated = try? EndpointValidator.validate(trimmedEndpoint), validated.isLoopback {
                #if !targetEnvironment(simulator)
                return armilText(
                    "真机无法连接本机回环地址（\(validated.origin)），请填写 Mac 的 Tailscale HTTPS 域名（https://<mac>.ts.net）。",
                    "Cannot connect to loopback address (\(validated.origin)) from a physical iPhone. Use your Mac's Tailscale HTTPS origin (https://<mac>.ts.net)."
                )
                #endif
            }
            if !trimmedEndpoint.isEmpty {
                return armilText("连接 \(trimmedEndpoint) 网络异常：\(detail)", "Network error reaching \(trimmedEndpoint): \(detail)")
            }
            return armilText("网络异常：\(detail)", "Network error: \(detail)")
        case .conflict(_, let code):
            if code == "PAIRING_CODE_EXPIRED" || code == "PAIRING_CODE_USED" {
                return armilText("配对码已过期或已使用（409），请在 Mac 端重新生成。", "Pairing code expired or already used (409). Generate a new code on your Mac.")
            }
            return armilText("配对码已过期或已使用（409）。", "Pairing code expired or already used (409).")
        case .unauthorized, .deviceTokenRevoked:
            return armilText("配对码无效（401），请核对 Mac 端显示的配对码。", "Invalid pairing code (401). Double-check the code shown on your Mac.")
        case .rateLimited:
            return armilText("配对尝试过于频繁（429），请稍后再试。", "Too many pairing attempts (429). Wait a moment before trying again.")
        default:
            return error.localizedDescription
        }
    }
}
#endif
