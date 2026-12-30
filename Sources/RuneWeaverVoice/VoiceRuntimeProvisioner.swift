// Rune Weaver Voice — Single-flight on-demand provisioner for managed Whisper and Kokoro runtimes.

import CryptoKit
import Foundation
import RuneWeaverCore

/// Provisions the isolated `~/.runeweaver/venv/voice` runtime using Rune Weaver's managed CPython.
public actor VoiceRuntimeProvisioner {
    /// Default managed voice virtual environment path.
    public static let defaultVenvPath = "~/.runeweaver/venv/voice"
    /// Pinned transitive requirements installed for local Whisper STT.
    public static let sttRequirements: [String] = VoiceRequirementsSTT.entries
    /// Pinned transitive requirements installed for local Kokoro neural TTS.
    public static let ttsRequirements: [String] = VoiceRequirementsTTS.entries
    /// Client-facing provisioning failure copy; never carries child-process output.
    static let genericProvisioningFailure = "Voice runtime provisioning failed. Please try again."

    /// Maps a provisioning stage to fixed client-safe failure copy without child-process output or paths.
    public static func clientFacingFailure(for stage: VoiceProvisionStage) -> String {
        switch stage {
        case .resolvingPython:
            "Preparing managed Python runtime failed. Check Rune Weaver logs for details."
        case .creatingVenv:
            "Creating local voice environment failed. Check Rune Weaver logs for details."
        case .installingSTT:
            "Installing Whisper STT packages failed. Check Rune Weaver logs for details."
        case .installingTTS:
            "Installing Kokoro TTS packages failed. Check Rune Weaver logs for details."
        case .verifying:
            "Verifying local voice runtime failed. Check Rune Weaver logs for details."
        }
    }

    private struct StageFailure: Error {
        let stage: VoiceProvisionStage
        let underlying: Error
    }

    /// Optional progress listener invoked on stage transitions.
    public typealias ProgressHandler = @Sendable (VoiceProvisionProgress?) async -> Void
    /// Injectable hook overriding provisioning for hermetic unit tests.
    public typealias ProvisionHook = @Sendable (VoiceProvisionTarget, @escaping @Sendable (VoiceProvisionStage) async -> Void) async throws -> Void
    /// Injectable hook reporting `(sttReady, ttsReady)` for hermetic unit tests.
    public typealias ProbeHook = @Sendable () async -> (stt: Bool, tts: Bool)

    public let venvPath: String
    private let pythonProvisioner: PythonProvisioner
    private let provisionHook: ProvisionHook?
    private let probeHook: ProbeHook?
    private var progressHandler: ProgressHandler?

    private var inFlight: Task<Void, Error>?
    private var activeProgress: VoiceProvisionProgress?
    private var lastError: String?

    public init(
        venvPath: String = defaultVenvPath,
        pythonProvisioner: PythonProvisioner = PythonProvisioner(),
        provisionHook: ProvisionHook? = nil,
        probeHook: ProbeHook? = nil
    ) {
        self.venvPath = venvPath
        self.pythonProvisioner = pythonProvisioner
        self.provisionHook = provisionHook
        self.probeHook = probeHook
    }

    /// Installs a listener notified whenever provisioning starts, advances, or completes.
    public func setProgressHandler(_ handler: ProgressHandler?) {
        progressHandler = handler
    }

    /// Expanded URL for the managed voice virtual environment root.
    public nonisolated var venvURL: URL {
        URL(fileURLWithPath: (venvPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Python interpreter inside the managed voice virtual environment.
    public nonisolated var pythonURL: URL {
        venvURL.appendingPathComponent("bin/python3")
    }

    /// Embedded worker script URL inside the managed voice virtual environment.
    public nonisolated var workerScriptURL: URL {
        venvURL.appendingPathComponent("voice_worker.py")
    }

    /// Current live provisioning progress, or `nil` when idle.
    public func currentProgress() -> VoiceProvisionProgress? {
        activeProgress
    }

    /// Last provisioning failure message, if any.
    public func currentLastError() -> String? {
        lastError
    }

    /// Reports whether local Whisper STT and Kokoro TTS packages are currently installed.
    public func readiness() async -> (stt: Bool, tts: Bool) {
        if let probeHook {
            return await probeHook()
        }
        let python = pythonURL
        guard FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.fileExists(atPath: workerScriptURL.path)
        else {
            return (false, false)
        }
        let stt = await probePythonImport(python: python, module: "mlx_whisper")
        let tts = await probePythonImport(python: python, module: "mlx_audio")
        return (stt, tts)
    }

    /// Ensures the requested voice runtime is provisioned; coalesces concurrent callers into one flight.
    public func ensureProvisioned(target: VoiceProvisionTarget) async throws {
        let ready = await readiness()
        let upToDate = probeHook != nil || isLockStampCurrent(for: target)
        if isSatisfied(target: target, ready: ready), upToDate {
            try? refreshWorkerScript()
            return
        }
        if let existing = inFlight {
            do {
                try await existing.value
            } catch {
                throw Self.clientFacingProvisioningError(error)
            }
            return
        }

        let startedAt = Date()
        let task = Task { [self] in
            try await self.runProvision(target: target, startedAt: startedAt)
        }
        inFlight = task
        do {
            try await task.value
            inFlight = nil
            lastError = nil
            await setProgress(nil)
        } catch {
            inFlight = nil
            if error is CancellationError {
                lastError = nil
            } else {
                let message = Self.clientFacingMessage(for: error)
                lastError = message
                RuneWeaverLog.voice.error("VoiceRuntimeProvisioner: provisioning target=\(target.rawValue) failed: \(Self.underlyingDescription(error))")
            }
            await setProgress(nil)
            throw Self.clientFacingProvisioningError(error)
        }
    }

    /// Maps any provisioning failure to safe client-facing copy so raw
    /// child-process output and local paths never reach status or callers.
    private static func clientFacingProvisioningError(_ error: Error) -> Error {
        if error is CancellationError {
            return error
        }
        return VoiceEngineError.provisioningFailed(clientFacingMessage(for: error))
    }

    private static func clientFacingMessage(for error: Error) -> String {
        if let stageFailure = error as? StageFailure {
            return clientFacingFailure(for: stageFailure.stage)
        }
        return genericProvisioningFailure
    }

    private static func underlyingDescription(_ error: Error) -> String {
        if let stageFailure = error as? StageFailure {
            return "stage=\(stageFailure.stage.rawValue) error=\(stageFailure.underlying.localizedDescription)"
        }
        return error.localizedDescription
    }

    private func runStage<T>(
        _ stage: VoiceProvisionStage,
        target: VoiceProvisionTarget,
        startedAt: Date,
        operation: () async throws -> T
    ) async throws -> T {
        await setProgress(VoiceProvisionProgress(target: target, stage: stage, startedAt: startedAt))
        RuneWeaverLog.voice.info("VoiceRuntimeProvisioner: stage=\(stage.rawValue) target=\(target.rawValue) started")
        do {
            let value = try await operation()
            RuneWeaverLog.voice.info("VoiceRuntimeProvisioner: stage=\(stage.rawValue) target=\(target.rawValue) completed")
            return value
        } catch let error as CancellationError {
            throw error
        } catch {
            throw StageFailure(stage: stage, underlying: error)
        }
    }

    private func runProvision(target: VoiceProvisionTarget, startedAt: Date) async throws {
        if let provisionHook {
            await setProgress(VoiceProvisionProgress(target: target, stage: .resolvingPython, startedAt: startedAt))
            try await provisionHook(target) { [self] stage in
                await self.setProgress(VoiceProvisionProgress(target: target, stage: stage, startedAt: startedAt))
            }
            return
        }

        let basePython = try await runStage(.resolvingPython, target: target, startedAt: startedAt) {
            try await pythonProvisioner.ensureProvisioned()
        }

        try await runStage(.creatingVenv, target: target, startedAt: startedAt) {
            try await ensureVenvAndScript(basePython: basePython)
        }

        let pipURL = venvURL.appendingPathComponent("bin/pip")
        if target == .stt || target == .all {
            try await runStage(.installingSTT, target: target, startedAt: startedAt) {
                try await installPackages(pipURL: pipURL, requirements: Self.sttRequirements, label: "Whisper STT")
                writeLockStamp(for: .stt)
            }
        }
        if target == .tts || target == .all {
            try await runStage(.installingTTS, target: target, startedAt: startedAt) {
                try await installPackages(pipURL: pipURL, requirements: Self.ttsRequirements, label: "Kokoro TTS")
                writeLockStamp(for: .tts)
            }
        }

        try await runStage(.verifying, target: target, startedAt: startedAt) {
            let finalReady = await readiness()
            guard isSatisfied(target: target, ready: finalReady) else {
                RuneWeaverLog.voice.error(
                    "VoiceRuntimeProvisioner: verification failed target=\(target.rawValue) stt=\(finalReady.stt) tts=\(finalReady.tts)"
                )
                throw VoiceEngineError.provisioningFailed("Voice runtime verification failed after installation.")
            }
        }
    }

    private func ensureVenvAndScript(basePython: URL) async throws {
        let fileManager = FileManager.default
        let root = venvURL
        if !fileManager.isExecutableFile(atPath: pythonURL.path) {
            try fileManager.createDirectory(
                at: root.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let result = try await BoundedProcessRunner.runAsync(
                executableURL: basePython,
                arguments: ["-m", "venv", root.path],
                timeoutSeconds: 120,
                maxOutputBytes: 16 * 1024,
                maxErrorBytes: 16 * 1024
            )
            guard result.exitCode == 0 else {
                let stderrTail = Self.tail(result.stderrString)
                let stdoutTail = Self.tail(result.stdoutString)
                RuneWeaverLog.voice.error(
                    "VoiceRuntimeProvisioner: venv creation failed exit=\(result.exitCode) stderr=\(stderrTail) stdout=\(stdoutTail)"
                )
                throw VoiceEngineError.provisioningFailed("Could not create voice environment.")
            }
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        }
        try writeWorkerScript()
    }

    /// Refreshes the embedded `voice_worker.py` in an existing venv so daemon starts always run current code.
    public func refreshWorkerScript() throws {
        guard FileManager.default.fileExists(atPath: venvURL.path) else { return }
        try writeWorkerScript()
    }

    private func writeWorkerScript() throws {
        let fileManager = FileManager.default
        let scriptURL = workerScriptURL
        let data = Data(VoiceWorkerScript.source.utf8)
        try data.write(to: scriptURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: scriptURL.path)
    }

    private func lockStampURL(for component: String) -> URL {
        venvURL.appendingPathComponent(".\(component)-lock-sha")
    }

    private static func lockHash(_ requirements: [String]) -> String {
        let digest = SHA256.hash(data: Data(requirements.joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func writeLockStamp(for target: VoiceProvisionTarget) {
        switch target {
        case .stt:
            try? Self.lockHash(Self.sttRequirements)
                .write(to: lockStampURL(for: "stt"), atomically: true, encoding: .utf8)
        case .tts:
            try? Self.lockHash(Self.ttsRequirements)
                .write(to: lockStampURL(for: "tts"), atomically: true, encoding: .utf8)
        case .all:
            writeLockStamp(for: .stt)
            writeLockStamp(for: .tts)
        }
    }

    private func isLockStampCurrent(for target: VoiceProvisionTarget) -> Bool {
        func matches(_ component: String, _ requirements: [String]) -> Bool {
            guard let raw = try? String(contentsOf: lockStampURL(for: component), encoding: .utf8) else {
                return false
            }
            return raw.trimmingCharacters(in: .whitespacesAndNewlines) == Self.lockHash(requirements)
        }
        switch target {
        case .stt: return matches("stt", Self.sttRequirements)
        case .tts: return matches("tts", Self.ttsRequirements)
        case .all: return matches("stt", Self.sttRequirements) && matches("tts", Self.ttsRequirements)
        }
    }

    private func installPackages(pipURL: URL, requirements: [String], label: String) async throws {
        guard FileManager.default.isExecutableFile(atPath: pipURL.path) else {
            throw VoiceEngineError.provisioningFailed("Managed pip missing in voice environment.")
        }
        // Install via a hash-bearing requirements file, mirroring plugin venv
        // provisioning, so pip verifies every pinned artifact against its hashes.
        let requirementsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-requirements-\(UUID().uuidString).txt")
        do {
            try requirements.joined(separator: "\n").write(to: requirementsURL, atomically: true, encoding: .utf8)
        } catch {
            throw VoiceEngineError.provisioningFailed("Failed installing \(label).")
        }
        defer { try? FileManager.default.removeItem(at: requirementsURL) }
        let args = [
            "install", "--quiet", "--disable-pip-version-check",
            "--require-hashes", "--no-input", "--index-url", "https://pypi.org/simple",
            "-r", requirementsURL.path
        ]
        let result = try await BoundedProcessRunner.runAsync(
            executableURL: pipURL,
            arguments: args,
            timeoutSeconds: 600,
            maxOutputBytes: 32 * 1024,
            maxErrorBytes: 32 * 1024
        )
        guard result.exitCode == 0 else {
            let stderrTail = Self.tail(result.stderrString)
            let stdoutTail = Self.tail(result.stdoutString)
            RuneWeaverLog.voice.error(
                "VoiceRuntimeProvisioner: pip install failed label=\(label) exit=\(result.exitCode) stderr=\(stderrTail) stdout=\(stdoutTail)"
            )
            throw VoiceEngineError.provisioningFailed("Failed installing \(label).")
        }
    }

    private static func tail(_ text: String, maxCharacters: Int = 2000) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "<empty>" }
        guard trimmed.count > maxCharacters else { return trimmed }
        return String(trimmed.suffix(maxCharacters))
    }

    private func probePythonImport(python: URL, module: String) async -> Bool {
        do {
            let result = try await BoundedProcessRunner.runAsync(
                executableURL: python,
                arguments: ["-c", "import importlib.util, sys; sys.exit(0 if importlib.util.find_spec('\(module)') else 1)"],
                timeoutSeconds: 10,
                maxOutputBytes: 1024,
                maxErrorBytes: 1024
            )
            return result.exitCode == 0
        } catch {
            return false
        }
    }

    private func isSatisfied(target: VoiceProvisionTarget, ready: (stt: Bool, tts: Bool)) -> Bool {
        switch target {
        case .stt: ready.stt
        case .tts: ready.tts
        case .all: ready.stt && ready.tts
        }
    }

    private func setProgress(_ progress: VoiceProvisionProgress?) async {
        activeProgress = progress
        if let progressHandler {
            await progressHandler(progress)
        }
    }
}
