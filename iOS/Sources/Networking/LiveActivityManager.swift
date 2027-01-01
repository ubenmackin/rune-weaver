// Rune Weaver iOS — ActivityKit Live Activity lifecycle & APNs push-token sync.

import ActivityKit
import Foundation

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var activeActivityID: String?
    private var tokenTask: Task<Void, Never>?
    private var activeRunID: String?

    private init() {}

    func sync(
        activeRuns: [RunLogDTO],
        approvals: [PermissionRequestDTO],
        isStreamingChat: Bool,
        apiClient: RuneWeaverAPIClient
    ) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let targetRun = activeRuns.first
        let shouldShow = targetRun != nil || isStreamingChat

        guard shouldShow else {
            await endActive(apiClient: apiClient)
            return
        }

        let runID = targetRun?.id.uuidString ?? "live-chat-turn"
        let title = targetRun?.message.prefix(60).description ?? "Chatting with Weaver"
        let needsApproval = !approvals.isEmpty || targetRun?.status.lowercased() == "awaiting_approval"
        let state = WeaverRunActivityAttributes.ContentState(
            status: needsApproval ? "awaiting_approval" : "running",
            phaseLabel: needsApproval ? "Approval needed" : (isStreamingChat ? "Responding…" : "Working…"),
            toolName: approvals.first?.toolName,
            needsApproval: needsApproval,
            wispMood: needsApproval ? "attention" : "working",
            updatedAt: Date().timeIntervalSince1970
        )

        if let currentID = activeActivityID, activeRunID == runID {
            await Self.updateActivity(id: currentID, state: state)
            return
        }

        await endActive(apiClient: apiClient)

        let attributes = WeaverRunActivityAttributes(
            runID: runID,
            sessionID: targetRun?.sessionID?.uuidString,
            kind: targetRun?.kind ?? "chat",
            title: title,
            startedAt: Date()
        )
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)),
                pushType: .token
            )
            activeActivityID = activity.id
            activeRunID = runID
            observePushTokens(activityID: activity.id, runID: targetRun?.id, sessionID: targetRun?.sessionID, apiClient: apiClient)
        } catch {
            // Silently ignore Live Activity request failures (e.g. simulator or disabled by user).
        }
    }

    func endActive(apiClient: RuneWeaverAPIClient) async {
        tokenTask?.cancel()
        tokenTask = nil
        guard let currentID = activeActivityID else { return }
        activeActivityID = nil
        activeRunID = nil
        await Self.endActivity(id: currentID)
        try? await apiClient.unregisterLiveActivityToken(activityID: currentID)
    }

    private func observePushTokens(
        activityID: String,
        runID: UUID?,
        sessionID: UUID?,
        apiClient: RuneWeaverAPIClient
    ) {
        tokenTask?.cancel()
        tokenTask = Task.detached {
            guard let activity = Activity<WeaverRunActivityAttributes>.activities.first(where: { $0.id == activityID }) else {
                return
            }
            for await tokenData in activity.pushTokenUpdates {
                if Task.isCancelled { break }
                let hex = tokenData.map { String(format: "%02x", $0) }.joined()
                try? await apiClient.registerLiveActivityToken(
                    activityID: activityID,
                    pushToken: hex,
                    runID: runID,
                    sessionID: sessionID,
                    environment: PushNotificationManager.currentEnvironment
                )
            }
        }
    }

    private nonisolated static func updateActivity(id: String, state: WeaverRunActivityAttributes.ContentState) async {
        guard let activity = Activity<WeaverRunActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)))
    }

    private nonisolated static func endActivity(id: String) async {
        guard let activity = Activity<WeaverRunActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let finalState = WeaverRunActivityAttributes.ContentState(
            status: "ok",
            phaseLabel: "Completed",
            toolName: nil,
            needsApproval: false,
            wispMood: "idle",
            updatedAt: Date().timeIntervalSince1970
        )
        await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .default)
    }
}
