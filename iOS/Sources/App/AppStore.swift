// Rune Weaver iOS — Central @Observable app state & SwiftData cache sync.

import Foundation
import Observation
import OSLog
import SwiftData
import SwiftUI

private let appStoreLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "AppStore")

private func fetchEndpoint<T: Sendable>(_ name: String, operation: () async throws -> T) async -> Result<T, Error> {
    do {
        return try await .success(operation())
    } catch {
        appStoreLogger.warning("Refresh endpoint \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        return .failure(error)
    }
}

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

    let apiClient: RuneWeaverAPIClient
    let wsClient: RuneWeaverWebSocketClient
    let modelContext: ModelContext?
    var chatStore: ChatStore
    var workStore: WorkStore
    private let credentialsStore: any CredentialsStoring
    private var toastTask: Task<Void, Never>?
    private var liveRefreshTask: Task<Void, Never>?
    private var lastRefreshAt: Date?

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
        self.chatStore = ChatStore(apiClient: apiClient, wsClient: wsClient, modelContext: modelContext)
        self.workStore = WorkStore(apiClient: apiClient, modelContext: modelContext)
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
        await PushNotificationManager.shared.syncTokenIfPaired(apiClient: apiClient)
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
            await PushNotificationManager.shared.syncTokenIfPaired(apiClient: apiClient)
            showToast("Connected to \(payload.serverURL.host ?? "Mac Studio")")
        } catch {
            self.isReachable = false
            self.lastError = error.localizedDescription
            throw error
        }
    }

    func unpair() async {
        await PushNotificationManager.shared.unregisterIfNeeded(apiClient: apiClient)
        await LiveActivityManager.shared.endActive(apiClient: apiClient)
        WidgetSnapshotStore.clear()
        liveRefreshTask?.cancel()
        liveRefreshTask = nil
        lastRefreshAt = nil
        await wsClient.stop()
        // Purge any media cached during the session lifetime before credentials go away.
        URLCache.shared.removeAllCachedResponses()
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
        chatStore.reset()
        workStore.reset()
        showToast("Disconnected")
    }

    func openNewChat(spaceID: UUID? = nil) {
        chatStore.startNewDraft(spaceID: spaceID)
        selectedTab = .chat
    }

    func openWork(
        segment: WorkHubSegment,
        selection: WorkDetailSelection? = nil,
        createSheet: WorkCreateSheetKind? = nil
    ) {
        workStore.preferences.selectedSegment = segment
        workStore.pendingSelection = selection
        if let createSheet {
            workStore.activeCreateSheet = createSheet
        }
        selectedTab = .work
    }

    func handleDeepLink(_ url: URL) async {
        if let parsed = RWDeepLink.parse(url) {
            await handleSlice4DeepLink(parsed)
            return
        }
        guard let legacyPair = PairingPayload.parse(url.absoluteString) else { return }
        do {
            try await pair(with: legacyPair)
            showSystemSheet = false
        } catch {
            showSystemSheet = true
        }
    }

    func refreshIfStale(minInterval: TimeInterval = 2) async {
        guard !ProcessInfo.processInfo.arguments.contains("-RuneWeaverScreenshots"), credentials != nil, !isRefreshing else { return }
        if let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < minInterval {
            return
        }
        await refreshAll()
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

        let client = apiClient
        async let approvalsReq = fetchEndpoint("approvals") { try await client.fetchApprovals() }
        async let historyReq = fetchEndpoint("approvalHistory") { try await client.fetchApprovalHistory() }
        async let briefingsReq = fetchEndpoint("briefings") { try await client.fetchBriefings() }
        async let runsReq = fetchEndpoint("runs") { try await client.fetchRuns(limit: 20) }
        async let jobsReq = fetchEndpoint("jobs") { try await client.fetchJobs() }
        async let waitsReq = fetchEndpoint("waits") { try await client.fetchWaits() }
        async let spacesReq = fetchEndpoint("spaces") { try await client.fetchSpaces() }
        async let stagedReq = fetchEndpoint("stagedFiles") { try await client.fetchStagedFiles() }
        async let sessionsTask: Void = chatStore.loadSessions(silent: true)
        async let workTask: Void = workStore.loadWorkLists(silent: true)

        let batch = await RefreshBatch(
            approvals: approvalsReq,
            history: historyReq,
            briefings: briefingsReq,
            runs: runsReq,
            jobs: jobsReq,
            waits: waitsReq,
            spaces: spacesReq,
            staged: stagedReq
        )
        _ = await (sessionsTask, workTask)
        applyRefreshResults(batch)
        lastRefreshAt = Date()

        workStore.syncCache(jobs: jobs, waits: waits)
        syncCache()
        syncWidgetAndLiveActivity()
    }

    func decideApproval(id: UUID, approved: Bool, duration: String = "thisTime", surface: String = "inbox") async {
        let removed = approvals.first(where: { $0.id == id })
        approvals.removeAll(where: { $0.id == id })
        do {
            try await apiClient.decideApproval(id: id, approved: approved, duration: duration, surface: surface)
            if let removed {
                showToast(approved ? "Approved \(removed.toolName)" : "Denied \(removed.toolName)")
            }
            do {
                approvalHistory = try await apiClient.fetchApprovalHistory()
            } catch {
                appStoreLogger.warning("Failed to refresh approval history after decision: \(error.localizedDescription, privacy: .public)")
            }
            syncCache()
            syncWidgetAndLiveActivity()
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
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private func startLiveStream(credentials: PairingPayload) async {
        await wsClient.start(payload: credentials) { [weak self] event in
            await self?.handleWebSocketEvent(event)
        }
    }
}

private struct RefreshBatch {
    let approvals: Result<[PermissionRequestDTO], Error>
    let history: Result<[ApprovalHistoryEntryDTO], Error>
    let briefings: Result<[BriefingItemDTO], Error>
    let runs: Result<[RunLogDTO], Error>
    let jobs: Result<[SchedulerJobDTO], Error>
    let waits: Result<[WaitConditionDTO], Error>
    let spaces: Result<[SpaceSummaryDTO], Error>
    let staged: Result<[StagedFileDTO], Error>
}

extension AppStore {
    private func applyRefreshResults(_ batch: RefreshBatch) {
        var failures: [Error] = []
        func apply<T>(_ result: Result<T, Error>, assign: (T) -> Void) {
            switch result {
            case let .success(value):
                assign(value)
            case let .failure(error):
                failures.append(error)
            }
        }

        apply(batch.approvals) { approvals = $0 }
        apply(batch.history) { approvalHistory = $0 }
        apply(batch.briefings) { briefings = $0 }
        apply(batch.runs) { runs = $0 }
        apply(batch.jobs) { jobs = $0 }
        apply(batch.waits) { waits = $0 }
        apply(batch.spaces) { spaces = $0 }
        apply(batch.staged) { stagedFiles = $0 }

        if let unauthorized = failures.first(where: { error in
            if case RWAPIError.unauthorized = error { return true }
            return false
        }) {
            lastError = unauthorized.localizedDescription
        } else if failures.count == 8, let firstFailure = failures.first {
            lastError = firstFailure.localizedDescription
        }
    }

    func openSessionInChat(id: UUID) {
        selectedTab = .chat
        Task { await chatStore.openSession(id: id) }
    }

    @MainActor
    private func handleWebSocketEvent(_ event: WSIncomingEvent) {
        switch event {
        case .connected:
            isReachable = true
            liveRefreshTask?.cancel()
            liveRefreshTask = Task { [weak self] in
                await self?.refreshIfStale(minInterval: 1)
            }
        case .disconnected:
            break
        case .approvalsChanged, .runsChanged, .briefingsChanged, .schedulerJobsChanged,
             .waitsChanged, .spacesChanged, .goalsChanged, .skillsChanged, .healthUpdated:
            liveRefreshTask?.cancel()
            liveRefreshTask = Task { [weak self] in
                await self?.refreshAll()
            }
        case let .chat(chatEvent):
            chatStore.handle(event: chatEvent)
        }
    }

    // MARK: - SwiftData Cache & Fixtures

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
        jobs = workStore.cachedJobs()
        waits = workStore.cachedWaits()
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
        loadExpandedScreenshotFixtures()
    }
}
