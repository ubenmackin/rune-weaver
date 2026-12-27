// Rune Weaver Core — Validation rules for the [voice] configuration section.

import Foundation

extension RuneWeaverConfig {
    /// Validates the `[voice]` section bounds and allowed identifiers.
    func validateVoiceSection() throws {
        if !VoiceConfig.allowedSTTProviders.contains(voice.sttProvider) {
            throw ConfigError.validationError(
                field: "voice.stt_provider",
                message: "must be one of \(VoiceConfig.allowedSTTProviders.joined(separator: ", ")) (got '\(voice.sttProvider)')"
            )
        }
        if !VoiceConfig.allowedWhisperModels.contains(voice.whisperModel) {
            throw ConfigError.validationError(
                field: "voice.whisper_model",
                message: "must be one of \(VoiceConfig.allowedWhisperModels.joined(separator: ", ")) (got '\(voice.whisperModel)')"
            )
        }
        if !VoiceConfig.allowedTTSProviders.contains(voice.ttsProvider) {
            throw ConfigError.validationError(
                field: "voice.tts_provider",
                message: "must be one of \(VoiceConfig.allowedTTSProviders.joined(separator: ", ")) (got '\(voice.ttsProvider)')"
            )
        }
        if voice.ttsVoice.count > VoiceConfig.maxTTSVoiceLength {
            throw ConfigError.validationError(
                field: "voice.tts_voice",
                message: "must not exceed \(VoiceConfig.maxTTSVoiceLength) characters"
            )
        }
        if !voice.ttsSpeed.isFinite || voice.ttsSpeed < VoiceConfig.minTTSSpeed || voice.ttsSpeed > VoiceConfig.maxTTSSpeed {
            throw ConfigError.validationError(
                field: "voice.tts_speed",
                message: "must be between \(VoiceConfig.minTTSSpeed) and \(VoiceConfig.maxTTSSpeed) (got \(voice.ttsSpeed))"
            )
        }
        if !Self.isValidVoiceLanguage(voice.language) {
            throw ConfigError.validationError(
                field: "voice.language",
                message: "must be 'auto' or a BCP-47 tag (2-16 ASCII letters, digits, or hyphens; got '\(voice.language)')"
            )
        }
        if voice.idleUnloadSeconds < 0 || voice.idleUnloadSeconds > VoiceConfig.maxIdleUnloadSeconds {
            throw ConfigError.validationError(
                field: "voice.idle_unload_seconds",
                message: "must be between 0 and \(VoiceConfig.maxIdleUnloadSeconds) (got \(voice.idleUnloadSeconds))"
            )
        }
    }

    private static func isValidVoiceLanguage(_ value: String) -> Bool {
        if value == "auto" { return true }
        guard value.count >= 2, value.count <= 16 else { return false }
        return value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "-")
        }
    }
}
