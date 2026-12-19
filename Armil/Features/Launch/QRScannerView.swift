#if canImport(SwiftUI)
import AVFoundation
import SwiftUI

/// `AVFoundation` QR Scanner for `{ v: 1, endpoint, code, expiresAt }` (`docs/SPEC.md` M-IOS-01).
public struct QRScannerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    public let rePairTargetHost: SavedHost?

    @State private var statusError: String?
    @State private var isPairing: Bool = false
    @State private var cameraAuthorized: Bool = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var cameraDenied: Bool = false

    public init(rePairTargetHost: SavedHost? = nil) {
        self.rePairTargetHost = rePairTargetHost
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                ArmilColors.canvas.ignoresSafeArea()

                VStack(spacing: ArmilSpacing.md) {
                    if let statusError {
                        ArmilAlertBanner(message: statusError, isStopTone: true)
                    }

                    if cameraAuthorized {
                        ZStack {
                            CameraQRPreview { rawString in
                                handleScannedPayload(rawString)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                                    .strokeBorder(ArmilColors.border, lineWidth: 1)
                            )

                            if isPairing {
                                RoundedRectangle(cornerRadius: ArmilRadius.lg, style: .continuous)
                                    .fill(ArmilColors.scrim)
                                ProgressView(appState.t("配对中…", "Pairing…"))
                                    .font(ArmilTypography.bodyMedium)
                                    .foregroundStyle(ArmilColors.textInverse)
                                    .tint(ArmilColors.textInverse)
                            }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .padding(.horizontal, ArmilSpacing.lg)
                    } else if cameraDenied {
                        VStack(spacing: ArmilSpacing.sm) {
                            Reicon("camera.fill", color: ArmilColors.textSecondary)
                            Text(appState.t("需要相机权限才能扫描 Mac 配对二维码。", "Camera permission is required to scan the Mac pairing QR code."))
                                .font(ArmilTypography.body)
                                .foregroundStyle(ArmilColors.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(ArmilSpacing.lg)
                    } else {
                        ProgressView()
                            .tint(ArmilColors.textSecondary)
                    }

                    Text(appState.t("请对准 Mac Core → 配对移动设备 中显示的二维码。", "Point at the QR code shown in Mac Core → Pair Mobile Device."))
                        .font(ArmilTypography.body)
                        .foregroundStyle(ArmilColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, ArmilSpacing.lg)

                    Spacer()
                }
                .padding(.top, ArmilSpacing.md)
                .padding(.bottom, ArmilSpacing.bottomSafeClearance)
            }
            .navigationTitle(appState.t("扫描 Mac 二维码", "Scan Mac QR Code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("关闭", "Close")) { dismiss() }
                        .font(ArmilTypography.bodyMedium)
                }
            }
            .task {
                await requestCameraAccessIfNeeded()
            }
        }
    }

    private func requestCameraAccessIfNeeded() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            cameraAuthorized = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraAuthorized = granted
            cameraDenied = !granted
        default:
            cameraAuthorized = false
            cameraDenied = true
        }
    }

    private func handleScannedPayload(_ raw: String) {
        guard !isPairing else { return }
        guard let data = raw.data(using: .utf8),
              let payload = try? JSONDecoder().decode(PairingQRPayload.self, from: data),
              payload.v == 1 else {
            statusError = appState.t("无法识别的二维码，请扫描 Armil 配对码（v1）。", "Unrecognized QR code. Expected Armil pairing payload (v1).")
            return
        }

        statusError = nil
        isPairing = true
        Task {
            defer { isPairing = false }
            do {
                _ = try await appState.completePairing(
                    rawEndpoint: payload.endpoint,
                    code: payload.code,
                    rePairTargetHostId: rePairTargetHost?.id
                )
                dismiss()
            } catch let error as ArmilAPIError {
                statusError = ManualPairView.formatPairingError(error, endpoint: payload.endpoint)
            } catch {
                statusError = error.localizedDescription
            }
        }
    }
}

#if canImport(UIKit)
private struct CameraQRPreview: UIViewRepresentable {
    let onScan: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan)
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        context.coordinator.configure(in: view)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
        private let onScan: (String) -> Void
        private let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "dev.armil.qrscanner")
        private var lastScannedValue: String?

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        @MainActor
        func configure(in previewView: PreviewView) {
            previewView.previewLayer.session = session
            previewView.previewLayer.videoGravity = .resizeAspectFill

            sessionQueue.async { [weak self] in
                guard let self else { return }
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    return
                }
                self.session.addInput(input)

                let output = AVCaptureMetadataOutput()
                guard self.session.canAddOutput(output) else { return }
                self.session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                output.metadataObjectTypes = [.qr]
                self.session.startRunning()
            }
        }

        func stop() {
            sessionQueue.async { [weak self] in
                self?.session.stopRunning()
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = readable.stringValue,
                  value != lastScannedValue else {
                return
            }
            lastScannedValue = value
            onScan(value)
        }
    }
}
#endif
#endif
