// Rune Weaver iOS — ChatStore WebSocket event routing & Voice Mode orchestration.

import Foundation

extension ChatStore {
    func handle(event: WSChatStreamEvent) {
        switch event {
        case let .delta(sessionID, text):
            handleDelta(sessionID: sessionID, text: text)
        case let .reasoningDelta(sessionID, text):
            handleReasoningDelta(sessionID: sessionID, text: text)
        case let .toolStart(sessionID, action):
            handleToolStart(sessionID: sessionID, action: action)
        case let .toolEnd(sessionID, completed):
            handleToolEnd(sessionID: sessionID, completed: completed)
        case let .warning(sessionID, message):
            handleWarning(sessionID: sessionID, message: message)
        case let .done(frame):
            handleDone(frame)
        case let .error(sessionID, message):
            handleStreamError(sessionID: sessionID, message: message)
        case let .cancelled(sessionID):
            handleCancelled(sessionID: sessionID)
        case let .voiceAudioChunk(chunk):
            handleVoiceAudioChunk(chunk)
        case .voiceStatusUpdated:
            handleVoiceStatusUpdated()
        }
    }

    private func handleDelta(sessionID: UUID?, text: String) {
        guard matchesActiveSession(sessionID) else { return }
        threadError = nil
        isStreaming = true
        streamingText += text
        if isVoiceTurnActive { voiceReplyCaption = streamingText }
    }

    private func handleReasoningDelta(sessionID: UUID?, text: String) {
        guard matchesActiveSession(sessionID) else { return }
        threadError = nil
        isStreaming = true
        streamingReasoning += text
    }

    private func handleToolStart(sessionID: UUID?, action: ToolActionDTO) {
        guard matchesActiveSession(sessionID) else { return }
        threadError = nil
        isStreaming = true
        liveToolActions.append(action)
    }

    private func handleToolEnd(sessionID: UUID?, completed: ToolActionDTO) {
        guard matchesActiveSession(sessionID) else { return }
        if let idx = liveToolActions.firstIndex(where: { $0.callID == completed.callID }) {
            liveToolActions[idx] = completed
        } else {
            liveToolActions.append(completed)
        }
    }

    private func handleWarning(sessionID: UUID?, message: String) {
        guard matchesActiveSession(sessionID) else { return }
        liveWarnings.append(message)
    }

    private func handleStreamError(sessionID: UUID?, message: String) {
        guard matchesActiveSession(sessionID) else { return }
        threadError = message
        clearStreamingBuffers()
        if isVoiceTurnActive {
            voicePhase = .error(message)
            isVoiceTurnActive = false
        }
    }

    private func handleCancelled(sessionID: UUID?) {
        guard matchesActiveSession(sessionID) else { return }
        clearStreamingBuffers()
        if isVoiceTurnActive {
            voicePhase = .idle
            isVoiceTurnActive = false
        }
    }

    private func handleVoiceStatusUpdated() {
        voiceStatusTask?.cancel()
        voiceStatusTask = Task { [weak self] in
            await self?.refreshVoiceStatus()
        }
    }

    private func handleDone(_ frame: WSStreamDoneDTO) {
        guard matchesActiveSession(frame.sessionID) else {
            sessionsRefreshTask?.cancel()
            sessionsRefreshTask = Task { [weak self] in
                await self?.loadSessions(silent: true)
            }
            return
        }
        let assistantID = UUID()
        let finalMessage = MessageDTO(
            id: assistantID,
            role: "assistant",
            content: frame.text,
            media: frame.media,
            toolCallID: nil,
            isError: nil,
            errorKind: nil,
            reasoning: streamingReasoning.isEmpty ? nil : streamingReasoning,
            exitCode: nil,
            createdAt: frame.completedAt.map { Date(timeIntervalSince1970: $0) } ?? Date()
        )
        messages.append(finalMessage)
        if let actions = frame.toolActions, !actions.isEmpty {
            toolActionsByMessage[assistantID] = actions
        } else if !liveToolActions.isEmpty {
            toolActionsByMessage[assistantID] = liveToolActions
        }
        syncMessagesToCache(sessionID: frame.sessionID, items: messages)
        clearStreamingBuffers()
        sessionsRefreshTask?.cancel()
        sessionsRefreshTask = Task { [weak self] in
            await self?.loadSessions(silent: true)
        }

        if isVoiceTurnActive {
            voiceReplyCaption = frame.text
            isVoiceTurnActive = false
            let shouldFallbackOnDevice = voicePreferences.ttsPreference == .onDevice
                || !receivedMacTTSChunkForTurn
            if shouldFallbackOnDevice, !frame.text.isEmpty {
                voicePhase = .speaking
                playbackService.speakOnDevice(frame.text)
            } else if !playbackService.isPlaying {
                voicePhase = .idle
            }
        }
    }

    private func handleVoiceAudioChunk(_ chunk: WSVoiceAudioChunkDTO) {
        guard matchesActiveSession(chunk.sessionID) else { return }
        if !chunk.audioBase64.isEmpty {
            receivedMacTTSChunkForTurn = true
            voicePhase = .speaking
            playbackService.enqueueAudioChunk(base64: chunk.audioBase64)
        }
    }

    private func matchesActiveSession(_ sessionID: UUID?) -> Bool {
        guard let sessionID else { return true }
        return activeSessionID == sessionID
    }

    // MARK: - Voice Mode Actions

    func refreshVoiceStatus() async {
        if let status = try? await apiClient.fetchVoiceStatus() {
            voiceStatus = status
        }
    }

    func toggleVoiceListening() async {
        if voicePhase == .listening {
            await stopAndSendVoice()
            return
        }
        if voicePhase == .starting {
            return
        }
        voiceStartGeneration &+= 1
        let generation = voiceStartGeneration
        playbackService.stop()
        voiceTranscript = ""
        voiceReplyCaption = ""
        voiceAudioLevel = 0
        voicePhase = .starting

        if voiceStatus == nil, voiceStatusTask == nil {
            voiceStatusTask = Task { [weak self] in
                await self?.refreshVoiceStatus()
                self?.voiceStatusTask = nil
            }
        }

        if voicePreferences.sttPreference == .onDevice {
            let result = await speechRecognizer.start(
                onTranscript: { [weak self] text in self?.voiceTranscript = text },
                onLevel: { [weak self] level in self?.voiceAudioLevel = level },
                onError: { [weak self] message in
                    guard let self, self.voicePhase == .listening || self.voicePhase == .starting else { return }
                    _ = self.speechRecognizer.stop()
                    self.voicePhase = .error(message)
                }
            )
            guard voiceStartGeneration == generation else {
                _ = speechRecognizer.stop()
                return
            }
            switch result {
            case .started:
                activeDictationUsesMac = false
                voicePhase = .listening
            case .cancelled:
                if voicePhase == .starting { voicePhase = .idle }
            case .unavailable:
                await startMacWhisperFallback(generation: generation)
            }
        } else {
            await startMacWhisperFallback(generation: generation)
        }
    }

    private func startMacWhisperFallback(generation: UInt64) async {
        let result = await audioRecorder.start { [weak self] level in
            self?.voiceAudioLevel = level
        }
        guard voiceStartGeneration == generation else {
            audioRecorder.stopAndDiscard()
            return
        }
        switch result {
        case .started:
            activeDictationUsesMac = true
            voicePhase = .listening
        case .cancelled:
            if voicePhase == .starting { voicePhase = .idle }
        case let .unavailable(reason):
            voicePhase = .error(reason)
        }
    }

    func stopAndSendVoice() async {
        let generation = voiceStartGeneration
        voiceAudioLevel = 0
        if activeDictationUsesMac {
            voicePhase = .transcribing
            do {
                let audioData = try await audioRecorder.stopAndReadData()
                guard voiceStartGeneration == generation else { return }
                guard !audioData.isEmpty else {
                    voicePhase = .error("No audio captured.")
                    return
                }
                let result = try await apiClient.transcribeAudio(data: audioData)
                guard voiceStartGeneration == generation else { return }
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    voicePhase = .error("Did not catch anything to send.")
                    return
                }
                voiceTranscript = text
                await sendMessage(text: text, speakResponse: true)
            } catch {
                guard voiceStartGeneration == generation else { return }
                voicePhase = .error(error.localizedDescription)
            }
        } else {
            let text = speechRecognizer.stop().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                voicePhase = .idle
                return
            }
            voiceTranscript = text
            await sendMessage(text: text, speakResponse: true)
        }
    }

    func interruptVoice() async {
        voiceStartGeneration &+= 1
        playbackService.stop()
        _ = speechRecognizer.stop()
        audioRecorder.stopAndDiscard()
        voiceAudioLevel = 0
        voicePhase = .idle
        isVoiceTurnActive = false
        try? await wsClient.sendVoiceStop(sessionID: activeSessionID)
    }

    func stopVoiceImmediately() {
        voiceStartGeneration &+= 1
        playbackService.stop()
        _ = speechRecognizer.stop()
        audioRecorder.stopAndDiscard()
        voiceAudioLevel = 0
        voicePhase = .idle
        isVoiceTurnActive = false
    }
}
