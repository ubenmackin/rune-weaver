// Rune Weaver iOS — Central @Observable app state & SwiftData cache sync.

import Foundation
import Observation
import SwiftData
import SwiftUI

@Observable
@MainActor
final class AppStore {
    var selectedTab: AppTab = .home
    var showSystemSheet = false
    var showVoicePlaceholder = false

    var credentials: PairingPayload?
    var health: HealthDTO?
    var isReachable = false
    var isRefreshing = false
    var lastError: String?
    var toastMessage: String?

    var approvals: [PermissionRequestDTO] = []
    var approvalHistory: [ApprovalHistoryEntryDTO] = []
    var briefings: [BriefingItemDTO] = []
    var runs: [RunLogDTO] = []
    var jobs: [SchedulerJobDTO] = []
    var waits: [WaitConditionDTO] = []
    var spaces: [SpaceSummaryDTO] = []
    var stagedFiles: [StagedFileDTO] = []
    var personaColor: String = "violet"

    private let credentialsStore: any CredentialsStoring
    private let apiClient: RuneWeaverAPIClient
    private let wsClient: RuneWeaverWebSocketClient
    private let modelContext: ModelContext?
    private var toastTask: Task<Void, Never>?

    var isPaired: Bool { credentials != nil }

    var activeRuns: [RunLogDTO] {
        runs.filter(\.isActive)
    }

    var wispMood: WispMood {
        if !approvals.isEmpty { return .attention }
        if !activeRuns.isEmpty { return .working }
        if health?.heartbeat?.inQuietHours == true { return .sleeping }
        return .idle
    }

    var statusLineText: String {
        if !isPaired { return "Not paired · Tap Weaver to connect" }
        if !isReachable { return "Offline · Cached view" }
        var parts: [String] = [health?.isOperational == true ? "Operational" : "Degraded"]
        let liveCount = activeRuns.count
        if liveCount > 0 { parts.append("\(liveCount) running") }
        if !approvals.isEmpty { parts.append("\(approvals.count) pending") }
        return parts.joined(separator: " · ")
    }

    init(
        credentialsStore: any CredentialsStoring = KeychainTokenStore(),
        apiClient: RuneWeaverAPIClient = RuneWeaverAPIClient(),
        wsClient: RuneWeaverWebSocketClient = RuneWeaverWebSocketClient(),
        modelContext: ModelContext? = nil
    ) {
        self.credentialsStore = credentialsStore
        self.apiClient = apiClient
        self.wsClient = wsClient
        self.modelContext = modelContext
        self.credentials = credentialsStore.load()

        if ProcessInfo.processInfo.arguments.contains("-RuneWeaverScreenshots") {
            loadScreenshotFixtures()
        } else {
            hydrateFromCache()
        }
    }

    func start() async {
        guard !ProcessInfo.processInfo.arguments.contains("-RuneWeaverScreenshots") else { return }
        guard let credentials else {
            showSystemSheet = true
            return
        }
        await apiClient.updateCredentials(credentials)
        await refreshAll()
        await startLiveStream(credentials: credentials)
    }

    func pair(with payload: PairingPayload) async throws {
        try credentialsStore.save(payload)
        self.credentials = payload
        await apiClient.updateCredentials(payload)
        do {
            let liveHealth = try await apiClient.fetchHealth()
            self.health = liveHealth
            self.isReachable = true
            self.lastError = nil
            await refreshAll()
            await startLiveStream(credentials: payload)
            showToast("Connected to \(payload.serverURL.host ?? "Mac Studio")")
        } catch {
            self.isReachable = false
            self.lastError = error.localizedDescription
            throw error
        }
    }

    func unpair() async {
        await wsClient.stop()
        credentialsStore.clear()
        credentials = nil
        health = nil
        isReachable = false
        approvals = []
        briefings = []
        runs = []
        jobs = []
        waits = []
        spaces = []
        stagedFiles = []
        showToast("Disconnected")
    }

    func handleDeepLink(_ url: URL) async {
        guard let parsed = PairingPayload.parse(url.absoluteString) else { return }
        do {
            try await pair(with: parsed)
            showSystemSheet = false
        } catch {
            showSystemSheet = true
        }
    }

    func refreshAll() async {
        guard credentials != nil, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let fetchedHealth = try await apiClient.fetchHealth()
            health = fetchedHealth
            isReachable = true
            lastError = nil
        } catch {
            isReachable = false
            lastError = error.localizedDescription
            return
        }

        async let approvalsReq = try? apiClient.fetchApprovals()
        async let historyReq = try? apiClient.fetchApprovalHistory()
        async let briefingsReq = try? apiClient.fetchBriefings()
        async let runsReq = try? apiClient.fetchRuns(limit: 20)
        async let jobsReq = try? apiClient.fetchJobs()
        async let waitsReq = try? apiClient.fetchWaits()
        async let spacesReq = try? apiClient.fetchSpaces()
        async let stagedReq = try? apiClient.fetchStagedFiles()

        if let val = await approvalsReq { approvals = val }
        if let val = await historyReq { approvalHistory = val }
        if let val = await briefingsReq { briefings = val }
        if let val = await runsReq { runs = val }
        if let val = await jobsReq { jobs = val }
        if let val = await waitsReq { waits = val }
        if let val = await spacesReq { spaces = val }
        if let val = await stagedReq { stagedFiles = val }

        syncCache()
    }

    func decideApproval(id: UUID, approved: Bool, duration: String = "thisTime", surface: String = "inbox") async {
        let removed = approvals.first(where: { $0.id == id })
        approvals.removeAll(where: { $0.id == id })
        do {
            try await apiClient.decideApproval(id: id, approved: approved, duration: duration, surface: surface)
            if let removed {
                showToast(approved ? "Approved \(removed.toolName)" : "Denied \(removed.toolName)")
            }
            if let history = try? await apiClient.fetchApprovalHistory() {
                approvalHistory = history
            }
            syncCache()
        } catch {
            if let removed {
                approvals.insert(removed, at: 0)
            }
            lastError = error.localizedDescription
            showToast("Decision failed")
        }
    }

    func respondToQuestion(id: UUID, answer: String) async {
        let removed = approvals.first(where: { $0.id == id })
        approvals.removeAll(where: { $0.id == id })
        do {
            try await apiClient.respondToQuestion(id: id, answer: answer)
            showToast("Response sent")
        } catch {
            if let removed { approvals.insert(removed, at: 0) }
            lastError = error.localizedDescription
        }
    }

    func dismissBriefing(id: UUID) async {
        let removed = briefings.first(where: { $0.id == id })
        briefings.removeAll(where: { $0.id == id })
        do {
            try await apiClient.dismissBriefing(id: id)
            syncCache()
        } catch {
            if let removed { briefings.insert(removed, at: 0) }
            lastError = error.localizedDescription
        }
    }

    func showToast(_ text: String) {
        toastTask?.cancel()
        toastMessage = text
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private func startLiveStream(credentials: PairingPayload) async {
        await wsClient.start(payload: credentials) { [weak self] event in
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch event {
                case .connected:
                    self.isReachable = true
                case .disconnected:
                    break
                case .approvalsChanged, .runsChanged, .briefingsChanged, .schedulerJobsChanged,
                     .waitsChanged, .spacesChanged, .healthUpdated:
                    Task { await self.refreshAll() }
                }
            }
        }
    }

    // MARK: - SwiftData Cache

    private func hydrateFromCache() {
        guard let modelContext else { return }
        if let cachedBriefings = try? modelContext.fetch(FetchDescriptor<CachedBriefing>()) {
            briefings = cachedBriefings.map {
                BriefingItemDTO(
                    id: $0.id,
                    kind: nil,
                    severity: $0.severity,
                    sourceName: $0.sourceName,
                    title: $0.title,
                    summary: $0.summary,
                    body: nil,
                    createdAt: $0.createdAtText,
                    dismissedAt: nil
                )
            }
        }
        if let cachedSpaces = try? modelContext.fetch(FetchDescriptor<CachedSpace>()) {
            spaces = cachedSpaces.map {
                SpaceSummaryDTO(
                    id: $0.id,
                    name: $0.name,
                    summary: $0.summary,
                    status: $0.status,
                    colorToken: $0.colorToken,
                    sessionCount: $0.sessionCount,
                    goalCount: 0,
                    jobCount: 0
                )
            }
        }
    }

    func syncCache() {
        guard let modelContext else { return }
        try? modelContext.delete(model: CachedApproval.self)
        for item in approvals {
            modelContext.insert(CachedApproval(
                id: item.id,
                toolName: item.toolName,
                summaryTitle: item.summaryTitle,
                detail: item.description,
                displayTarget: item.displayTarget,
                severity: item.assessment?.severity ?? "medium"
            ))
        }
        try? modelContext.delete(model: CachedBriefing.self)
        for item in briefings {
            modelContext.insert(CachedBriefing(
                id: item.id,
                title: item.title,
                summary: item.summary,
                sourceName: item.sourceName ?? "Digest",
                severity: item.severity ?? "info",
                createdAtText: item.createdAt ?? ""
            ))
        }
        try? modelContext.delete(model: CachedSpace.self)
        for item in spaces {
            modelContext.insert(CachedSpace(
                id: item.id,
                name: item.name,
                summary: item.summary,
                status: item.status,
                colorToken: item.colorToken,
                sessionCount: item.sessionCount
            ))
        }
        try? modelContext.save()
    }

    private func loadScreenshotFixtures() {
        isReachable = true
        health = HealthDTO(
            status: "green",
            engine: "Rune Weaver",
            version: "0.1.0",
            model: "Qwen3.5-35B",
            provider: "llamacpp",
            degradedReasons: nil,
            heartbeat: HeartbeatSnapshotDTO(enabled: true, intervalMinutes: 30, inQuietHours: false, quietHoursEnd: "07:00", lastBeatAt: nil),
            resilience: ResilienceSnapshotDTO(
                mode: "crash_guarded",
                uptimeSeconds: 568_800,
                serverRestarts: 0,
                needsLoginItemApproval: false,
                lastRecoveryAt: nil
            )
        )
        approvals = [
            PermissionRequestDTO(
                id: UUID(),
                toolName: "email.send",
                description: "Send reply to bob@build.test regarding the patio gate breakdown.",
                input: nil,
                suggestedDurations: ["thisTime", "forever"],
                sessionID: nil,
                intent: "Send reply to Bob",
                assessment: ImpactAssessmentDTO(severity: "high", reason: "External email", category: "communication"),
                egressHost: nil,
                displayTarget: "bob@build.test",
                sandboxSummary: nil
            )
        ]
        briefings = [
            BriefingItemDTO(
                id: UUID(),
                kind: "digest",
                severity: "info",
                sourceName: "Morning Digest",
                title: "3 emails need review · No calendar conflicts",
                summary: "Flight confirmed for June 9. Parents join June 14.",
                body: nil,
                createdAt: "7:00 AM",
                dismissedAt: nil
            )
        ]
        spaces = [
            SpaceSummaryDTO(
                id: UUID(),
                name: "Disney Trip",
                summary: "June family trip",
                status: "active",
                colorToken: "emerald",
                sessionCount: 3,
                goalCount: 0,
                jobCount: 2
            )
        ]
    }
}
