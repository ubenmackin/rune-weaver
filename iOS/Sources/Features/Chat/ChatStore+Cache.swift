// Rune Weaver iOS — SwiftData offline cache sync and hydration for Chat sessions/messages.

import Foundation
import SwiftData

extension ChatStore {
    func hydrateSessionsFromCache() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<CachedSession>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        guard let rows = try? modelContext.fetch(descriptor) else { return }
        sessions = rows.map {
            SessionSummaryDTO(
                id: $0.id,
                title: $0.title,
                messageCount: $0.messageCount,
                summary: nil,
                createdAt: $0.updatedAt,
                updatedAt: $0.updatedAt,
                source: $0.source,
                goalId: nil,
                spaceId: $0.spaceID,
                parentSessionID: nil,
                isArchived: false
            )
        }
        if !sessions.isEmpty {
            hasLoadedSessions = true
        }
    }

    func syncSessionsToCache() {
        guard let modelContext else { return }
        try? modelContext.delete(model: CachedSession.self)
        for item in sessions.prefix(50) {
            modelContext.insert(CachedSession(
                id: item.id,
                title: item.title,
                spaceID: item.spaceId,
                source: item.source,
                messageCount: item.messageCount,
                updatedAt: item.updatedAt
            ))
        }
        try? modelContext.save()
    }

    func hydrateMessagesFromCache(sessionID: UUID) {
        guard let modelContext else { return }
        let predicate = #Predicate<CachedMessage> { $0.sessionID == sessionID }
        let descriptor = FetchDescriptor<CachedMessage>(predicate: predicate, sortBy: [SortDescriptor(\.createdAt)])
        guard let rows = try? modelContext.fetch(descriptor), !rows.isEmpty else {
            messages = []
            return
        }
        messages = rows.map {
            MessageDTO(
                id: $0.id,
                role: $0.role,
                content: $0.content,
                media: nil,
                toolCallID: nil,
                isError: nil,
                errorKind: nil,
                reasoning: $0.reasoning,
                exitCode: nil,
                createdAt: $0.createdAt
            )
        }
    }

    func syncMessagesToCache(sessionID: UUID, items: [MessageDTO]) {
        guard let modelContext else { return }
        let predicate = #Predicate<CachedMessage> { $0.sessionID == sessionID }
        if let existing = try? modelContext.fetch(FetchDescriptor<CachedMessage>(predicate: predicate)) {
            for row in existing {
                modelContext.delete(row)
            }
        }
        for item in items.suffix(100) where item.role == "user" || item.role == "assistant" {
            modelContext.insert(CachedMessage(
                id: item.id,
                sessionID: sessionID,
                role: item.role,
                content: item.content,
                reasoning: item.reasoning,
                createdAt: item.createdAt
            ))
        }
        try? modelContext.save()
    }

    func deleteCachedSession(id: UUID) {
        guard let modelContext else { return }
        let sessionPred = #Predicate<CachedSession> { $0.id == id }
        if let rows = try? modelContext.fetch(FetchDescriptor<CachedSession>(predicate: sessionPred)) {
            for row in rows { modelContext.delete(row) }
        }
        let msgPred = #Predicate<CachedMessage> { $0.sessionID == id }
        if let msgs = try? modelContext.fetch(FetchDescriptor<CachedMessage>(predicate: msgPred)) {
            for msg in msgs { modelContext.delete(msg) }
        }
        try? modelContext.save()
    }
}
