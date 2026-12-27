// Rune Weaver Voice — Shared voice engine types, errors, and status contracts.

import Foundation
import RuneWeaverCore

/// Errors produced by the voice engine and its backends.
public enum VoiceEngineError: Error, Sendable, Equatable, LocalizedError {
    /// Incoming audio payload was empty, oversize, or malformed.
    case invalidAudio(String)
    /// Requested speech-to-text backend is unavailable or unprovisioned.
    case sttUnavailable(String)
    /// Speech-to-text transcription failed.
    case transcriptionFailed(String)
    /// Requested text-to-speech backend is unavailable or unprovisioned.
    case ttsUnavailable(String)
    /// Text-to-speech synthesis failed.
    case synthesisFailed(String)
    /// On-demand runtime provisioning failed.
    case provisioningFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidAudio(reason): reason
        case let .sttUnavailable(reason): reason
        case let .transcriptionFailed(reason): reason
        case let .ttsUnavailable(reason): reason
        case let .synthesisFailed(reason): reason
        case let .provisioningFailed(reason): reason
        }
    }
}

/// Speech-to-text transcription result returned by a backend or ``VoiceService``.
public struct STTResult: Sendable, Codable, Equatable {
    public let text: String
    public let language: String
    public let durationMs: Int
    public let provider: String
    public let usedFallback: Bool
    public let fallbackReason: String?

    public init(
        text: String,
        language: String,
        durationMs: Int,
        provider: String,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.text = text
        self.language = language
        self.durationMs = durationMs
        self.provider = provider
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

/// Synthesized audio bytes and metadata returned by a TTS backend.
public struct SynthesizedAudio: Sendable, Equatable {
    public let data: Data
    public let mimeType: String
    public let durationMs: Int
    public let provider: String
    public let usedFallback: Bool
    public let fallbackReason: String?

    public init(
        data: Data,
        mimeType: String = "audio/wav",
        durationMs: Int,
        provider: String,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.data = data
        self.mimeType = mimeType
        self.durationMs = durationMs
        self.provider = provider
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

/// Describes one selectable TTS voice offered by an active provider.
public struct VoiceDescriptor: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let language: String
    public let provider: String
    public let quality: String

    public init(
        id: String,
        name: String,
        language: String,
        provider: String,
        quality: String = "standard"
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.provider = provider
        self.quality = quality
    }
}

/// Which local ML voice runtime to bootstrap on demand.
public enum VoiceProvisionTarget: String, Sendable, Codable, CaseIterable {
    case stt
    case tts
    case all
}

/// Live stage reported while provisioning the managed voice environment.
public enum VoiceProvisionStage: String, Sendable, Codable, CaseIterable {
    case resolvingPython
    case creatingVenv
    case installingSTT
    case installingTTS
    case verifying

    /// Operator-facing label shown in Settings → Voice.
    public var userCopy: String {
        switch self {
        case .resolvingPython: "Preparing managed Python runtime"
        case .creatingVenv: "Creating voice environment"
        case .installingSTT: "Installing local Whisper speech engine"
        case .installingTTS: "Installing Kokoro neural voice engine"
        case .verifying: "Verifying voice runtime"
        }
    }
}

/// Snapshot of an in-flight voice runtime provisioning operation.
public struct VoiceProvisionProgress: Sendable, Codable, Equatable {
    public let target: VoiceProvisionTarget
    public let stage: VoiceProvisionStage
    public let startedAt: Double
    public let message: String

    public init(
        target: VoiceProvisionTarget,
        stage: VoiceProvisionStage,
        startedAt: Date = Date(),
        message: String? = nil
    ) {
        self.target = target
        self.stage = stage
        self.startedAt = startedAt.timeIntervalSince1970
        self.message = message ?? stage.userCopy
    }
}

/// Complete live readiness snapshot served by `GET /voice/status`.
public struct VoiceStatusSnapshot: Sendable, Codable, Equatable {
    public let configuredSTTProvider: String
    public let activeSTTProvider: String
    public let sttFallbackReason: String?
    public let configuredTTSProvider: String
    public let activeTTSProvider: String
    public let ttsFallbackReason: String?
    public let whisperModel: String
    public let sttProvisioned: Bool
    public let ttsProvisioned: Bool
    public let daemonRunning: Bool
    public let speechRecognitionPermission: String
    public let autoBootstrap: Bool
    public let provisioning: VoiceProvisionProgress?
    public let lastError: String?
    public let availableVoices: [VoiceDescriptor]

    public init(
        configuredSTTProvider: String,
        activeSTTProvider: String,
        sttFallbackReason: String? = nil,
        configuredTTSProvider: String,
        activeTTSProvider: String,
        ttsFallbackReason: String? = nil,
        whisperModel: String,
        sttProvisioned: Bool,
        ttsProvisioned: Bool,
        daemonRunning: Bool,
        speechRecognitionPermission: String,
        autoBootstrap: Bool,
        provisioning: VoiceProvisionProgress? = nil,
        lastError: String? = nil,
        availableVoices: [VoiceDescriptor] = []
    ) {
        self.configuredSTTProvider = configuredSTTProvider
        self.activeSTTProvider = activeSTTProvider
        self.sttFallbackReason = sttFallbackReason
        self.configuredTTSProvider = configuredTTSProvider
        self.activeTTSProvider = activeTTSProvider
        self.ttsFallbackReason = ttsFallbackReason
        self.whisperModel = whisperModel
        self.sttProvisioned = sttProvisioned
        self.ttsProvisioned = ttsProvisioned
        self.daemonRunning = daemonRunning
        self.speechRecognitionPermission = speechRecognitionPermission
        self.autoBootstrap = autoBootstrap
        self.provisioning = provisioning
        self.lastError = lastError
        self.availableVoices = availableVoices
    }
}
