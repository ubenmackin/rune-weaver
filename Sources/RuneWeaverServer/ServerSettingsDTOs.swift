// Rune Weaver Server — Settings REST DTOs.

import Foundation
import RuneWeaverCore
import Vapor

/// Settings snapshot for `GET /settings` and `PUT /settings`.
public struct SettingsResponse: Content, Equatable {
    public let engineName: String
    public let logLevel: String
    public let compactionThresholdPercent: Int
    public let maxToolIterations: Int
    /// Default tool iterations for scheduled runs (`[scheduler] max_tool_iterations`).
    public let schedulerMaxToolIterations: Int
    public let defaultProvider: String
    public let fallbackProvider: String?
    public let providers: [String: ProviderConfig]
    public let memoryVectorDBPath: String
    public let memoryEpisodesDBPath: String
    public let memoryEmbeddingModel: String
    public let memoryEmbeddingBackend: String
    /// Maximum hits fetched per recall tier before merging (`[memory] recall_per_tier_limit`).
    public let memoryRecallPerTierLimit: Int
    /// Maximum hits injected as system context on one auto turn (`[memory] recall_auto_limit`).
    public let memoryRecallAutoLimit: Int
    /// Minimum calibrated score for an injected recall hit (`[memory] recall_threshold`).
    public let memoryRecallThreshold: Double
    /// Maximum characters for the injected recall block (`[memory] recall_max_chars`).
    public let memoryRecallMaxChars: Int
    /// Maximum characters kept per hit before ellipsis truncation (`[memory] recall_per_hit_chars`).
    public let memoryRecallPerHitChars: Int
    /// Widening factor for the document candidate pool (`[memory] recall_doc_pool_multiplier`):
    /// `pool = clamped * multiplier` drives the vector leg's read width `min(max(pool * 10, 500),
    /// maxPerTierResults)` and the keyword leg mirrors it.
    public let memoryRecallDocPoolMultiplier: Int
    /// Weight mapping episodic rank scores onto the shared recall scale (`[memory] recall_episodic_weight`).
    public let memoryRecallEpisodicWeight: Double
    public let voiceSTTProvider: String
    public let voiceWhisperModel: String
    public let voiceTTSProvider: String
    public let voiceTTSVoice: String
    public let voiceTTSSpeed: Double
    public let voiceLanguage: String
    public let voiceAutoBootstrap: Bool
    public let voiceIdleUnloadSeconds: Int
    /// Unified container runtime policy from `[containers]`.
    public let containers: ContainersConfig
    public let filesDenyPatterns: [String]
    public let filesAllowRoots: [String]
    public let filesRequireApprovalOnDeny: Bool
    /// Forced `files.write` posture from `[files] write_mode` (`model`, `staged`, or `live`).
    public let filesWriteMode: String
    /// Per-path write postures from `[files] write_path_rules`, evaluated above
    /// the global write mode with the longest matching rule winning.
    public let filesWritePathRules: [FilesWritePathRule]
    public let browserSearxngURL: String
    public let browserSearchTimeoutSeconds: Int
    public let browserMaxResults: Int
    public let browserTimeoutSeconds: Int
    public let browserFetchTimeoutSeconds: Int
    public let searchSearxngURL: String
    public let searchTimeoutSeconds: Int
    public let searchMaxResults: Int
    public let emailAccounts: [EmailAccount]
    public let pluginsDir: String
    public let pluginsMarketplaceIndexURL: String
    public let pluginsAutoRescan: Bool
    public let media: MediaConfig
    /// Local background indexer policy.
    public let index: IndexConfig
    /// macOS desktop vision and gated control policy.
    public let desktop: DesktopConfig
    /// Granular shell execution policy.
    public let bash: BashConfig
    /// Scratch workspace quotas and temp retention bounding shell turns.
    public let workspace: WorkspaceConfig
    /// Steady long-horizon pursuit policy.
    public let goals: GoalsConfig
    /// Interruption policy for background scheduler and goal turns.
    public let proactive: ProactiveConfig
    /// Per-type interruption preferences from `[notifications]`.
    public let notifications: NotificationsConfig
    /// Opt-in proactive heartbeat policy from `[heartbeat]`.
    public let heartbeat: HeartbeatConfig
    /// Proactive Wayfinder suggestion policy.
    public let ideas: IdeasConfig
    /// Parallel worker fan-out policy backing `fanout.run`.
    public let fanout: FanOutConfig
    /// Owner-facing assistant persona from `[persona]`.
    public let persona: PersonaConfig
    /// HTTP bind interface from `[server] hostname`. Changing it needs a restart
    /// because the socket and the Host gate are fixed at boot.
    public let serverHostname: String
    /// HTTP bind port from `[server] port`. Changing it needs a restart.
    public let serverPort: Int
    /// Exact-only extra Host entries from `[server] allowed_hosts`, lowercased
    /// and port-stripped. Changing them needs a restart.
    public let serverAllowedHosts: [String]
    public let configPath: String
    /// Whether the saved values need a restart to take effect. True when the
    /// request carried bind-affecting `[server]` keys; the route never
    /// live-reloads the socket or the middleware set.
    public let requiresRestart: Bool

    public init(config: RuneWeaverConfig, configPath: String, requiresRestart: Bool = false) {
        self.engineName = config.engine.name
        self.logLevel = config.engine.logLevel
        self.compactionThresholdPercent = config.engine.compactionThresholdPercent
        self.maxToolIterations = config.engine.maxToolIterations
        self.schedulerMaxToolIterations = config.scheduler.defaultMaxToolIterations
        self.defaultProvider = config.llm.defaultProvider
        self.fallbackProvider = config.llm.fallbackProvider
        self.providers = config.llm.providers
        self.memoryVectorDBPath = config.memory.vectorDBPath
        self.memoryEpisodesDBPath = config.memory.episodesDBPath
        self.memoryEmbeddingModel = config.memory.embeddingModel
        self.memoryEmbeddingBackend = config.memory.embeddingBackend
        self.memoryRecallPerTierLimit = config.memory.recallBudgets.perTierLimit
        self.memoryRecallAutoLimit = config.memory.recallBudgets.autoLimit
        self.memoryRecallThreshold = config.memory.recallBudgets.threshold
        self.memoryRecallMaxChars = config.memory.recallBudgets.maxChars
        self.memoryRecallPerHitChars = config.memory.recallBudgets.perHitChars
        self.memoryRecallDocPoolMultiplier = config.memory.recallBudgets.docPoolMultiplier
        self.memoryRecallEpisodicWeight = config.memory.recallBudgets.episodicWeight
        self.voiceSTTProvider = config.voice.sttProvider
        self.voiceWhisperModel = config.voice.whisperModel
        self.voiceTTSProvider = config.voice.ttsProvider
        self.voiceTTSVoice = config.voice.ttsVoice
        self.voiceTTSSpeed = config.voice.ttsSpeed
        self.voiceLanguage = config.voice.language
        self.voiceAutoBootstrap = config.voice.autoBootstrap
        self.voiceIdleUnloadSeconds = config.voice.idleUnloadSeconds
        self.containers = config.containers
        self.filesDenyPatterns = config.files.denyPatterns
        self.filesAllowRoots = config.files.allowRoots
        self.filesRequireApprovalOnDeny = config.files.requireApprovalOnDeny
        self.filesWriteMode = config.files.writeMode.rawValue
        self.filesWritePathRules = config.files.writePathRules
        self.browserSearxngURL = config.browser.searxngURL
        self.browserSearchTimeoutSeconds = config.browser.searchTimeoutSeconds
        self.browserMaxResults = config.browser.maxResults
        self.browserTimeoutSeconds = config.browser.timeoutSeconds
        self.browserFetchTimeoutSeconds = config.browser.fetchTimeoutSeconds
        self.searchSearxngURL = config.browser.searxngURL
        self.searchTimeoutSeconds = config.browser.searchTimeoutSeconds
        self.searchMaxResults = config.browser.maxResults
        self.emailAccounts = config.email.accounts
        self.pluginsDir = config.plugins.pluginsDir
        self.pluginsMarketplaceIndexURL = config.plugins.marketplaceIndexURL
        self.pluginsAutoRescan = config.plugins.autoRescan
        self.media = config.media
        self.index = config.index
        self.desktop = config.desktop
        self.bash = config.bash
        self.workspace = config.workspace
        self.goals = config.goals
        self.proactive = config.proactive
        self.notifications = config.notifications
        self.heartbeat = config.heartbeat
        self.ideas = config.ideas
        self.fanout = config.fanOut
        self.persona = config.persona
        self.serverHostname = config.server.hostname
        self.serverPort = config.server.port
        self.serverAllowedHosts = config.server.allowedHosts
        self.configPath = configPath
        self.requiresRestart = requiresRestart
    }

    private enum CodingKeys: String, CodingKey {
        case engineName
        case logLevel
        case compactionThresholdPercent
        case maxToolIterations
        case schedulerMaxToolIterations
        case defaultProvider
        case fallbackProvider
        case providers
        case memoryVectorDBPath
        case memoryEpisodesDBPath
        case memoryEmbeddingModel
        case memoryEmbeddingBackend
        case memoryRecallPerTierLimit
        case memoryRecallAutoLimit
        case memoryRecallThreshold
        case memoryRecallMaxChars
        case memoryRecallPerHitChars
        case memoryRecallDocPoolMultiplier
        case memoryRecallEpisodicWeight
        case voiceSTTProvider
        case voiceWhisperModel
        case voiceTTSProvider
        case voiceTTSVoice
        case voiceTTSSpeed
        case voiceLanguage
        case voiceAutoBootstrap
        case voiceIdleUnloadSeconds
        case containers
        case filesDenyPatterns
        case filesAllowRoots
        case filesRequireApprovalOnDeny
        case filesWriteMode
        case filesWritePathRules
        case browserSearxngURL
        case browserSearchTimeoutSeconds
        case browserMaxResults
        case browserTimeoutSeconds
        case browserFetchTimeoutSeconds
        case searchSearxngURL
        case searchTimeoutSeconds
        case searchMaxResults
        case emailAccounts
        case pluginsDir
        case pluginsMarketplaceIndexURL
        case pluginsAutoRescan
        case media
        case index
        case desktop
        case bash
        case workspace
        case goals
        case proactive
        case notifications
        case heartbeat
        case ideas
        case fanout
        case persona
        case serverHostname
        case serverPort
        case serverAllowedHosts
        case configPath
        case requiresRestart
    }

    /// Decodes tolerantly so payloads from engines that predate an additive settings key still
    /// parse: the key falls back to its documented default — the `[server]` bind fields to the
    /// loopback defaults, `requiresRestart` to false, and `logLevel` to the engine's documented.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        engineName = try container.decode(String.self, forKey: .engineName)
        logLevel = try container.decodeIfPresent(String.self, forKey: .logLevel) ?? "info"
        compactionThresholdPercent = try container.decodeIfPresent(Int.self, forKey: .compactionThresholdPercent) ?? 80
        maxToolIterations = try container.decodeIfPresent(Int.self, forKey: .maxToolIterations) ?? 10
        schedulerMaxToolIterations = try container.decodeIfPresent(Int.self, forKey: .schedulerMaxToolIterations) ?? 25
        defaultProvider = try container.decode(String.self, forKey: .defaultProvider)
        fallbackProvider = try container.decodeIfPresent(String.self, forKey: .fallbackProvider)
        providers = try container.decodeIfPresent([String: ProviderConfig].self, forKey: .providers) ?? [:]
        memoryVectorDBPath = try container.decodeIfPresent(String.self, forKey: .memoryVectorDBPath) ?? ""
        memoryEpisodesDBPath = try container.decodeIfPresent(String.self, forKey: .memoryEpisodesDBPath) ?? ""
        memoryEmbeddingModel = try container.decodeIfPresent(String.self, forKey: .memoryEmbeddingModel) ?? ""
        memoryEmbeddingBackend = try container.decodeIfPresent(String.self, forKey: .memoryEmbeddingBackend) ?? MemoryConfig.embeddingBackendLocal
        memoryRecallPerTierLimit = try container.decodeIfPresent(Int.self, forKey: .memoryRecallPerTierLimit) ?? RecallBudgets.defaultPerTierLimit
        memoryRecallAutoLimit = try container.decodeIfPresent(Int.self, forKey: .memoryRecallAutoLimit) ?? RecallBudgets.defaultAutoLimit
        memoryRecallThreshold = try container.decodeIfPresent(Double.self, forKey: .memoryRecallThreshold) ?? RecallBudgets.defaultThreshold
        memoryRecallMaxChars = try container.decodeIfPresent(Int.self, forKey: .memoryRecallMaxChars) ?? RecallBudgets.defaultMaxChars
        memoryRecallPerHitChars = try container.decodeIfPresent(Int.self, forKey: .memoryRecallPerHitChars) ?? RecallBudgets.defaultPerHitChars
        memoryRecallDocPoolMultiplier = try container.decodeIfPresent(
            Int.self,
            forKey: .memoryRecallDocPoolMultiplier
        ) ?? RecallBudgets.defaultDocPoolMultiplier
        memoryRecallEpisodicWeight = try container.decodeIfPresent(Double.self, forKey: .memoryRecallEpisodicWeight) ?? RecallBudgets.defaultEpisodicWeight
        voiceSTTProvider = try container.decodeIfPresent(String.self, forKey: .voiceSTTProvider) ?? ""
        voiceWhisperModel = try container.decodeIfPresent(String.self, forKey: .voiceWhisperModel) ?? ""
        voiceTTSProvider = try container.decodeIfPresent(String.self, forKey: .voiceTTSProvider) ?? ""
        voiceTTSVoice = try container.decodeIfPresent(String.self, forKey: .voiceTTSVoice) ?? ""
        voiceTTSSpeed = try container.decodeIfPresent(Double.self, forKey: .voiceTTSSpeed) ?? VoiceConfig.defaultTTSSpeed
        voiceLanguage = try container.decodeIfPresent(String.self, forKey: .voiceLanguage) ?? "auto"
        voiceAutoBootstrap = try container.decodeIfPresent(Bool.self, forKey: .voiceAutoBootstrap) ?? true
        voiceIdleUnloadSeconds = try container.decodeIfPresent(Int.self, forKey: .voiceIdleUnloadSeconds) ?? VoiceConfig.defaultIdleUnloadSeconds
        // Absent containers keeps the documented bounds so payloads written
        // before the `[containers]` surface existed still decode instead of
        // failing the settings fetch, mirroring the workspace tolerance.
        containers = try container.decodeIfPresent(ContainersConfig.self, forKey: .containers) ?? ContainersConfig()
        filesDenyPatterns = try container.decodeIfPresent([String].self, forKey: .filesDenyPatterns) ?? []
        filesAllowRoots = try container.decodeIfPresent([String].self, forKey: .filesAllowRoots) ?? []
        filesRequireApprovalOnDeny = try container.decodeIfPresent(Bool.self, forKey: .filesRequireApprovalOnDeny) ?? true
        filesWriteMode = try container.decodeIfPresent(String.self, forKey: .filesWriteMode) ?? "model"
        filesWritePathRules = try container.decodeIfPresent([FilesWritePathRule].self, forKey: .filesWritePathRules)
            ?? FilesWritePathRule.defaultRules
        browserSearxngURL = try container.decodeIfPresent(String.self, forKey: .browserSearxngURL) ?? ""
        browserSearchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserSearchTimeoutSeconds) ?? 10
        browserMaxResults = try container.decodeIfPresent(Int.self, forKey: .browserMaxResults) ?? 10
        browserTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserTimeoutSeconds) ?? BrowserConfig.defaultTimeoutSeconds
        browserFetchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserFetchTimeoutSeconds) ?? BrowserConfig.defaultFetchTimeoutSeconds
        searchSearxngURL = try container.decodeIfPresent(String.self, forKey: .searchSearxngURL) ?? browserSearxngURL
        searchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .searchTimeoutSeconds) ?? browserSearchTimeoutSeconds
        searchMaxResults = try container.decodeIfPresent(Int.self, forKey: .searchMaxResults) ?? browserMaxResults
        emailAccounts = try container.decodeIfPresent([EmailAccount].self, forKey: .emailAccounts) ?? []
        pluginsDir = try container.decodeIfPresent(String.self, forKey: .pluginsDir) ?? ""
        pluginsMarketplaceIndexURL = try container.decodeIfPresent(String.self, forKey: .pluginsMarketplaceIndexURL) ?? ""
        pluginsAutoRescan = try container.decodeIfPresent(Bool.self, forKey: .pluginsAutoRescan) ?? true
        media = try container.decodeIfPresent(MediaConfig.self, forKey: .media) ?? MediaConfig()
        index = try container.decodeIfPresent(IndexConfig.self, forKey: .index) ?? IndexConfig()
        desktop = try container.decodeIfPresent(DesktopConfig.self, forKey: .desktop) ?? DesktopConfig()
        bash = try container.decodeIfPresent(BashConfig.self, forKey: .bash) ?? BashConfig()
        // Absent workspace keeps the stock scratch quotas so payloads written
        // before the `[workspace]` surface existed still decode instead of
        // failing the settings fetch, mirroring the persona tolerance below.
        workspace = try container.decodeIfPresent(WorkspaceConfig.self, forKey: .workspace) ?? WorkspaceConfig()
        goals = try container.decodeIfPresent(GoalsConfig.self, forKey: .goals) ?? GoalsConfig()
        proactive = try container.decodeIfPresent(ProactiveConfig.self, forKey: .proactive) ?? ProactiveConfig()
        // Absent notifications keep every interruption surfacing so payloads
        // written before the `[notifications]` surface existed still decode.
        notifications = try container.decodeIfPresent(NotificationsConfig.self, forKey: .notifications) ?? NotificationsConfig()
        heartbeat = try container.decodeIfPresent(HeartbeatConfig.self, forKey: .heartbeat) ?? HeartbeatConfig()
        ideas = try container.decodeIfPresent(IdeasConfig.self, forKey: .ideas) ?? IdeasConfig()
        fanout = try container.decodeIfPresent(FanOutConfig.self, forKey: .fanout) ?? FanOutConfig()
        // Absent persona keeps the stock identity so payloads written before
        // the `[persona]` surface existed still decode instead of failing the
        // settings fetch, mirroring the config document's own tolerance.
        persona = try container.decodeIfPresent(PersonaConfig.self, forKey: .persona) ?? PersonaConfig()
        serverHostname = try container.decodeIfPresent(String.self, forKey: .serverHostname) ?? ServerEndpointConfig.defaultHostname
        serverPort = try container.decodeIfPresent(Int.self, forKey: .serverPort) ?? ServerEndpointConfig.defaultPort
        serverAllowedHosts = try container.decodeIfPresent([String].self, forKey: .serverAllowedHosts) ?? []
        configPath = try container.decodeIfPresent(String.self, forKey: .configPath) ?? ""
        requiresRestart = try container.decodeIfPresent(Bool.self, forKey: .requiresRestart) ?? false
    }

    /// Encodes every field including the bind keys so newer dashboards can rely
    /// on their presence without falling back to defaults.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(engineName, forKey: .engineName)
        try container.encode(logLevel, forKey: .logLevel)
        try container.encode(compactionThresholdPercent, forKey: .compactionThresholdPercent)
        try container.encode(maxToolIterations, forKey: .maxToolIterations)
        try container.encode(schedulerMaxToolIterations, forKey: .schedulerMaxToolIterations)
        try container.encode(defaultProvider, forKey: .defaultProvider)
        try container.encodeIfPresent(fallbackProvider, forKey: .fallbackProvider)
        try container.encode(providers, forKey: .providers)
        try container.encode(memoryVectorDBPath, forKey: .memoryVectorDBPath)
        try container.encode(memoryEpisodesDBPath, forKey: .memoryEpisodesDBPath)
        try container.encode(memoryEmbeddingModel, forKey: .memoryEmbeddingModel)
        try container.encode(memoryEmbeddingBackend, forKey: .memoryEmbeddingBackend)
        try container.encode(memoryRecallPerTierLimit, forKey: .memoryRecallPerTierLimit)
        try container.encode(memoryRecallAutoLimit, forKey: .memoryRecallAutoLimit)
        try container.encode(memoryRecallThreshold, forKey: .memoryRecallThreshold)
        try container.encode(memoryRecallMaxChars, forKey: .memoryRecallMaxChars)
        try container.encode(memoryRecallPerHitChars, forKey: .memoryRecallPerHitChars)
        try container.encode(memoryRecallDocPoolMultiplier, forKey: .memoryRecallDocPoolMultiplier)
        try container.encode(memoryRecallEpisodicWeight, forKey: .memoryRecallEpisodicWeight)
        try container.encode(voiceSTTProvider, forKey: .voiceSTTProvider)
        try container.encode(voiceWhisperModel, forKey: .voiceWhisperModel)
        try container.encode(voiceTTSProvider, forKey: .voiceTTSProvider)
        try container.encode(voiceTTSVoice, forKey: .voiceTTSVoice)
        try container.encode(voiceTTSSpeed, forKey: .voiceTTSSpeed)
        try container.encode(voiceLanguage, forKey: .voiceLanguage)
        try container.encode(voiceAutoBootstrap, forKey: .voiceAutoBootstrap)
        try container.encode(voiceIdleUnloadSeconds, forKey: .voiceIdleUnloadSeconds)
        try container.encode(containers, forKey: .containers)
        try container.encode(filesDenyPatterns, forKey: .filesDenyPatterns)
        try container.encode(filesAllowRoots, forKey: .filesAllowRoots)
        try container.encode(filesRequireApprovalOnDeny, forKey: .filesRequireApprovalOnDeny)
        try container.encode(filesWriteMode, forKey: .filesWriteMode)
        try container.encode(filesWritePathRules, forKey: .filesWritePathRules)
        try container.encode(browserSearxngURL, forKey: .browserSearxngURL)
        try container.encode(browserSearchTimeoutSeconds, forKey: .browserSearchTimeoutSeconds)
        try container.encode(browserMaxResults, forKey: .browserMaxResults)
        try container.encode(browserTimeoutSeconds, forKey: .browserTimeoutSeconds)
        try container.encode(browserFetchTimeoutSeconds, forKey: .browserFetchTimeoutSeconds)
        try container.encode(searchSearxngURL, forKey: .searchSearxngURL)
        try container.encode(searchTimeoutSeconds, forKey: .searchTimeoutSeconds)
        try container.encode(searchMaxResults, forKey: .searchMaxResults)
        try container.encode(emailAccounts, forKey: .emailAccounts)
        try container.encode(pluginsDir, forKey: .pluginsDir)
        try container.encode(pluginsMarketplaceIndexURL, forKey: .pluginsMarketplaceIndexURL)
        try container.encode(pluginsAutoRescan, forKey: .pluginsAutoRescan)
        try container.encode(media, forKey: .media)
        try container.encode(index, forKey: .index)
        try container.encode(desktop, forKey: .desktop)
        try container.encode(bash, forKey: .bash)
        try container.encode(workspace, forKey: .workspace)
        try container.encode(goals, forKey: .goals)
        try container.encode(proactive, forKey: .proactive)
        try container.encode(notifications, forKey: .notifications)
        try container.encode(heartbeat, forKey: .heartbeat)
        try container.encode(ideas, forKey: .ideas)
        try container.encode(fanout, forKey: .fanout)
        try container.encode(persona, forKey: .persona)
        try container.encode(serverHostname, forKey: .serverHostname)
        try container.encode(serverPort, forKey: .serverPort)
        try container.encode(serverAllowedHosts, forKey: .serverAllowedHosts)
        try container.encode(configPath, forKey: .configPath)
        try container.encode(requiresRestart, forKey: .requiresRestart)
    }
}

/// Request payload to update settings via `PUT /settings`.
/// Accepts both `browser*` (canonical) and `search*` (dashboard alias) keys;
/// the canonical key wins when both are present so either contract writes.
public struct UpdateSettingsRequest: Content, Equatable {
    public let engineName: String?
    public let logLevel: String?
    public let compactionThresholdPercent: Int?
    public let maxToolIterations: Int?
    public let defaultProvider: String?
    public let fallbackProvider: String?
    public let providers: [String: ProviderConfig]?
    public let memoryVectorDBPath: String?
    public let memoryEpisodesDBPath: String?
    public let memoryEmbeddingModel: String?
    public let memoryEmbeddingBackend: String?
    /// Per-tier fetch cap override for `[memory] recall_per_tier_limit`. Nil preserves the stored value.
    public let memoryRecallPerTierLimit: Int?
    /// Auto-injection cap override for `[memory] recall_auto_limit`. Nil preserves the stored value.
    public let memoryRecallAutoLimit: Int?
    /// Score floor override for `[memory] recall_threshold`. Nil preserves the stored value.
    public let memoryRecallThreshold: Double?
    /// Recall block budget override for `[memory] recall_max_chars`. Nil preserves the stored value.
    public let memoryRecallMaxChars: Int?
    /// Per-hit truncation override for `[memory] recall_per_hit_chars`. Nil preserves the stored value.
    public let memoryRecallPerHitChars: Int?
    /// Document pool widening override for `[memory] recall_doc_pool_multiplier`. Nil preserves the stored value.
    public let memoryRecallDocPoolMultiplier: Int?
    /// Episodic tier weight override for `[memory] recall_episodic_weight`. Nil preserves the stored value.
    public let memoryRecallEpisodicWeight: Double?
    public let voiceSTTProvider: String?
    public let voiceWhisperModel: String?
    public let voiceTTSProvider: String?
    public let voiceTTSVoice: String?
    public let voiceTTSSpeed: Double?
    public let voiceLanguage: String?
    public let voiceAutoBootstrap: Bool?
    public let voiceIdleUnloadSeconds: Int?
    /// Partial containers patch; a nil patch preserves the stored `[containers]` section.
    public let containers: ContainersSettingsUpdate?
    public let filesDenyPatterns: [String]?
    public let filesAllowRoots: [String]?
    public let filesRequireApprovalOnDeny: Bool?
    /// Forced `files.write` posture override (`model`, `staged`, or `live`). Nil preserves the stored value.
    public let filesWriteMode: String?
    /// Per-path write posture patch for `[files] write_path_rules`. A present
    /// list replaces the stored rules wholesale, including an explicit empty
    /// one that opts every path out; nil preserves the stored entries.
    public let filesWritePathRules: [FilesWritePathRule]?
    public let browserSearxngURL: String?
    public let browserSearchTimeoutSeconds: Int?
    public let browserMaxResults: Int?
    public let browserTimeoutSeconds: Int?
    public let browserFetchTimeoutSeconds: Int?
    public let searchSearxngURL: String?
    public let searchTimeoutSeconds: Int?
    public let searchMaxResults: Int?
    public let emailAccounts: [EmailAccount]?
    public let pluginsDir: String?
    public let pluginsMarketplaceIndexURL: String?
    public let pluginsAutoRescan: Bool?
    public let media: MediaSettingsUpdate?
    /// Partial local index patch; a nil patch preserves the stored `[index]` section.
    public let index: IndexSettingsUpdate?
    /// Partial desktop patch; a nil patch preserves the stored `[desktop]` section.
    public let desktop: DesktopSettingsUpdate?
    /// Partial bash patch; a nil patch preserves the stored `[bash]` section.
    public let bash: BashSettingsUpdate?
    /// Partial workspace patch; a nil patch preserves the stored `[workspace]` section.
    public let workspace: WorkspaceUpdate?
    /// Partial goals patch; a nil patch preserves the stored `[goals]` section.
    public let goals: GoalsUpdate?
    /// Partial proactive patch; a nil patch preserves the stored `[proactive]` section.
    public let proactive: ProactiveUpdate?
    /// Partial notifications patch; a nil patch preserves the stored `[notifications]` section.
    public let notifications: NotificationsSettingsUpdate?
    /// Partial heartbeat patch; a nil patch preserves the stored `[heartbeat]` section.
    public let heartbeat: HeartbeatSettingsUpdate?
    /// Partial ideas patch; a nil patch preserves the stored `[ideas]` section.
    public let ideas: IdeasUpdate?
    /// Partial fan-out patch; a nil patch preserves the stored `[fanout]` section.
    public let fanout: FanOutSettingsUpdate?
    /// Partial persona patch; a nil patch preserves the stored `[persona]` section.
    public let persona: PersonaUpdate?
    /// Bind interface override for `[server] hostname`. Nil preserves the stored value.
    public let serverHostname: String?
    /// Bind port override for `[server] port`. Nil preserves the stored value.
    public let serverPort: Int?
    /// Exact-only extra Host entries for `[server] allowed_hosts`. Nil preserves the stored value.
    public let serverAllowedHosts: [String]?

    public init(
        engineName: String? = nil,
        logLevel: String? = nil,
        compactionThresholdPercent: Int? = nil,
        maxToolIterations: Int? = nil,
        defaultProvider: String? = nil,
        fallbackProvider: String? = nil,
        providers: [String: ProviderConfig]? = nil,
        memoryVectorDBPath: String? = nil,
        memoryEpisodesDBPath: String? = nil,
        memoryEmbeddingModel: String? = nil,
        memoryEmbeddingBackend: String? = nil,
        memoryRecallPerTierLimit: Int? = nil,
        memoryRecallAutoLimit: Int? = nil,
        memoryRecallThreshold: Double? = nil,
        memoryRecallMaxChars: Int? = nil,
        memoryRecallPerHitChars: Int? = nil,
        memoryRecallDocPoolMultiplier: Int? = nil,
        memoryRecallEpisodicWeight: Double? = nil,
        voiceSTTProvider: String? = nil,
        voiceWhisperModel: String? = nil,
        voiceTTSProvider: String? = nil,
        voiceTTSVoice: String? = nil,
        voiceTTSSpeed: Double? = nil,
        voiceLanguage: String? = nil,
        voiceAutoBootstrap: Bool? = nil,
        voiceIdleUnloadSeconds: Int? = nil,
        containers: ContainersSettingsUpdate? = nil,
        filesDenyPatterns: [String]? = nil,
        filesAllowRoots: [String]? = nil,
        filesRequireApprovalOnDeny: Bool? = nil,
        filesWriteMode: String? = nil,
        filesWritePathRules: [FilesWritePathRule]? = nil,
        browserSearxngURL: String? = nil,
        browserSearchTimeoutSeconds: Int? = nil,
        browserMaxResults: Int? = nil,
        browserTimeoutSeconds: Int? = nil,
        browserFetchTimeoutSeconds: Int? = nil,
        searchSearxngURL: String? = nil,
        searchTimeoutSeconds: Int? = nil,
        searchMaxResults: Int? = nil,
        emailAccounts: [EmailAccount]? = nil,
        pluginsDir: String? = nil,
        pluginsMarketplaceIndexURL: String? = nil,
        pluginsAutoRescan: Bool? = nil,
        media: MediaSettingsUpdate? = nil,
        index: IndexSettingsUpdate? = nil,
        desktop: DesktopSettingsUpdate? = nil,
        bash: BashSettingsUpdate? = nil,
        workspace: WorkspaceUpdate? = nil,
        goals: GoalsUpdate? = nil,
        proactive: ProactiveUpdate? = nil,
        notifications: NotificationsSettingsUpdate? = nil,
        heartbeat: HeartbeatSettingsUpdate? = nil,
        ideas: IdeasUpdate? = nil,
        fanout: FanOutSettingsUpdate? = nil,
        persona: PersonaUpdate? = nil,
        serverHostname: String? = nil,
        serverPort: Int? = nil,
        serverAllowedHosts: [String]? = nil
    ) {
        self.engineName = engineName
        self.logLevel = logLevel
        self.compactionThresholdPercent = compactionThresholdPercent
        self.maxToolIterations = maxToolIterations
        self.defaultProvider = defaultProvider
        self.fallbackProvider = fallbackProvider
        self.providers = providers
        self.memoryVectorDBPath = memoryVectorDBPath
        self.memoryEpisodesDBPath = memoryEpisodesDBPath
        self.memoryEmbeddingModel = memoryEmbeddingModel
        self.memoryEmbeddingBackend = memoryEmbeddingBackend
        self.memoryRecallPerTierLimit = memoryRecallPerTierLimit
        self.memoryRecallAutoLimit = memoryRecallAutoLimit
        self.memoryRecallThreshold = memoryRecallThreshold
        self.memoryRecallMaxChars = memoryRecallMaxChars
        self.memoryRecallPerHitChars = memoryRecallPerHitChars
        self.memoryRecallDocPoolMultiplier = memoryRecallDocPoolMultiplier
        self.memoryRecallEpisodicWeight = memoryRecallEpisodicWeight
        self.voiceSTTProvider = voiceSTTProvider
        self.voiceWhisperModel = voiceWhisperModel
        self.voiceTTSProvider = voiceTTSProvider
        self.voiceTTSVoice = voiceTTSVoice
        self.voiceTTSSpeed = voiceTTSSpeed
        self.voiceLanguage = voiceLanguage
        self.voiceAutoBootstrap = voiceAutoBootstrap
        self.voiceIdleUnloadSeconds = voiceIdleUnloadSeconds
        self.containers = containers
        self.filesDenyPatterns = filesDenyPatterns
        self.filesAllowRoots = filesAllowRoots
        self.filesRequireApprovalOnDeny = filesRequireApprovalOnDeny
        self.filesWriteMode = filesWriteMode
        self.filesWritePathRules = filesWritePathRules
        self.browserSearxngURL = browserSearxngURL
        self.browserSearchTimeoutSeconds = browserSearchTimeoutSeconds
        self.browserMaxResults = browserMaxResults
        self.browserTimeoutSeconds = browserTimeoutSeconds
        self.browserFetchTimeoutSeconds = browserFetchTimeoutSeconds
        self.searchSearxngURL = searchSearxngURL
        self.searchTimeoutSeconds = searchTimeoutSeconds
        self.searchMaxResults = searchMaxResults
        self.emailAccounts = emailAccounts
        self.pluginsDir = pluginsDir
        self.pluginsMarketplaceIndexURL = pluginsMarketplaceIndexURL
        self.pluginsAutoRescan = pluginsAutoRescan
        self.media = media
        self.index = index
        self.desktop = desktop
        self.bash = bash
        self.workspace = workspace
        self.goals = goals
        self.proactive = proactive
        self.notifications = notifications
        self.heartbeat = heartbeat
        self.ideas = ideas
        self.fanout = fanout
        self.persona = persona
        self.serverHostname = serverHostname
        self.serverPort = serverPort
        self.serverAllowedHosts = serverAllowedHosts
    }

    private enum CodingKeys: String, CodingKey {
        case engineName, logLevel, compactionThresholdPercent, maxToolIterations
        case defaultProvider, fallbackProvider, providers
        case memoryVectorDBPath, memoryEpisodesDBPath, memoryEmbeddingModel, memoryEmbeddingBackend
        case memoryRecallPerTierLimit, memoryRecallAutoLimit, memoryRecallThreshold
        case memoryRecallMaxChars, memoryRecallPerHitChars, memoryRecallDocPoolMultiplier, memoryRecallEpisodicWeight
        case voiceSTTProvider, voiceWhisperModel, voiceTTSProvider
        case voiceTTSVoice, voiceTTSSpeed, voiceLanguage, voiceAutoBootstrap, voiceIdleUnloadSeconds
        case containers
        case filesDenyPatterns, filesAllowRoots, filesRequireApprovalOnDeny, filesWriteMode
        case filesWritePathRules
        case browserSearxngURL, browserSearchTimeoutSeconds, browserMaxResults
        case browserTimeoutSeconds, browserFetchTimeoutSeconds
        case searchSearxngURL, searchTimeoutSeconds, searchMaxResults
        case emailAccounts, pluginsDir, pluginsMarketplaceIndexURL, pluginsAutoRescan
        case media, index, desktop, bash, workspace, goals, proactive, notifications, heartbeat, ideas, fanout, persona
        case serverHostname, serverPort, serverAllowedHosts
    }

    /// Decodes tolerantly so every key stays optional and unknown keys are
    /// ignored. The containers bounds ride the nested object so a missing
    /// section preserves the stored policy.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        engineName = try container.decodeIfPresent(String.self, forKey: .engineName)
        logLevel = try container.decodeIfPresent(String.self, forKey: .logLevel)
        compactionThresholdPercent = try container.decodeIfPresent(Int.self, forKey: .compactionThresholdPercent)
        maxToolIterations = try container.decodeIfPresent(Int.self, forKey: .maxToolIterations)
        defaultProvider = try container.decodeIfPresent(String.self, forKey: .defaultProvider)
        fallbackProvider = try container.decodeIfPresent(String.self, forKey: .fallbackProvider)
        providers = try container.decodeIfPresent([String: ProviderConfig].self, forKey: .providers)
        memoryVectorDBPath = try container.decodeIfPresent(String.self, forKey: .memoryVectorDBPath)
        memoryEpisodesDBPath = try container.decodeIfPresent(String.self, forKey: .memoryEpisodesDBPath)
        memoryEmbeddingModel = try container.decodeIfPresent(String.self, forKey: .memoryEmbeddingModel)
        memoryEmbeddingBackend = try container.decodeIfPresent(String.self, forKey: .memoryEmbeddingBackend)
        memoryRecallPerTierLimit = try container.decodeIfPresent(Int.self, forKey: .memoryRecallPerTierLimit)
        memoryRecallAutoLimit = try container.decodeIfPresent(Int.self, forKey: .memoryRecallAutoLimit)
        memoryRecallThreshold = try container.decodeIfPresent(Double.self, forKey: .memoryRecallThreshold)
        memoryRecallMaxChars = try container.decodeIfPresent(Int.self, forKey: .memoryRecallMaxChars)
        memoryRecallPerHitChars = try container.decodeIfPresent(Int.self, forKey: .memoryRecallPerHitChars)
        memoryRecallDocPoolMultiplier = try container.decodeIfPresent(Int.self, forKey: .memoryRecallDocPoolMultiplier)
        memoryRecallEpisodicWeight = try container.decodeIfPresent(Double.self, forKey: .memoryRecallEpisodicWeight)
        voiceSTTProvider = try container.decodeIfPresent(String.self, forKey: .voiceSTTProvider)
        voiceWhisperModel = try container.decodeIfPresent(String.self, forKey: .voiceWhisperModel)
        voiceTTSProvider = try container.decodeIfPresent(String.self, forKey: .voiceTTSProvider)
        voiceTTSVoice = try container.decodeIfPresent(String.self, forKey: .voiceTTSVoice)
        voiceTTSSpeed = try container.decodeIfPresent(Double.self, forKey: .voiceTTSSpeed)
        voiceLanguage = try container.decodeIfPresent(String.self, forKey: .voiceLanguage)
        voiceAutoBootstrap = try container.decodeIfPresent(Bool.self, forKey: .voiceAutoBootstrap)
        voiceIdleUnloadSeconds = try container.decodeIfPresent(Int.self, forKey: .voiceIdleUnloadSeconds)
        containers = try container.decodeIfPresent(ContainersSettingsUpdate.self, forKey: .containers)
        filesDenyPatterns = try container.decodeIfPresent([String].self, forKey: .filesDenyPatterns)
        filesAllowRoots = try container.decodeIfPresent([String].self, forKey: .filesAllowRoots)
        filesRequireApprovalOnDeny = try container.decodeIfPresent(Bool.self, forKey: .filesRequireApprovalOnDeny)
        filesWriteMode = try container.decodeIfPresent(String.self, forKey: .filesWriteMode)
        // A closed-set posture fails the strict decode here, so a typo stays a
        // caller 400 naming the entry rather than silently defaulting it.
        filesWritePathRules = try container.decodeIfPresent([FilesWritePathRule].self, forKey: .filesWritePathRules)
        browserSearxngURL = try container.decodeIfPresent(String.self, forKey: .browserSearxngURL)
        browserSearchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserSearchTimeoutSeconds)
        browserMaxResults = try container.decodeIfPresent(Int.self, forKey: .browserMaxResults)
        browserTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserTimeoutSeconds)
        browserFetchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .browserFetchTimeoutSeconds)
        searchSearxngURL = try container.decodeIfPresent(String.self, forKey: .searchSearxngURL)
        searchTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .searchTimeoutSeconds)
        searchMaxResults = try container.decodeIfPresent(Int.self, forKey: .searchMaxResults)
        emailAccounts = try container.decodeIfPresent([EmailAccount].self, forKey: .emailAccounts)
        pluginsDir = try container.decodeIfPresent(String.self, forKey: .pluginsDir)
        pluginsMarketplaceIndexURL = try container.decodeIfPresent(String.self, forKey: .pluginsMarketplaceIndexURL)
        pluginsAutoRescan = try container.decodeIfPresent(Bool.self, forKey: .pluginsAutoRescan)
        media = try container.decodeIfPresent(MediaSettingsUpdate.self, forKey: .media)
        index = try container.decodeIfPresent(IndexSettingsUpdate.self, forKey: .index)
        desktop = try container.decodeIfPresent(DesktopSettingsUpdate.self, forKey: .desktop)
        bash = try container.decodeIfPresent(BashSettingsUpdate.self, forKey: .bash)
        workspace = try container.decodeIfPresent(WorkspaceUpdate.self, forKey: .workspace)
        goals = try container.decodeIfPresent(GoalsUpdate.self, forKey: .goals)
        proactive = try container.decodeIfPresent(ProactiveUpdate.self, forKey: .proactive)
        notifications = try container.decodeIfPresent(NotificationsSettingsUpdate.self, forKey: .notifications)
        heartbeat = try container.decodeIfPresent(HeartbeatSettingsUpdate.self, forKey: .heartbeat)
        ideas = try container.decodeIfPresent(IdeasUpdate.self, forKey: .ideas)
        fanout = try container.decodeIfPresent(FanOutSettingsUpdate.self, forKey: .fanout)
        persona = try container.decodeIfPresent(PersonaUpdate.self, forKey: .persona)
        serverHostname = try container.decodeIfPresent(String.self, forKey: .serverHostname)
        serverPort = try container.decodeIfPresent(Int.self, forKey: .serverPort)
        serverAllowedHosts = try container.decodeIfPresent([String].self, forKey: .serverAllowedHosts)
    }
}

/// Partial `[containers]` patch for `PUT /settings`. Every field stays optional so a request
/// carrying only one key leaves the rest of the stored admission bounds untouched instead of
/// resetting them.
public struct ContainersSettingsUpdate: Content, Equatable {
    /// Guest memory cap in MB. Nil preserves the stored value.
    public var memoryMB: Int?
    /// Maximum concurrent containers. Nil preserves the stored value.
    public var maxConcurrent: Int?
    /// Idle TTL in minutes. Nil preserves the stored value.
    public var ttlMinutes: Int?

    /// Creates a partial containers patch. memoryMB: Guest memory cap in MB.
    public init(
        memoryMB: Int? = nil,
        maxConcurrent: Int? = nil,
        ttlMinutes: Int? = nil
    ) {
        self.memoryMB = memoryMB
        self.maxConcurrent = maxConcurrent
        self.ttlMinutes = ttlMinutes
    }

    /// Populates a patch from a full snapshot so programmatic callers holding
    /// a complete `ContainersConfig` reuse the same merge path.
    /// - Parameter containers: Complete containers policy.
    public init(_ containers: ContainersConfig) {
        self.memoryMB = containers.memoryMB
        self.maxConcurrent = containers.maxConcurrent
        self.ttlMinutes = containers.ttlMinutes
    }

    private enum CodingKeys: String, CodingKey {
        case memoryMB = "memoryMb"
        case maxConcurrent
        case ttlMinutes
    }

    /// Merges this patch onto the stored policy, preserving every field the request omits. A nil
    /// field is a no-op, so a dashboard edit to one knob never resets the rest of the `[containers]`
    /// section.
    public func apply(to containers: inout ContainersConfig) throws {
        if let memoryMB {
            containers.memoryMB = try Self.validatedBound(memoryMB, field: "containers.memory_mb")
        }
        if let maxConcurrent {
            containers.maxConcurrent = try Self.validatedBound(maxConcurrent, field: "containers.max_concurrent")
        }
        if let ttlMinutes {
            containers.ttlMinutes = try Self.validatedBound(ttlMinutes, field: "containers.ttl_minutes")
        }
    }

    /// Validates one containers bound against the documented range so
    /// mistyped values fail fast with the offending field.
    private static func validatedBound(_ value: Int, field: String) throws -> Int {
        let bounds: (min: Int, max: Int) = switch field {
        case "containers.memory_mb":
            (ContainersConfig.minMemoryMB, ContainersConfig.maxMemoryMB)
        case "containers.max_concurrent":
            (ContainersConfig.minMaxConcurrent, ContainersConfig.maxMaxConcurrent)
        case "containers.ttl_minutes":
            (ContainersConfig.minTTLMinutes, ContainersConfig.maxTTLMinutes)
        default:
            (1, Int.max)
        }
        guard value >= bounds.min, value <= bounds.max else {
            throw ConfigError.validationError(
                field: field,
                message: "must be between \(bounds.min) and \(bounds.max) (got \(value))"
            )
        }
        return value
    }
}

extension UpdateSettingsRequest {
    /// Builds a request from a full containers snapshot, routing through the same
    /// merge path so snapshot callers keep working without hand-mapping fields.
    /// - Parameter containers: Complete containers policy.
    public init(containers: ContainersConfig) {
        self.init(containers: ContainersSettingsUpdate(containers))
    }

    /// Builds a request from a full notifications snapshot, routing through the same
    /// merge path so snapshot callers keep working without hand-mapping fields.
    /// - Parameter notifications: Complete interruption preferences.
    public init(notifications: NotificationsConfig) {
        self.init(notifications: NotificationsSettingsUpdate(notifications))
    }
}

/// Partial `[notifications]` patch for `PUT /settings`. Every field stays optional so a request
/// carrying only one key leaves the rest of the stored preferences untouched instead of resetting
/// them.
public struct NotificationsSettingsUpdate: Content, Sendable, Equatable {
    /// Whether approval filings interrupt. Nil preserves the stored value.
    public var approvalRequested: Bool?
    /// Whether scheduler completions interrupt. Nil preserves the stored value.
    public var schedulerRun: Bool?
    /// Whether goal advances interrupt. Nil preserves the stored value.
    public var goalAdvance: Bool?
    /// Whether idea proposals interrupt. Nil preserves the stored value.
    public var ideaProposed: Bool?
    /// Whether index failures interrupt. Nil preserves the stored value.
    public var indexFailed: Bool?
    /// Whether chat failures interrupt. Nil preserves the stored value.
    public var chatFailed: Bool?
    /// Contact email or domain for Web Push VAPID subject. Nil preserves the stored value.
    public var pushContact: String?
    /// Direct-to-APNs fields (nil preserves stored value).
    public var apnsEnabled: Bool?
    public var apnsTeamId: String?
    public var apnsKeyId: String?
    public var apnsBundleId: String?
    public var apnsEnvironment: String?
    public var apnsPrivacyMode: String?

    /// Creates a partial notifications patch.
    public init(
        approvalRequested: Bool? = nil,
        schedulerRun: Bool? = nil,
        goalAdvance: Bool? = nil,
        ideaProposed: Bool? = nil,
        indexFailed: Bool? = nil,
        chatFailed: Bool? = nil,
        pushContact: String? = nil,
        apnsEnabled: Bool? = nil,
        apnsTeamId: String? = nil,
        apnsKeyId: String? = nil,
        apnsBundleId: String? = nil,
        apnsEnvironment: String? = nil,
        apnsPrivacyMode: String? = nil
    ) {
        self.approvalRequested = approvalRequested
        self.schedulerRun = schedulerRun
        self.goalAdvance = goalAdvance
        self.ideaProposed = ideaProposed
        self.indexFailed = indexFailed
        self.chatFailed = chatFailed
        self.pushContact = pushContact
        self.apnsEnabled = apnsEnabled
        self.apnsTeamId = apnsTeamId
        self.apnsKeyId = apnsKeyId
        self.apnsBundleId = apnsBundleId
        self.apnsEnvironment = apnsEnvironment
        self.apnsPrivacyMode = apnsPrivacyMode
    }

    /// Populates a patch from a full snapshot so programmatic callers holding
    /// a complete `NotificationsConfig` reuse the same merge path.
    /// - Parameter config: Complete interruption preferences.
    public init(_ config: NotificationsConfig) {
        self.approvalRequested = config.approvalRequested
        self.schedulerRun = config.schedulerRun
        self.goalAdvance = config.goalAdvance
        self.ideaProposed = config.ideaProposed
        self.indexFailed = config.indexFailed
        self.chatFailed = config.chatFailed
        self.pushContact = config.pushContact
        self.apnsEnabled = config.apnsEnabled
        self.apnsTeamId = config.apnsTeamId
        self.apnsKeyId = config.apnsKeyId
        self.apnsBundleId = config.apnsBundleId
        self.apnsEnvironment = config.apnsEnvironment
        self.apnsPrivacyMode = config.apnsPrivacyMode
    }

    private enum CodingKeys: String, CodingKey {
        case approvalRequested
        case schedulerRun
        case goalAdvance
        case ideaProposed
        case indexFailed
        case chatFailed
        case pushContact
        case apnsEnabled
        case apnsTeamId
        case apnsKeyId
        case apnsBundleId
        case apnsEnvironment
        case apnsPrivacyMode
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            self.stringValue = "\(intValue)"
            self.intValue = intValue
        }
    }

    /// Decodes tolerantly on missing keys but rejects unknown keys.
    public init(from decoder: any Decoder) throws {
        let dynamic = try decoder.container(keyedBy: AnyKey.self)
        let known = Set([
            "approvalRequested", "schedulerRun", "goalAdvance", "ideaProposed", "indexFailed", "chatFailed", "pushContact",
            "apnsEnabled", "apnsTeamId", "apnsKeyId", "apnsBundleId", "apnsEnvironment", "apnsPrivacyMode"
        ])
        for key in dynamic.allKeys where !known.contains(key.stringValue) {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: dynamic,
                debugDescription: "Unknown notifications key '\(key.stringValue)'"
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        approvalRequested = try container.decodeIfPresent(Bool.self, forKey: .approvalRequested)
        schedulerRun = try container.decodeIfPresent(Bool.self, forKey: .schedulerRun)
        goalAdvance = try container.decodeIfPresent(Bool.self, forKey: .goalAdvance)
        ideaProposed = try container.decodeIfPresent(Bool.self, forKey: .ideaProposed)
        indexFailed = try container.decodeIfPresent(Bool.self, forKey: .indexFailed)
        chatFailed = try container.decodeIfPresent(Bool.self, forKey: .chatFailed)
        pushContact = try container.decodeIfPresent(String.self, forKey: .pushContact)
        apnsEnabled = try container.decodeIfPresent(Bool.self, forKey: .apnsEnabled)
        apnsTeamId = try container.decodeIfPresent(String.self, forKey: .apnsTeamId)
        apnsKeyId = try container.decodeIfPresent(String.self, forKey: .apnsKeyId)
        apnsBundleId = try container.decodeIfPresent(String.self, forKey: .apnsBundleId)
        apnsEnvironment = try container.decodeIfPresent(String.self, forKey: .apnsEnvironment)
        apnsPrivacyMode = try container.decodeIfPresent(String.self, forKey: .apnsPrivacyMode)
    }

    /// Encodes only the present keys so an omitted patch preserves the stored section.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(approvalRequested, forKey: .approvalRequested)
        try container.encodeIfPresent(schedulerRun, forKey: .schedulerRun)
        try container.encodeIfPresent(goalAdvance, forKey: .goalAdvance)
        try container.encodeIfPresent(ideaProposed, forKey: .ideaProposed)
        try container.encodeIfPresent(indexFailed, forKey: .indexFailed)
        try container.encodeIfPresent(chatFailed, forKey: .chatFailed)
        try container.encodeIfPresent(pushContact, forKey: .pushContact)
        try container.encodeIfPresent(apnsEnabled, forKey: .apnsEnabled)
        try container.encodeIfPresent(apnsTeamId, forKey: .apnsTeamId)
        try container.encodeIfPresent(apnsKeyId, forKey: .apnsKeyId)
        try container.encodeIfPresent(apnsBundleId, forKey: .apnsBundleId)
        try container.encodeIfPresent(apnsEnvironment, forKey: .apnsEnvironment)
        try container.encodeIfPresent(apnsPrivacyMode, forKey: .apnsPrivacyMode)
    }

    /// Merges this patch onto the stored preferences, preserving every field the request omits.
    /// A nil field is a no-op, so a dashboard edit to one switch never resets the rest of the
    /// `[notifications]` section.
    public func apply(to notifications: inout NotificationsConfig) {
        if let approvalRequested { notifications.approvalRequested = approvalRequested }
        if let schedulerRun { notifications.schedulerRun = schedulerRun }
        if let goalAdvance { notifications.goalAdvance = goalAdvance }
        if let ideaProposed { notifications.ideaProposed = ideaProposed }
        if let indexFailed { notifications.indexFailed = indexFailed }
        if let chatFailed { notifications.chatFailed = chatFailed }
        if let pushContact { notifications.pushContact = pushContact }
        if let apnsEnabled { notifications.apnsEnabled = apnsEnabled }
        if let apnsTeamId { notifications.apnsTeamId = apnsTeamId }
        if let apnsKeyId { notifications.apnsKeyId = apnsKeyId }
        if let apnsBundleId { notifications.apnsBundleId = apnsBundleId }
        if let apnsEnvironment { notifications.apnsEnvironment = apnsEnvironment }
        if let apnsPrivacyMode { notifications.apnsPrivacyMode = apnsPrivacyMode }
    }
}

/// Payload for storing a credential in the Keychain.
public struct StoreSecretRequest: Content, Sendable, Equatable {
    public let key: String
    public let secret: String

    public init(key: String, secret: String) {
        self.key = key
        self.secret = secret
    }
}

/// Request to query existence of secrets in Keychain/environment without returning secret bytes.
public struct SecretStatusRequest: Content, Sendable, Equatable {
    public let keys: [String]

    public init(keys: [String]) {
        self.keys = keys
    }
}

/// Response containing existence map of secrets.
public struct SecretStatusResponse: Content, Sendable, Equatable {
    public let status: [String: Bool]

    public init(status: [String: Bool]) {
        self.status = status
    }
}

/// Response carrying sorted secret key names without values.
public struct SecretListResponse: Content, Sendable, Equatable {
    public let keys: [String]

    public init(keys: [String]) {
        self.keys = keys
    }
}
