// Rune Weaver Voice — Local Whisper STT backend (managed daemon or whisper-cli fallback).

import Foundation
import RuneWeaverCore

/// Transcribes audio via the managed `mlx-whisper` daemon, falling back to `whisper-cli` if installed.
public actor WhisperSTTBackend: STTBackend {
    public nonisolated let providerID = "whisper"

    private let provisioner: VoiceRuntimeProvisioner
    private let daemon: VoiceDaemonSupervisor

    public init(provisioner: VoiceRuntimeProvisioner, daemon: VoiceDaemonSupervisor) {
        self.provisioner = provisioner
        self.daemon = daemon
    }

    public func isAvailable() async -> Bool {
        let ready = await provisioner.readiness()
        if ready.stt {
            return true
        }
        return Self.resolveWhisperCLI() != nil
    }

    public func transcribe(wavURL: URL, model: String, language: String) async throws -> String {
        let ready = await provisioner.readiness()
        if ready.stt {
            return try await transcribeViaDaemon(wavURL: wavURL, model: model, language: language)
        }
        if let cli = Self.resolveWhisperCLI() {
            return try await transcribeViaCLI(executable: cli, wavURL: wavURL, model: model, language: language)
        }
        throw VoiceEngineError.sttUnavailable("Local Whisper is not yet installed.")
    }

    private func transcribeViaDaemon(wavURL: URL, model: String, language: String) async throws -> String {
        let payload: [String: Any] = [
            "wavPath": wavURL.path,
            "model": model,
            "language": language
        ]
        do {
            let data = try await daemon.postJSON(path: "/transcribe", payload: payload, timeoutSeconds: 120)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = json["text"] as? String
            else {
                throw VoiceEngineError.transcriptionFailed("Whisper worker returned an invalid response.")
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as VoiceEngineError {
            throw error
        } catch {
            throw VoiceEngineError.transcriptionFailed("Whisper transcription failed.")
        }
    }

    private func transcribeViaCLI(
        executable: String,
        wavURL: URL,
        model: String,
        language: String
    ) async throws -> String {
        let outputBase = wavURL.deletingPathExtension().path
        let transcriptURL = URL(fileURLWithPath: outputBase + ".txt")
        defer { try? FileManager.default.removeItem(at: transcriptURL) }

        var args = ["--no-prints", "--output-txt", "--output-file", outputBase]
        let modelFile = ("~/.runeweaver/models/ggml-\(model).bin" as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: modelFile) {
            args += ["-m", modelFile]
        }
        if language != "auto", !language.isEmpty {
            guard VoiceOverrideValidation.isValidLanguage(language) else {
                throw VoiceEngineError.transcriptionFailed("Invalid language.")
            }
            let baseLang = String(language.split(separator: "-").first ?? Substring(language))
            args += ["-l", baseLang]
        }
        args.append(wavURL.path)

        let result = try await BoundedProcessRunner.runAsync(
            executableURL: URL(fileURLWithPath: executable),
            arguments: args,
            timeoutSeconds: 120,
            maxOutputBytes: 16 * 1024,
            maxErrorBytes: 16 * 1024
        )
        guard result.exitCode == 0 else {
            throw VoiceEngineError.transcriptionFailed("Whisper CLI failed.")
        }
        guard let text = try? String(contentsOf: transcriptURL, encoding: .utf8) else {
            throw VoiceEngineError.transcriptionFailed("Whisper CLI produced no transcript.")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let trustedWhisperDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    public static func resolveWhisperCLI(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        let trustedDirectories = Self.trustedWhisperDirectories
        func trustedCanonicalPath(_ path: String) -> String? {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("/") else { return nil }
            // Resolve dot components lexically so the trust check sees the real parent directory.
            var components: [String] = []
            for component in trimmed.components(separatedBy: "/") {
                if component.isEmpty || component == "." {
                    continue
                }
                if component == ".." {
                    _ = components.popLast()
                    continue
                }
                components.append(component)
            }
            let canonical = "/" + components.joined(separator: "/")
            let parent = (canonical as NSString).deletingLastPathComponent
            guard trustedDirectories.contains(parent) else { return nil }
            return canonical
        }

        if let configured = environment["WHISPER_BINARY"],
           let canonical = trustedCanonicalPath(configured),
           isExecutable(canonical)
        {
            return canonical
        }
        let pathValue = environment["PATH"] ?? trustedDirectories.joined(separator: ":")
        let searchDirs = pathValue.components(separatedBy: ":").compactMap { segment -> String? in
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.hasPrefix("/") else { return nil }
            let canonical = (trimmed as NSString).standardizingPath
            return trustedDirectories.contains(canonical) ? canonical : nil
        }
        for name in ["whisper-cli", "whisper-cpp", "whisper"] {
            for dir in searchDirs {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if let canonical = trustedCanonicalPath(candidate), isExecutable(canonical) {
                    return canonical
                }
            }
        }
        return nil
    }
}
