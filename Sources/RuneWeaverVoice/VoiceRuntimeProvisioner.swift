// Rune Weaver Voice — Single-flight on-demand provisioner for managed Whisper and Kokoro runtimes.

import Foundation
import RuneWeaverCore

/// Provisions the isolated `~/.runeweaver/venv/voice` runtime using Rune Weaver's managed CPython.
public actor VoiceRuntimeProvisioner {
    /// Default managed voice virtual environment path.
    public static let defaultVenvPath = "~/.runeweaver/venv/voice"
    /// Pinned packages installed for local Whisper STT.
    public static let sttRequirements = [
        "mlx-whisper==0.4.2 --hash=sha256:19a343deaa85f461be4fdc9c14e6e8b61d65260374872e07f9f6101ad397a053"
    ]
    /// Pinned packages installed for local Kokoro neural TTS.
    public static let ttsRequirements = [
        "mlx-audio==0.4.4 --hash=sha256:39fe81b03e2b1354be70de82dc8bf01dd6e75efcb464150afef89f18f734d0d5 " +
            "--hash=sha256:d751e5f477517e4e7f04de5567318e2fe91b4606af5d7e4b2973603c4777814a",
        "soundfile==0.12.1 --hash=sha256:bceaab5c4febb11ea0554566784bcf4bc2e3977b53946dda2b12804b4fe524a8 " +
            "--hash=sha256:d922be1563ce17a69582a352a86f28ed8c9f6a8bc951df63476ffc310c064bfa " +
            "--hash=sha256:828a79c2e75abab5359f780c81dccd4953c45a2c4cd4f05ba3e233ddf984b882 " +
            "--hash=sha256:e8e1017b2cf1dda767aef19d2fd9ee5ebe07e050d430f77a0a7c66ba08b8cdae",
        "misaki[en]==0.9.4 --hash=sha256:90e2eeb169786c014c429e5058d2ea6bcd02d651f2a24450ba6c9ffc0f8da15a " +
            "--hash=sha256:3960fa3e6de179a90ee8e628446a4a4f6b8c730b6e3410999cf396189f4d9c40",
        "numpy==1.26.4 --hash=sha256:03a8c78d01d9781b28a6989f6fa1bb2c4f2d51201cf99d3dd875df6fbd96b23b " +
            "--hash=sha256:b3ce300f3644fb06443ee2222c2201dd3a89ea6040541412b8fa189341847218"
    ]
    /// Client-facing provisioning failure copy; never carries child-process output.
    static let genericProvisioningFailure = "Voice runtime provisioning failed. Please try again."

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
        if isSatisfied(target: target, ready: ready) {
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
            lastError = error is CancellationError ? nil : Self.genericProvisioningFailure
            await setProgress(nil)
            throw Self.clientFacingProvisioningError(error)
        }
    }

    /// Maps any provisioning failure to generic client-facing copy so raw
    /// child-process output and local paths never reach status or callers.
    private static func clientFacingProvisioningError(_ error: Error) -> Error {
        if error is CancellationError {
            return error
        }
        return VoiceEngineError.provisioningFailed(genericProvisioningFailure)
    }

    private func runProvision(target: VoiceProvisionTarget, startedAt: Date) async throws {
        if let provisionHook {
            await setProgress(VoiceProvisionProgress(target: target, stage: .resolvingPython, startedAt: startedAt))
            try await provisionHook(target) { [self] stage in
                await self.setProgress(VoiceProvisionProgress(target: target, stage: stage, startedAt: startedAt))
            }
            return
        }

        await setProgress(VoiceProvisionProgress(target: target, stage: .resolvingPython, startedAt: startedAt))
        let basePython = try await pythonProvisioner.ensureProvisioned()

        await setProgress(VoiceProvisionProgress(target: target, stage: .creatingVenv, startedAt: startedAt))
        try await ensureVenvAndScript(basePython: basePython)

        let pipURL = venvURL.appendingPathComponent("bin/pip")
        if target == .stt || target == .all {
            await setProgress(VoiceProvisionProgress(target: target, stage: .installingSTT, startedAt: startedAt))
            try await installPackages(pipURL: pipURL, requirements: Self.sttRequirements, label: "Whisper STT")
        }
        if target == .tts || target == .all {
            await setProgress(VoiceProvisionProgress(target: target, stage: .installingTTS, startedAt: startedAt))
            try await installPackages(pipURL: pipURL, requirements: Self.ttsRequirements, label: "Kokoro TTS")
        }

        await setProgress(VoiceProvisionProgress(target: target, stage: .verifying, startedAt: startedAt))
        let finalReady = await readiness()
        guard isSatisfied(target: target, ready: finalReady) else {
            throw VoiceEngineError.provisioningFailed("Voice runtime verification failed after installation.")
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
                throw VoiceEngineError.provisioningFailed("Could not create voice environment.")
            }
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        }
        try writeWorkerScript()
    }

    private func writeWorkerScript() throws {
        let fileManager = FileManager.default
        let scriptURL = workerScriptURL
        let data = Data(VoiceWorkerScript.source.utf8)
        try data.write(to: scriptURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: scriptURL.path)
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
            throw VoiceEngineError.provisioningFailed("Failed installing \(label).")
        }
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
