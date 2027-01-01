// Rune Weaver iOS — Minimal QR code scanner with Simulator paste fallback.

import SwiftUI

#if !targetEnvironment(simulator)
    import AVFoundation
#endif

struct QRScannerView: View {
    let onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pastedURI = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                #if targetEnvironment(simulator)
                    simulatorFallback
                #else
                    DeviceQRCameraView(onScan: onScan)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(RWColors.accentViolet.opacity(0.75), lineWidth: 2)
                        )
                        .padding(.horizontal, 20)
                        .frame(maxHeight: 360)

                    Text("Point your camera at the Pair iOS App QR code in the Rune Weaver macOS menu bar.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                #endif

                Spacer()
            }
            .padding(.top, 20)
            .background(RWColors.bgMain.ignoresSafeArea())
            .navigationTitle("Scan Pairing QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var simulatorFallback: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 22))
                    .foregroundStyle(RWColors.accentViolet)
                Text("Simulator Camera Unavailable")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
            }

            Text("Paste a `runeweaver://pair?url=...&token=...` URI from your Mac menu bar to test pairing.")
                .font(.system(size: 12.5))
                .foregroundStyle(RWColors.textSecondary)

            TextField("runeweaver://pair?url=...", text: $pastedURI)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(RWColors.textPrimary)
                .padding(10)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(RWColors.hairline, lineWidth: 1)
                )

            Button {
                onScan(pastedURI)
            } label: {
                Text("Use Pairing Link")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(pastedURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .rwCard()
        .padding(.horizontal, 16)
    }
}

#if !targetEnvironment(simulator)
    private struct DeviceQRCameraView: UIViewRepresentable {
        let onScan: (String) -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator(onScan: onScan)
        }

        func makeUIView(context: Context) -> CameraPreviewView {
            let view = CameraPreviewView()
            let session = AVCaptureSession()
            context.coordinator.session = session

            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input)
            else { return view }

            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
                output.metadataObjectTypes = [.qr]
            }

            view.previewLayer?.session = session
            view.previewLayer?.videoGravity = .resizeAspectFill
            DispatchQueue.global(qos: .userInitiated).async {
                session.startRunning()
            }
            return view
        }

        func updateUIView(_: CameraPreviewView, context _: Context) {}

        static func dismantleUIView(_: CameraPreviewView, coordinator: Coordinator) {
            coordinator.session?.stopRunning()
        }

        final class CameraPreviewView: UIView {
            override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
            var previewLayer: AVCaptureVideoPreviewLayer? {
                layer as? AVCaptureVideoPreviewLayer
            }
        }

        @MainActor
        final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
            var session: AVCaptureSession?
            private var didEmit = false
            private let onScan: (String) -> Void

            init(onScan: @escaping (String) -> Void) {
                self.onScan = onScan
            }

            nonisolated func metadataOutput(
                _: AVCaptureMetadataOutput,
                didOutput metadataObjects: [AVMetadataObject],
                from _: AVCaptureConnection
            ) {
                guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                      readable.type == .qr,
                      let stringValue = readable.stringValue
                else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.didEmit else { return }
                    self.didEmit = true
                    self.session?.stopRunning()
                    self.onScan(stringValue)
                }
            }
        }
    }
#endif
