// Rune Weaver Voice — Owner-only temp staging and 16 kHz mono WAV normalization.

import Foundation
import RuneWeaverCore
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Handles private audio file staging and format conversion for STT backends.
public enum AudioFormatConverter {
    /// Maximum upload size accepted for transcription (16 MiB).
    public static let maxUploadBytes = 16 * 1024 * 1024
    /// Maximum accepted clip duration in seconds.
    public static let maxDurationSeconds = 120.0
    /// Target PCM sample rate expected by Whisper and Apple Speech.
    public static let targetSampleRate = 16000
    /// Largest converted WAV accepted into memory: 120 s at 16 kHz mono 16-bit plus header slack.
    public static let maxConvertedBytes = Int(maxDurationSeconds * Double(targetSampleRate) * 2) + 64 * 1024

    /// Normalized, owner-only staged WAV file that callers delete on scope exit.
    public struct StagedAudio: Sendable {
        public let url: URL
        public let durationMs: Int

        public func cleanup() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Creates or refreshes the dedicated owner-only staging directory.
    public static func secureStagingDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-voice", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        return directory
    }

    /// Writes bytes exclusively at mode `0600` inside the `0700` staging directory.
    public static func stageSecureBytes(_ data: Data, filename: String) throws -> URL {
        let directory = try secureStagingDirectory()
        let url = directory.appendingPathComponent(filename)
        let fd: Int32 = url.path.withCString { cString in
            open(cString, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        }
        guard fd >= 0 else {
            throw VoiceEngineError.invalidAudio("Could not create private staging file")
        }
        defer { _ = close(fd) }
        enforceCloseOnExec(fd)
        do {
            try writeAllBytes(fd: fd, data: data)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        _ = fchmod(fd, mode_t(0o600))
        return url
    }

    /// Reserves an empty `0600` output slot for a child process to write into.
    public static func reserveSecureOutput(filename: String) throws -> URL {
        try stageSecureBytes(Data(), filename: filename)
    }

    /// Validates raw audio bytes and normalizes them into a 16 kHz mono PCM WAV file.
    public static func stageNormalizedWAV(data: Data, contentType: String?) async throws -> StagedAudio {
        guard !data.isEmpty else {
            throw VoiceEngineError.invalidAudio("Audio payload is empty")
        }
        guard data.count <= maxUploadBytes else {
            throw VoiceEngineError.invalidAudio("Audio payload exceeds \(maxUploadBytes) bytes")
        }

        let ext = detectedExtension(data: data, contentType: contentType)
        guard let ext else {
            throw VoiceEngineError.invalidAudio("Unsupported audio format. Send WAV, M4A, MP4, or CAF audio.")
        }

        if ext == "wav", let info = parsePCM16WAVHeader(data),
           info.channels == 1, info.sampleRate == targetSampleRate
        {
            if info.durationSeconds > maxDurationSeconds {
                throw VoiceEngineError.invalidAudio("Audio clip exceeds \(Int(maxDurationSeconds)) seconds")
            }
            let url = try stageSecureBytes(data, filename: "rw-stt-\(UUID().uuidString).wav")
            return StagedAudio(url: url, durationMs: Int(round(info.durationSeconds * 1000)))
        }

        let sourceURL = try stageSecureBytes(data, filename: "rw-stt-src-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        let outputURL = try reserveSecureOutput(filename: "rw-stt-\(UUID().uuidString).wav")
        do {
            try await convertWithAFConvert(input: sourceURL, output: outputURL)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outputURL.path)
            let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
            guard let convertedSize = (attributes[.size] as? NSNumber)?.intValue else {
                throw VoiceEngineError.invalidAudio("Converted audio is not a valid WAV file")
            }
            try ensureConvertedSizeWithinLimit(fileSize: convertedSize)
            let convertedData = try Data(contentsOf: outputURL)
            guard let info = parsePCM16WAVHeader(convertedData) else {
                throw VoiceEngineError.invalidAudio("Converted audio is not a valid WAV file")
            }
            if info.durationSeconds > maxDurationSeconds {
                throw VoiceEngineError.invalidAudio("Audio clip exceeds \(Int(maxDurationSeconds)) seconds")
            }
            return StagedAudio(url: outputURL, durationMs: Int(round(info.durationSeconds * 1000)))
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    /// Rejects oversize converted output by file size before it is loaded into memory.
    static func ensureConvertedSizeWithinLimit(fileSize: Int) throws {
        guard fileSize <= maxConvertedBytes else {
            throw VoiceEngineError.invalidAudio("Audio clip exceeds \(Int(maxDurationSeconds)) seconds")
        }
    }

    private struct WAVInfo {
        let channels: Int
        let sampleRate: Int
        let bitsPerSample: Int
        let durationSeconds: Double
    }

    private static func parsePCM16WAVHeader(_ data: Data) -> WAVInfo? {
        guard data.count >= 44,
              data.prefix(4) == Data("RIFF".utf8),
              data.subdata(in: 8 ..< 12) == Data("WAVE".utf8)
        else { return nil }

        var offset = 12
        var channels = 0
        var sampleRate = 0
        var bitsPerSample = 0
        var audioFormat = 0
        var dataSize = 0

        while offset + 8 <= data.count {
            let chunkID = data.subdata(in: offset ..< (offset + 4))
            let chunkSize = Int(readUInt32LE(data, at: offset + 4))
            let bodyStart = offset + 8
            guard bodyStart <= data.count else { break }

            if chunkID == Data("fmt ".utf8), chunkSize >= 16, bodyStart + 16 <= data.count {
                audioFormat = Int(readUInt16LE(data, at: bodyStart))
                channels = Int(readUInt16LE(data, at: bodyStart + 2))
                sampleRate = Int(readUInt32LE(data, at: bodyStart + 4))
                bitsPerSample = Int(readUInt16LE(data, at: bodyStart + 14))
            } else if chunkID == Data("data".utf8) {
                dataSize = min(chunkSize, data.count - bodyStart)
                break
            }
            let padded = chunkSize + (chunkSize % 2)
            guard bodyStart + padded > offset else { break }
            offset = bodyStart + padded
        }

        guard audioFormat == 1, channels > 0, sampleRate > 0, bitsPerSample == 16 else { return nil }
        let bytesPerSecond = Double(sampleRate * channels * (bitsPerSample / 8))
        let duration = bytesPerSecond > 0 ? Double(dataSize) / bytesPerSecond : 0
        return WAVInfo(channels: channels, sampleRate: sampleRate, bitsPerSample: bitsPerSample, durationSeconds: duration)
    }

    private static func detectedExtension(data: Data, contentType: String?) -> String? {
        if data.count >= 12,
           data.prefix(4) == Data("RIFF".utf8),
           data.subdata(in: 8 ..< 12) == Data("WAVE".utf8)
        {
            return "wav"
        }
        if data.count >= 8, data.subdata(in: 4 ..< 8) == Data("ftyp".utf8) {
            return "m4a"
        }
        if data.count >= 4, data.prefix(4) == Data("caff".utf8) {
            return "caf"
        }
        let mime = (contentType ?? "").lowercased().split(separator: ";").first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch mime {
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/mp4", "audio/m4a", "audio/x-m4a": return "m4a"
        case "audio/caf", "audio/x-caf": return "caf"
        default: return nil
        }
    }

    private static func convertWithAFConvert(input: URL, output: URL) async throws {
        let afconvert = URL(fileURLWithPath: "/usr/bin/afconvert")
        guard FileManager.default.isExecutableFile(atPath: afconvert.path) else {
            throw VoiceEngineError.invalidAudio("macOS afconvert tool is unavailable to transcode non-WAV audio")
        }
        let result = try await BoundedProcessRunner.runAsync(
            executableURL: afconvert,
            arguments: [
                "-f", "WAVE",
                "-d", "LEI16@\(targetSampleRate)",
                "-c", "1",
                input.path,
                output.path
            ],
            timeoutSeconds: 30,
            maxOutputBytes: 4096,
            maxErrorBytes: 8192
        )
        guard result.exitCode == 0 else {
            throw VoiceEngineError.invalidAudio("Audio conversion failed.")
        }
    }

    private static func enforceCloseOnExec(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFD)
        if flags != -1 {
            _ = fcntl(fd, F_SETFD, flags | FD_CLOEXEC)
        } else {
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
    }

    private static func writeAllBytes(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress, !rawBuffer.isEmpty else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw VoiceEngineError.invalidAudio("Failed writing staged audio")
                }
                if written == 0 {
                    throw VoiceEngineError.invalidAudio("Failed writing staged audio")
                }
                offset += Int(written)
            }
        }
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset])
            | (UInt16(data[data.startIndex + offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[data.startIndex + offset])
            | (UInt32(data[data.startIndex + offset + 1]) << 8)
            | (UInt32(data[data.startIndex + offset + 2]) << 16)
            | (UInt32(data[data.startIndex + offset + 3]) << 24)
    }
}
