// Rune Weaver Voice Tests — VoiceService fallback, auto-bootstrap, and live config reload tests.

import Foundation
import RuneWeaverCore
@testable import RuneWeaverVoice
import Testing

private actor MockSTT: STTBackend {
    nonisolated let providerID: String
    var available: Bool
    var result: Result<String, Error>
    var callCount = 0

    init(providerID: String, available: Bool, result: Result<String, Error>) {
        self.providerID = providerID
        self.available = available
        self.result = result
    }

    func isAvailable() async -> Bool { available }

    func transcribe(wavURL _: URL, model _: String, language _: String) async throws -> String {
        callCount += 1
        return try result.get()
    }
}

private actor MockTTS: TTSBackend {
    nonisolated let providerID: String
    var available: Bool
    var output: Data
    var lastVoice = ""
    var lastSpeed = 0.0
    var callCount = 0

    init(providerID: String, available: Bool, output: Data = Data("RIFF0000WAVEfmt ".utf8)) {
        self.providerID = providerID
        self.available = available
        self.output = output
    }

    func isAvailable() async -> Bool { available }

    func listVoices() async -> [VoiceDescriptor] {
        [VoiceDescriptor(id: "\(providerID)-default", name: "Default", language: "en-US", provider: providerID)]
    }

    func synthesize(text _: String, voice: String, speed: Double) async throws -> Data {
        callCount += 1
        lastVoice = voice
        lastSpeed = speed
        return output
    }
}

private actor LoudFailingTTS: TTSBackend {
    nonisolated let providerID = "kokoro"
    func isAvailable() async -> Bool { true }
    func listVoices() async -> [VoiceDescriptor] { [] }

    func synthesize(text _: String, voice _: String, speed _: Double) async throws -> Data {
        throw VoiceEngineError.synthesisFailed("kokoro failed at /Users/example/SECRETSTDERR.wav")
    }
}

private actor ProvisionRecorder {
    var targets: [VoiceProvisionTarget] = []
    func record(_ target: VoiceProvisionTarget) {
        targets.append(target)
    }
}

private actor ReadinessBox {
    var ready = false
    func setReady(_ value: Bool) { ready = value }
    func value() -> (stt: Bool, tts: Bool) { (ready, ready) }
}

private struct LoudProvisioningError: LocalizedError {
    var errorDescription: String? {
        "pip failed at /Users/example/.runeweaver/venv/voice with STDERRTAIL"
    }
}

private func makeMinimalWAV() -> Data {
    var data = Data()
    func appendASCII(_ text: String) { data.append(Data(text.utf8)) }
    func appendU32(_ value: UInt32) {
        var le = value.littleEndian
        data.append(Data(bytes: &le, count: 4))
    }
    func appendU16(_ value: UInt16) {
        var le = value.littleEndian
        data.append(Data(bytes: &le, count: 2))
    }
    let samples = 1600 // 0.1s at 16kHz
    let dataSize = UInt32(samples * 2)
    appendASCII("RIFF")
    appendU32(36 + dataSize)
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendU32(16)
    appendU16(1) // PCM
    appendU16(1) // mono
    appendU32(16000)
    appendU32(32000)
    appendU16(2)
    appendU16(16)
    appendASCII("data")
    appendU32(dataSize)
    data.append(Data(count: Int(dataSize)))
    return data
}

@Suite("Voice Service")
struct VoiceServiceTests {
    @Test
    func `Falls back to Apple Speech and triggers auto-bootstrap when Whisper is missing`() async throws {
        let recorder = ProvisionRecorder()
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { target, _ in
                await recorder.record(target)
            },
            probeHook: { (false, false) }
        )
        let whisper = MockSTT(providerID: "whisper", available: false, result: .success("whisper text"))
        let apple = MockSTT(providerID: "apple", available: true, result: .success("apple fallback"))
        let service = VoiceService(
            config: VoiceConfig(sttProvider: "whisper", autoBootstrap: true),
            provisioner: provisioner,
            whisperSTT: whisper,
            appleSTT: apple,
            permissionStatusProvider: { "granted" }
        )

        let res = try await service.transcribe(audioData: makeMinimalWAV(), contentType: "audio/wav")
        #expect(res.text == "apple fallback")
        #expect(res.provider == "apple")
        #expect(res.usedFallback)
        #expect(res.fallbackReason != nil)
        #expect(await apple.callCount == 1)

        try? await Task.sleep(for: .milliseconds(50))
        let recorded = await recorder.targets
        #expect(recorded.contains(.stt))
    }

    @Test
    func `Falls back to system TTS and strips Kokoro voice ids`() async throws {
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { _, _ in },
            probeHook: { (false, false) }
        )
        let kokoro = MockTTS(providerID: "kokoro", available: false)
        let system = MockTTS(providerID: "system", available: true)
        let service = VoiceService(
            config: VoiceConfig(ttsProvider: "kokoro", ttsVoice: "af_heart", ttsSpeed: 1.25, autoBootstrap: false),
            provisioner: provisioner,
            kokoroTTS: kokoro,
            systemTTS: system
        )

        let audio = try await service.synthesize(text: "**Hello** world")
        #expect(audio.provider == "system")
        #expect(audio.usedFallback)
        #expect(await system.lastVoice == "")
        #expect(await system.lastSpeed == 1.25)
    }

    @Test
    func `Updates config live without restart and reports readiness`() async {
        let provisioner = VoiceRuntimeProvisioner(probeHook: { (true, true) })
        let whisper = MockSTT(providerID: "whisper", available: true, result: .success("hi"))
        let apple = MockSTT(providerID: "apple", available: true, result: .success("hi"))
        let kokoro = MockTTS(providerID: "kokoro", available: true)
        let system = MockTTS(providerID: "system", available: true)
        let service = VoiceService(
            config: VoiceConfig(sttProvider: "apple", ttsProvider: "system"),
            provisioner: provisioner,
            whisperSTT: whisper,
            appleSTT: apple,
            kokoroTTS: kokoro,
            systemTTS: system,
            permissionStatusProvider: { "granted" }
        )

        let before = await service.status()
        #expect(before.activeSTTProvider == "apple")
        #expect(before.activeTTSProvider == "system")

        await service.updateConfig(VoiceConfig(sttProvider: "whisper", whisperModel: "small.en", ttsProvider: "kokoro"))
        let after = await service.status()
        #expect(after.activeSTTProvider == "whisper")
        #expect(after.activeTTSProvider == "kokoro")
        #expect(after.whisperModel == "small.en")
        #expect(after.sttProvisioned)
        #expect(after.ttsProvisioned)
    }

    @Test
    func `Hermetic provision hook still succeeds`() async throws {
        let readiness = ReadinessBox()
        let recorder = ProvisionRecorder()
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { target, _ in
                await recorder.record(target)
                await readiness.setReady(true)
            },
            probeHook: { await readiness.value() }
        )

        try await provisioner.ensureProvisioned(target: .all)
        #expect(await recorder.targets == [.all])

        // Already-ready runtimes short-circuit without re-running the hook.
        try await provisioner.ensureProvisioned(target: .all)
        #expect(await recorder.targets == [.all])
        #expect(await provisioner.currentLastError() == nil)
    }

    @Test
    func `Pinned voice requirements carry no floating specifiers`() {
        let requirements = VoiceRuntimeProvisioner.sttRequirements + VoiceRuntimeProvisioner.ttsRequirements
        #expect(!requirements.isEmpty)
        for requirement in requirements {
            #expect(!requirement.contains(">="))
            #expect(requirement.contains("=="))
            #expect(requirement.contains("--hash=sha256:"))
        }
    }

    @Test
    func `Provisioning failure surfaces a generic client-facing reason`() async {
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { _, _ in throw LoudProvisioningError() },
            probeHook: { (false, false) }
        )

        do {
            try await provisioner.ensureProvisioned(target: .stt)
            Issue.record("Expected provisioning to throw")
        } catch {
            #expect(error.localizedDescription == VoiceRuntimeProvisioner.genericProvisioningFailure)
            #expect(!error.localizedDescription.contains("STDERRTAIL"))
            #expect(!error.localizedDescription.contains("/Users/"))
        }
        let lastError = await provisioner.currentLastError()
        #expect(lastError == VoiceRuntimeProvisioner.genericProvisioningFailure)
        #expect(lastError?.contains("STDERRTAIL") == false)
        #expect(lastError?.contains("/Users/") == false)
    }

    @Test
    func `Status lastError and fallback reasons stay generic`() async throws {
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { _, _ in throw LoudProvisioningError() },
            probeHook: { (false, false) }
        )
        _ = try? await provisioner.ensureProvisioned(target: .stt)
        let whisper = MockSTT(
            providerID: "whisper",
            available: true,
            result: .failure(VoiceEngineError.transcriptionFailed("whisper at /Users/example/SECRETSTDERR"))
        )
        let apple = MockSTT(providerID: "apple", available: true, result: .success("apple fallback"))
        let system = MockTTS(providerID: "system", available: true)
        let service = VoiceService(
            config: VoiceConfig(sttProvider: "whisper", ttsProvider: "kokoro", autoBootstrap: false),
            provisioner: provisioner,
            whisperSTT: whisper,
            appleSTT: apple,
            kokoroTTS: LoudFailingTTS(),
            systemTTS: system,
            permissionStatusProvider: { "granted" }
        )

        let status = await service.status()
        #expect(status.lastError == VoiceRuntimeProvisioner.genericProvisioningFailure)
        #expect(status.lastError?.contains("STDERRTAIL") == false)
        #expect(status.lastError?.contains("/Users/") == false)

        let transcribed = try await service.transcribe(audioData: makeMinimalWAV(), contentType: "audio/wav")
        #expect(transcribed.usedFallback)
        #expect(transcribed.fallbackReason?.contains("SECRETSTDERR") == false)
        #expect(transcribed.fallbackReason?.contains("/Users/") == false)

        let synthesized = try await service.synthesize(text: "Hello")
        #expect(synthesized.usedFallback)
        #expect(synthesized.fallbackReason?.contains("SECRETSTDERR") == false)
        #expect(synthesized.fallbackReason?.contains("/Users/") == false)
    }

    @Test
    func `Whisper resolver ignores relative binary and empty PATH segments`() {
        let trustedResolution = WhisperSTTBackend.resolveWhisperCLI(environment: [
            "WHISPER_BINARY": "relative/whisper-cli",
            "PATH": ":relative::/tmp/bin:/opt/homebrew/bin"
        ], isExecutable: { $0 == "/opt/homebrew/bin/whisper-cli" })
        #expect(trustedResolution == "/opt/homebrew/bin/whisper-cli")

        let untrustedOnly = WhisperSTTBackend.resolveWhisperCLI(environment: [
            "WHISPER_BINARY": "/tmp/bin/whisper-cli",
            "PATH": ":relative::/tmp/bin"
        ], isExecutable: { $0.contains("/tmp") || !$0.hasPrefix("/") })
        #expect(untrustedOnly == nil)

        let canonicalized = WhisperSTTBackend.resolveWhisperCLI(environment: [
            "WHISPER_BINARY": "/opt/homebrew/bin/../bin/whisper-cli",
            "PATH": ""
        ], isExecutable: { $0 == "/opt/homebrew/bin/whisper-cli" })
        #expect(canonicalized == "/opt/homebrew/bin/whisper-cli")
    }

    @Test
    func `Converted audio size cap rejects oversize before load and valid WAV still stages`() async throws {
        try AudioFormatConverter.ensureConvertedSizeWithinLimit(fileSize: AudioFormatConverter.maxConvertedBytes)

        do {
            try AudioFormatConverter.ensureConvertedSizeWithinLimit(fileSize: AudioFormatConverter.maxConvertedBytes + 1)
            Issue.record("Expected oversize converted audio to be rejected")
        } catch let error as VoiceEngineError {
            #expect(error == .invalidAudio("Audio clip exceeds \(Int(AudioFormatConverter.maxDurationSeconds)) seconds"))
        }

        let staged = try await AudioFormatConverter.stageNormalizedWAV(data: makeMinimalWAV(), contentType: "audio/wav")
        defer { staged.cleanup() }
        #expect(staged.durationMs == 100)
        #expect(FileManager.default.fileExists(atPath: staged.url.path))
    }

    @Test
    func `Kokoro daemon failure surfaces only generic client error`() async throws {
        // Hermetic fake venv plus a file blocking the socket directory force
        // daemon startup to fail before any worker process launches.
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-kokoro-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let venvURL = tempRoot.appendingPathComponent("venv", isDirectory: true)
        let venvBinURL = venvURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: venvBinURL, withIntermediateDirectories: true)
        let fakePythonURL = venvBinURL.appendingPathComponent("python3")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakePythonURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakePythonURL.path)
        try Data("# hermetic worker placeholder\n".utf8).write(to: venvURL.appendingPathComponent("voice_worker.py"))

        let blockerURL = tempRoot.appendingPathComponent("blocker")
        try Data("blocker".utf8).write(to: blockerURL)
        let sentinelSocketPath = blockerURL.appendingPathComponent("run/voice.sock").path

        let provisioner = VoiceRuntimeProvisioner(
            venvPath: venvURL.path,
            provisionHook: { _, _ in },
            probeHook: { (stt: false, tts: true) }
        )
        let daemon = VoiceDaemonSupervisor(provisioner: provisioner, socketPath: sentinelSocketPath)
        let backend = KokoroTTSBackend(provisioner: provisioner, daemon: daemon)

        do {
            _ = try await backend.synthesize(text: "hello", voice: "af_heart", speed: 1.0)
            Issue.record("Expected Kokoro synthesis to throw")
        } catch let error as VoiceEngineError {
            #expect(error == .synthesisFailed("Kokoro TTS failed."))
            #expect(error.errorDescription == "Kokoro TTS failed.")
            #expect(error.errorDescription?.contains(sentinelSocketPath) == false)
        } catch {
            Issue.record("Expected VoiceEngineError.synthesisFailed, got \(error)")
        }
    }

    @Test
    func `Apple Speech failure surfaces only generic client error`() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-apple-test-\(UUID().uuidString).wav")
        try makeMinimalWAV().write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // On hosts where recognition would actually be attempted, awaiting the
        // callback can hang indefinitely, so only pre-recognition guards run here.
        let backend = AppleSpeechSTTBackend()
        if AppleSpeechSTTBackend.permissionStatusLabel() == "granted", await backend.isAvailable() {
            return
        }

        do {
            _ = try await backend.transcribe(wavURL: tempURL, model: "base", language: "auto")
        } catch let error as VoiceEngineError {
            if case let .transcriptionFailed(reason) = error {
                #expect(reason == "Apple Speech failed.")
            }
            #expect(error.errorDescription?.contains(tempURL.path) == false)
        } catch {
            #expect(!error.localizedDescription.contains(tempURL.path))
        }
    }
}
