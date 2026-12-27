// Rune Weaver Voice — Local Kokoro neural TTS backend via supervised voice daemon.

import Foundation

/// Synthesizes natural neural speech using Kokoro via the managed `mlx-audio` worker.
public actor KokoroTTSBackend: TTSBackend {
    public nonisolated let providerID = "kokoro"

    /// Static catalog mirroring the worker's built-in voices so Settings renders before boot.
    public static let defaultVoices: [VoiceDescriptor] = [
        VoiceDescriptor(id: "af_heart", name: "Heart (US Female)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "af_bella", name: "Bella (US Female)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "af_nicole", name: "Nicole (US Female)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "af_sarah", name: "Sarah (US Female)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "af_sky", name: "Sky (US Female)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "am_adam", name: "Adam (US Male)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "am_michael", name: "Michael (US Male)", language: "en-US", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "bf_emma", name: "Emma (UK Female)", language: "en-GB", provider: "kokoro", quality: "neural"),
        VoiceDescriptor(id: "bm_george", name: "George (UK Male)", language: "en-GB", provider: "kokoro", quality: "neural")
    ]

    private let provisioner: VoiceRuntimeProvisioner
    private let daemon: VoiceDaemonSupervisor

    public init(provisioner: VoiceRuntimeProvisioner, daemon: VoiceDaemonSupervisor) {
        self.provisioner = provisioner
        self.daemon = daemon
    }

    public func isAvailable() async -> Bool {
        await provisioner.readiness().tts
    }

    public func listVoices() async -> [VoiceDescriptor] {
        guard await isAvailable() else {
            return Self.defaultVoices
        }
        return Self.defaultVoices
    }

    public func synthesize(text: String, voice: String, speed: Double) async throws -> Data {
        guard await isAvailable() else {
            throw VoiceEngineError.ttsUnavailable("Kokoro neural TTS is not yet installed.")
        }
        let payload: [String: Any] = [
            "text": text,
            "voice": voice.isEmpty ? "af_heart" : voice,
            "speed": max(0.5, min(2.0, speed))
        ]
        do {
            let wavData = try await daemon.postJSON(path: "/synthesize", payload: payload, timeoutSeconds: 90)
            guard wavData.count >= 44, wavData.prefix(4) == Data("RIFF".utf8) else {
                throw VoiceEngineError.synthesisFailed("Kokoro TTS failed.")
            }
            return wavData
        } catch let error as VoiceEngineError {
            throw error
        } catch {
            throw VoiceEngineError.synthesisFailed("Kokoro TTS failed.")
        }
    }
}
