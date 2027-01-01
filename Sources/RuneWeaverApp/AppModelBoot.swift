// Rune Weaver App — Menu bar boot collaborator construction.

import Foundation
import RuneWeaverCore
import RuneWeaverLLM
import RuneWeaverServer
import RuneWeaverTools

@MainActor
extension AppModel {
    /// Resolves provider API keys at boot without logging values.
    func resolveBootAPIKeys(config: RuneWeaverConfig, secrets: SecretsManager) async -> [String: String] {
        var keysByEntry: [String: String] = [:]
        for (entryName, entry) in config.llm.providers {
            guard let envVar = entry.apiKeyEnv, !envVar.isEmpty else { continue }
            if let key = LLMProviderFactory.resolveAPIKey(explicit: nil, envVar: envVar) {
                keysByEntry[entryName] = key
            } else {
                do {
                    if let stored = try await secrets.retrieve(key: envVar) {
                        keysByEntry[entryName] = stored
                    }
                } catch is CancellationError {
                    return keysByEntry
                } catch {
                    RuneWeaverLog.app.debug("Could not retrieve stored API key for \(envVar): \(error.localizedDescription)")
                }
            }
        }
        return keysByEntry
    }

    /// Selects the active LLM provider, falling back to a dummy when none is enabled. The dummy
    /// keeps boot live so Settings can configure a provider; it never dials or stores anything.
    func selectBootProvider(config: RuneWeaverConfig, providers: [any LLMProvider]) -> any LLMProvider {
        if let chosen = LLMProviderFactory.selectProvider(named: nil, from: providers, config: config.llm) {
            return chosen
        }
        return FallbackDummyProvider()
    }

    /// Builds the memory engine sharing one document-index path with recall.
    func makeBootMemoryEngine(config: RuneWeaverConfig) -> MemoryEngine {
        if config.index.enabled {
            return MemoryEngine(
                episodesDBPath: config.memory.episodesDBPath,
                vectorDBPath: config.memory.vectorDBPath,
                docIndexDBPath: config.index.dbPath
            )
        }
        return MemoryEngine(config: config.memory)
    }

    /// Loads persisted conversations best-effort for menu-bar resume. A read failure starts fresh
    /// but is logged so missing history is never mistaken for an empty account.
    func loadBootConversations(config: RuneWeaverConfig) async -> ConversationManager {
        let conversations = ConversationManager(episodesDBPath: config.memory.episodesDBPath)
        do {
            try await conversations.loadAll()
        } catch {
            RuneWeaverLog.app.warning("[RuneWeaverApp] Could not load conversation history; starting fresh: \(error)")
        }
        return conversations
    }

    /// Shares one embeddings backend across memory tools and served recall. Nil keeps keyword-only
    /// behavior when vectors are disabled, matching the CLI ranking path.
    func makeBootEmbedder(config: RuneWeaverConfig, providers: [any LLMProvider]) -> any EmbeddingsBackend? {
        EmbeddingsBackendFactory.makeBackend(
            memoryEmbeddingBackend: config.memory.embeddingBackend,
            router: LLMRouter(providers: providers)
        )
    }

    /// Encapsulates collaborators assembled during menu bar server boot.
    struct BootPipeline {
        let config: RuneWeaverConfig
        let bindConfig: ServerConfig
        let auth: ServerAuth?
        let secrets: SecretsManager
        let selectedProvider: any LLMProvider
        let memoryEngine: MemoryEngine
        let conversations: ConversationManager
        let embedder: any EmbeddingsBackend?
        let runs: RunLogStore
        let hub: WSHub
        let indexComponents: ServerIndexComponents?
        let permissionGate: PermissionGate
        let effectiveSystemPrompt: String
        /// The one security policy store for this process, shared by the
        /// served egress supervisor and the settings policy routes.
        let policyStore: PolicyStore
        /// Boot-built image-generation client, or nil when no provider opts in.
        let imageGenerator: any ImageGenerating?
    }

    /// Builds the permission gate and served prompt from the live registry so served turns see
    /// every registered tool including discovered runes.
    func buildGateAndSystemPrompt(
        plugins: [any Tool],
        config: RuneWeaverConfig
    ) async -> (PermissionGate, String) {
        let episodesDB = (config.memory.episodesDBPath as NSString).expandingTildeInPath
        let ruleStore = SQLiteAccessRuleStore(dbPath: episodesDB)
        let permissionGate = await PermissionGate.load(
            ruleStore: ruleStore,
            pluginsDir: URL(fileURLWithPath: (config.plugins.pluginsDir as NSString).expandingTildeInPath)
        )
        await permissionGate.updateBashConfig(config.bash)
        // The write posture is decided ahead of the tool, so the live `[files]`
        // policy reaches the gate here: a saved write mode or path rule changes
        // which writes stage, apply live, or park.
        await permissionGate.updateFilesConfig(config.files)
        await permissionGate.startPeriodicCleanup()
        let previewBus = ToolBus(permissionGate: permissionGate)
        // Capabilities in the shared ships-disabled set arrive disabled here like
        // every other boot path; stored rows restore operator intent right after,
        // so the preview prompt never advertises a tool the toggle has not enabled.
        let shipsDisabled = BuiltinToolPlugins.shipsDisabledToolNames
        for tool in plugins {
            await previewBus.register(tool: tool, isEnabled: !shipsDisabled.contains(tool.name))
        }
        let previewPluginsURL = URL(fileURLWithPath: (config.plugins.pluginsDir as NSString).expandingTildeInPath)
        let previewStore = ToolRegistryStore(dbPath: (config.memory.episodesDBPath as NSString).expandingTildeInPath)
        let previewDiscovery = PluginDiscoveryService(pluginsDirectory: previewPluginsURL, store: previewStore)
        await previewDiscovery.discoverAndSync(toolBus: previewBus)
        let stored = await ToolStateStore(dbPath: episodesDB).loadAll()
        for (name, enabled) in stored {
            if enabled {
                await previewBus.enableTool(named: name)
            } else {
                await previewBus.disableTool(named: name)
            }
        }
        let effectiveSystemPrompt = await SystemPromptComposer.resolve(
            flag: nil,
            toolBus: previewBus,
            persona: config.persona
        )
        return (permissionGate, effectiveSystemPrompt)
    }

    /// Assembles the boot pipeline collaborators.
    func buildBootPipeline(
        config: RuneWeaverConfig,
        bindConfig: ServerConfig,
        auth: ServerAuth?
    ) async -> BootPipeline {
        let secrets = SecretsManager()
        let keysByEntry = await resolveBootAPIKeys(config: config, secrets: secrets)
        let providers = LLMProviderFactory.makeProviders(from: config.llm, apiKeysByEntry: keysByEntry)
        // Generation selection is boot truth; this client is never rebuilt on a settings save.
        let imageGenerator = LLMProviderFactory.makeImageGenerationClient(from: config.llm, apiKeysByEntry: keysByEntry)
        let selectedProvider = selectBootProvider(config: config, providers: providers)
        let memoryEngine = makeBootMemoryEngine(config: config)
        let conversations = await loadBootConversations(config: config)
        let embedder = makeBootEmbedder(config: config, providers: providers)
        let makeEmbeddingsBackend: @Sendable () -> any EmbeddingsBackend? =
            EmbeddingsBackendFactory.makePoolFactory(
                memoryEmbeddingBackend: config.memory.embeddingBackend,
                providers: providers
            )
        // Own the run store plus socket hub here so the index reporter writes into the same
        // instances the status probe reads and the sockets fan out from; a manual run then leaves
        // one start row updated in place by its completion instead of vanishing.
        let runs = await RunLogStore.load(dbPath: config.memory.episodesDBPath)
        let hub = WSHub()
        let indexComponents = ServerIndexBoot.makeComponents(
            config: config,
            runs: runs,
            hub: hub,
            embedder: embedder,
            makeEmbeddingsBackend: makeEmbeddingsBackend,
            notifier: notificationManager
        )
        let goalStore = GoalStore(dbPath: config.memory.episodesDBPath)
        let goalEngine = GoalEngine(store: goalStore, llm: selectedProvider, config: config.goals)
        let agentWorkspace = WorkspaceStore(config: config.workspace)
        // The send tool learns confirmed name-to-handle mappings here, in the
        // same shared episodes database as goals and run history.
        let recipientAliasStore = RecipientAliasStore(dbPath: config.memory.episodesDBPath)
        // One policy store per process, loaded before the registry builds, so
        // the served egress supervisor and the settings policy routes share
        // one instance and an HTTP policy write applies without a restart.
        let policyStore = await PolicyStore.makeLoaded(
            injected: nil
        )
        let plugins: [any Tool]
        do {
            plugins = try await BuiltinToolPlugins.makeAllTools(
                config: config,
                memoryEngine: memoryEngine,
                embedder: embedder,
                mediaSecrets: secrets,
                secrets: secrets,
                goalEngine: goalEngine,
                goalStore: goalStore,
                goalConversations: conversations,
                policyStore: policyStore,
                recipientAliasStore: recipientAliasStore,
                workspaceStore: agentWorkspace
            )
        } catch {
            // Fail-closed boot: a policy that cannot be verified means no supervised registry
            // exists, so the engine never starts and the process exits nonzero rather than ever
            // serving a supervisor-less `api.request`.
            let reason = error.localizedDescription
            RuneWeaverLog.app.error("Security policy rejected at boot: \(reason)")
            exit(1)
        }
        let (permissionGate, effectiveSystemPrompt) = await buildGateAndSystemPrompt(
            plugins: plugins,
            config: config
        )
        return BootPipeline(
            config: config,
            bindConfig: bindConfig,
            auth: auth,
            secrets: secrets,
            selectedProvider: selectedProvider,
            memoryEngine: memoryEngine,
            conversations: conversations,
            embedder: embedder,
            runs: runs,
            hub: hub,
            indexComponents: indexComponents,
            permissionGate: permissionGate,
            effectiveSystemPrompt: effectiveSystemPrompt,
            policyStore: policyStore,
            imageGenerator: imageGenerator
        )
    }

    /// Constructs the live ServerContext from the assembled boot pipeline.
    func makeBootServerContext(pipeline: BootPipeline) async throws -> ServerContext {
        let appLLMOrigins = LLMOrigins.serverURLs(from: pipeline.config.llm)
        let context = try await ServerContext.make(
            config: pipeline.bindConfig,
            conversations: pipeline.conversations,
            memoryEngine: pipeline.memoryEngine,
            embedder: pipeline.embedder,
            permissionGate: pipeline.permissionGate,
            llm: pipeline.selectedProvider,
            systemPrompt: pipeline.effectiveSystemPrompt,
            schedulerConfig: pipeline.config.scheduler,
            episodesDBPath: pipeline.config.memory.episodesDBPath,
            pluginConfig: pipeline.config.plugins,
            notifier: notificationManager,
            onApprovalRequested: { [weak self] req in
                await self?.notificationManager.postApprovalAttention(req)
                await self?.refreshPendingApprovals()
            },
            containersConfig: pipeline.config.containers,
            browserConfig: pipeline.config.browser,
            indexCoordinator: pipeline.indexComponents?.coordinator,
            indexStore: pipeline.indexComponents?.store,
            llmServerURLs: appLLMOrigins,
            engineConfig: pipeline.config.engine,
            emailConfig: pipeline.config.email,
            filesConfig: pipeline.config.files,
            bashConfig: pipeline.config.bash,
            mediaConfig: pipeline.config.media,
            desktopConfig: pipeline.config.desktop,
            securityConfig: pipeline.config.security,
            recallBudgets: pipeline.config.memory.recallBudgets,
            goalsConfig: pipeline.config.goals,
            ideasConfig: pipeline.config.ideas,
            proactiveConfig: pipeline.config.proactive,
            heartbeatConfig: pipeline.config.heartbeat,
            auth: pipeline.auth,
            mediaSecrets: pipeline.secrets,
            secrets: pipeline.secrets,
            runs: pipeline.runs,
            hub: pipeline.hub,
            policyStore: pipeline.policyStore,
            workspaceConfig: pipeline.config.workspace,
            persona: pipeline.config.persona,
            notificationsConfig: pipeline.config.notifications,
            imageGenerator: pipeline.imageGenerator,
            resilienceProvider: { [weak self] in
                await MainActor.run { self?.resilienceSnapshot() }
            }
        )
        // The boot pipeline reporter carries desktop-only alerts; swap in the combined
        // notifier so index failures push too while keeping one coordinator for worker and routes.
        if context.indexCoordinator != nil {
            let reporter = ServerIndexBoot.makeReporterWithNotifier(runs: context.runs, hub: context.hub, notifier: context.notifier)
            await context.indexCoordinator?.setReporter(reporter)
        }
        return context
    }
}
