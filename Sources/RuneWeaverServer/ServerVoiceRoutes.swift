// Rune Weaver Server — REST routes for voice status, provisioning, STT, and TTS.

import Foundation
import RuneWeaverCore
import RuneWeaverVoice
import Vapor

extension VoiceStatusSnapshot: Content {}
extension VoiceDescriptor: Content {}
extension STTResult: Content {}

/// Request payload for `POST /voice/provision`.
public struct VoiceProvisionRequest: Content, Equatable {
    public let target: String?

    public init(target: String? = "all") {
        self.target = target
    }
}

/// Request payload for `POST /voice/synthesize`.
public struct VoiceSynthesizeRequest: Content, Equatable {
    public let text: String
    public let voice: String?
    public let speed: Double?
    public let sanitizeMarkdown: Bool?
    public let provider: String?

    public init(
        text: String,
        voice: String? = nil,
        speed: Double? = nil,
        sanitizeMarkdown: Bool? = true,
        provider: String? = nil
    ) {
        self.text = text
        self.voice = voice
        self.speed = speed
        self.sanitizeMarkdown = sanitizeMarkdown
        self.provider = provider
    }
}

/// Maximum characters allowed per synchronous TTS synthesis request.
private let maxSynthesizeChars = 10000

/// Registers `/voice/*` REST routes under the server's existing Host + Auth middleware.
func registerVoiceRoutes(_ app: Application) {
    let voice = app.grouped(PathComponent.constant(ServerPaths.voice))

    voice.get(PathComponent.constant(ServerPaths.voiceStatus)) { req async throws -> Response in
        let snapshot = await req.application.runeWeaver.voiceService.status()
        let response = try await snapshot.encodeResponse(for: req)
        response.headers.replaceOrAdd(name: "Cache-Control", value: "no-store, private")
        return response
    }

    voice.post(PathComponent.constant(ServerPaths.voiceProvision)) { req async throws -> Response in
        let body = (try? req.content.decode(VoiceProvisionRequest.self)) ?? VoiceProvisionRequest()
        let rawTarget = (body.target ?? "all").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let target = VoiceProvisionTarget(rawValue: rawTarget) else {
            throw Abort(.badRequest, reason: "target must be 'stt', 'tts', or 'all'")
        }
        let snapshot = await req.application.runeWeaver.voiceService.startProvisioning(target: target)
        let response = try await snapshot.encodeResponse(for: req)
        response.status = .accepted
        response.headers.replaceOrAdd(name: "Cache-Control", value: "no-store, private")
        return response
    }

    voice.on(.POST, PathComponent.constant(ServerPaths.voiceTranscribe), body: .collect(maxSize: "16mb")) { req async throws -> Response in
        guard let buffer = req.body.data, buffer.readableBytes > 0 else {
            throw Abort(.badRequest, reason: "Audio body must not be empty.")
        }
        let data = Data(buffer.readableBytesView)
        if data.count > AudioFormatConverter.maxUploadBytes {
            throw Abort(.payloadTooLarge, reason: "Audio payload exceeds \(AudioFormatConverter.maxUploadBytes) bytes.")
        }
        let contentType = req.headers.first(name: .contentType)
        let rawLanguage = req.query[String.self, at: "language"]
        let trimmedLanguage = rawLanguage?.trimmingCharacters(in: .whitespacesAndNewlines)
        let language: String?
        if let trimmedLanguage, !trimmedLanguage.isEmpty {
            guard isValidVoiceLanguageOverride(trimmedLanguage) else {
                throw Abort(.badRequest, reason: "language must be 'auto' or a 2-16 character language tag.")
            }
            language = trimmedLanguage
        } else {
            language = nil
        }
        do {
            let result = try await req.application.runeWeaver.voiceService.transcribe(
                audioData: data,
                contentType: contentType,
                languageOverride: language
            )
            let response = try await result.encodeResponse(for: req)
            response.headers.replaceOrAdd(name: "Cache-Control", value: "no-store, private")
            return response
        } catch let error as VoiceEngineError {
            throw mapVoiceError(error)
        }
    }

    voice.post(PathComponent.constant(ServerPaths.voiceSynthesize)) { req async throws -> Response in
        let body = try req.content.decode(VoiceSynthesizeRequest.self)
        let trimmed = body.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw Abort(.badRequest, reason: "text must not be empty.")
        }
        guard trimmed.count <= maxSynthesizeChars else {
            throw Abort(.payloadTooLarge, reason: "text exceeds \(maxSynthesizeChars) characters.")
        }
        if let speed = body.speed, !speed.isFinite || speed < VoiceConfig.minTTSSpeed || speed > VoiceConfig.maxTTSSpeed {
            throw Abort(.badRequest, reason: "speed must be between \(VoiceConfig.minTTSSpeed) and \(VoiceConfig.maxTTSSpeed).")
        }
        let trimmedVoice = body.voice?.trimmingCharacters(in: .whitespacesAndNewlines)
        let voiceOverride: String?
        if let trimmedVoice, !trimmedVoice.isEmpty {
            guard trimmedVoice.count <= VoiceConfig.maxTTSVoiceLength, !trimmedVoice.hasPrefix("-") else {
                throw Abort(.badRequest, reason: "voice must not exceed \(VoiceConfig.maxTTSVoiceLength) characters or start with '-'.")
            }
            voiceOverride = trimmedVoice
        } else {
            voiceOverride = nil
        }
        let providerOverride = try parseSynthesizeProviderOverride(body.provider)
        do {
            let audio = try await req.application.runeWeaver.voiceService.synthesize(
                text: trimmed,
                voiceOverride: voiceOverride,
                speedOverride: body.speed,
                sanitizeMarkdown: body.sanitizeMarkdown ?? true,
                providerOverride: providerOverride
            )
            let headers = HTTPHeaders([
                ("Content-Type", audio.mimeType),
                ("Cache-Control", "no-store, private"),
                ("X-Voice-Provider", audio.provider),
                ("X-Voice-Fallback", audio.usedFallback ? "true" : "false")
            ])
            return Response(status: .ok, headers: headers, body: .init(data: audio.data))
        } catch let error as VoiceEngineError {
            throw mapVoiceError(error)
        }
    }
}

private func mapVoiceError(_ error: VoiceEngineError) -> Abort {
    // Client-facing copy stays generic; backend detail never reaches the wire.
    switch error {
    case .invalidAudio:
        Abort(.badRequest, reason: "Audio payload is invalid.")
    case .sttUnavailable, .ttsUnavailable:
        Abort(.serviceUnavailable, reason: "Voice service is unavailable.")
    case .transcriptionFailed:
        Abort(.internalServerError, reason: "Transcription failed.")
    case .synthesisFailed:
        Abort(.internalServerError, reason: "Synthesis failed.")
    case .provisioningFailed:
        Abort(.internalServerError, reason: "Voice provisioning failed.")
    }
}

private func parseSynthesizeProviderOverride(_ raw: String?) throws -> String? {
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let trimmed, !trimmed.isEmpty else { return nil }
    guard VoiceConfig.allowedTTSProviders.contains(trimmed) else {
        throw Abort(.badRequest, reason: "provider must be one of \(VoiceConfig.allowedTTSProviders.joined(separator: ", ")).")
    }
    return trimmed
}

/// Overrides reach child-process argv, so a leading dash would parse as an option.
private func isValidVoiceLanguageOverride(_ value: String) -> Bool {
    if value == "auto" { return true }
    guard !value.hasPrefix("-"), value.count >= 2, value.count <= 16 else { return false }
    return value.allSatisfy { character in
        character.isASCII && (character.isLetter || character.isNumber || character == "-")
    }
}
