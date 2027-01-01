// Rune Weaver Server — Server context boot and factory wiring.

import Foundation
import RuneWeaverCore
import RuneWeaverTools
import Vapor

// MARK: - Factory and Bootstrapping

extension ServerContext {
    private struct ServerBootstrapServices: Sendable {
        let approvals: ApprovalQueue
        let durable: DurableServerStores
        let bus: ToolBus
        let goalStore: GoalStore
        let spaceStore: SpaceStore
        let skillStore: SkillStore
        let waitStore: WaitStore
        let monitorStateStore: MonitorStateStore
        let monitorReportInbox: MonitorReportInbox
        let briefingStore: BriefingStore
        let briefingPublishGate: BriefingPublishGate
        let goalEngine: GoalEngine
        let ideasStore: IdeasStore
        let ideasEngine: IdeasEngine?
        let pluginStack: ResolvedPluginStack
    }

    private struct ToolConfigs: Sendable {
        let email: EmailConfig?
        let files: FilesConfig
        let bash: BashConfig
        let containers: ContainersConfig
        let browser: BrowserConfig
        let media: MediaConfig?
        let desktop: DesktopConfig
        let llmServerURLs: [String]
        let security: SecurityConfig
        let goals: GoalsConfig
        let workspace: WorkspaceConfig
    }

    private struct GoalComponents: Sendable {
        let engine: GoalEngine
        let store: GoalStore
        let conversations: ConversationManager
    }

    private struct ToolTransports: Sendable {
        let gateway: any BrowserPlaywrightGateway?
        let search: any WebSearchTransport?
        let fetch: any WebFetchTransport?
        let api: any ApiRequestTransport?
        let media: any MediaArrTransport?
        let ensurer: any SearXNGEnsuring?
        let mediaSecrets: SecretsManager?
        let secrets: SecretsManager?
        let desktopCapture: any DesktopCapturing?
        let desktopControl: any DesktopControlling?
    }

    private struct RuntimeEngineArgs: Sendable {
        let conversations: ConversationManager
        let bus: ToolBus
        let llm: any LLMProvider
        let systemPrompt: String?
        let engineConfig: EngineConfig
        let memoryEngine: MemoryEngine
        let approvals: ApprovalQueue
        let permissionGate: PermissionGate
        let embedder: any EmbeddingsBackend?
        let securityConfig: SecurityConfig
        /// Recall budgets bounding automatic recall fan-out. Carries the
        /// clamped `[memory] recall_*` values from config so headless and
        /// served turns inject with file config instead of defaults.
        let recallBudgets: RecallBudgets
        let durable: DurableServerStores
        let notifier: any SchedulerNotifier?
        let indexCoordinator: IndexCoordinator?
        let goalStore: GoalStore
        let spaceStore: SpaceStore
        let skillStore: SkillStore
        let waitStore: WaitStore
        let monitorStateStore: MonitorStateStore
        let monitorReportInbox: MonitorReportInbox
        let briefingStore: BriefingStore
        let briefingPublishGate: BriefingPublishGate
        let goalEngine: GoalEngine
        /// Proactive suggestion engine, or nil when `[ideas]` is disabled.
        let ideasEngine: IdeasEngine?
        /// Interruption policy from `[proactive]` so the worker gate matches file config.
        let proactiveConfig: ProactiveConfig
        /// Opt-in proactive heartbeat policy from `[heartbeat]`.
        let heartbeatConfig: HeartbeatConfig
        let fanOutConfig: FanOutConfig
        let activeTurns: ActiveTurnTracker
        let persona: PersonaConfig
        /// The one media artifact store shared with the tool bus, tools, and routes.
        let mediaStore: MediaStore
    }

    /// Boot-time configuration resolved before durable stores open.
    private struct BootstrapConfig: Sendable {
        let scheduler: SchedulerConfig
        let episodesDBPath: String?
        let plugins: PluginConfig
        let goals: GoalsConfig
        let ideas: IdeasConfig
    }

    private static func bootstrapServices(
        permissionGate: PermissionGate,
        config: BootstrapConfig,
        llm: any LLMProvider,
        memoryEngine: MemoryEngine,
        runs: RunLogStore? = nil,
        hub: WSHub? = nil,
        secrets: SecretsManager? = nil
    ) async -> ServerBootstrapServices {
        let approvals = ApprovalQueue(permissionGate: permissionGate)
        let durable = await loadDurableServerStores(
            schedulerConfig: config.scheduler,
            episodesDBPath: config.episodesDBPath,
            runs: runs,
            hub: hub
        )
        let bus = ToolBus(permissionGate: permissionGate)
        let resolvedGoalDBPath = config.episodesDBPath ?? MemoryConfig.defaultEpisodesDBPath
        let goalStore = GoalStore(dbPath: resolvedGoalDBPath)
        let spaceStore = SpaceStore(dbPath: goalStore.dbPath)
        let skillStore = SkillStore()
        let waitStore = WaitStore(dbPath: goalStore.dbPath)
        let monitorStateStore = MonitorStateStore(dbPath: goalStore.dbPath)
        let monitorReportInbox = MonitorReportInbox()
        let briefingStore = BriefingStore(dbPath: goalStore.dbPath)
        let briefingPublishGate = BriefingPublishGate()
        // Ideas share the goals database and the serving provider; the engine
        // stays nil while `[ideas]` is disabled so a stock install never spends
        // a background review call.
        let ideasStore = IdeasStore(dbPath: goalStore.dbPath)
        let ideasEngine: IdeasEngine? = if config.ideas.enabled {
            IdeasEngine(
                store: ideasStore,
                llm: llm,
                config: config.ideas,
                memoryFacts: { await memoryEngine.getUserProfile().facts.map(\.content) }
            )
        } else {
            nil
        }
        let planReporter = ServerGoalPlanReporter(runs: durable.runs, hub: durable.hub)
        let goalEngine = GoalEngine(
            store: goalStore,
            llm: llm,
            config: config.goals,
            ideasEngine: ideasEngine,
            reporter: planReporter
        )
        let pluginStack = await resolvePluginStack(
            episodesDBPath: config.episodesDBPath,
            pluginConfig: config.plugins,
            bus: bus,
            secrets: secrets
        )
        return ServerBootstrapServices(
            approvals: approvals,
            durable: durable,
            bus: bus,
            goalStore: goalStore,
            spaceStore: spaceStore,
            skillStore: skillStore,
            waitStore: waitStore,
            monitorStateStore: monitorStateStore,
            monitorReportInbox: monitorReportInbox,
            briefingStore: briefingStore,
            briefingPublishGate: briefingPublishGate,
            goalEngine: goalEngine,
            ideasStore: ideasStore,
            ideasEngine: ideasEngine,
            pluginStack: pluginStack
        )
    }

    private struct BuiltinToolArgs: Sendable {
        let bus: ToolBus
        let configs: ToolConfigs
        let transports: ToolTransports
        let memoryEngine: MemoryEngine
        let embedder: any EmbeddingsBackend?
        /// The one media artifact store shared with chat attachments, serving, and media tools.
        let mediaStore: MediaStore
        /// Boot-built image-generation client, or nil when no provider opts in.
        let imageGenerator: any ImageGenerating?
        let goals: GoalComponents
        let stagedFiles: StagedFilesStore
        /// Workspace store backing the shell default directory and quota gate.
        let workspaceStore: WorkspaceStore?
        /// Propagation hook reporting a live write that superseded a staged
        /// review, so the serve process broadcasts `file_superseded` to live
        /// dashboards; nil keeps the tool silent.
        let supersededReviewNotifier: (@Sendable (String) async -> Void)?
        /// Hook reporting goal state updates so live dashboards receive real-time goal_updated broadcasts.
        let goalUpdatedNotifier: (@Sendable (Goal, [GoalStep]) async -> Void)?
        /// Fan-out engine riding the live orchestrator, or nil when the
        /// caller did not wire one (the fanout.run tool then stays
        /// unregistered, mirroring the goal-tools invariant).
        let fanOutEngine: FanOutEngine?
        /// Booking seam storing approved scheduled sends for the send tools, or
        /// nil when no firing worker owns the rows (direct-core contexts keep
        /// scheduleAt failing closed with guidance).
        let scheduledSendBooking: any ScheduledSendBooking?
        /// Seam letting `scheduler.*` tools manage jobs and one-off check-ins.
        let schedulerManager: any SchedulerJobManaging?
        /// Turn-scoped inbox receiving `monitor.report` calls strictly during monitor/heartbeat turns.
        let monitorReportInbox: MonitorReportInbox
        /// Durable store backing Dashboard Briefings & Alerts cards.
        let briefingStore: BriefingStore
        /// Turn-scoped gate permitting `briefing.publish` strictly during active background runs.
        let briefingPublishGate: BriefingPublishGate
        /// Live broadcast callback fired when a briefing is published during a background turn.
        let briefingPublishedNotifier: (@Sendable (BriefingItem) async -> Void)?
        /// Resolves the active session's Space for auto-inheritance on `scheduler.create`.
        let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?
        /// Durable project Space store backing `space.*` tools.
        let spaceStore: SpaceStore
        /// Cache invalidation and live broadcast callback fired on Space tool mutations.
        let spaceMutatedNotifier: (@Sendable () async -> Void)?
        /// Disk-backed store for curated `SKILL.md` playbooks.
        let skillManager: any SkillManaging
        /// Cache invalidation and live broadcast callback fired on playbook mutations.
        let skillMutatedNotifier: (@Sendable () async -> Void)?
        /// Seam letting `workflow.*` tools arm, list, and cancel wait-for-reply workflows.
        let waitManager: any WaitConditionManaging
        /// The one policy store for this process, shared by the supervisor
        /// built for `api.request` and the settings policy routes.
        let policyStore: PolicyStore
        /// Mandatory egress supervisor backing runtime domain triage and dynamic allows.
        let egressSupervisor: OutboundEgressSupervisor?
    }

    private static func registerBuiltinTools(_ args: BuiltinToolArgs) async throws {
        try await BuiltinToolPlugins.registerAll(
            on: args.bus,
            emailConfig: args.configs.email,
            filesConfig: args.configs.files,
            bashConfig: args.configs.bash,
            containersConfig: args.configs.containers,
            browserConfig: args.configs.browser,
            mediaConfig: args.configs.media,
            desktopConfig: args.configs.desktop,
            llmServerURLs: args.configs.llmServerURLs,
            securityConfig: args.configs.security,
            memoryEngine: args.memoryEngine,
            embedder: args.embedder,
            gateway: args.transports.gateway,
            searchTransport: args.transports.search,
            fetchTransport: args.transports.fetch,
            apiTransport: args.transports.api,
            mediaTransport: args.transports.media,
            ensurer: args.transports.ensurer,
            mediaSecrets: args.transports.mediaSecrets,
            secrets: args.transports.secrets,
            desktopCaptureBridge: args.transports.desktopCapture,
            desktopControlBridge: args.transports.desktopControl,
            goalEngine: args.goals.engine,
            goalStore: args.goals.store,
            goalConversations: args.goals.conversations,
            goalsConfig: args.configs.goals,
            goalUpdatedNotifier: args.goalUpdatedNotifier,
            scheduledSendBooking: args.scheduledSendBooking,
            schedulerManager: args.schedulerManager,
            monitorReportInbox: args.monitorReportInbox,
            briefingPublishGate: args.briefingPublishGate,
            briefingStore: args.briefingStore,
            briefingPublishedNotifier: args.briefingPublishedNotifier,
            sessionSpaceResolver: args.sessionSpaceResolver,
            spaceStore: args.spaceStore,
            spaceMutatedNotifier: args.spaceMutatedNotifier,
            skillManager: args.skillManager,
            skillMutatedNotifier: args.skillMutatedNotifier,
            waitManager: args.waitManager,
            stagedFilesStore: args.stagedFiles,
            supersededReviewNotifier: args.supersededReviewNotifier,
            fanOutEngine: args.fanOutEngine,
            policyStore: args.policyStore,
            egressSupervisor: args.egressSupervisor,
            workspaceConfig: args.configs.workspace,
            workspaceStore: args.workspaceStore,
            mediaStore: args.mediaStore,
            imageGenerator: args.imageGenerator
        )
    }

    private struct RuntimeEngines: Sendable {
        let orchestrator: Orchestrator
        let schedulerWorker: ServerSchedulerWorker
        let steeringQueue: SteeringQueue
        let fanOutEngine: FanOutEngine
    }

    private static func makeExecutionEngines(
        args: RuntimeEngineArgs
    ) -> RuntimeEngines {
        let steeringQueue = SteeringQueue()
        let spaceContextBridge = SpaceContextBridge(spaces: args.spaceStore, conversations: args.conversations)
        let skillContextBridge = SkillContextBridge(skills: args.skillStore)
        let orchestrator = Orchestrator(
            conversations: args.conversations,
            toolBus: args.bus,
            llm: args.llm,
            systemPrompt: args.systemPrompt,
            maxToolIterations: args.engineConfig.maxToolIterations,
            memoryEngine: args.memoryEngine,
            approvalQueue: args.approvals,
            embedder: args.embedder,
            compactionThresholdPercent: args.engineConfig.compactionThresholdPercent,
            steeringQueue: steeringQueue,
            securityConfig: args.securityConfig,
            permissionGate: args.permissionGate,
            recallBudgets: args.recallBudgets,
            persona: args.persona,
            mediaStore: args.mediaStore,
            spaceContextProvider: spaceContextBridge,
            skillContextProvider: skillContextBridge
        )
        // The serving provider doubles as the guarded judge so file mode plus
        // judge travel together from boot instead of defaulting to surfacing all.
        let schedulerWorker = ServerSchedulerWorker(
            scheduler: args.durable.scheduler,
            runs: args.durable.runs,
            hub: args.durable.hub,
            runLock: args.durable.runLock,
            orchestrator: orchestrator,
            conversations: args.conversations,
            toolBus: args.bus,
            approvals: args.approvals,
            notifier: args.notifier,
            indexCoordinator: args.indexCoordinator,
            goalStore: args.goalStore,
            goalEngine: args.goalEngine,
            ideasEngine: args.ideasEngine,
            activeTurns: args.activeTurns,
            proactiveConfig: args.proactiveConfig,
            judgeLLM: args.llm,
            monitorStateStore: args.monitorStateStore,
            monitorReportInbox: args.monitorReportInbox,
            briefingStore: args.briefingStore,
            briefingPublishGate: args.briefingPublishGate,
            waitStore: args.waitStore,
            heartbeatConfig: args.heartbeatConfig
        )
        // Fan-out resolves over the shared orchestrator and run-log store so workers observe the
        // same model posture as chat, with the serving provider as the background reviewer.
        let fanOutEngine = FanOutEngine(
            orchestrator: orchestrator,
            runLogs: FanOutRunLogAdapter(runs: args.durable.runs, hub: args.durable.hub),
            config: args.fanOutConfig,
            reviewer: args.llm
        )
        return RuntimeEngines(
            orchestrator: orchestrator,
            schedulerWorker: schedulerWorker,
            steeringQueue: steeringQueue,
            fanOutEngine: fanOutEngine
        )
    }

    /// Derives the configured-service egress candidates for the boot supervisor.
    static func configuredServiceEgressCandidates(
        browser: BrowserConfig,
        media: MediaConfig?,
        email: EmailConfig?
    ) -> [String] {
        RuneWeaverConfig.serviceEgressCandidates(browser: browser, media: media, email: email)
    }

    /// Merges config origins with stored exemptions for the boot gateway.
    /// Reads the verified snapshot so boot and settings agree on the set.
    private static func mergedBootOrigins(
        browserConfig: BrowserConfig,
        mediaConfig: MediaConfig?,
        llmServerURLs: [String],
        store: PolicyStore
    ) async -> Set<String> {
        do {
            let snapshot = try await store.snapshot()
            return SupervisedBrowserGateway.mergedOrigins(
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                llmServerURLs: llmServerURLs,
                extraAllowlistedOrigins: snapshot.network.localExemptions
            )
        } catch {
            RuneWeaverLog.server.warning("ServerContext: failed to read policy store snapshot for network exemptions: \(error.localizedDescription)")
            return SupervisedBrowserGateway.mergedOrigins(
                browserConfig: browserConfig,
                mediaConfig: mediaConfig,
                llmServerURLs: llmServerURLs
            )
        }
    }

    private static func setupEgressAndPolicy(
        policyStore: PolicyStore,
        toolConfigs: ToolConfigs,
        secrets: SecretsManager?,
        permissionGate: PermissionGate
    ) async throws -> OutboundEgressSupervisor {
        let serviceCandidates = Self.configuredServiceEgressCandidates(
            browser: toolConfigs.browser,
            media: toolConfigs.media,
            email: toolConfigs.email
        )
        await policyStore.ensureServiceDomainsAllowed(urlsOrHosts: serviceCandidates)

        let egressSupervisor = try await OutboundEgressSupervisor.make(
            policyStore: policyStore,
            secrets: secrets,
            browserConfig: toolConfigs.browser,
            mediaConfig: toolConfigs.media,
            emailConfig: toolConfigs.email,
            llmServerURLs: toolConfigs.llmServerURLs
        )
        await permissionGate.setEgressEvaluator(egressSupervisor)
        // Durable egress allows and task grants live in the gate, so the
        // supervisor consults them during validation and a covered next call
        // stays auto-approved at execution as well as at the gate.
        await egressSupervisor.setPermissionGate(permissionGate)
        return egressSupervisor
    }

    /// Injected transports for the boot egress chain, before supervision.
    /// Keeps the unresolved gateway beside search and fetch bridges.
    private struct BootEgressInputs: Sendable {
        let browserGateway: any BrowserPlaywrightGateway?
        let search: any WebSearchTransport?
        let fetch: any WebFetchTransport?
        let api: any ApiRequestTransport?
        let media: any MediaArrTransport?
        let ensurer: any SearXNGEnsuring?
        let mediaSecrets: SecretsManager?
        let secrets: SecretsManager?
        let desktopCapture: any DesktopCapturing?
        let desktopControl: any DesktopControlling?
    }

    /// Supervised egress chain resolved at boot.
    /// Bundles the single supervisor with gateway and bridges.
    private struct BootEgress: Sendable {
        let supervisor: OutboundEgressSupervisor
        let gateway: any BrowserPlaywrightGateway
        let transports: ToolTransports
    }

    /// Builds the supervised egress chain so `make` stays within budget.
    /// Supervisor first, then gateway and transports.
    private static func resolveBootEgress(
        configs: ToolConfigs, policyStore: PolicyStore, permissionGate: PermissionGate,
        transports: BootEgressInputs
    ) async throws -> BootEgress {
        let supervisor = try await setupEgressAndPolicy(
            policyStore: policyStore, toolConfigs: configs, secrets: transports.secrets, permissionGate: permissionGate
        )
        let mergedOrigins = await mergedBootOrigins(
            browserConfig: configs.browser, mediaConfig: configs.media, llmServerURLs: configs.llmServerURLs, store: policyStore
        )
        let gateway = SupervisedBrowserGateway.resolve(
            injected: transports.browserGateway, browserConfig: configs.browser, mediaConfig: configs.media,
            llmServerURLs: configs.llmServerURLs, mergedOrigins: mergedOrigins, supervisor: supervisor
        )
        let resolved = ToolTransports(
            gateway: gateway, search: transports.search, fetch: transports.fetch,
            api: transports.api, media: transports.media, ensurer: transports.ensurer,
            mediaSecrets: transports.mediaSecrets, secrets: transports.secrets,
            desktopCapture: transports.desktopCapture, desktopControl: transports.desktopControl
        )
        return BootEgress(
            supervisor: supervisor, gateway: gateway, transports: resolved
        )
    }

    private struct ToolRegistrationArgs: Sendable {
        let services: ServerBootstrapServices
        let configs: ToolConfigs
        let transports: ToolTransports
        let memoryEngine: MemoryEngine
        let embedder: any EmbeddingsBackend?
        let goals: GoalComponents
        let stagedFiles: StagedFilesStore
        let workspaceStore: WorkspaceStore
        let fanOutEngine: FanOutEngine
        let policyStore: PolicyStore
        let secrets: SecretsManager?
        let permissionGate: PermissionGate
        /// Prebuilt supervisor so boot builds the gateway once with one instance.
        let existingSupervisor: OutboundEgressSupervisor?
        /// The one media artifact store shared with requests, tools, and chat routes.
        let mediaStore: MediaStore
        /// Boot-built image-generation client, or nil when no provider opts in.
        let imageGenerator: any ImageGenerating?
    }

    /// Sets up egress supervision, re-evaluates plugins, and registers all builtin tools.
    private static func registerAllTools(_ args: ToolRegistrationArgs) async throws -> OutboundEgressSupervisor {
        let egressSupervisor = if let existing = args.existingSupervisor {
            existing
        } else {
            try await setupEgressAndPolicy(
                policyStore: args.policyStore, toolConfigs: args.configs,
                secrets: args.secrets, permissionGate: args.permissionGate
            )
        }
        // Early rescan registered bridges without supervision, so refresh the
        // evaluator and re-register before serving network-capable tools.
        args.services.pluginStack.discovery.updateEgressEvaluator(egressSupervisor)
        _ = await args.services.pluginStack.discovery.discoverAndSync(toolBus: args.services.bus)
        try await registerBuiltinTools(BuiltinToolArgs(
            bus: args.services.bus, configs: args.configs, transports: args.transports,
            memoryEngine: args.memoryEngine, embedder: args.embedder,
            mediaStore: args.mediaStore, imageGenerator: args.imageGenerator,
            goals: args.goals, stagedFiles: args.stagedFiles,
            workspaceStore: args.workspaceStore,
            supersededReviewNotifier: makeStagedSupersedeNotifier(hub: args.services.durable.hub),
            goalUpdatedNotifier: { [hub = args.services.durable.hub] goal, steps in
                await hub.broadcastGoal(GoalDTO(goal: goal, steps: steps))
            },
            fanOutEngine: args.fanOutEngine,
            scheduledSendBooking: SchedulerStoreBookingAdapter(store: args.services.durable.scheduler, hub: args.services.durable.hub),
            schedulerManager: SchedulerStoreJobAdapter(
                store: args.services.durable.scheduler,
                hub: args.services.durable.hub,
                monitorStates: args.services.monitorStateStore
            ),
            monitorReportInbox: args.services.monitorReportInbox,
            briefingStore: args.services.briefingStore,
            briefingPublishGate: args.services.briefingPublishGate,
            briefingPublishedNotifier: { [hub = args.services.durable.hub] item in
                await hub.broadcastBriefingsChanged(briefingID: item.id)
            },
            sessionSpaceResolver: { [conversations = args.goals.conversations] sessionID in
                await conversations.session(id: sessionID)?.spaceID
            },
            spaceStore: args.services.spaceStore,
            spaceMutatedNotifier: { [memoryEngine = args.memoryEngine, hub = args.services.durable.hub] in
                await memoryEngine.answerCache.invalidateOnMemoryWrite()
                await hub.broadcastSpacesChanged()
            },
            skillManager: args.services.skillStore,
            skillMutatedNotifier: { [memoryEngine = args.memoryEngine, hub = args.services.durable.hub] in
                await memoryEngine.answerCache.invalidateOnMemoryWrite()
                await hub.broadcastSkillsChanged()
            },
            waitManager: WaitStoreAdapter(
                store: args.services.waitStore,
                hub: args.services.durable.hub,
                toolBus: args.services.bus,
                goalStore: args.services.goalStore
            ),
            policyStore: args.policyStore,
            egressSupervisor: egressSupervisor
        ))
        return egressSupervisor
    }

    /// Resolves the sovereign ledger for boot, preloading its signing key.
    /// Keeps the fresh-install versus injected choice beside boot wiring.
    private static func resolveSovereignLedger(
        sovereignLedger: SovereignLedger?,
        dbPath: String,
        secrets: SecretsManager?
    ) async throws -> SovereignLedger {
        let ledger = Self.resolveLedger(sovereignLedger, dbPath: dbPath, secrets: secrets)
        do {
            try await ledger.preloadSigningKey()
        } catch {
            // localizedDescription carries the authored reason whose remedy
            // already matches the failure class, so no unconditional remedy
            // is appended here.
            throw Abort(.internalServerError, reason: "Sovereign signing key unavailable: \(error.localizedDescription)")
        }
        return ledger
    }

    /// Prepares the scratch workspace root before any shell turn runs.
    /// Failures stay best-effort with a log; the quota gate still fails closed.
    private static func prepareWorkspaceStore(
        workspaceStore: WorkspaceStore?,
        workspaceConfig: WorkspaceConfig,
        permissionGate: PermissionGate
    ) async -> WorkspaceStore {
        let store = workspaceStore ?? WorkspaceStore(config: workspaceConfig)
        await permissionGate.updateWorkspaceRoot(store.root())
        do {
            _ = try await store.ensure()
            _ = try await store.pruneTmp()
        } catch {
            RuneWeaverLog.server.warning("ServerContext: workspace boot skipped: \(error.localizedDescription)")
        }
        return store
    }

    private struct WebPushComponents: Sendable {
        let keys: WebPushKeys
        let subscriptions: PushSubscriptionStore
        let sender: WebPushSender
        let apnsSender: APNsSender
        let combinedNotifier: any SchedulerNotifier
        let combinedApprovalHandler: (@Sendable (PermissionRequest) async -> Void)?
    }

    /// Prepares VAPID keys, subscription persistence, Web Push sender, direct APNs sender, and combined alert handlers.
    private static func prepareWebPush(
        secrets: SecretsManager?,
        dbPath: String,
        notifier: any SchedulerNotifier?,
        onApprovalRequested: (@Sendable (PermissionRequest) async -> Void)?,
        notificationsBox: NotificationsConfigBox = NotificationsConfigBox()
    ) async throws -> WebPushComponents {
        let vapidKeys = try await WebPushKeys.loadOrGenerate(secrets: secrets)
        let pushSubscriptions = PushSubscriptionStore(dbPath: dbPath)
        let isHermetic = ProcessInfo.processInfo.environment["RUNEWEAVER_HERMETIC_TESTS"] == "1"
        let pushTransport: any WebPushTransport = isHermetic ? NoOpWebPushTransport() : URLSessionWebPushTransport()
        let pushSender = WebPushSender(
            vapidKeys: vapidKeys,
            subscriptions: pushSubscriptions,
            transport: pushTransport,
            notificationsBox: notificationsBox
        )
        let apnsSender = makeBootAPNsSender(dbPath: dbPath, notificationsBox: notificationsBox)
        let combinedNotifier = CompositeSchedulerNotifier(
            primary: notifier,
            pushSender: pushSender,
            notificationsBox: notificationsBox,
            apnsSender: apnsSender
        )
        let combinedApprovalHandler: (@Sendable (PermissionRequest) async -> Void)? = { request in
            guard NotificationsFilter.shouldSurface(.approvalRequested, config: notificationsBox.current) else { return }
            if let onApprovalRequested {
                await onApprovalRequested(request)
            }
            let label = request.assessment?.severity.rawValue ?? "unknown"
            await pushSender.broadcast(
                payload: WebPushSender.PushPayload(
                    title: "Action Requires Attention",
                    body: "Tool \(request.toolName) Severity: \(label). Decide in Inbox.",
                    url: "/#approvals",
                    tag: "approval-\(request.id.uuidString)"
                )
            )
            await broadcastAPNsApprovalAlert(request, apnsSender: apnsSender)
        }
        return WebPushComponents(
            keys: vapidKeys,
            subscriptions: pushSubscriptions,
            sender: pushSender,
            apnsSender: apnsSender,
            combinedNotifier: combinedNotifier,
            combinedApprovalHandler: combinedApprovalHandler
        )
    }

    /// Resolves the single policy store plus workspace root so `make` stays within budget.
    /// Gate posture applies before any tool registers.
    private static func resolveMakePolicyWorkspace(
        policyStore: PolicyStore?,
        permissionGate: PermissionGate,
        bashConfig: BashConfig,
        filesConfig: FilesConfig,
        workspaceConfig: WorkspaceConfig,
        workspaceStore: WorkspaceStore?
    ) async -> (PolicyStore, WorkspaceStore) {
        // Injected store wins so one instance feeds supervisor and routes.
        let resolvedPolicyStore = await PolicyStore.makeLoaded(injected: policyStore)
        await permissionGate.updateBashConfig(bashConfig)
        // Gate posture lands before tools so verdict and execution agree.
        await permissionGate.updateFilesConfig(filesConfig)
        let resolvedWorkspaceStore = await prepareWorkspaceStore(
            workspaceStore: workspaceStore, workspaceConfig: workspaceConfig, permissionGate: permissionGate
        )
        return (resolvedPolicyStore, resolvedWorkspaceStore)
    }

    /// Goal wiring plus ledger bundle resolved together so `make` stays within budget.
    /// Groups collaborators sharing one database path to keep tuple arity within limit.
    private struct MakeGoalState: Sendable {
        let goalComponents: GoalComponents
        let dbPath: String
        let stagedFilesStore: StagedFilesStore
        let sovereignLedger: SovereignLedger
    }

    /// Resolves goal wiring plus staged files and ledger so `make` stays within budget.
    /// Ledger preload fails closed before serving.
    private static func resolveMakeGoalState(
        services: ServerBootstrapServices,
        conversations: ConversationManager,
        episodesDBPath: String?,
        sovereignLedger: SovereignLedger?,
        secrets: SecretsManager?
    ) async throws -> MakeGoalState {
        let goalComponents = GoalComponents(
            engine: services.goalEngine, store: services.goalStore, conversations: conversations
        )
        let dbPath = episodesDBPath ?? (MemoryConfig.defaultEpisodesDBPath as NSString).expandingTildeInPath
        let stagedFilesStore = StagedFilesStore(dbPath: dbPath)
        let resolvedSovereignLedger = try await resolveSovereignLedger(
            sovereignLedger: sovereignLedger, dbPath: dbPath, secrets: secrets
        )
        return MakeGoalState(
            goalComponents: goalComponents,
            dbPath: dbPath,
            stagedFilesStore: stagedFilesStore,
            sovereignLedger: resolvedSovereignLedger
        )
    }

    /// Prepares turns plus push fan-out so `make` stays within budget.
    /// Push rides the combined notifier from the first turn.
    private static func resolveMakePushTurns(
        secrets: SecretsManager?,
        dbPath: String,
        notifier: any SchedulerNotifier?,
        onApprovalRequested: (@Sendable (PermissionRequest) async -> Void)?,
        notificationsConfig: NotificationsConfig
    ) async throws -> (ActiveTurnTracker, WebPushComponents) {
        let activeTurns = ActiveTurnTracker()
        let notificationsBox = NotificationsConfigBox(notificationsConfig)
        let webPush = try await prepareWebPush(
            secrets: secrets, dbPath: dbPath, notifier: notifier,
            onApprovalRequested: onApprovalRequested, notificationsBox: notificationsBox
        )
        return (activeTurns, webPush)
    }

    /// Builds a context wired for live approval prompts over WebSocket.
    /// - Parameter policyStore: The one security policy store for this process.
    public static func make(
        config: ServerConfig = .default,
        conversations: ConversationManager,
        memoryEngine: MemoryEngine,
        embedder: any EmbeddingsBackend? = nil,
        permissionGate: PermissionGate,
        llm: any LLMProvider,
        systemPrompt: String? = nil,
        schedulerConfig: SchedulerConfig = .empty,
        episodesDBPath: String? = nil,
        pluginConfig: PluginConfig = PluginConfig(),
        notifier: any SchedulerNotifier? = nil,
        onApprovalRequested: (@Sendable (PermissionRequest) async -> Void)? = nil,
        containersConfig: ContainersConfig = ContainersConfig(),
        browserConfig: BrowserConfig = BrowserConfig(),
        indexCoordinator: IndexCoordinator? = nil,
        indexStore: DocIndexStore? = nil,
        llmServerURLs: [String] = [],
        engineConfig: EngineConfig = EngineConfig(),
        emailConfig: EmailConfig? = nil,
        filesConfig: FilesConfig = FilesConfig(),
        bashConfig: BashConfig = BashConfig(),
        mediaConfig: MediaConfig? = nil,
        desktopConfig: DesktopConfig = DesktopConfig(),
        securityConfig: SecurityConfig = SecurityConfig(),
        recallBudgets: RecallBudgets = RecallBudgets(),
        goalsConfig: GoalsConfig = GoalsConfig(),
        ideasConfig: IdeasConfig = IdeasConfig(),
        proactiveConfig: ProactiveConfig = ProactiveConfig(),
        heartbeatConfig: HeartbeatConfig = HeartbeatConfig(),
        auth: ServerAuth? = nil,
        fanOutConfig: FanOutConfig = FanOutConfig(),
        browserGateway: any BrowserPlaywrightGateway? = nil,
        searchTransport: any WebSearchTransport? = nil,
        fetchTransport: any WebFetchTransport? = nil,
        apiTransport: any ApiRequestTransport? = nil,
        mediaTransport: any MediaArrTransport? = nil,
        searchEnsurer: any SearXNGEnsuring? = nil,
        mediaSecrets: SecretsManager? = nil,
        secrets: SecretsManager? = nil,
        desktopCaptureBridge: any DesktopCapturing? = nil,
        desktopControlBridge: any DesktopControlling? = nil,
        runs: RunLogStore? = nil,
        hub: WSHub? = nil,
        policyStore: PolicyStore? = nil,
        workspaceConfig: WorkspaceConfig = WorkspaceConfig(),
        workspaceStore: WorkspaceStore? = nil,
        persona: PersonaConfig = PersonaConfig(),
        watchdog: BehaviorWatchdog? = nil,
        sovereignLedger: SovereignLedger? = nil,
        onboarding: any OnboardingStoring? = nil,
        notificationsConfig: NotificationsConfig = NotificationsConfig(),
        imageGenerator: any ImageGenerating? = nil,
        mediaStore: MediaStore? = nil,
        resilienceProvider: (@Sendable () async -> ResilienceSnapshot?)? = nil
    ) async throws -> ServerContext {
        // Single store plus workspace resolve first so supervisor and routes share one instance.
        let (resolvedPolicyStore, resolvedWorkspaceStore) = await resolveMakePolicyWorkspace(
            policyStore: policyStore, permissionGate: permissionGate, bashConfig: bashConfig,
            filesConfig: filesConfig, workspaceConfig: workspaceConfig, workspaceStore: workspaceStore
        )
        let services = await bootstrapServices(
            permissionGate: permissionGate,
            config: BootstrapConfig(
                scheduler: schedulerConfig, episodesDBPath: episodesDBPath, plugins: pluginConfig,
                goals: goalsConfig, ideas: ideasConfig
            ),
            llm: llm, memoryEngine: memoryEngine, runs: runs,
            hub: hub, secrets: secrets
        )
        let toolConfigs = ToolConfigs(
            email: emailConfig, files: filesConfig, bash: bashConfig,
            containers: containersConfig, browser: browserConfig, media: mediaConfig,
            desktop: desktopConfig, llmServerURLs: llmServerURLs, security: securityConfig,
            goals: goalsConfig, workspace: workspaceConfig
        )
        // Supervisor first so no gateway can boot without policy enforcement.
        let egress = try await resolveBootEgress(
            configs: toolConfigs, policyStore: resolvedPolicyStore, permissionGate: permissionGate,
            transports: BootEgressInputs(
                browserGateway: browserGateway, search: searchTransport, fetch: fetchTransport,
                api: apiTransport, media: mediaTransport, ensurer: searchEnsurer,
                mediaSecrets: mediaSecrets, secrets: secrets,
                desktopCapture: desktopCaptureBridge, desktopControl: desktopControlBridge
            )
        )
        // One artifact store per process so upload, chat, serving, and the media tools
        // all observe the same index; an injected store roots the artifact directory
        // for callers that isolate it, and the default home root serves production.
        let resolvedMediaStore = mediaStore ?? MediaStore()
        // Goal plus ledger resolve together so restarts reuse one database path.
        let goalState = try await resolveMakeGoalState(
            services: services, conversations: conversations, episodesDBPath: episodesDBPath,
            sovereignLedger: sovereignLedger, secrets: secrets
        )
        // Execution engines build before tool registration so the fan-out engine can ride the live
        // orchestrator into the fanout.run tool; engine construction is side-effect free, so the
        // earlier position changes nothing else about boot.
        let (activeTurns, webPush) = try await resolveMakePushTurns(
            secrets: secrets, dbPath: goalState.dbPath, notifier: notifier,
            onApprovalRequested: onApprovalRequested, notificationsConfig: notificationsConfig
        )
        let engines = makeExecutionEngines(args: RuntimeEngineArgs(
            conversations: conversations, bus: services.bus, llm: llm,
            systemPrompt: systemPrompt, engineConfig: engineConfig, memoryEngine: memoryEngine,
            approvals: services.approvals, permissionGate: permissionGate, embedder: embedder,
            securityConfig: securityConfig, recallBudgets: recallBudgets.clamped(), durable: services.durable,
            notifier: webPush.combinedNotifier, indexCoordinator: indexCoordinator,
            goalStore: services.goalStore, spaceStore: services.spaceStore,
            skillStore: services.skillStore, waitStore: services.waitStore,
            monitorStateStore: services.monitorStateStore, monitorReportInbox: services.monitorReportInbox,
            briefingStore: services.briefingStore, briefingPublishGate: services.briefingPublishGate,
            goalEngine: services.goalEngine, ideasEngine: services.ideasEngine,
            proactiveConfig: proactiveConfig, heartbeatConfig: heartbeatConfig, fanOutConfig: fanOutConfig,
            activeTurns: activeTurns, persona: persona, mediaStore: resolvedMediaStore
        ))
        let egressSupervisor = try await registerAllTools(ToolRegistrationArgs(
            services: services, configs: toolConfigs, transports: egress.transports,
            memoryEngine: memoryEngine, embedder: embedder, goals: goalState.goalComponents,
            stagedFiles: goalState.stagedFilesStore, workspaceStore: resolvedWorkspaceStore,
            fanOutEngine: engines.fanOutEngine, policyStore: resolvedPolicyStore,
            secrets: secrets, permissionGate: permissionGate, existingSupervisor: egress.supervisor,
            mediaStore: resolvedMediaStore, imageGenerator: imageGenerator
        ))

        let context = ServerContext(
            config: config, conversations: conversations, toolBus: services.bus,
            orchestrator: engines.orchestrator, memoryEngine: memoryEngine, embedder: embedder,
            permissionGate: permissionGate, approvals: services.approvals,
            scheduler: services.durable.scheduler, runs: services.durable.runs, hub: services.durable.hub,
            runLock: services.durable.runLock, activeTurns: activeTurns,
            steeringQueue: engines.steeringQueue, schedulerWorker: engines.schedulerWorker,
            pluginStore: services.pluginStack.store, pluginDiscovery: services.pluginStack.discovery,
            pluginConfig: pluginConfig, toolStates: services.pluginStack.states,
            containersConfig: containersConfig, filesConfig: toolConfigs.files, bashConfig: toolConfigs.bash,
            browserConfig: browserConfig, indexCoordinator: indexCoordinator, indexStore: indexStore,
            servingLLM: llm, auth: auth, browserGateway: egress.gateway,
            searchTransport: searchTransport, fetchTransport: fetchTransport, apiTransport: apiTransport,
            mediaTransport: mediaTransport, searchEnsurer: searchEnsurer, mediaSecrets: mediaSecrets,
            secrets: secrets, desktopCaptureBridge: desktopCaptureBridge,
            desktopControlBridge: desktopControlBridge, desktopConfig: desktopConfig,
            goals: services.goalStore, spaces: services.spaceStore,
            skills: services.skillStore, waits: services.waitStore,
            resilienceProvider: resilienceProvider,
            monitorStates: services.monitorStateStore, monitorReportInbox: services.monitorReportInbox,
            briefings: services.briefingStore, briefingPublishGate: services.briefingPublishGate,
            goalEngine: services.goalEngine, goalsConfig: goalsConfig,
            ideas: services.ideasStore, ideasEngine: services.ideasEngine, ideasConfig: ideasConfig,
            proactiveConfig: proactiveConfig, heartbeatConfig: heartbeatConfig, stagedFiles: goalState.stagedFilesStore, fanOut: engines.fanOutEngine,
            policyStore: resolvedPolicyStore, egressSupervisor: egressSupervisor,
            mediaConfig: toolConfigs.media, emailConfig: toolConfigs.email,
            llmServerURLs: toolConfigs.llmServerURLs, workspaceConfig: workspaceConfig,
            workspaceStore: resolvedWorkspaceStore, notifier: webPush.combinedNotifier,
            persona: persona, watchdog: watchdog, sovereignLedger: goalState.sovereignLedger,
            onboarding: onboarding ?? OnboardingStore(dbPath: goalState.dbPath),
            approvalDecisions: ApprovalDecisionLogStore(dbPath: goalState.dbPath),
            pushSubscriptions: webPush.subscriptions, webPushSender: webPush.sender,
            apnsSender: webPush.apnsSender, mediaStore: resolvedMediaStore
        )
        let apns = webPush.apnsSender
        await context.hub.setRunBroadcastHandler { await broadcastLiveActivityForRun($0, apnsSender: apns) }
        // Orphans from a prior process purged before serving: no in-flight upload can exist yet.
        // The live set unions persisted references without loading sessions, so boot
        // cannot reconcile-rewrite histories or drop unpersisted in-memory sessions.
        let bootLiveIDs = try await conversations.liveMediaIDsIncludingPersisted()
        _ = await resolvedMediaStore.sweep(liveIDs: bootLiveIDs, minimumAge: 0)
        // Await the verified-pulse wiring before serving so early tool calls
        // observe watchdog counts and goal/policy changes invalidate the
        // shared answer cache from the first turn.
        await context.wireVerifiedPulseAsync(goalEngine: services.goalEngine)
        await finalizeServerContext(context, containersConfig: containersConfig, onApprovalRequested: webPush.combinedApprovalHandler)
        return context
    }

    /// Ephemeral fallback context used if Application.runeWeaver is queried before configuration.
    public static let fallbackUnconfigured: ServerContext = {
        let gate = PermissionGate(ruleStore: InMemoryAccessRuleStore())
        let bus = ToolBus(permissionGate: gate)
        let conv = ConversationManager()
        let mem = MemoryEngine(config: MemoryConfig())
        struct FallbackDummyLLM: LLMProvider {
            let modelInfo = ModelInfo(name: "dummy", provider: "dummy", contextLength: 2048)
            func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
                AsyncStream { $0.finish() }
            }

            func embeddings(text _: [String]) async throws -> [[Float]] {
                []
            }
        }
        let steering = SteeringQueue()
        let appq = ApprovalQueue(permissionGate: gate)
        let orch = Orchestrator(
            conversations: conv,
            toolBus: bus,
            llm: FallbackDummyLLM(),
            approvalQueue: appq,
            steeringQueue: steering,
            permissionGate: gate
        )
        return ServerContext(
            conversations: conv,
            toolBus: bus,
            orchestrator: orch,
            memoryEngine: mem,
            permissionGate: gate,
            approvals: appq,
            steeringQueue: steering,
            emailConfig: nil,
            onboarding: ThrowingOnboardingStore(dbPath: ":memory:")
        )
    }()
}

/// Reclaims crash-orphaned containers once at boot so restarts never inherit leaked guests.
/// The periodic lifecycle keeps pressure bounded afterwards; only aggregate counts reach the audit trail.
private func reclaimOrphanedContainers(config: ContainersConfig, approvals: ApprovalQueue) async {
    let bootSummary = await SandboxCleaner.cleanup(config: config, approvals: approvals)
    FileSandboxAuditLog.append(bootSummary)
}

/// Installs the live approval prompt path as the backstop for direct bus executions. Broadcasts
/// each filed request and waits with a timeout, keeping the bus wiring single-sourced for boot.
/// Module-internal so boot tests can install a bounded handler; production callers take the default.
func installLiveApprovalHandler(
    bus: ToolBus,
    approvals: ApprovalQueue,
    hub: WSHub,
    workspaceStore: WorkspaceStore,
    onApprovalRequested: (@Sendable (PermissionRequest) async -> Void)?,
    decisionTimeoutSeconds: Double = ApprovalQueue.defaultDecisionTimeoutSeconds
) async {
    let handlerApprovals = approvals
    let handlerHub = hub
    let handlerWorkspace = workspaceStore
    await bus.setApprovalHandler { tool, call, toolContext in
        // Two-phase filing path: file the pending request immediately with a nil assessment so the
        // inbox renders without awaiting the model, then broadcast and wait with a timeout.
        let owningSession = toolContext.conversationID
        let bashSnapshot = (tool as? BashTool)?.bashConfig
        let workspaceSnapshot = await handlerWorkspace.root()
        let request = await handlerApprovals.fileRequest(
            tool: tool,
            call: call,
            sessionID: owningSession,
            onEnriched: { updated in
                await handlerHub.broadcastApproval(updated)
                if let onApprovalRequested {
                    await onApprovalRequested(updated)
                }
            },
            bashConfig: bashSnapshot,
            workspaceRoot: workspaceSnapshot
        )
        await handlerHub.broadcastApproval(request)
        if let onApprovalRequested {
            await onApprovalRequested(request)
        }
        // A timeout denies fail-closed while the inbox entry stays filed, so an
        // owner can still triage the request instead of the call hanging forever.
        let decision = await handlerApprovals.waitForDecision(id: request.id, timeoutSeconds: decisionTimeoutSeconds)
        return decision.approved
    }
}

/// Durable boot collaborators hydrated together so `make` carries one bundle instead of four locals.
/// Keeps scheduler hydration single-sourced while staying within the tuple arity limit.
private struct DurableServerStores: Sendable {
    /// Scheduler job registry hydrated from SQLite or the bootstrap seed.
    let scheduler: SchedulerStore
    /// Run audit trail for chat turns and scheduler firings.
    let runs: RunLogStore
    /// Live sockets receiving approval broadcasts.
    let hub: WSHub
    /// Single-flight lock for scheduler job runs within this service process.
    let runLock: SchedulerRunLock
}

/// Plugin persistence plus discovery resolved together so restarts reuse the same registry directory.
/// Bundles the registry collaborators under one name to keep toggle restores single-sourced in `make`.
private struct ResolvedPluginStack: Sendable {
    /// Durable plugin registry store tracking discovered runes.
    let store: ToolRegistryStore
    /// Durable per-tool enable/disable toggles for every registered tool.
    let states: ToolStateStore
    /// Service discovering and syncing plugins from disk.
    let discovery: PluginDiscoveryService
}

/// Loads durable scheduler and run stores off the cooperative pool so actor init never blocks on
/// SQLite. Groups the four independent boot collaborators so durable hydration stays single-sourced.
private func loadDurableServerStores(
    schedulerConfig: SchedulerConfig,
    episodesDBPath: String?,
    runs: RunLogStore? = nil,
    hub: WSHub? = nil
) async -> DurableServerStores {
    let scheduler = await SchedulerStore.load(from: schedulerConfig, dbPath: episodesDBPath)
    let resolvedRuns = if let runs {
        runs
    } else {
        await RunLogStore.load(dbPath: episodesDBPath)
    }
    let resolvedHub = hub ?? WSHub()
    return DurableServerStores(scheduler: scheduler, runs: resolvedRuns, hub: resolvedHub, runLock: SchedulerRunLock())
}

/// Resolves plugin persistence plus discovery so restarts reuse the same registry directory.
/// Runs the optional rescan against the live bus, keeping toggle restores single-sourced in `make`.
private func resolvePluginStack(
    episodesDBPath: String?,
    pluginConfig: PluginConfig,
    bus: ToolBus,
    secrets: SecretsManager? = nil,
    egressEvaluator: any EgressPolicyEvaluator? = nil
) async -> ResolvedPluginStack {
    let resolvedDBPath = episodesDBPath ?? (MemoryConfig.defaultEpisodesDBPath as NSString).expandingTildeInPath
    let pStore = ToolRegistryStore(dbPath: resolvedDBPath)
    let tStates = ToolStateStore(dbPath: resolvedDBPath)
    let pluginsURL = URL(fileURLWithPath: (pluginConfig.pluginsDir as NSString).expandingTildeInPath)
    let pDiscovery = PluginDiscoveryService(
        pluginsDirectory: pluginsURL,
        store: pStore,
        secrets: secrets,
        egressEvaluator: egressEvaluator,
        toolStates: tStates
    )
    if pluginConfig.autoRescan {
        _ = await pDiscovery.discoverAndSync(toolBus: bus)
    }
    return ResolvedPluginStack(store: pStore, states: tStates, discovery: pDiscovery)
}

/// Wires live approval prompts and restores persisted tool toggles on a built context.
private func finalizeServerContext(
    _ context: ServerContext,
    containersConfig: ContainersConfig,
    onApprovalRequested: (@Sendable (PermissionRequest) async -> Void)?
) async {
    await reclaimOrphanedContainers(config: containersConfig, approvals: context.approvals)
    await installLiveApprovalHandler(
        bus: context.toolBus,
        approvals: context.approvals,
        hub: context.hub,
        workspaceStore: context.workspaceStore,
        onApprovalRequested: onApprovalRequested
    )
    if let onApprovalRequested {
        await context.orchestrator.setOnApprovalRequested(onApprovalRequested)
    }
    // System-notice filings broadcast from inside the queue's insert hop through this hook, so a
    // settle racing a filing can never strand a phantom notice card behind a late caller-side frame.
    let noticeHub = context.hub
    await context.approvals.setOnNoticeFiled { request in
        await noticeHub.broadcastApproval(request)
    }
    // Stored toggles win over fresh registration defaults so restarts
    // restore operator intent; tools registered after `make` (builtin
    // plugins in the serve path) re-apply via `restoreToolStates`.
    await context.restoreToolStates()
    // Reconcile active goals that completed all actionable steps, so restarts
    // never leave 1/1 finished goals in active status or re-fire them on scheduled ticks.
    do {
        let reconciled = try await context.goalEngine.reconcileActiveGoalsCompletion()
        if !reconciled.isEmpty {
            for goalID in reconciled {
                do {
                    guard let goal = try await context.goals.goal(id: goalID) else { continue }
                    let steps = try await context.goals.steps(goalID: goalID)
                    await context.hub.broadcastGoal(GoalDTO(goal: goal, steps: steps))
                } catch is CancellationError {
                    break
                } catch {
                    RuneWeaverLog.server.warning("ServerContext: failed to load reconciled goal \(goalID): \(error.localizedDescription)")
                }
            }
        }
    } catch {
        RuneWeaverLog.server.warning("ServerContext: boot goal reconciliation failed: \(error.localizedDescription)")
    }
    let hub = context.hub
    await LlamaEmbeddingSupervisor.shared.setStatusHandler { status, message, error in
        await hub.broadcastEmbeddingsStatus(status: status, message: message, error: error)
    }
    if let loadedVoice = try? RuneWeaverConfig.loadDefault().voice {
        await context.voiceService.updateConfig(loadedVoice)
    }
    await context.voiceService.setStatusChangeHandler { snapshot in
        let frame = WSVoiceStatusUpdatedFrame(status: snapshot)
        if let text = encodeWSFrame(frame) {
            await hub.broadcast(text: text)
        }
    }
    // Warm fills the 60s TTL snapshot so the first dashboard poll finds slow fields cached.
    let store = context.indexStore
    Task(priority: .utility) {
        do {
            _ = try await store?.storageBreakdown()
        } catch {
            RuneWeaverLog.server.debug("ServerContext: index storage warm skipped: \(error.localizedDescription)")
        }
    }
}

/// Storage key for the shared ``ServerContext``.
private struct ServerContextKey: StorageKey {
    /// Stored context type.
    typealias Value = ServerContext
}

extension Application {
    /// Shared engine context for every route. A missing configuration logs and serves an ephemeral
    /// fallback so one misconfigured route cannot crash the process; routes needing a strict 500 use
    /// `requireRuneWeaver()` instead.
    var runeWeaver: ServerContext {
        get {
            if let context = storage[ServerContextKey.self] {
                return context
            }
            RuneWeaverLog.server.error("Application.runeWeaver: ServerContext not configured. Call configureRuneWeaver(_:context:) before serving.")
            return ServerContext.fallbackUnconfigured
        }
        set {
            storage[ServerContextKey.self] = newValue
        }
    }

    /// Strict accessor failing closed with a 500 when unconfigured.
    /// - Returns: Configured context.
    /// - Throws: 500 Abort when no context was stored.
    func requireRuneWeaver() throws -> ServerContext {
        guard let context = storage[ServerContextKey.self] else {
            RuneWeaverLog.server.error("Application.requireRuneWeaver: ServerContext not configured. Call configureRuneWeaver(_:context:) before serving.")
            throw Abort(.internalServerError, reason: "ServerContext not configured.")
        }
        return context
    }
}
