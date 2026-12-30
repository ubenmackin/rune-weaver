// Rune Weaver Voice — Unified voice service coordinating STT, TTS, fallback, and auto-bootstrap.

import Foundation
import RuneWeaverCore

/// Bounds for caller-supplied voice overrides before they reach backend argv or loaders.
enum VoiceOverrideValidation {
    static func isValidLanguage(_ value: String) -> Bool {
        if value == "auto" { return true }
        guard !value.hasPrefix("-"), value.count >= 2, value.count <= 16 else { return false }
        return value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "-")
        }
    }

    static func isValidVoice(_ value: String) -> Bool {
        value.count <= VoiceConfig.maxTTSVoiceLength && !value.hasPrefix("-")
    }
}

/// Process-wide voice actor owning live config, runtime provisioning, and fallback orchestration.
public actor VoiceService {
    /// Callback fired whenever provisioning status or readiness changes.
    public typealias StatusChangeHandler = @Sendable (VoiceStatusSnapshot) async -> Void

    private var config: VoiceConfig
    private let provisioner: VoiceRuntimeProvisioner
    private let daemon: VoiceDaemonSupervisor
    private let whisperSTT: any STTBackend
    private let appleSTT: any STTBackend
    private let kokoroTTS: any TTSBackend
    private let systemTTS: any TTSBackend
    private let permissionStatusProvider: @Sendable () -> String
    private var statusChangeHandler: StatusChangeHandler?
    private var backgroundBootstrapTask: Task<Void, Never>?

    public init(
        config: VoiceConfig = VoiceConfig(),
        provisioner: VoiceRuntimeProvisioner = VoiceRuntimeProvisioner(),
        daemon: VoiceDaemonSupervisor? = nil,
        whisperSTT: any STTBackend? = nil,
        appleSTT: any STTBackend? = nil,
        kokoroTTS: any TTSBackend? = nil,
        systemTTS: any TTSBackend? = nil,
        permissionStatusProvider: @escaping @Sendable () -> String = { AppleSpeechSTTBackend.permissionStatusLabel() }
    ) {
        self.config = config
        self.provisioner = provisioner
        let resolvedDaemon = daemon ?? VoiceDaemonSupervisor(
            provisioner: provisioner,
            idleUnloadSeconds: config.idleUnloadSeconds
        )
        self.daemon = resolvedDaemon
        self.whisperSTT = whisperSTT ?? WhisperSTTBackend(provisioner: provisioner, daemon: resolvedDaemon)
        self.appleSTT = appleSTT ?? AppleSpeechSTTBackend()
        self.kokoroTTS = kokoroTTS ?? KokoroTTSBackend(provisioner: provisioner, daemon: resolvedDaemon)
        self.systemTTS = systemTTS ?? SystemTTSBackend()
        self.permissionStatusProvider = permissionStatusProvider
    }

    /// Installs a listener notified during provisioning transitions so servers can broadcast updates.
    public func setStatusChangeHandler(_ handler: StatusChangeHandler?) async {
        statusChangeHandler = handler
        await provisioner.setProgressHandler { [weak self] _ in
            guard let self else { return }
            let snapshot = await self.status()
            if let handler = await self.statusChangeHandler {
                await handler(snapshot)
            }
        }
    }

    /// Applies updated `[voice]` settings live with no restart.
    public func updateConfig(_ newConfig: VoiceConfig) async {
        config = newConfig
        await daemon.updateIdleUnloadSeconds(newConfig.idleUnloadSeconds)
        await notifyStatusChange()
    }

    /// Returns current voice configuration snapshot.
    public func currentConfig() -> VoiceConfig {
        config
    }

    /// Builds a live readiness and voice catalog snapshot for `GET /voice/status`.
    public func status() async -> VoiceStatusSnapshot {
        let ready = await provisioner.readiness()
        let whisperAvail = await whisperSTT.isAvailable()
        let appleAvail = await appleSTT.isAvailable()
        let kokoroAvail = await kokoroTTS.isAvailable()
        let systemAvail = await systemTTS.isAvailable()

        let sttChoice = resolveActiveLabel(
            configured: config.sttProvider,
            primaryID: "whisper",
            primaryAvail: whisperAvail,
            fallbackID: "apple",
            fallbackAvail: appleAvail
        )
        let ttsChoice = resolveActiveLabel(
            configured: config.ttsProvider,
            primaryID: "kokoro",
            primaryAvail: kokoroAvail,
            fallbackID: "system",
            fallbackAvail: systemAvail
        )

        let kokoroVoices = await kokoroTTS.listVoices()
        let systemVoices = await systemTTS.listVoices()
        return await VoiceStatusSnapshot(
            configuredSTTProvider: config.sttProvider,
            activeSTTProvider: sttChoice.active,
            sttFallbackReason: sttChoice.reason,
            configuredTTSProvider: config.ttsProvider,
            activeTTSProvider: ttsChoice.active,
            ttsFallbackReason: ttsChoice.reason,
            whisperModel: config.whisperModel,
            sttProvisioned: ready.stt,
            ttsProvisioned: ready.tts,
            daemonRunning: daemon.isRunning,
            speechRecognitionPermission: permissionStatusProvider(),
            autoBootstrap: config.autoBootstrap,
            provisioning: provisioner.currentProgress(),
            lastError: provisioner.currentLastError(),
            availableVoices: kokoroVoices + systemVoices
        )
    }

    /// Starts single-flight on-demand provisioning and returns the immediate status snapshot.
    public func startProvisioning(target: VoiceProvisionTarget) async -> VoiceStatusSnapshot {
        if backgroundBootstrapTask == nil {
            backgroundBootstrapTask = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.provisioner.ensureProvisioned(target: target)
                    await self.daemon.stop()
                } catch {
                    // Failure is captured on provisioner.lastError and surfaced via status.
                }
                await self.clearBootstrapTask()
                await self.notifyStatusChange()
            }
        }
        return await status()
    }

    /// Transcribes uploaded audio bytes with automatic fallback and optional on-demand bootstrap.
    public func transcribe(
        audioData: Data,
        contentType: String?,
        languageOverride: String? = nil
    ) async throws -> STTResult {
        let lang = try resolvedLanguage(override: languageOverride)
        let staged = try await AudioFormatConverter.stageNormalizedWAV(data: audioData, contentType: contentType)
        defer { staged.cleanup() }

        if config.sttProvider == "apple" {
            let text = try await appleSTT.transcribe(wavURL: staged.url, model: config.whisperModel, language: lang)
            return STTResult(text: text, language: lang, durationMs: staged.durationMs, provider: appleSTT.providerID)
        }

        if await whisperSTT.isAvailable() {
            do {
                let text = try await whisperSTT.transcribe(wavURL: staged.url, model: config.whisperModel, language: lang)
                return STTResult(text: text, language: lang, durationMs: staged.durationMs, provider: whisperSTT.providerID)
            } catch let error as CancellationError {
                throw error
            } catch {
                guard await appleSTT.isAvailable() else { throw error }
                let text = try await appleSTT.transcribe(wavURL: staged.url, model: config.whisperModel, language: lang)
                return STTResult(
                    text: text,
                    language: lang,
                    durationMs: staged.durationMs,
                    provider: appleSTT.providerID,
                    usedFallback: true,
                    fallbackReason: "Whisper error; fell back to Apple Speech."
                )
            }
        }

        if config.autoBootstrap {
            _ = await startProvisioning(target: .stt)
        }
        guard await appleSTT.isAvailable() else {
            throw VoiceEngineError.sttUnavailable(
                "Whisper is installing in the background and Apple Speech Recognition is not authorized yet."
            )
        }
        let text = try await appleSTT.transcribe(wavURL: staged.url, model: config.whisperModel, language: lang)
        let reason = config.autoBootstrap
            ? "Whisper is being installed; using Apple Speech meanwhile."
            : "Whisper is not installed; using Apple Speech."
        return STTResult(
            text: text,
            language: lang,
            durationMs: staged.durationMs,
            provider: appleSTT.providerID,
            usedFallback: true,
            fallbackReason: reason
        )
    }

    /// Synthesizes text into browser-playable WAV audio with automatic fallback and optional bootstrap.
    public func synthesize(
        text: String,
        voiceOverride: String? = nil,
        speedOverride: Double? = nil,
        sanitizeMarkdown: Bool = true,
        providerOverride: String? = nil
    ) async throws -> SynthesizedAudio {
        let prepared = sanitizeMarkdown ? SpeechTextSanitizer.sanitize(text) : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prepared.isEmpty else {
            return SynthesizedAudio(data: Data(), durationMs: 0, provider: config.ttsProvider)
        }
        let trimmedVoiceOverride = voiceOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice: String
        if let trimmedVoiceOverride, !trimmedVoiceOverride.isEmpty {
            guard VoiceOverrideValidation.isValidVoice(trimmedVoiceOverride) else {
                throw VoiceEngineError.synthesisFailed("Invalid voice override.")
            }
            voice = trimmedVoiceOverride
        } else {
            voice = VoiceOverrideValidation.isValidVoice(config.ttsVoice) ? config.ttsVoice : ""
        }
        let trimmedProvider = providerOverride?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effectiveProvider: String = if let trimmedProvider, !trimmedProvider.isEmpty, VoiceConfig.allowedTTSProviders.contains(trimmedProvider) {
            trimmedProvider
        } else {
            config.ttsProvider
        }
        let speed = max(VoiceConfig.minTTSSpeed, min(VoiceConfig.maxTTSSpeed, speedOverride ?? config.ttsSpeed))
        let start = Date()

        if effectiveProvider == "system" {
            let wav = try await systemTTS.synthesize(text: prepared, voice: fallbackSystemVoice(voice), speed: speed)
            return SynthesizedAudio(data: wav, durationMs: elapsedMs(since: start), provider: systemTTS.providerID)
        }

        if await kokoroTTS.isAvailable() {
            do {
                let wav = try await kokoroTTS.synthesize(text: prepared, voice: voice, speed: speed)
                return SynthesizedAudio(data: wav, durationMs: elapsedMs(since: start), provider: kokoroTTS.providerID)
            } catch let error as CancellationError {
                throw error
            } catch {
                let wav = try await systemTTS.synthesize(text: prepared, voice: fallbackSystemVoice(voice), speed: speed)
                return SynthesizedAudio(
                    data: wav,
                    durationMs: elapsedMs(since: start),
                    provider: systemTTS.providerID,
                    usedFallback: true,
                    fallbackReason: "Kokoro error; fell back to macOS system voice."
                )
            }
        }

        if config.autoBootstrap {
            _ = await startProvisioning(target: .tts)
        }
        let wav = try await systemTTS.synthesize(text: prepared, voice: fallbackSystemVoice(voice), speed: speed)
        let reason = config.autoBootstrap
            ? "Kokoro is being installed; using macOS system voice meanwhile."
            : "Kokoro is not installed; using macOS system voice."
        return SynthesizedAudio(
            data: wav,
            durationMs: elapsedMs(since: start),
            provider: systemTTS.providerID,
            usedFallback: true,
            fallbackReason: reason
        )
    }

    /// Cancels background tasks and terminates any supervised voice worker.
    public func shutdown() async {
        backgroundBootstrapTask?.cancel()
        backgroundBootstrapTask = nil
        await daemon.stop()
    }

    /// Synchronous best-effort worker stop for exit hooks.
    public nonisolated func shutdownSync() {
        daemon.stopSync()
    }

    private func resolvedLanguage(override: String?) throws -> String {
        let trimmed = (override ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard VoiceOverrideValidation.isValidLanguage(trimmed) else {
                throw VoiceEngineError.invalidAudio("Invalid language override.")
            }
            return trimmed
        }
        return VoiceOverrideValidation.isValidLanguage(config.language) ? config.language : "auto"
    }

    private func fallbackSystemVoice(_ requested: String) -> String {
        // Avoid passing a Kokoro voice id (e.g. `af_heart`) to macOS `say`.
        if requested.contains("_") {
            return ""
        }
        return requested
    }

    private func resolveActiveLabel(
        configured: String,
        primaryID: String,
        primaryAvail: Bool,
        fallbackID: String,
        fallbackAvail: Bool
    ) -> (active: String, reason: String?) {
        if configured == fallbackID {
            return fallbackAvail ? (fallbackID, nil) : ("unavailable", "\(fallbackID) is unavailable")
        }
        if primaryAvail {
            return (primaryID, nil)
        }
        if fallbackAvail {
            return (fallbackID, "\(primaryID) is not provisioned; using \(fallbackID) fallback.")
        }
        return ("unavailable", "Neither \(primaryID) nor \(fallbackID) is available.")
    }

    private func clearBootstrapTask() {
        backgroundBootstrapTask = nil
    }

    private func notifyStatusChange() async {
        guard let statusChangeHandler else { return }
        await statusChangeHandler(status())
    }

    private func elapsedMs(since start: Date) -> Int {
        Int(Date().timeIntervalSince(start) * 1000)
    }
}
