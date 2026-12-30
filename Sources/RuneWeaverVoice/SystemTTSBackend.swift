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
            let rank: (String) -> Int = { quality in
                switch quality {
                case "premium": 0
                case "enhanced": 1
                default: 2
                }
            }
            var bestByKey: [String: VoiceDescriptor] = [:]
            for voice in AVSpeechSynthesisVoice.speechVoices() {
                let quality = switch voice.quality {
                case .premium: "premium"
                case .enhanced: "enhanced"
                default: "standard"
                }
                let descriptor = VoiceDescriptor(
                    id: voice.name,
                    name: "\(voice.name) (\(voice.language))",
                    language: voice.language,
                    provider: "system",
                    quality: quality
                )
                let key = "\(voice.name.lowercased())|\(voice.language.lowercased())"
                if let existing = bestByKey[key] {
                    if rank(descriptor.quality) < rank(existing.quality) {
                        bestByKey[key] = descriptor
                    }
                } else {
                    bestByKey[key] = descriptor
                }
            }
            return bestByKey.values.sorted { lhs, rhs in
                if rank(lhs.quality) != rank(rhs.quality) {
                    return rank(lhs.quality) < rank(rhs.quality)
                }
                if lhs.name != rhs.name {
                    return lhs.name < rhs.name
                }
                return lhs.language < rhs.language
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
            RuneWeaverLog.voice.error("SystemTTSBackend: say failed exit=\(result.exitCode)")
            throw VoiceEngineError.synthesisFailed("macOS TTS failed.")
        }
        let rawData = try Data(contentsOf: outputURL)
        guard !rawData.isEmpty else {
            RuneWeaverLog.voice.error("SystemTTSBackend: say exited 0 with empty file")
            throw VoiceEngineError.synthesisFailed("macOS TTS produced empty audio.")
        }
        let canonical = Self.canonicalizePCM16WAV(rawData)
        guard let canonical, canonical.count > 44 else {
            RuneWeaverLog.voice.error("SystemTTSBackend: say produced 0 audio frames (rawSize=\(rawData.count))")
            throw VoiceEngineError.synthesisFailed("macOS TTS produced empty audio.")
        }
        return canonical
    }

    /// Rewrites a PCM WAV into a canonical 44-byte RIFF/WAVE/fmt/data header, stripping Apple `FLLR` padding chunks.
    static func canonicalizePCM16WAV(_ raw: Data) -> Data? {
        guard raw.count >= 44,
              raw.prefix(4) == Data("RIFF".utf8),
              raw.subdata(in: 8 ..< 12) == Data("WAVE".utf8)
        else { return nil }

        func readU32(_ offset: Int) -> UInt32 {
            UInt32(raw[raw.startIndex + offset])
                | (UInt32(raw[raw.startIndex + offset + 1]) << 8)
                | (UInt32(raw[raw.startIndex + offset + 2]) << 16)
                | (UInt32(raw[raw.startIndex + offset + 3]) << 24)
        }

        var offset = 12
        var fmtBody: Data?
        var audioBody: Data?

        while offset + 8 <= raw.count {
            let chunkID = raw.subdata(in: offset ..< (offset + 4))
            let chunkSize = Int(readU32(offset + 4))
            let bodyStart = offset + 8
            guard chunkSize >= 0, bodyStart <= raw.count else { break }
            let bodyEnd = min(bodyStart + chunkSize, raw.count)
            if chunkID == Data("fmt ".utf8), chunkSize >= 16 {
                fmtBody = raw.subdata(in: bodyStart ..< (bodyStart + 16))
            } else if chunkID == Data("data".utf8) {
                audioBody = raw.subdata(in: bodyStart ..< bodyEnd)
            }
            let padded = chunkSize + (chunkSize % 2)
            guard bodyStart + padded > offset else { break }
            offset = bodyStart + padded
        }

        guard let fmtBody, let audioBody, !audioBody.isEmpty else { return nil }
        var out = Data()
        func appendU32(_ value: UInt32) {
            var littleEndianValue = value.littleEndian
            out.append(Data(bytes: &littleEndianValue, count: 4))
        }
        out.append(Data("RIFF".utf8))
        appendU32(UInt32(36 + audioBody.count))
        out.append(Data("WAVE".utf8))
        out.append(Data("fmt ".utf8))
        appendU32(16)
        out.append(fmtBody)
        out.append(Data("data".utf8))
        appendU32(UInt32(audioBody.count))
        out.append(audioBody)
        return out
    }
}
