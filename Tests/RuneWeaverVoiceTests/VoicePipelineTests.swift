// Rune Weaver Voice Tests — Voice pipeline transcription and initialization tests.

import Foundation
@testable import RuneWeaverVoice
import Testing

@Suite("Voice Pipeline")
struct VoicePipelineTests {
    @Test
    func `Pipeline initializes with defaults`() {
        _ = VoicePipeline()
    }

    @Test
    func `Transcribe returns the stub-written transcript`() async throws {
        let stub = try Self.makeStubExecutable(script: """
        #!/bin/sh
        while [ $# -gt 0 ]; do
            if [ "$1" = "--output-file" ]; then
                echo "hello world" > "$2.txt"
            fi
            shift
        done
        exit 0
        """)
        defer { try? FileManager.default.removeItem(at: stub.deletingLastPathComponent()) }
        let pipeline = VoicePipeline(whisperBinaryResolver: { stub.path })
        let transcript = try await pipeline.transcribe(audio: Self.sampleAudio)
        #expect(transcript == "hello world")
    }

    @Test
    func `Transcribe fails when a zero-exit stub writes no transcript`() async throws {
        let stub = try Self.makeStubExecutable(script: """
        #!/bin/sh
        exit 0
        """)
        defer { try? FileManager.default.removeItem(at: stub.deletingLastPathComponent()) }
        let pipeline = VoicePipeline(whisperBinaryResolver: { stub.path })
        do {
            _ = try await pipeline.transcribe(audio: Self.sampleAudio)
            Issue.record("Missing transcript should throw transcriptionFailed.")
        } catch let error as VoicePipelineError {
            guard case let .transcriptionFailed(message) = error else {
                Issue.record("Expected transcriptionFailed, got \(error).")
                return
            }
            #expect(message.contains("no transcript"))
            #expect(message == "Whisper wrote no transcript.")
        } catch {
            Issue.record("Unexpected error: \(error).")
        }
    }

    @Test
    func `Transcribe failure is generic for a nonzero stub exit`() async throws {
        let stub = try Self.makeStubExecutable(script: """
        #!/bin/sh
        echo "stub whisper: model load failed" >&2
        exit 3
        """)
        defer { try? FileManager.default.removeItem(at: stub.deletingLastPathComponent()) }
        let pipeline = VoicePipeline(whisperBinaryResolver: { stub.path })
        do {
            _ = try await pipeline.transcribe(audio: Self.sampleAudio)
            Issue.record("Nonzero exit should throw transcriptionFailed.")
        } catch let error as VoicePipelineError {
            guard case let .transcriptionFailed(message) = error else {
                Issue.record("Expected transcriptionFailed, got \(error).")
                return
            }
            #expect(message == "Whisper failed.")
            #expect(!message.contains("model load failed"))
            #expect(!message.contains(stub.path))
            #expect(!message.contains(FileManager.default.temporaryDirectory.path))
        } catch {
            Issue.record("Unexpected error: \(error).")
        }
    }

    // MARK: - Helpers

    /// Opaque non-empty byte payload; the stub never inspects the staged audio.
    private static let sampleAudio: [UInt8] = Array("stub-audio".utf8)

    /// Writes a shell stub executable into a unique temporary directory so
    /// concurrent runs never collide.
    private static func makeStubExecutable(script: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-voice-stub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("stub-whisper.sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
}
