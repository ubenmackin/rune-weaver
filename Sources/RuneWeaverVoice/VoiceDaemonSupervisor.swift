// Rune Weaver Voice — Supervised local Python worker over an owner-only UNIX socket.

import Foundation
import os
import RuneWeaverCore
#if canImport(Darwin)
    import Darwin
#endif

/// Manages the lifecycle of the local Whisper + Kokoro worker daemon.
public actor VoiceDaemonSupervisor {
    /// Default UNIX domain socket path for the voice worker.
    public static let defaultSocketPath = "~/.runeweaver/run/voice.sock"
    /// Default PID file path for clean teardown.
    public static let defaultPIDPath = "~/.runeweaver/run/voice.pid"
    /// Default worker log path (never logs audio bytes or transcripts).
    public static let defaultLogPath = "~/.runeweaver/logs/voice-worker.log"

    public let socketPath: String
    public let pidPath: String
    public let logPath: String
    private let provisioner: VoiceRuntimeProvisioner
    private var idleUnloadSeconds: Int

    private var process: Process?
    private var startTask: Task<Void, Error>?
    private let syncPID = OSAllocatedUnfairLock(initialState: pid_t(0))

    public init(
        provisioner: VoiceRuntimeProvisioner,
        socketPath: String = defaultSocketPath,
        pidPath: String = defaultPIDPath,
        logPath: String = defaultLogPath,
        idleUnloadSeconds: Int = VoiceConfig.defaultIdleUnloadSeconds
    ) {
        self.provisioner = provisioner
        self.socketPath = socketPath
        self.pidPath = pidPath
        self.logPath = logPath
        self.idleUnloadSeconds = idleUnloadSeconds
    }

    /// Expanded URL for the worker UNIX socket.
    public nonisolated var resolvedSocketURL: URL {
        URL(fileURLWithPath: (socketPath as NSString).expandingTildeInPath)
    }

    /// Updates idle model unload timeout (restarts on next call only if already running).
    public func updateIdleUnloadSeconds(_ seconds: Int) async {
        let clamped = max(0, min(VoiceConfig.maxIdleUnloadSeconds, seconds))
        guard clamped != idleUnloadSeconds else { return }
        idleUnloadSeconds = clamped
        if isRunning {
            await stop()
        }
    }

    /// Whether the supervised daemon is currently alive and responding to health probes.
    public var isRunning: Bool {
        guard let process, process.isRunning else { return false }
        return UnixSocketHTTPClient.probeHealth(socketPath: resolvedSocketURL.path)
    }

    /// Ensures the local voice worker process is running and healthy.
    public func ensureRunning() async throws {
        if isRunning {
            return
        }
        if let existing = startTask {
            try await existing.value
            return
        }
        let task = Task { [self] in
            try await self.performStart()
        }
        startTask = task
        do {
            try await task.value
            startTask = nil
        } catch {
            startTask = nil
            throw error
        }
    }

    /// Sends a JSON POST request to the running worker and returns raw response bytes.
    public func postJSON(path: String, payload: [String: Any], timeoutSeconds: Int = 120) async throws -> Data {
        try await ensureRunning()
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let socket = resolvedSocketURL.path
        return try await Task.detached(priority: .userInitiated) {
            try UnixSocketHTTPClient.send(
                socketPath: socket,
                method: "POST",
                path: path,
                body: body,
                contentType: "application/json",
                timeoutSeconds: timeoutSeconds
            )
        }.value
    }

    /// Sends a GET request to the running worker and returns raw response bytes.
    public func get(path: String, timeoutSeconds: Int = 15) async throws -> Data {
        try await ensureRunning()
        let socket = resolvedSocketURL.path
        return try await Task.detached(priority: .userInitiated) {
            try UnixSocketHTTPClient.send(
                socketPath: socket,
                method: "GET",
                path: path,
                body: nil,
                contentType: nil,
                timeoutSeconds: timeoutSeconds
            )
        }.value
    }

    /// Gracefully terminates the supervised worker and removes its socket/PID files.
    public func stop() async {
        startTask?.cancel()
        startTask = nil
        if let proc = process {
            if proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(2.0)
                while proc.isRunning, Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                if proc.isRunning {
                    #if canImport(Darwin)
                        kill(proc.processIdentifier, SIGKILL)
                    #endif
                }
            }
            process = nil
        }
        syncPID.withLock { $0 = 0 }
        let fileManager = FileManager.default
        try? fileManager.removeItem(atPath: resolvedSocketURL.path)
        try? fileManager.removeItem(atPath: (pidPath as NSString).expandingTildeInPath)
    }

    /// Best-effort synchronous stop suitable for process exit handlers.
    public nonisolated func stopSync() {
        #if canImport(Darwin)
            let pid = syncPID.withLock { current -> pid_t in
                let captured = current
                current = 0
                return captured
            }
            if pid > 0 {
                kill(pid, SIGTERM)
            }
        #endif
    }

    private func performStart() async throws {
        let python = provisioner.pythonURL
        let script = provisioner.workerScriptURL
        let fileManager = FileManager.default
        guard fileManager.isExecutableFile(atPath: python.path), fileManager.fileExists(atPath: script.path) else {
            throw VoiceEngineError.sttUnavailable("Managed voice runtime is not yet provisioned.")
        }
        try? await provisioner.refreshWorkerScript()

        let socketURL = resolvedSocketURL
        let runDir = socketURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: runDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runDir.path)
        try? fileManager.removeItem(at: socketURL)

        let logURL = URL(fileURLWithPath: (logPath as NSString).expandingTildeInPath)
        try? fileManager.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fileManager.fileExists(atPath: logURL.path) {
            fileManager.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }

        let proc = Process()
        proc.executableURL = python
        proc.arguments = [
            script.path,
            "--socket", socketURL.path,
            "--idle-unload-seconds", String(idleUnloadSeconds)
        ]
        if let logHandle = FileHandle(forWritingAtPath: logURL.path) {
            _ = try? logHandle.seekToEnd()
            proc.standardOutput = logHandle
            proc.standardError = logHandle
        } else {
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }
        try proc.run()
        process = proc
        syncPID.withLock { $0 = proc.processIdentifier }
        let expandedPID = (pidPath as NSString).expandingTildeInPath
        try? Data("\(proc.processIdentifier)\n".utf8).write(to: URL(fileURLWithPath: expandedPID), options: .atomic)

        let deadline = Date().addingTimeInterval(20.0)
        while Date() < deadline {
            try Task.checkCancellation()
            if !proc.isRunning {
                throw VoiceEngineError.provisioningFailed("Voice worker exited unexpectedly (status \(proc.terminationStatus)).")
            }
            if UnixSocketHTTPClient.probeHealth(socketPath: socketURL.path) {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        await stop()
        throw VoiceEngineError.provisioningFailed("Voice worker did not become ready in time.")
    }
}
