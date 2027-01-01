// Rune Weaver App — First-run owner-token onboarding sheet and Settings access section.

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import RuneWeaverCore
import RuneWeaverServer
import SwiftUI

/// First-run sheet shown when boot resolves no owner token.
struct OwnerOnboardingView: View {
    /// Live menu-bar model owning the onboarding flag plus the once-only value.
    @Bindable var model: AppModel
    /// Local confirmation that the owner captured the secret; kept in the view
    /// so a sheet dismissal cannot be mistaken for a saved acknowledgement.
    @State private var acknowledgedSaved = false
    /// Transient copy feedback that never carries the secret itself.
    @State private var didCopy = false

    /// Creates the onboarding sheet.
    /// - Parameter model: Menu-bar model driving generation and restart.
    init(model: AppModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set Up Owner Access")
                .font(.headline)
            Text("This Mac can already work locally. Generate an owner token to unlock LAN access from your other devices.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let onceToken = model.generatedOnceToken {
                OwnerOnceTokenView(
                    onceToken: onceToken,
                    fingerprint: model.ownerTokenFingerprint,
                    defaultServerURL: "http://\(model.hostname):\(model.port)",
                    didCopy: $didCopy,
                    acknowledgedSaved: $acknowledgedSaved,
                    isRestarting: model.isRestarting,
                    onCopy: { copyOnceToken(onceToken) },
                    onAcknowledge: {
                        // Clearing plus restart live in the model so the secret leaves memory in
                        // the same hop that adopts the stored credential; the view only forwards the
                        // owner's word that the copy is safe to drop.
                        acknowledgedSaved = false
                        didCopy = false
                        model.acknowledgeGeneratedToken()
                    }
                )
            } else {
                Text("No owner token is stored yet. Loopback keeps working; LAN binds stay refused until you generate one.")
                    .font(.callout)
                if model.isGeneratingOwnerToken {
                    ProgressView("Generating…")
                } else if model.isRestarting {
                    // The adopting restart holds the boot flag across the hop,
                    // so generation stays hidden until the relaunch settles
                    // instead of minting a competing credential mid-restart.
                    ProgressView("Restarting…")
                } else {
                    Button("Generate Owner Token") {
                        acknowledgedSaved = false
                        didCopy = false
                        model.generateOwnerToken()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }

            if let tokenError = model.ownerTokenError {
                // Failures read as next steps (for example naming the
                // environment override that would shadow a replacement) so the
                // owner can recover without dropping to a shell.
                Text(tokenError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
    }

    /// Copies the once-only value to the clipboard without logging it. The pasteboard is the only
    /// copy outside the auth store; nothing here writes the secret to disk or the console.
    private func copyOnceToken(_ token: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(token, forType: .string)
        didCopy = true
    }
}

/// Settings access section for token status plus rotation without Terminal. Status renders the
/// non-secret fingerprint prefix and source label only, so support comparisons never need the
/// credential itself.
struct OwnerTokenSettingsSection: View {
    /// Live menu-bar model owning fingerprint, source, and mint entry points.
    @Bindable var model: AppModel
    /// Local saved-it confirmation scoped to this section's once-only display.
    @State private var acknowledgedSaved = false
    /// Transient copy feedback scoped to this section.
    @State private var didCopy = false

    /// Creates the settings section.
    /// - Parameter model: Menu-bar model driving status plus minting.
    init(model: AppModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Owner Access")
                .font(.headline)

            if let fingerprint = model.ownerTokenFingerprint {
                // Fingerprint prefix only: enough to identify the active
                // credential for support, infeasible to recover it from.
                Text("Status: configured")
                    .font(.callout)
                Text("fingerprint: \(fingerprint) (SHA-256 prefix, non-secret)")
                    .font(.callout)
                    .textSelection(.enabled)
                if let source = model.ownerTokenSourceLabel {
                    Text("source: \(source)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if model.isGeneratingOwnerToken {
                    ProgressView("Rotating…")
                } else if model.isRestarting {
                    // Same single-flight as onboarding: the adopting restart is
                    // the only writer until boot settles, so Rotate stays
                    // hidden instead of minting mid-restart.
                    ProgressView("Restarting…")
                } else {
                    Button("Rotate Owner Token") {
                        acknowledgedSaved = false
                        didCopy = false
                        model.rotateOwnerToken()
                    }
                    .disabled(model.isRestarting)
                }
            } else {
                Text("Status: not configured. LAN binds are refused until a token exists.")
                    .font(.callout)
                if model.isGeneratingOwnerToken {
                    ProgressView("Generating…")
                } else if model.isRestarting {
                    ProgressView("Restarting…")
                } else {
                    Button("Generate Owner Token") {
                        acknowledgedSaved = false
                        didCopy = false
                        model.generateOwnerToken()
                    }
                }
            }

            if let onceToken = model.generatedOnceToken {
                Divider()
                OwnerOnceTokenView(
                    onceToken: onceToken,
                    fingerprint: model.ownerTokenFingerprint,
                    defaultServerURL: "http://\(model.hostname):\(model.port)",
                    didCopy: $didCopy,
                    acknowledgedSaved: $acknowledgedSaved,
                    isRestarting: model.isRestarting,
                    onCopy: { copyOnceToken(onceToken) },
                    onAcknowledge: {
                        acknowledgedSaved = false
                        didCopy = false
                        model.acknowledgeGeneratedToken()
                    }
                )
            }

            Divider()
            PairIOSQRView(
                defaultServerURL: "http://\(model.hostname):\(model.port)",
                prefilledToken: model.generatedOnceToken
            )

            if let baseURL = URL(string: "http://127.0.0.1:\(model.port)") {
                Divider()
                APNsSettingsSection(serverBaseURL: baseURL) {
                    let config = (try? RuneWeaverConfig.loadDefault()) ?? RuneWeaverConfig()
                    return try? await ServerAuthTokenStore(authConfig: config.auth).resolve()?.token
                }
            }

            if let tokenError = model.ownerTokenError {
                Text(tokenError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button("Refresh Status") {
                model.refreshOwnerTokenStatus()
            }
            .font(.callout)
        }
        .onAppear {
            // Status is cheap and credential-free, so the section reconciles
            // with the store every time it appears instead of trusting a stale
            // boot-time snapshot.
            model.refreshOwnerTokenStatus()
        }
    }

    /// Copies the once-only replacement without retaining or logging it.
    /// - Parameter token: Once-only value currently displayed.
    private func copyOnceToken(_ token: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(token, forType: .string)
        didCopy = true
    }
}

/// Once-only secret presentation shared by onboarding and Settings.
private struct OwnerOnceTokenView: View {
    /// Once-only secret held in memory by the menu model, never persisted here.
    let onceToken: String
    /// Non-secret prefix identifying the minted value for later comparison.
    let fingerprint: String?
    /// Default server URL used if the owner reveals the pairing QR code.
    let defaultServerURL: String
    /// Whether the copy action confirmed, shown without echoing the secret.
    @Binding var didCopy: Bool
    /// Owner's word that the secret is stored elsewhere; gates the restart.
    @Binding var acknowledgedSaved: Bool
    /// Whether the adopting restart is in flight, disabling the acknowledgement
    /// action so concurrent confirmations collapse to one shutdown+boot.
    let isRestarting: Bool
    /// Copies the displayed value to the clipboard.
    let onCopy: () -> Void
    /// Clears the in-memory value and restarts the service to adopt it.
    let onAcknowledge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shown once: copy it now:")
                .font(.callout)
                .bold()
            Text(onceToken)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
                .cornerRadius(6)
            HStack {
                Button(didCopy ? "Copied" : "Copy") {
                    onCopy()
                }
                .keyboardShortcut("c", modifiers: .command)
                if let fingerprint {
                    Text("fingerprint: \(fingerprint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            // A refresh or a lost copy has exactly one recovery — rotate again
            // from Settings — because the secret is never retained for re-show.
            Text(
                "If you lose this value or refresh before copying, it cannot be shown again. "
                    + "Copy it now, then acknowledge below; a replacement comes from Rotate in Settings."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            PairIOSQRView(defaultServerURL: defaultServerURL, prefilledToken: onceToken)
            Toggle("I saved it somewhere safe", isOn: $acknowledgedSaved)
                .toggleStyle(.checkbox)
            if isRestarting {
                ProgressView("Restarting…")
            } else {
                Button("I Saved It: Restart Service to Adopt Token") {
                    onAcknowledge()
                }
                .disabled(!acknowledgedSaved || isRestarting)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// In-memory QR pairing generator for the native Rune Weaver iOS/iPadOS app.
/// Encodes `runeweaver://pair?url=<url>&token=<token>` locally via CoreImage; never logs or stores the secret.
struct PairIOSQRView: View {
    let defaultServerURL: String
    let prefilledToken: String?

    @State private var isExpanded = false
    @State private var serverURLText = ""
    @State private var pastedToken = ""

    private var activeToken: String {
        if let prefilledToken, !prefilledToken.isEmpty {
            return prefilledToken
        }
        return pastedToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var pairingURI: String? {
        let trimmedURL = serverURLText.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty,
              !activeToken.isEmpty
        else { return nil }
        var components = URLComponents()
        components.scheme = "runeweaver"
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "url", value: url.absoluteString),
            URLQueryItem(name: "token", value: activeToken)
        ]
        return components.string
    }

    var body: some View {
        DisclosureGroup("Pair iOS App (QR)", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scan from the Rune Weaver iOS/iPadOS app over your WireGuard VPN. The QR code is generated strictly in memory.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("http://10.0.0.2:8080", text: $serverURLText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                if prefilledToken == nil {
                    SecureField("Paste owner token", text: $pastedToken)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                }
                if let uri = pairingURI, let qrImage = Self.makeQRCode(from: uri) {
                    HStack {
                        Spacer()
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 180, height: 180)
                            .padding(12)
                            .background(Color.white)
                            .cornerRadius(10)
                        Spacer()
                    }
                    Button("Copy Pairing URI") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(uri, forType: .string)
                    }
                    .font(.callout)
                } else {
                    Text("Enter a valid VPN URL and owner token to generate the QR code.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        }
        .onAppear {
            if serverURLText.isEmpty {
                serverURLText = defaultServerURL
            }
        }
    }

    private static func makeQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
