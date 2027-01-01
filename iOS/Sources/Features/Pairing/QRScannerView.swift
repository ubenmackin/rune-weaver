// Rune Weaver iOS — Minimal QR code scanner with Simulator paste fallback.

import SwiftUI

#if !targetEnvironment(simulator)
    import Vision
    import VisionKit
#endif

struct QRScannerView: View {
    let onScan: @MainActor (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pastedURI = ""
    @State private var scannerError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                #if targetEnvironment(simulator)
                    manualFallback(
                        title: "Simulator Camera Unavailable",
                        message: "Paste a `runeweaver://pair?url=...&token=...` URI from your Mac menu bar to test pairing."
                    )
                #else
                    if DataScannerViewController.isSupported,
                       DataScannerViewController.isAvailable,
                       scannerError == nil
                    {
                        DeviceQRCameraView(
                            onScan: onScan,
                            onError: { message in
                                scannerError = message
                            }
                        )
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
                    } else {
                        manualFallback(
                            title: "Camera Scanner Unavailable",
                            message: scannerError ?? "Camera QR scanning is unavailable on this device. Paste a `runeweaver://pair?url=...&token=...` URI instead."
                        )
                    }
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

    private func manualFallback(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 22))
                    .foregroundStyle(RWColors.accentViolet)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
            }

            Text(message)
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
    private struct DeviceQRCameraView: UIViewControllerRepresentable {
        let onScan: @MainActor (String) -> Void
        let onError: @MainActor (String) -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator(onScan: onScan)
        }

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let controller = DataScannerViewController(
                recognizedDataTypes: [.barcode(symbologies: [.qr])],
                qualityLevel: .balanced,
                recognizesMultipleItems: false,
                isGuidanceEnabled: true,
                isHighlightingEnabled: true
            )
            controller.delegate = context.coordinator
            do {
                try controller.startScanning()
            } catch {
                onError("Could not start QR scanner: \(error.localizedDescription)")
            }
            return controller
        }

        func updateUIViewController(_: DataScannerViewController, context _: Context) {}

        static func dismantleUIViewController(_ uiViewController: DataScannerViewController, coordinator _: Coordinator) {
            uiViewController.stopScanning()
        }

        @MainActor
        final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            private var didEmit = false
            private let onScan: @MainActor (String) -> Void

            init(onScan: @escaping @MainActor (String) -> Void) {
                self.onScan = onScan
            }

            func dataScanner(
                _ dataScanner: DataScannerViewController,
                didAdd addedItems: [RecognizedItem],
                allItems _: [RecognizedItem]
            ) {
                guard !didEmit else { return }
                for item in addedItems {
                    if case let .barcode(barcode) = item,
                       let value = barcode.payloadStringValue,
                       !value.isEmpty
                    {
                        didEmit = true
                        dataScanner.stopScanning()
                        onScan(value)
                        return
                    }
                }
            }
        }
    }
#endif
