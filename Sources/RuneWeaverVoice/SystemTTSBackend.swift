// Rune Weaver Voice — Native macOS system TTS backend outputting web-playable WAV.

import Foundation
import RuneWeaverCore
#if canImport(AVFoundation)
    import AVFoundation
#endif

/// Synthesizes browser-playable 22.05 kHz PCM WAV audio using `/usr/bin/say`.
public struct SystemTTSBackend: TTSBackend, Sendable {
    public let providerID = "system"
    private static let baseWordsPerMinute = 175.0

    public init() {}

    public func isAvailable() async -> Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/say")
    }

    public func listVoices() async -> [VoiceDescriptor] {
        #if canImport(AVFoundation)
            let voices = AVSpeechSynthesisVoice.speechVoices()
            return voices
                .map { voice in
                    let quality = switch voice.quality {
                    case .premium: "premium"
                    case .enhanced: "enhanced"
                    default: "standard"
                    }
                    return VoiceDescriptor(
                        id: voice.name,
                        name: "\(voice.name) (\(voice.language))",
                        language: voice.language,
                        provider: "system",
                        quality: quality
                    )
                }
                .sorted { lhs, rhs in
                    let rank: (String) -> Int = { quality in
                        switch quality {
                        case "premium": 0
                        case "enhanced": 1
                        default: 2
                        }
                    }
                    if rank(lhs.quality) != rank(rhs.quality) {
                        return rank(lhs.quality) < rank(rhs.quality)
                    }
                    return lhs.name < rhs.name
                }
        #else
            return []
        #endif
    }

    public func synthesize(text: String, voice: String, speed: Double) async throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Data() }

        let sayURL = URL(fileURLWithPath: "/usr/bin/say")
        guard FileManager.default.isExecutableFile(atPath: sayURL.path) else {
            throw VoiceEngineError.ttsUnavailable("macOS say command is unavailable.")
        }

        let inputURL = try AudioFormatConverter.stageSecureBytes(
            Data(trimmed.utf8),
            filename: "rw-tts-in-\(UUID().uuidString).txt"
        )
        defer { try? FileManager.default.removeItem(at: inputURL) }

        let outputURL = try AudioFormatConverter.reserveSecureOutput(
            filename: "rw-tts-out-\(UUID().uuidString).wav"
        )
        defer { try? FileManager.default.removeItem(at: outputURL) }

        var args = [
            "-o", outputURL.path,
            "--file-format=WAVE",
            "--data-format=LEI16@22050"
        ]
        let cleanVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanVoice.isEmpty {
            guard VoiceOverrideValidation.isValidVoice(cleanVoice) else {
                throw VoiceEngineError.synthesisFailed("Invalid voice.")
            }
            args += ["-v", cleanVoice]
        }
        let clampedSpeed = max(0.5, min(2.0, speed))
        let rate = max(90, min(360, Int(round(Self.baseWordsPerMinute * clampedSpeed))))
        args += ["-r", String(rate), "-f", inputURL.path]

        let result = try await BoundedProcessRunner.runAsync(
            executableURL: sayURL,
            arguments: args,
            timeoutSeconds: 60,
            maxOutputBytes: 4096,
            maxErrorBytes: 8192
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outputURL.path)
        guard result.exitCode == 0 else {
            throw VoiceEngineError.synthesisFailed("macOS TTS failed.")
        }
        let data = try Data(contentsOf: outputURL)
        guard !data.isEmpty else {
            throw VoiceEngineError.synthesisFailed("macOS TTS produced empty audio.")
        }
        return data
    }
}
