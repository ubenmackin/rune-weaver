// Rune Weaver iOS — Deep links, Widget snapshot sync, and Live Activity / APNs helpers.

import Foundation

enum RWDeepLink: Equatable, Sendable {
    case pair(URL)
    case tab(AppTab)
    case voice
    case approval(UUID)
    case session(UUID)

    static func parse(_ url: URL) -> RWDeepLink? {
        guard url.scheme?.lowercased() == "runeweaver" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let pathParts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "pair":
            return .pair(url)
        case "voice":
            return .voice
        case "tab":
            guard let raw = pathParts.first?.lowercased() else { return nil }
            switch raw {
            case "home": return .tab(.home)
            case "chat": return .tab(.chat)
            case "inbox": return .tab(.inbox)
            case "work": return .tab(.work)
            default: return nil
            }
        case "approval":
            guard let raw = pathParts.first, let id = UUID(uuidString: raw) else { return nil }
            return .approval(id)
        case "session":
            guard let raw = pathParts.first, let id = UUID(uuidString: raw) else { return nil }
            return .session(id)
        default:
            return nil
        }
    }
}

extension AppStore {
    func handleSlice4DeepLink(_ link: RWDeepLink) async {
        switch link {
        case let .pair(url):
            guard let parsed = PairingPayload.parse(url.absoluteString) else { return }
            do {
                try await pair(with: parsed)
                showSystemSheet = false
            } catch {
                showSystemSheet = true
            }
        case let .tab(tab):
            selectedTab = tab
        case .voice:
            showVoicePlaceholder = true
        case .approval:
            selectedTab = .inbox
            await refreshAll()
        case let .session(id):
            openSessionInChat(id: id)
        }
    }

    func syncWidgetAndLiveActivity() {
        let upcoming = jobs
            .filter { $0.enabled && !($0.isOneOff && $0.hasFiredOneOff) }
            .prefix(4)
            .map { job in
                let subtitle = job.runAt.map { WorkFormatting.shortDateTime($0) }
                    ?? (job.hasCronTrigger ? job.schedule : (job.watcherSource ?? "Scheduled"))
                return WidgetUpcomingItem(id: job.id.uuidString, title: job.name, subtitle: subtitle, isMonitor: job.isMonitor)
            }
        let activeWaits = waits.filter(\.isWaiting).prefix(3).map {
            WidgetWaitItem(id: $0.id, title: $0.title, channel: $0.channel.capitalized)
        }
        let snapshot = WidgetSnapshot(
            statusText: isPaired ? (isReachable ? (health?.isOperational == true ? "Operational" : "Degraded") : "Offline") : "Not paired",
            isReachable: isReachable,
            wispMood: wispMood.rawValue,
            personaColor: personaColor,
            pendingApprovalCount: approvals.count,
            topApprovalTitle: approvals.first?.summaryTitle,
            activeRunCount: activeRuns.count,
            latestBriefingTitle: briefings.first?.title,
            latestBriefingSummary: briefings.first?.summary,
            upcomingJobs: Array(upcoming),
            activeWaits: Array(activeWaits),
            updatedAt: Date()
        )
        WidgetSnapshotStore.save(snapshot)

        let runsCopy = activeRuns
        let approvalsCopy = approvals
        let streaming = chatStore.isStreaming
        let client = apiClient
        Task {
            await LiveActivityManager.shared.sync(
                activeRuns: runsCopy,
                approvals: approvalsCopy,
                isStreamingChat: streaming,
                apiClient: client
            )
        }
    }

    func loadExpandedScreenshotFixtures() {
        let disneyID = UUID()
        spaces = Self.fixtureSpaces(disneyID: disneyID)
        jobs = Self.fixtureJobs(disneyID: disneyID)
        waits = [
            WaitConditionDTO(
                id: "wait-fixture-1",
                title: "Patio gate quote reply",
                channel: "email",
                expectedSender: "bob@build.test",
                resumePrompt: "Summarize Bob's quote breakdown.",
                status: "waiting",
                expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(86400 * 3))
            )
        ]
        workStore.goals = [
            GoalDTO(
                id: UUID(),
                title: "Finalize Disney dining",
                statement: "Book character breakfast and review park hours.",
                status: "active",
                progress: GoalProgressDTO(done: 2, total: 4),
                stepIntervalMinutes: 1440,
                spaceId: disneyID
            )
        ]
        workStore.skills = [
            SkillSummaryDTO(
                slug: "flight-price-check",
                name: "Flight Price Check",
                description: "Compare round-trip fares across nonstop routes.",
                enabled: true,
                source: "owner",
                updatedAt: "2027-01-01T10:00:00Z"
            )
        ]
        let fixtureSessions = Self.fixtureSessions(disneyID: disneyID)
        chatStore.sessions = fixtureSessions
        chatStore.hasLoadedSessions = true
        runs = Self.fixtureRuns(chatSessionID: fixtureSessions.first?.id)
    }

    private static func fixtureRuns(chatSessionID: UUID?) -> [RunLogDTO] {
        let iso = ISO8601DateFormatter()
        return [
            RunLogDTO(
                id: UUID(),
                jobID: nil,
                sessionID: chatSessionID,
                goalId: nil,
                kind: "chat",
                status: "ok",
                message: "Plan Disney Lightning Lane schedule",
                timestamp: iso.string(from: Date().addingTimeInterval(-3600 * 5)),
                response: "Check-ins scheduled 7 days before June 9 and June 14.",
                totalTokens: 987_000,
                durationMs: 208_000
            ),
            RunLogDTO(
                id: UUID(),
                jobID: nil,
                sessionID: nil,
                goalId: nil,
                kind: "scheduler",
                status: "ok",
                message: "Morning Inbox Summary",
                timestamp: iso.string(from: Date().addingTimeInterval(-3600 * 15)),
                response: "10 new messages triaged; summary sent.",
                totalTokens: 135_000,
                durationMs: 557_800
            )
        ]
    }

    private static func fixtureSpaces(disneyID: UUID) -> [SpaceSummaryDTO] {
        [
            SpaceSummaryDTO(
                id: disneyID,
                name: "Disney Trip",
                summary: "June family trip · Lightning lanes & dining",
                brief: "Book lightning lanes 7 days before June 9 and June 14.",
                status: "active",
                colorToken: "emerald",
                sessionCount: 2,
                goalCount: 1,
                jobCount: 2
            ),
            SpaceSummaryDTO(
                id: UUID(),
                name: "Harness Testing",
                summary: "Daily verification & simulator checks",
                brief: "Keep all invariants green.",
                status: "active",
                colorToken: "purple",
                sessionCount: 3,
                goalCount: 0,
                jobCount: 1
            )
        ]
    }

    private static func fixtureJobs(disneyID: UUID) -> [SchedulerJobDTO] {
        [
            SchedulerJobDTO(
                id: UUID(),
                name: "Lightning Lane Check-in",
                schedule: "",
                prompt: "Remind Ben to book Lightning Lanes for June 9.",
                enabled: true,
                runAt: Date().addingTimeInterval(86400 * 7),
                isMonitor: false,
                createdBy: "agent",
                spaceID: disneyID
            ),
            SchedulerJobDTO(
                id: UUID(),
                name: "Morning Inbox Summary",
                schedule: "0 7 * * *",
                prompt: "Summarize unread inbox emails.",
                enabled: true,
                isMonitor: false,
                createdBy: "owner"
            )
        ]
    }

    private static func fixtureSessions(disneyID: UUID) -> [SessionSummaryDTO] {
        [
            SessionSummaryDTO(
                id: UUID(),
                title: "June Disney Lightning Lane Plan",
                messageCount: 8,
                summary: "Check-ins scheduled 7 days before June 9 and June 14.",
                createdAt: Date().addingTimeInterval(-3600),
                updatedAt: Date().addingTimeInterval(-120),
                source: "ios",
                goalId: nil,
                spaceId: disneyID,
                parentSessionID: nil,
                isArchived: false
            ),
            SessionSummaryDTO(
                id: UUID(),
                title: "Morning email triage",
                messageCount: 4,
                summary: nil,
                createdAt: Date().addingTimeInterval(-7200),
                updatedAt: Date().addingTimeInterval(-1800),
                source: "ios",
                goalId: nil,
                spaceId: nil,
                parentSessionID: nil,
                isArchived: false
            )
        ]
    }
}
