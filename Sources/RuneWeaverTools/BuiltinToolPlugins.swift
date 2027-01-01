// Rune Weaver Tools — Built-in tool plugin registration surface.

import Foundation
import RuneWeaverCore

/// Shared built-in tool suites registered on every `ToolBus` by CLI, app, and serve.
public enum BuiltinToolPlugins {
    /// Tool names that ship disabled on every fresh registration. A stock install therefore never
    /// puts these tools in front of the model until the operator enables them.
    public static let shipsDisabledToolNames: Set<String> = Set(
        DesktopTools.allToolNames + FanOutTools.toolNames + [InlineMediaTools.generateToolName]
    )

    /// Builds the full built-in tool suite (Email, Messages, Calendar, Reminders, Files, Bash,
    /// Memory, Goals, Web, Browser, API, Media, Desktop, Fan-out) from component configurations.
    public static func makeAllTools(
        emailConfig: EmailConfig? = nil,
        filesConfig: FilesConfig? = nil,
        bashConfig: BashConfig = BashConfig(),
        containersConfig: ContainersConfig? = nil,
        browserConfig: BrowserConfig = BrowserConfig(),
        mediaConfig: MediaConfig? = nil,
        desktopConfig: DesktopConfig = DesktopConfig(),
        llmServerURLs: [String] = [],
        securityConfig: SecurityConfig = SecurityConfig(),
        memoryEngine: MemoryEngine? = nil,
        embedder: any EmbeddingsBackend? = nil,
        gateway: any BrowserPlaywrightGateway? = nil,
        searchTransport: any WebSearchTransport? = nil,
        fetchTransport: any WebFetchTransport? = nil,
        apiTransport: any ApiRequestTransport? = nil,
        mediaTransport: any MediaArrTransport? = nil,
        ensurer: any SearXNGEnsuring? = nil,
        mediaSecrets: SecretsManager? = nil,
        secrets: SecretsManager? = nil,
        desktopCaptureBridge: any DesktopCapturing? = nil,
        desktopControlBridge: any DesktopControlling? = nil,
        goalEngine: GoalEngine? = nil,
        goalStore: GoalStore? = nil,
        goalConversations: ConversationManager? = nil,
        goalsConfig: GoalsConfig = GoalsConfig(),
        goalUpdatedNotifier: (@Sendable (Goal, [GoalStep]) async -> Void)? = nil,
        messagesGateway: any MessagesGateway? = nil,
        calendarGateway: any CalendarGateway? = nil,
        remindersGateway: any RemindersGateway? = nil,
        chatDatabasePath: String = MessagesIndexer.defaultChatDatabasePath,
        recipientAliasStore: any MessageAliasStoring? = nil,
        scheduledSendBooking: any ScheduledSendBooking? = nil,
        schedulerManager: any SchedulerJobManaging? = nil,
        monitorReportInbox: MonitorReportInbox? = nil,
        briefingPublishGate: BriefingPublishGate? = nil,
        briefingStore: BriefingStore? = nil,
        briefingPublishedNotifier: (@Sendable (BriefingItem) async -> Void)? = nil,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil,
        spaceStore: SpaceStore? = nil,
        spaceMutatedNotifier: (@Sendable () async -> Void)? = nil,
        skillManager: any SkillManaging? = nil,
        skillMutatedNotifier: (@Sendable () async -> Void)? = nil,
        waitManager: any WaitConditionManaging? = nil,
        stagedFilesStore: StagedFilesStore? = nil,
        supersededReviewNotifier: (@Sendable (String) async -> Void)? = nil,
        fanOutEngine: FanOutEngine? = nil,
        policyStore: PolicyStore? = nil,
        egressSupervisor: OutboundEgressSupervisor? = nil,
        workspaceConfig: WorkspaceConfig = WorkspaceConfig(),
        workspaceStore: WorkspaceStore? = nil,
        mediaStore: MediaStore? = nil,
        imageGenerator: any ImageGenerating? = nil
    ) async throws -> [any Tool] {
        // Resolve the one store first so exactly one instance backs this
        // build; the inner web/browser build reuses it instead of loading a
        // second default.
        let resolvedStore = await PolicyStore.makeLoaded(
            injected: policyStore
        )
        let supervisor: OutboundEgressSupervisor = if let egressSupervisor {
            egressSupervisor
        } else {
            try await makeEgressSupervisor(
                resolvedStore: resolvedStore,
                secrets: secrets,
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                llmServerURLs: llmServerURLs,
                emailConfig: emailConfig
            )
        }
        let resolvedContainers = containersConfig ?? ContainersConfig()
        await StrictTurnRegistry.shared.applyContainersConfig(resolvedContainers)
        let sharedLedger = await StrictTurnRegistry.shared.ephemeralLedger
        let containerSeam = ContainerSeam(
            containersConfig: resolvedContainers,
            strictRegistry: StrictTurnRegistry.shared,
            ephemeralLedger: sharedLedger
        )
        var tools: [any Tool] = makeLeadingTools(
            resolvedContainers: resolvedContainers,
            sharedLedger: sharedLedger,
            emailConfig: emailConfig,
            filesConfig: filesConfig,
            securityConfig: securityConfig,
            messagesGateway: messagesGateway,
            chatDatabasePath: chatDatabasePath,
            calendarGateway: calendarGateway,
            remindersGateway: remindersGateway,
            stagedFilesStore: stagedFilesStore,
            recipientAliasStore: recipientAliasStore,
            scheduledSendBooking: scheduledSendBooking,
            supersededReviewNotifier: supersededReviewNotifier,
            mediaStore: mediaStore
        )
        appendRuntimeTools(
            to: &tools,
            bashConfig: bashConfig,
            filesConfig: filesConfig,
            workspaceConfig: workspaceConfig,
            workspaceStore: workspaceStore,
            supervisor: supervisor,
            containerSeam: containerSeam,
            memoryEngine: memoryEngine,
            embedder: embedder,
            goalEngine: goalEngine,
            goalStore: goalStore,
            goalConversations: goalConversations,
            goalsConfig: goalsConfig,
            goalUpdatedNotifier: goalUpdatedNotifier,
            schedulerManager: schedulerManager,
            monitorReportInbox: monitorReportInbox,
            briefingPublishGate: briefingPublishGate,
            briefingStore: briefingStore,
            briefingPublishedNotifier: briefingPublishedNotifier,
            sessionSpaceResolver: sessionSpaceResolver,
            spaceStore: spaceStore,
            spaceMutatedNotifier: spaceMutatedNotifier,
            skillManager: skillManager,
            skillMutatedNotifier: skillMutatedNotifier,
            waitManager: waitManager
        )
        tools += try await makeTools(
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            llmServerURLs: llmServerURLs,
            gateway: gateway,
            searchTransport: searchTransport,
            fetchTransport: fetchTransport,
            apiTransport: apiTransport,
            ensurer: ensurer,
            secrets: secrets,
            policyStore: resolvedStore,
            egressSupervisor: supervisor
        )
        appendMediaTools(
            to: &tools,
            mediaConfig: mediaConfig,
            mediaTransport: mediaTransport,
            mediaSecrets: mediaSecrets,
            mediaStore: mediaStore,
            imageGenerator: imageGenerator,
            filesConfig: filesConfig,
            desktopConfig: desktopConfig,
            desktopCaptureBridge: desktopCaptureBridge,
            desktopControlBridge: desktopControlBridge,
            supervisor: supervisor,
            fanOutEngine: fanOutEngine,
            goalConversations: goalConversations
        )
        return tools
    }

    /// Convenience overload building all tools from a unified `RuneWeaverConfig`.
    /// - Parameter policyStore: Shared security policy store; nil builds and loads the factory default.
    public static func makeAllTools(
        config: RuneWeaverConfig,
        memoryEngine: MemoryEngine? = nil,
        embedder: any EmbeddingsBackend? = nil,
        gateway: any BrowserPlaywrightGateway? = nil,
        searchTransport: any WebSearchTransport? = nil,
        fetchTransport: any WebFetchTransport? = nil,
        apiTransport: any ApiRequestTransport? = nil,
        mediaTransport: any MediaArrTransport? = nil,
        ensurer: any SearXNGEnsuring? = nil,
        mediaSecrets: SecretsManager? = nil,
        secrets: SecretsManager? = nil,
        goalEngine: GoalEngine? = nil,
        goalStore: GoalStore? = nil,
        goalConversations: ConversationManager? = nil,
        fanOutEngine: FanOutEngine? = nil,
        policyStore: PolicyStore? = nil,
        egressSupervisor: OutboundEgressSupervisor? = nil,
        recipientAliasStore: any MessageAliasStoring? = nil,
        scheduledSendBooking: any ScheduledSendBooking? = nil,
        schedulerManager: any SchedulerJobManaging? = nil,
        monitorReportInbox: MonitorReportInbox? = nil,
        briefingPublishGate: BriefingPublishGate? = nil,
        briefingStore: BriefingStore? = nil,
        briefingPublishedNotifier: (@Sendable (BriefingItem) async -> Void)? = nil,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil,
        spaceStore: SpaceStore? = nil,
        spaceMutatedNotifier: (@Sendable () async -> Void)? = nil,
        skillManager: any SkillManaging? = nil,
        skillMutatedNotifier: (@Sendable () async -> Void)? = nil,
        waitManager: any WaitConditionManaging? = nil,
        workspaceStore: WorkspaceStore? = nil,
        calendarGateway: any CalendarGateway? = nil,
        remindersGateway: any RemindersGateway? = nil,
        mediaStore: MediaStore? = nil,
        imageGenerator: any ImageGenerating? = nil
    ) async throws -> [any Tool] {
        let appLLMOrigins = LLMOrigins.serverURLs(from: config.llm)
        return try await makeAllTools(
            emailConfig: config.email,
            filesConfig: config.files,
            bashConfig: config.bash,
            containersConfig: config.containers,
            browserConfig: config.browser,
            mediaConfig: config.media,
            desktopConfig: config.desktop,
            llmServerURLs: appLLMOrigins,
            securityConfig: config.security,
            memoryEngine: memoryEngine,
            embedder: embedder,
            gateway: gateway,
            searchTransport: searchTransport,
            fetchTransport: fetchTransport,
            apiTransport: apiTransport,
            mediaTransport: mediaTransport,
            ensurer: ensurer,
            mediaSecrets: mediaSecrets,
            secrets: secrets,
            goalEngine: goalEngine,
            goalStore: goalStore,
            goalConversations: goalConversations,
            goalsConfig: config.goals,
            calendarGateway: calendarGateway,
            remindersGateway: remindersGateway,
            recipientAliasStore: recipientAliasStore,
            scheduledSendBooking: scheduledSendBooking,
            schedulerManager: schedulerManager,
            monitorReportInbox: monitorReportInbox,
            briefingPublishGate: briefingPublishGate,
            briefingStore: briefingStore,
            briefingPublishedNotifier: briefingPublishedNotifier,
            sessionSpaceResolver: sessionSpaceResolver,
            spaceStore: spaceStore,
            spaceMutatedNotifier: spaceMutatedNotifier,
            skillManager: skillManager,
            skillMutatedNotifier: skillMutatedNotifier,
            waitManager: waitManager,
            fanOutEngine: fanOutEngine,
            policyStore: policyStore,
            egressSupervisor: egressSupervisor,
            workspaceConfig: config.workspace,
            workspaceStore: workspaceStore,
            mediaStore: mediaStore,
            imageGenerator: imageGenerator
        )
    }

    /// Registers the full built-in tool suite on the provided ToolBus. The single registration
    /// surface for built-in tools; callers that need a custom subset build from
    /// `makeTools`/`makeAllTools` and register directly.
    public static func registerAll(
        on bus: ToolBus,
        emailConfig: EmailConfig? = nil,
        filesConfig: FilesConfig? = nil,
        bashConfig: BashConfig = BashConfig(),
        containersConfig: ContainersConfig? = nil,
        browserConfig: BrowserConfig = BrowserConfig(),
        mediaConfig: MediaConfig? = nil,
        desktopConfig: DesktopConfig = DesktopConfig(),
        llmServerURLs: [String] = [],
        securityConfig: SecurityConfig = SecurityConfig(),
        memoryEngine: MemoryEngine? = nil,
        embedder: any EmbeddingsBackend? = nil,
        gateway: any BrowserPlaywrightGateway? = nil,
        searchTransport: any WebSearchTransport? = nil,
        fetchTransport: any WebFetchTransport? = nil,
        apiTransport: any ApiRequestTransport? = nil,
        mediaTransport: any MediaArrTransport? = nil,
        ensurer: any SearXNGEnsuring? = nil,
        mediaSecrets: SecretsManager? = nil,
        secrets: SecretsManager? = nil,
        desktopCaptureBridge: any DesktopCapturing? = nil,
        desktopControlBridge: any DesktopControlling? = nil,
        goalEngine: GoalEngine? = nil,
        goalStore: GoalStore? = nil,
        goalConversations: ConversationManager? = nil,
        goalsConfig: GoalsConfig = GoalsConfig(),
        goalUpdatedNotifier: (@Sendable (Goal, [GoalStep]) async -> Void)? = nil,
        messagesGateway: any MessagesGateway? = nil,
        calendarGateway: any CalendarGateway? = nil,
        remindersGateway: any RemindersGateway? = nil,
        chatDatabasePath: String = MessagesIndexer.defaultChatDatabasePath,
        recipientAliasStore: any MessageAliasStoring? = nil,
        scheduledSendBooking: any ScheduledSendBooking? = nil,
        schedulerManager: any SchedulerJobManaging? = nil,
        monitorReportInbox: MonitorReportInbox? = nil,
        briefingPublishGate: BriefingPublishGate? = nil,
        briefingStore: BriefingStore? = nil,
        briefingPublishedNotifier: (@Sendable (BriefingItem) async -> Void)? = nil,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil,
        spaceStore: SpaceStore? = nil,
        spaceMutatedNotifier: (@Sendable () async -> Void)? = nil,
        skillManager _: any SkillManaging? = nil,
        skillMutatedNotifier _: (@Sendable () async -> Void)? = nil,
        waitManager _: any WaitConditionManaging? = nil,
        stagedFilesStore: StagedFilesStore? = nil,
        supersededReviewNotifier: (@Sendable (String) async -> Void)? = nil,
        fanOutEngine: FanOutEngine? = nil,
        policyStore: PolicyStore? = nil,
        egressSupervisor: OutboundEgressSupervisor? = nil,
        workspaceConfig: WorkspaceConfig = WorkspaceConfig(),
        workspaceStore: WorkspaceStore? = nil,
        mediaStore: MediaStore? = nil,
        imageGenerator: any ImageGenerating? = nil
    ) async throws {
        let shipsDisabled = Self.shipsDisabledToolNames
        for tool in try await makeAllTools(
            emailConfig: emailConfig,
            filesConfig: filesConfig,
            bashConfig: bashConfig,
            containersConfig: containersConfig,
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            desktopConfig: desktopConfig,
            llmServerURLs: llmServerURLs,
            securityConfig: securityConfig,
            memoryEngine: memoryEngine,
            embedder: embedder,
            gateway: gateway,
            searchTransport: searchTransport,
            fetchTransport: fetchTransport,
            apiTransport: apiTransport,
            mediaTransport: mediaTransport,
            ensurer: ensurer,
            mediaSecrets: mediaSecrets,
            secrets: secrets,
            desktopCaptureBridge: desktopCaptureBridge,
            desktopControlBridge: desktopControlBridge,
            goalEngine: goalEngine,
            goalStore: goalStore,
            goalConversations: goalConversations,
            goalsConfig: goalsConfig,
            goalUpdatedNotifier: goalUpdatedNotifier,
            messagesGateway: messagesGateway,
            calendarGateway: calendarGateway,
            remindersGateway: remindersGateway,
            chatDatabasePath: chatDatabasePath,
            recipientAliasStore: recipientAliasStore,
            scheduledSendBooking: scheduledSendBooking,
            schedulerManager: schedulerManager,
            monitorReportInbox: monitorReportInbox,
            briefingPublishGate: briefingPublishGate,
            briefingStore: briefingStore,
            briefingPublishedNotifier: briefingPublishedNotifier,
            sessionSpaceResolver: sessionSpaceResolver,
            spaceStore: spaceStore,
            spaceMutatedNotifier: spaceMutatedNotifier,
            stagedFilesStore: stagedFilesStore,
            supersededReviewNotifier: supersededReviewNotifier,
            fanOutEngine: fanOutEngine,
            policyStore: policyStore,
            egressSupervisor: egressSupervisor,
            workspaceConfig: workspaceConfig,
            workspaceStore: workspaceStore,
            mediaStore: mediaStore,
            imageGenerator: imageGenerator
        ) {
            // Every other builtin keeps the enabled-by-default registration; capabilities in
            // `shipsDisabledToolNames` ship disabled so only an operator-enabled tool goes live
            // (stored rows restore right after registration).
            await bus.register(tool: tool, isEnabled: !shipsDisabled.contains(tool.name))
        }
    }
}

// MARK: - Web / Browser Tool Suite

extension BuiltinToolPlugins {
    /// Builds the shared five-tool set for one `[browser]` policy.
    /// - Parameter browserConfig: `[browser]` policy feeding search, fetch, and API tools.
    /// - Parameter mediaConfig: Media policy supplying auto-allowed origins.
    public static func makeTools(
        browserConfig: BrowserConfig = BrowserConfig(),
        mediaConfig: MediaConfig? = nil,
        llmServerURLs: [String] = [],
        gateway: any BrowserPlaywrightGateway? = nil,
        searchTransport: any WebSearchTransport? = nil,
        fetchTransport: any WebFetchTransport? = nil,
        apiTransport: any ApiRequestTransport? = nil,
        ensurer: any SearXNGEnsuring? = nil,
        secrets: SecretsManager? = nil,
        policyStore: PolicyStore? = nil,
        egressSupervisor: OutboundEgressSupervisor? = nil
    ) async throws -> [any Tool] {
        // Resolve the one store first so the supervisor and the merged
        // origins read the same verified snapshot; an injected store stays
        // authoritative while nil loads the factory default.
        let resolvedStore = await PolicyStore.makeLoaded(
            injected: policyStore
        )
        let supervisor: OutboundEgressSupervisor = if let egressSupervisor {
            egressSupervisor
        } else {
            try await makeEgressSupervisor(
                resolvedStore: resolvedStore,
                secrets: secrets,
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                llmServerURLs: llmServerURLs
            )
        }
        // Reuse boot's single instance without a second snapshot or resolve.
        if let managed = gateway as? SubprocessPlaywrightGateway,
           managed.egressSupervisor === supervisor,
           managed.llmServerURLs == llmServerURLs
        {
            let mergedOrigins = managed.allowlistedOrigins
            let sharedGateway: any BrowserPlaywrightGateway = managed
            return WebTools.makeTools(
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                searchTransport: searchTransport,
                fetchTransport: fetchTransport,
                ensurer: ensurer,
                gateway: sharedGateway,
                supervisor: supervisor,
                extraAllowlistedOrigins: mergedOrigins,
                llmServerURLs: llmServerURLs
            )
                + BrowserTools.makeTools(
                    gateway: sharedGateway,
                    browserConfig: browserConfig,
                    mediaConfig: mediaConfig,
                    llmServerURLs: llmServerURLs,
                    allowlistedOrigins: mergedOrigins,
                    egressSupervisor: supervisor
                )
                + ApiRequestTools.makeTools(
                    supervisor: supervisor,
                    transport: apiTransport,
                    browserConfig: browserConfig
                )
        }
        // Effective exemptions union the config-derived auto origins
        // (`searxng_url`, enabled media LAN URLs, LLM server URLs) with
        // stored local exemptions.
        let localExemptions: Set<String>
        do {
            localExemptions = try await resolvedStore.snapshot().network.localExemptions
        } catch {
            RuneWeaverLog.tools.warning("BuiltinToolPlugins: failed to read policy store snapshot for network exemptions: \(error.localizedDescription)")
            localExemptions = []
        }
        let mergedOrigins = SupervisedBrowserGateway.mergedOrigins(
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            llmServerURLs: llmServerURLs,
            extraAllowlistedOrigins: localExemptions
        )
        let sharedGateway = SupervisedBrowserGateway.resolve(
            injected: gateway,
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            llmServerURLs: llmServerURLs,
            mergedOrigins: mergedOrigins,
            supervisor: supervisor
        )
        return WebTools.makeTools(
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            searchTransport: searchTransport,
            fetchTransport: fetchTransport,
            ensurer: ensurer,
            gateway: sharedGateway,
            supervisor: supervisor,
            extraAllowlistedOrigins: mergedOrigins,
            llmServerURLs: llmServerURLs
        )
            + BrowserTools.makeTools(
                gateway: sharedGateway,
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                llmServerURLs: llmServerURLs,
                allowlistedOrigins: mergedOrigins,
                egressSupervisor: supervisor
            )
            + ApiRequestTools.makeTools(
                supervisor: supervisor,
                transport: apiTransport,
                browserConfig: browserConfig
            )
    }
}

extension BuiltinToolPlugins {
    /// Tool names in registration order for the web/browser subset.
    public static var toolNames: [String] {
        WebTools.toolNames + BrowserTools.toolNames + ApiRequestTools.toolNames
    }

    /// All built-in tool names across every suite in registration order
    /// (email, messages, calendar, reminders, files, bash, memory, goals, web, browser, api, media, desktop, fanout).
    public static var allToolNames: [String] {
        EmailTools.toolNames
            + MessagesTools.toolNames
            + CalendarTools.toolNames
            + RemindersTools.toolNames
            + FilesTools.toolNames
            + ["bash.exec"]
            + MemoryTools.toolNames
            + GoalTools.toolNames
            + SchedulerTools.toolNames
            + toolNames
            + MediaTools.toolNames
            + InlineMediaTools.toolNames
            + DesktopTools.allToolNames
            + FanOutTools.toolNames
    }

    /// Builds the leading suites (Email, Messages, Calendar, Reminders, Files) in registration order.
    private static func makeLeadingTools(
        resolvedContainers: ContainersConfig,
        sharedLedger: EphemeralContainerLedger,
        emailConfig: EmailConfig? = nil,
        filesConfig: FilesConfig? = nil,
        securityConfig: SecurityConfig = SecurityConfig(),
        messagesGateway: any MessagesGateway? = nil,
        chatDatabasePath: String = MessagesIndexer.defaultChatDatabasePath,
        calendarGateway: any CalendarGateway? = nil,
        remindersGateway: any RemindersGateway? = nil,
        stagedFilesStore: StagedFilesStore? = nil,
        recipientAliasStore: any MessageAliasStoring? = nil,
        scheduledSendBooking: any ScheduledSendBooking? = nil,
        supersededReviewNotifier: (@Sendable (String) async -> Void)? = nil,
        mediaStore: MediaStore? = nil
    ) -> [any Tool] {
        var tools: [any Tool] = []
        if let emailConfig {
            // Forward the same `[files]` policy the Files tools use so the
            // email attachment export path enforces one policy, not defaults.
            tools += EmailTools.makeTools(
                emailConfig: emailConfig,
                containersConfig: resolvedContainers,
                filesConfig: filesConfig ?? FilesConfig(),
                ephemeralLedger: sharedLedger,
                securityConfig: securityConfig,
                booking: scheduledSendBooking
            )
        }
        tools += MessagesTools.makeTools(
            chatDatabasePath: chatDatabasePath,
            gateway: messagesGateway,
            recipientAliasStore: recipientAliasStore,
            booking: scheduledSendBooking
        )
        // Calendar and reminders resolve nil to the shared production default: a single live
        // EventKit store on EventKit platforms, fail-closed unavailable elsewhere.
        #if canImport(EventKit)
            // One shared instance backs both gateways so calendar and reminders never mint separate
            // system stores.
            let sharedLiveStore = LiveEventKitStore()
            let effectiveCalendarGateway = calendarGateway ?? ProductionCalendarGateway(store: sharedLiveStore)
            let effectiveRemindersGateway = remindersGateway ?? ProductionRemindersGateway(store: sharedLiveStore)
        #else
            let effectiveCalendarGateway = calendarGateway ?? ProductionCalendarGateway(store: UnavailableEventKitStore())
            let effectiveRemindersGateway = remindersGateway ?? ProductionRemindersGateway(store: UnavailableEventKitStore())
        #endif
        tools += CalendarTools.makeTools(gateway: effectiveCalendarGateway)
        tools += RemindersTools.makeTools(gateway: effectiveRemindersGateway)
        // The shared store lets files.read image views persist fileView artifacts
        // so history can re-view them instead of losing the bytes.
        tools += FilesTools.makeTools(
            filesConfig: filesConfig ?? FilesConfig(),
            stagedFilesStore: stagedFilesStore,
            supersededReviewNotifier: supersededReviewNotifier,
            mediaStore: mediaStore
        )
        return tools
    }

    /// Appends the media, inline media, desktop, and fan-out tools in registration order.
    private static func appendMediaTools(
        to tools: inout [any Tool],
        mediaConfig: MediaConfig? = nil,
        mediaTransport: any MediaArrTransport? = nil,
        mediaSecrets: SecretsManager? = nil,
        mediaStore: MediaStore? = nil,
        imageGenerator: any ImageGenerating? = nil,
        filesConfig: FilesConfig? = nil,
        desktopConfig: DesktopConfig = DesktopConfig(),
        desktopCaptureBridge: any DesktopCapturing? = nil,
        desktopControlBridge: any DesktopControlling? = nil,
        supervisor: OutboundEgressSupervisor,
        fanOutEngine: FanOutEngine? = nil,
        goalConversations: ConversationManager? = nil
    ) {
        if let mediaConfig {
            tools += MediaTools.makeTools(mediaConfig: mediaConfig, transport: mediaTransport, secrets: mediaSecrets)
        }
        tools += InlineMediaTools.makeTools(
            mediaStore: mediaStore,
            imageGenerator: imageGenerator,
            homeDirectoryURL: nil,
            filesConfig: filesConfig ?? FilesConfig()
        )
        tools += DesktopTools.makeTools(
            desktopConfig: desktopConfig,
            captureBridge: desktopCaptureBridge,
            controlBridge: desktopControlBridge,
            egressSupervisor: supervisor
        )
        if let fanOutEngine {
            // The fan-out tool appends last so the read-only subset derives from the complete built
            // registry; external plugins discovered later join workers only when the fanout policy
            // widens to the full live registry.
            tools += FanOutTools.makeTools(
                engine: fanOutEngine,
                conversations: goalConversations,
                allowedToolNames: FanOutEngine.readOnlyToolNames(in: tools)
            )
        }
    }

    /// Appends the runtime suites (bash, question, memory, goals, scheduler, spaces) in
    /// registration order.
    private static func appendRuntimeTools(
        to tools: inout [any Tool],
        bashConfig: BashConfig = BashConfig(),
        filesConfig: FilesConfig? = nil,
        workspaceConfig: WorkspaceConfig = WorkspaceConfig(),
        workspaceStore: WorkspaceStore? = nil,
        supervisor: OutboundEgressSupervisor,
        containerSeam: ContainerSeam,
        memoryEngine: MemoryEngine? = nil,
        embedder: any EmbeddingsBackend? = nil,
        goalEngine: GoalEngine? = nil,
        goalStore: GoalStore? = nil,
        goalConversations: ConversationManager? = nil,
        goalsConfig: GoalsConfig = GoalsConfig(),
        goalUpdatedNotifier: (@Sendable (Goal, [GoalStep]) async -> Void)? = nil,
        schedulerManager: any SchedulerJobManaging? = nil,
        monitorReportInbox: MonitorReportInbox? = nil,
        briefingPublishGate: BriefingPublishGate? = nil,
        briefingStore: BriefingStore? = nil,
        briefingPublishedNotifier: (@Sendable (BriefingItem) async -> Void)? = nil,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil,
        spaceStore: SpaceStore? = nil,
        spaceMutatedNotifier: (@Sendable () async -> Void)? = nil,
        skillManager: any SkillManaging? = nil,
        skillMutatedNotifier: (@Sendable () async -> Void)? = nil,
        waitManager: any WaitConditionManaging? = nil
    ) {
        // Bash always registers so GET /tools stays stable; a disabled config fails closed inside
        // BashTool.execute via its enabled guard.
        let sharedWorkspace = workspaceStore ?? WorkspaceStore(config: workspaceConfig)
        let bashTool = BashTool(
            bashConfig: bashConfig,
            filesConfig: filesConfig ?? FilesConfig(),
            allowUnsandboxedFallback: false,
            egressSupervisor: supervisor,
            workspaceConfig: workspaceConfig,
            workspaceStore: sharedWorkspace,
            containers: containerSeam
        )
        tools.append(bashTool)
        tools.append(QuestionAskTool())
        if let memoryEngine {
            tools += MemoryTools.makeTools(engine: memoryEngine, embedder: embedder)
        }
        if let goalEngine, let goalStore {
            tools += GoalTools.makeTools(
                engine: goalEngine,
                store: goalStore,
                conversations: goalConversations,
                goalsConfig: goalsConfig,
                goalUpdatedNotifier: goalUpdatedNotifier
            )
        }
        if let schedulerManager {
            tools += SchedulerTools.makeTools(manager: schedulerManager, sessionSpaceResolver: sessionSpaceResolver)
        }
        if let monitorReportInbox {
            tools += MonitorTools.makeTools(inbox: monitorReportInbox)
        }
        if let briefingPublishGate, let briefingStore {
            tools += BriefingTools.makeTools(
                gate: briefingPublishGate,
                store: briefingStore,
                onPublished: briefingPublishedNotifier
            )
        }
        if let spaceStore {
            tools += SpaceTools.makeTools(
                store: spaceStore,
                conversations: goalConversations,
                onMutated: spaceMutatedNotifier
            )
        }
        if let skillManager {
            tools += SkillTools.makeTools(manager: skillManager, onMutated: skillMutatedNotifier)
        }
        if let waitManager {
            tools += WaitTools.makeTools(manager: waitManager, sessionSpaceResolver: sessionSpaceResolver)
        }
    }

    /// Builds the mandatory egress supervisor from the already-resolved store. - Throws:
    /// `PolicyInvariantError` when the store holds no verified policy.
    private static func makeEgressSupervisor(
        resolvedStore: PolicyStore,
        secrets: SecretsManager?,
        browserConfig: BrowserConfig,
        mediaConfig: MediaConfig?,
        llmServerURLs: [String],
        emailConfig: EmailConfig? = nil
    ) async throws -> OutboundEgressSupervisor {
        try await OutboundEgressSupervisor.make(
            policyStore: resolvedStore,
            secrets: secrets,
            browserConfig: browserConfig,
            mediaConfig: mediaConfig,
            emailConfig: emailConfig,
            llmServerURLs: llmServerURLs
        )
    }
}
