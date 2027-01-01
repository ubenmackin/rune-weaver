// Rune Weaver iOS — QR Pairing URL parser & validator (`runeweaver://pair?url=...&token=...`).

import Foundation

struct PairingPayload: Sendable, Equatable {
    static let scheme = "runeweaver"
    static let host = "pair"

    let serverURL: URL
    let token: String

    /// Parses a scanned QR string or deep link URL.
    static func parse(_ raw: String) -> PairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == host,
              let items = components.queryItems,
              let rawURL = items.first(where: { $0.name == "url" })?.value,
              let validatedURL = validateServerURL(rawURL),
              let rawToken = items.first(where: { $0.name == "token" })?.value
        else { return nil }

        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        return PairingPayload(serverURL: validatedURL, token: token)
    }

    /// Validates a user-entered server URL (must be http/https with non-empty host).
    static func validateServerURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty
        else { return nil }
        return url
    }

    /// Generates the canonical QR URI string.
    var uriString: String {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "url", value: serverURL.absoluteString),
            URLQueryItem(name: "token", value: token)
        ]
        return components.string ?? ""
    }
}
