// Rune Weaver Voice — Protocol abstraction for speech-to-text backends.

import Foundation

/// Speech-to-text engine accepting a normalized 16 kHz mono WAV file URL.
public protocol STTBackend: Sendable {
    /// Stable provider identifier (`whisper` or `apple`).
    var providerID: String { get }

    /// Whether this backend can run right now without provisioning.
    func isAvailable() async -> Bool

    /// Transcribes speech from a normalized local WAV file.
    /// - Parameters:
    ///   - wavURL: Owner-only 16 kHz mono PCM WAV file.
    ///   - model: Requested Whisper model name (ignored by Apple Speech).
    ///   - language: `auto` or BCP-47 tag.
    func transcribe(wavURL: URL, model: String, language: String) async throws -> String
}
