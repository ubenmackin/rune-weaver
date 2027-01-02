// Rune Weaver iOS — Observable Chat & Streaming state store.

import Foundation
import Observation
import OSLog
import SwiftData

private let chatStoreLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "ChatStore")

/// Staged local attachment awaiting upload prior to sending a turn.
struct StagedAttachment: Identifiable, Sendable, Equatable {
    let id: UUID
    let fileName: String
    let data: Data
    let isImage: Bool
    let isPDF: Bool

    init(id: UUID = UUID(), fileName: String, data: Data, isImage: Bool, isPDF: Bool) {
        self.id = id
        self.fileName = fileName
        self.data = data
        self.isImage = isImage
        self.isPDF = isPDF
    }
}

/// Time-grouped bucket for Option 4 Recents display.
struct RecentSessionBucket: Identifiable, Equatable, Sendable {
    var id: String { disclosureKey }
    let disclosureKey: String
    let title: String
    let sessions: [SessionSummaryDTO]
}

/// Automation sessions grouped by origin type matching Web `SidebarAutomationsPanel`.
struct AutomationSessionGroups: Equatable, Sendable {
    let scheduled: [SessionSummaryDTO]
    let heartbeats: [SessionSummaryDTO]
    let goals: [SessionSummaryDTO]
    let webhooks: [SessionSummaryDTO]

    var isEmpty: Bool {
        scheduled.isEmpty && heartbeats.isEmpty && goals.isEmpty && webhooks.isEmpty
    }
}

/// High-level state of the Voice Mode sheet.
enum VoicePhase: Equatable, Sendable {
    case idle
    case starting
    case listening
    case transcribing
    case thinking
    case speaking
    case error(String)
}

@Observable
@MainActor
final class ChatStore {
    var sessions: [SessionSummaryDTO] = []
    var hasLoadedSessions = false
    var activeSessionID: UUID?
    var draftSpaceID: UUID?
    var isCompactThreadPresented = false
    var isArchivingHeartbeats = false

    var messages: [MessageDTO] = []
    var toolActionsByMessage: [UUID: [ToolActionDTO]] = [:]

    var isLoadingSessions = false
    var isLoadingMessages = false
    var isStreaming = false
    var streamingText = ""
    var streamingReasoning = ""
    var liveToolActions: [ToolActionDTO] = []
    var liveWarnings: [String] = []
    var sessionsError: String?
    var threadError: String?

    var stagedAttachments: [StagedAttachment] = []
    var isUploadingMedia = false

    // Voice Mode state
    var voicePhase: VoicePhase = .idle
    var voiceTranscript = ""
    var voiceReplyCaption = ""
    var voiceAudioLevel: CGFloat = 0
    var voiceStatus: VoiceStatusDTO?
    var isVoiceTurnActive = false
    var receivedMacTTSChunkForTurn = false

    let apiClient: RuneWeaverAPIClient
    let wsClient: RuneWeaverWebSocketClient
    let modelContext: ModelContext?
    var voicePreferences: VoicePreferencesStore
    var sidebarPreferences: ChatSidebarPreferencesStore
    var speechRecognizer: any VoiceDictationControlling = OnDeviceSpeechRecognizer()
    var audioRecorder: any VoiceAudioRecordingControlling = VoiceAudioRecorder()
    let playbackService = VoicePlaybackService()
    var activeDictationUsesMac = false
    var voiceStartGeneration: UInt64 = 0
    var voiceStatusTask: Task<Void, Never>?
    var sessionsRefreshTask: Task<Void, Never>?

    init(
        apiClient: RuneWeaverAPIClient,
        wsClient: RuneWeaverWebSocketClient,
        modelContext: ModelContext? = nil,
        voicePreferences: VoicePreferencesStore = VoicePreferencesStore(),
        sidebarPreferences: ChatSidebarPreferencesStore = ChatSidebarPreferencesStore()
    ) {
        self.apiClient = apiClient
        self.wsClient = wsClient
        self.modelContext = modelContext
        self.voicePreferences = voicePreferences
        self.sidebarPreferences = sidebarPreferences
        playbackService.setIdleHandler { [weak self] in
            guard let self, self.voicePhase == .speaking else { return }
            self.voicePhase = .idle
        }
        hydrateSessionsFromCache()
    }

    // MARK: - Option 4 Grouping

    func sessions(inSpace spaceID: UUID) -> [SessionSummaryDTO] {
        sessions
            .filter { !$0.isArchived && !$0.isAutomationSession && $0.spaceId == spaceID }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func recentBuckets(
        excludingSpaceIDs: Set<UUID> = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [RecentSessionBucket] {
        let sorted = sessions
            .filter { session in
                guard !session.isArchived, !session.isAutomationSession else { return false }
                if let spaceID = session.spaceId, excludingSpaceIDs.contains(spaceID) {
                    return false
                }
                return true
            }
            .sorted { $0.updatedAt > $1.updatedAt }
        guard !sorted.isEmpty else { return [] }

        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfWeek = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday

        var today: [SessionSummaryDTO] = []
        var yesterday: [SessionSummaryDTO] = []
        var week: [SessionSummaryDTO] = []
        var older: [SessionSummaryDTO] = []

        for item in sorted {
            if item.updatedAt >= startOfToday {
                today.append(item)
            } else if item.updatedAt >= startOfYesterday {
                yesterday.append(item)
            } else if item.updatedAt >= startOfWeek {
                week.append(item)
            } else {
                older.append(item)
            }
        }

        var result: [RecentSessionBucket] = []
        if !today.isEmpty { result.append(RecentSessionBucket(disclosureKey: "section:today", title: "Today", sessions: today)) }
        if !yesterday.isEmpty { result.append(RecentSessionBucket(disclosureKey: "section:yesterday", title: "Yesterday", sessions: yesterday)) }
        if !week.isEmpty { result.append(RecentSessionBucket(disclosureKey: "section:last_week", title: "Previous 7 Days", sessions: week)) }
        if !older.isEmpty { result.append(RecentSessionBucket(disclosureKey: "section:older", title: "Older", sessions: older)) }
        return result
    }

    func automationGroups() -> AutomationSessionGroups {
        let sorted = sessions
            .filter { !$0.isArchived && $0.isAutomationSession }
            .sorted { $0.updatedAt > $1.updatedAt }
        var scheduled: [SessionSummaryDTO] = []
        var heartbeats: [SessionSummaryDTO] = []
        var goals: [SessionSummaryDTO] = []
        var webhooks: [SessionSummaryDTO] = []
        for session in sorted {
            if session.isHeartbeatSession {
                heartbeats.append(session)
            } else if session.isGoalSession {
                goals.append(session)
            } else if session.isWebhookSession {
                webhooks.append(session)
            } else if session.isScheduledSession {
                scheduled.append(session)
            }
        }
        return AutomationSessionGroups(scheduled: scheduled, heartbeats: heartbeats, goals: goals, webhooks: webhooks)
    }

    // MARK: - Session Lifecycle

    func reset() {
        voiceStatusTask?.cancel()
        voiceStatusTask = nil
        sessionsRefreshTask?.cancel()
        sessionsRefreshTask = nil
        sessions = []
        hasLoadedSessions = false
        activeSessionID = nil
        draftSpaceID = nil
        messages = []
        toolActionsByMessage = [:]
        clearStreamingBuffers()
        stagedAttachments = []
        isCompactThreadPresented = false
        sessionsError = nil
        threadError = nil
        stopVoiceImmediately()
    }

    func loadSessions(silent: Bool = false) async {
        isLoadingSessions = true
        defer { isLoadingSessions = false }
        do {
            let fetched = try await apiClient.fetchSessions(includeArchived: false)
            sessions = fetched
            hasLoadedSessions = true
            syncSessionsToCache()
            sessionsError = nil
        } catch {
            if !silent {
                sessionsError = error.localizedDescription
            }
        }
    }

    func startNewDraft(spaceID: UUID? = nil) {
        activeSessionID = nil
        draftSpaceID = spaceID
        messages = []
        toolActionsByMessage = [:]
        clearStreamingBuffers()
        stagedAttachments = []
        threadError = nil
        isCompactThreadPresented = true
    }

    func openSession(id: UUID) async {
        activeSessionID = id
        draftSpaceID = sessions.first(where: { $0.id == id })?.spaceId
        clearStreamingBuffers()
        threadError = nil
        isCompactThreadPresented = true
        hydrateMessagesFromCache(sessionID: id)
        isLoadingMessages = true
        defer { isLoadingMessages = false }

        do {
            let detail = try await apiClient.fetchSession(id: id)
            messages = detail.messages
            draftSpaceID = detail.spaceId
            syncMessagesToCache(sessionID: id, items: detail.messages)
            do {
                let actions = try await apiClient.fetchSessionToolActions(id: id)
                var map: [UUID: [ToolActionDTO]] = [:]
                for entry in actions {
                    map[entry.messageID] = entry.actions
                }
                toolActionsByMessage = map
            } catch {
                chatStoreLogger.warning(
                    "Failed to fetch tool actions for session \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
            do {
                let live = try await apiClient.fetchLiveTurn(id: id)
                if live.active {
                    isStreaming = true
                    streamingText = live.text
                    streamingReasoning = live.reasoning
                    liveToolActions = live.toolActions
                    liveWarnings = live.warnings
                }
            } catch {
                chatStoreLogger.warning(
                    "Failed to fetch live turn for session \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        } catch {
            threadError = error.localizedDescription
        }
    }

    func assignSpace(spaceID: UUID?, clear: Bool) async {
        draftSpaceID = clear ? nil : spaceID
        guard let sessionID = activeSessionID else { return }
        do {
            try await apiClient.patchSession(id: sessionID, spaceId: spaceID, clearSpace: clear)
            await loadSessions(silent: true)
        } catch {
            threadError = error.localizedDescription
        }
    }

    // MARK: - Attachments

    func stageAttachment(_ attachment: StagedAttachment) -> String? {
        let existingBytes = stagedAttachments.reduce(0) { $0 + $1.data.count }
        if let reason = ClientMediaLimits.validate(
            existingBytes: existingBytes,
            existingCount: stagedAttachments.count,
            newByteCount: attachment.data.count,
            isPDF: attachment.isPDF,
            isImage: attachment.isImage
        ) {
            threadError = reason
            return reason
        }
        stagedAttachments.append(attachment)
        threadError = nil
        return nil
    }

    func removeAttachment(id: UUID) {
        stagedAttachments.removeAll(where: { $0.id == id })
    }

    // MARK: - Messaging & Streaming

    func sendMessage(text: String, speakResponse: Bool = false) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !stagedAttachments.isEmpty else { return }
        threadError = nil

        var uploadedRefs: [MediaReferenceDTO] = []
        var mediaIDs: [UUID] = []
        if !stagedAttachments.isEmpty {
            isUploadingMedia = true
            defer { isUploadingMedia = false }
            do {
                for attachment in stagedAttachments {
                    let res = try await apiClient.uploadMedia(fileName: attachment.fileName, data: attachment.data)
                    mediaIDs.append(res.mediaID)
                    uploadedRefs.append(MediaReferenceDTO(
                        id: res.mediaID,
                        kind: res.kind,
                        fileName: res.fileName,
                        mimeType: res.mimeType,
                        byteCount: res.byteCount,
                        source: "chat_attachment"
                    ))
                }
                stagedAttachments = []
            } catch {
                threadError = error.localizedDescription
                return
            }
        }

        let sessionID = activeSessionID ?? UUID()
        if activeSessionID == nil {
            activeSessionID = sessionID
        }

        let userMsg = MessageDTO(
            id: UUID(),
            role: "user",
            content: trimmed,
            media: uploadedRefs.isEmpty ? nil : uploadedRefs,
            toolCallID: nil,
            isError: nil,
            errorKind: nil,
            reasoning: nil,
            exitCode: nil,
            createdAt: Date()
        )
        messages.append(userMsg)

        let wasStreaming = isStreaming
        if !wasStreaming {
            clearStreamingBuffers()
            isStreaming = true
        }
        let wantsMacTTS = speakResponse && voicePreferences.ttsPreference == .macKokoro
        if speakResponse {
            isVoiceTurnActive = true
            receivedMacTTSChunkForTurn = false
            voicePhase = .thinking
            voiceReplyCaption = ""
        }

        let outbound = WSChatOutboundDTO(
            text: trimmed,
            sessionID: sessionID,
            source: "ios",
            steer: wasStreaming ? true : nil,
            speakResponse: wantsMacTTS ? true : nil,
            mediaIDs: mediaIDs.isEmpty ? nil : mediaIDs,
            spaceId: draftSpaceID
        )
        do {
            try await wsClient.sendChat(outbound)
        } catch {
            if !wasStreaming { isStreaming = false }
            if speakResponse {
                voicePhase = .error(error.localizedDescription)
                isVoiceTurnActive = false
            }
            threadError = error.localizedDescription
        }
    }

    func cancelTurn() async {
        do {
            try await wsClient.sendCancel(sessionID: activeSessionID)
        } catch {
            threadError = error.localizedDescription
        }
        clearStreamingBuffers()
    }

    func clearStreamingBuffers() {
        isStreaming = false
        streamingText = ""
        streamingReasoning = ""
        liveToolActions = []
        liveWarnings = []
    }
}

// MARK: - Archive & Delete Mutations

extension ChatStore {
    func archiveSession(id: UUID) async {
        let removedIndex = sessions.firstIndex(where: { $0.id == id })
        let removed = removedIndex.map { sessions[$0] }
        sessions.removeAll(where: { $0.id == id })
        let wasActive = activeSessionID == id
        if wasActive {
            startNewDraft()
            isCompactThreadPresented = false
        }
        do {
            try await apiClient.archiveSession(id: id)
        } catch {
            if let removed {
                let insertAt = min(removedIndex ?? 0, sessions.count)
                sessions.insert(removed, at: insertAt)
            }
            sessionsError = error.localizedDescription
            chatStoreLogger.error("Failed to archive session \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func archiveSessions(ids: [UUID]) async {
        guard !ids.isEmpty, !isArchivingHeartbeats else { return }
        isArchivingHeartbeats = true
        defer { isArchivingHeartbeats = false }
        let idSet = Set(ids)
        let snapshotByID = Dictionary(uniqueKeysWithValues: sessions.filter { idSet.contains($0.id) }.map { ($0.id, $0) })
        sessions.removeAll(where: { idSet.contains($0.id) })
        if let activeID = activeSessionID, idSet.contains(activeID) {
            startNewDraft()
            isCompactThreadPresented = false
        }
        var failedIDs: [UUID] = []
        var firstError: Error?
        for id in ids {
            do {
                try await apiClient.archiveSession(id: id)
            } catch {
                failedIDs.append(id)
                if firstError == nil { firstError = error }
                chatStoreLogger.error("Failed to archive session \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if !failedIDs.isEmpty {
            let restored = failedIDs.compactMap { snapshotByID[$0] }
            sessions.append(contentsOf: restored)
            sessions.sort { $0.updatedAt > $1.updatedAt }
            if let firstError {
                sessionsError = firstError.localizedDescription
            }
        }
    }

    func deleteSession(id: UUID) async {
        let removedIndex = sessions.firstIndex(where: { $0.id == id })
        let removed = removedIndex.map { sessions[$0] }
        sessions.removeAll(where: { $0.id == id })
        if activeSessionID == id {
            startNewDraft()
            isCompactThreadPresented = false
        }
        do {
            try await apiClient.deleteSession(id: id)
            deleteCachedSession(id: id)
        } catch {
            if let removed {
                let insertAt = min(removedIndex ?? 0, sessions.count)
                sessions.insert(removed, at: insertAt)
            }
            sessionsError = error.localizedDescription
            chatStoreLogger.error("Failed to delete session \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
