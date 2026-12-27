// Rune Weaver Voice — Protocol abstraction for text-to-speech backends.

import Foundation

/// Text-to-speech engine returning browser-playable audio bytes.
public protocol TTSBackend: Sendable {
    /// Stable provider identifier (`kokoro` or `system`).
    var providerID: String { get }

    /// Whether this backend can run right now without provisioning.
    func isAvailable() async -> Bool

    /// Lists selectable voices offered by this backend.
    func listVoices() async -> [VoiceDescriptor]

    /// Synthesizes plain spoken text into WAV bytes.
    func synthesize(text: String, voice: String, speed: Double) async throws -> Data
}
