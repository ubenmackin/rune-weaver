// Rune Weaver iOS — Tests for QR pairing URI parsing, validation, and round-tripping.

import Foundation
@testable import RuneWeaveriOS
import Testing

struct PairingPayloadTests {
    @Test
    func `Valid pairing URI parses cleanly and round-trips`() throws {
        let raw = "runeweaver://pair?url=http%3A%2F%2F10.0.0.2%3A8080&token=secret-abc-123"
        let parsed = try #require(PairingPayload.parse(raw))
        #expect(parsed.serverURL.absoluteString == "http://10.0.0.2:8080")
        #expect(parsed.token == "secret-abc-123")

        let reparsed = try #require(PairingPayload.parse(parsed.uriString))
        #expect(reparsed == parsed)
    }

    @Test
    func `Rejects wrong URL scheme`() {
        #expect(PairingPayload.parse("https://pair?url=http://10.0.0.2:8080&token=abc") == nil)
    }

    @Test
    func `Rejects empty or whitespace token`() {
        #expect(PairingPayload.parse("runeweaver://pair?url=http://10.0.0.2:8080&token=%20%20") == nil)
        #expect(PairingPayload.parse("runeweaver://pair?url=http://10.0.0.2:8080") == nil)
    }

    @Test
    func `Rejects non-http server URLs and trims trailing slashes`() throws {
        #expect(PairingPayload.validateServerURL("ftp://10.0.0.2:8080") == nil)
        #expect(PairingPayload.validateServerURL("not a url") == nil)
        let trimmed = try #require(PairingPayload.validateServerURL("http://10.0.0.2:8080///"))
        #expect(trimmed.absoluteString == "http://10.0.0.2:8080")
    }
}
