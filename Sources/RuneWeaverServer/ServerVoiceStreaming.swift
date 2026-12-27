// Rune Weaver Server — Sentence-streamed WebSocket TTS coordination and frame shapes.

import Foundation
import RuneWeaverCore
import RuneWeaverVoice
import Vapor

/// Outbound WebSocket frame carrying one synthesized audio chunk for a spoken turn.
public struct WSVoiceAudioChunkFrame: Codable, Sendable, Equatable {
    public let type: String
    public let sessionID: UUID
    public let turnID: UUID
    public let sequence: Int
    public let mimeType: String
    public let audioBase64: String
    public let textPreview: String
    public let isFinal: Bool
    public let provider: String
    public let usedFallback: Bool
    public let fallbackReason: String?

    public init(
        sessionID: UUID,
        turnID: UUID,
        sequence: Int,
        mimeType: String = "audio/wav",
        audioBase64: String,
        textPreview: String,
        isFinal: Bool,
        provider: String,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.type = "voice_audio_chunk"
        self.sessionID = sessionID
        self.turnID = turnID
        self.sequence = sequence
        self.mimeType = mimeType
        self.audioBase64 = audioBase64
        self.textPreview = textPreview
        self.isFinal = isFinal
        self.provider = provider
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

/// Outbound WebSocket frame notifying dashboards when voice readiness or provisioning moves.
public struct WSVoiceStatusUpdatedFrame: Codable, Sendable, Equatable {
    public let type: String
    public let status: VoiceStatusSnapshot

    public init(status: VoiceStatusSnapshot) {
        self.type = "voice_status_updated"
        self.status = status
    }
}

/// Tracks active voice synthesis coordinators by session so `voice_stop` and `cancel` abort cleanly.
public actor VoiceStreamRegistry {
    private var coordinators: [UUID: VoiceTurnStreamCoordinator] = [:]

    public init() {}

    public func register(_ coordinator: VoiceTurnStreamCoordinator, for sessionID: UUID) async {
        if let previous = coordinators[sessionID] {
            await previous.cancel()
        }
        coordinators[sessionID] = coordinator
    }

    public func remove(for sessionID: UUID, matching turnID: UUID) {
        guard let existing = coordinators[sessionID], existing.turnID == turnID else { return }
        coordinators.removeValue(forKey: sessionID)
    }

    @discardableResult
    public func stop(sessionID: UUID) async -> Bool {
        guard let existing = coordinators.removeValue(forKey: sessionID) else { return false }
        await existing.cancel()
        return true
    }

    public func stopAll() async {
        let all = Array(coordinators.values)
        coordinators.removeAll()
        for coordinator in all {
            await coordinator.cancel()
        }
    }
}

/// Synthesizes streamed sentence chunks sequentially while overlapping with LLM generation.
public actor VoiceTurnStreamCoordinator {
    /// Spoken cue emitted when a voice turn parks awaiting user approval.
    public static let approvalParkedCue = "I need your approval before continuing. Please check the prompt on screen."

    public nonisolated let sessionID: UUID
    public nonisolated let turnID: UUID
    private let voiceService: VoiceService
    private let hub: WSHub

    private var chunker = SentenceChunker()
    private var sawDelta = false
    private var queue: [(text: String, isFinal: Bool)] = []
    private var nextSequence = 0
    private var workerTask: Task<Void, Never>?
    private var cancelled = false

    public init(sessionID: UUID, turnID: UUID = UUID(), voiceService: VoiceService, hub: WSHub) {
        self.sessionID = sessionID
        self.turnID = turnID
        self.voiceService = voiceService
        self.hub = hub
    }

    /// Consumes a streamed LLM text delta and queues any newly completed sentences.
    public func consumeDelta(_ delta: String) {
        guard !cancelled else { return }
        if !delta.isEmpty {
            sawDelta = true
        }
        let chunks = chunker.append(delta)
        guard !chunks.isEmpty else { return }
        for chunk in chunks {
            queue.append((text: chunk, isFinal: false))
        }
        ensureWorker()
    }

    /// Flushes remaining buffered speech (and optional parked-approval cue) and waits briefly for drain.
    public func finish(isParked: Bool, fallbackText: String = "") async {
        guard !cancelled else { return }
        var trailing: [String] = []
        if !sawDelta, !fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            trailing.append(contentsOf: chunker.append(fallbackText))
        }
        trailing.append(contentsOf: chunker.finish())
        if isParked {
            trailing.append(Self.approvalParkedCue)
        }
        if trailing.isEmpty {
            if let existing = workerTask {
                await existing.value
            }
            guard !cancelled else { return }
            let sentinel = await WSVoiceAudioChunkFrame(
                sessionID: sessionID,
                turnID: turnID,
                sequence: nextSequence,
                audioBase64: "",
                textPreview: "",
                isFinal: true,
                provider: voiceService.currentConfig().ttsProvider
            )
            nextSequence += 1
            if let text = encodeWSFrame(sentinel) {
                await hub.broadcastTerminal(text: text)
            }
            return
        }
        for (index, item) in trailing.enumerated() {
            queue.append((text: item, isFinal: index == trailing.count - 1))
        }
        ensureWorker()
        if let worker = workerTask {
            await worker.value
        }
    }

    /// Immediately cancels queued and active synthesis so barge-in stops speech right away.
    public func cancel() {
        cancelled = true
        queue.removeAll()
        workerTask?.cancel()
        workerTask = nil
    }

    private func ensureWorker() {
        guard workerTask == nil, !queue.isEmpty, !cancelled else { return }
        workerTask = Task { [self] in
            await self.drainLoop()
        }
    }

    private func drainLoop() async {
        while !cancelled {
            guard !queue.isEmpty else { break }
            let item = queue.removeFirst()
            let seq = nextSequence
            nextSequence += 1
            await synthesizeAndBroadcast(text: item.text, sequence: seq, isFinal: item.isFinal)
        }
        workerTask = nil
    }

    private func synthesizeAndBroadcast(text: String, sequence: Int, isFinal: Bool) async {
        guard !cancelled, !Task.isCancelled else { return }
        do {
            let audio = try await voiceService.synthesize(text: text, sanitizeMarkdown: false)
            guard !cancelled, !Task.isCancelled, !audio.data.isEmpty || isFinal else { return }
            let frame = WSVoiceAudioChunkFrame(
                sessionID: sessionID,
                turnID: turnID,
                sequence: sequence,
                mimeType: audio.mimeType,
                audioBase64: audio.data.base64EncodedString(),
                textPreview: String(text.prefix(200)),
                isFinal: isFinal,
                provider: audio.provider,
                usedFallback: audio.usedFallback,
                fallbackReason: audio.fallbackReason
            )
            if let encoded = encodeWSFrame(frame) {
                await hub.broadcastTerminal(text: encoded)
            }
        } catch is CancellationError {
            return
        } catch {
            RuneWeaverLog.server.warning("VoiceTurnStreamCoordinator: TTS chunk failed.")
            if isFinal {
                let fallback = WSVoiceAudioChunkFrame(
                    sessionID: sessionID,
                    turnID: turnID,
                    sequence: sequence,
                    audioBase64: "",
                    textPreview: "",
                    isFinal: true,
                    provider: "unavailable",
                    usedFallback: true,
                    fallbackReason: "Speech synthesis is unavailable."
                )
                if let encoded = encodeWSFrame(fallback) {
                    await hub.broadcastTerminal(text: encoded)
                }
            }
        }
    }
}
