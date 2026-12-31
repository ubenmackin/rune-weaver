// Rune Weaver Server — Settings patch application and helper methods for UpdateSettingsRequest.

import Foundation
import RuneWeaverCore
import Vapor

/// Configuration application methods for `UpdateSettingsRequest`.
extension UpdateSettingsRequest {
    /// Applies this update onto a loaded config, preserving every field
    /// the request omits.
    public func apply(to config: inout RuneWeaverConfig) throws {
        try applyEngine(to: &config.engine)
        applyLLM(to: &config.llm)
        applyMemory(to: &config.memory)
        try applyMemoryEmbeddingBackend(to: &config.memory)
        applyVoice(to: &config.voice)
        try applyContainers(to: &config.containers)
        try applyFiles(to: &config.files)
        applyBrowser(to: &config.browser)
        applyEmail(to: &config.email)
        applyPlugins(to: &config.plugins)
        applyMedia(to: &config.media)
        applyIndex(to: &config.index)
        applyDesktop(to: &config.desktop)
        try applyBash(to: &config.bash)
        try applyWorkspace(to: &config.workspace)
        applyGoals(to: &config.goals)
        try applyProactive(to: &config.proactive)
        applyNotifications(to: &config.notifications)
        try applyHeartbeat(to: &config.heartbeat)
        applyIdeas(to: &config.ideas)
        applyFanOut(to: &config.fanOut)
        try applyPersona(to: &config.persona)
        try applyServer(to: &config.server)
    }

    private func applyEngine(to engine: inout EngineConfig) throws {
        if let engineName {
            engine.name = engineName
        }
        if let logLevel {
            engine.logLevel = logLevel
        }
        if let compactionThresholdPercent {
            engine.compactionThresholdPercent = compactionThresholdPercent
        }
        if let maxToolIterations {
            // Reject out-of-range budgets here so invalid values never persist
            // or reach the live orchestrator through the settings route.
            guard (1 ... 100).contains(maxToolIterations) else {
                throw ConfigError.validationError(
                    field: "engine.max_tool_iterations",
                    message: "must be between 1 and 100 (got \(maxToolIterations))"
                )
            }
            engine.maxToolIterations = maxToolIterations
        }
    }

    private func applyLLM(to llm: inout LLMConfig) {
        if let defaultProvider {
            llm.defaultProvider = defaultProvider
        }
        if let fallbackProvider {
            llm.fallbackProvider = fallbackProvider.isEmpty ? nil : fallbackProvider
        }
        if let providers {
            llm.providers = providers
        }
    }

    private func applyMemory(to memory: inout MemoryConfig) {
        if let memoryVectorDBPath {
            memory.vectorDBPath = memoryVectorDBPath
        }
        if let memoryEpisodesDBPath {
            memory.episodesDBPath = memoryEpisodesDBPath
        }
        if let memoryEmbeddingModel {
            memory.embeddingModel = memoryEmbeddingModel
        }
        // Recall budgets merge field-by-field so a dashboard edit to one knob never resets the rest
        // of the `[memory] recall_*` section, then clamp into the documented ranges so the persisted
        // file mirrors the live engine contract even if a caller passes an edge value — fail-open.
        if let memoryRecallPerTierLimit {
            memory.recallBudgets.perTierLimit = memoryRecallPerTierLimit
        }
        if let memoryRecallAutoLimit {
            memory.recallBudgets.autoLimit = memoryRecallAutoLimit
        }
        if let memoryRecallThreshold {
            memory.recallBudgets.threshold = memoryRecallThreshold
        }
        if let memoryRecallMaxChars {
            memory.recallBudgets.maxChars = memoryRecallMaxChars
        }
        if let memoryRecallPerHitChars {
            memory.recallBudgets.perHitChars = memoryRecallPerHitChars
        }
        if let memoryRecallDocPoolMultiplier {
            memory.recallBudgets.docPoolMultiplier = memoryRecallDocPoolMultiplier
        }
        if let memoryRecallEpisodicWeight {
            memory.recallBudgets.episodicWeight = memoryRecallEpisodicWeight
        }
        if carriesRecallPatch {
            memory.recallBudgets = memory.recallBudgets.clamped()
        }
    }

    private func applyMemoryEmbeddingBackend(to memory: inout MemoryConfig) throws {
        guard let memoryEmbeddingBackend else { return }
        let allowedBackends = MemoryConfig.allowedEmbeddingBackends
        guard allowedBackends.contains(memoryEmbeddingBackend) else {
            throw ConfigError.validationError(
                field: "memory.embedding_backend",
                message: "must be one of \(allowedBackends.joined(separator: ", ")) (got '\(memoryEmbeddingBackend)')"
            )
        }
        memory.embeddingBackend = memoryEmbeddingBackend
    }

    private func applyVoice(to voice: inout VoiceConfig) {
        if let voiceSTTProvider {
            voice.sttProvider = voiceSTTProvider
        }
        if let voiceWhisperModel {
            voice.whisperModel = voiceWhisperModel
        }
        if let voiceTTSProvider {
            voice.ttsProvider = voiceTTSProvider
        }
        if let voiceTTSVoice {
            voice.ttsVoice = voiceTTSVoice.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let voiceTTSSpeed {
            voice.ttsSpeed = voiceTTSSpeed
        }
        if let voiceLanguage {
            let trimmed = voiceLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            voice.language = trimmed.isEmpty ? "auto" : trimmed
        }
        if let voiceAutoBootstrap {
            voice.autoBootstrap = voiceAutoBootstrap
        }
        if let voiceIdleUnloadSeconds {
            voice.idleUnloadSeconds = voiceIdleUnloadSeconds
        }
    }

    /// Merges a partial containers patch onto the stored policy, preserving every field the request
    /// omits. A nil patch is a no-op, so a dashboard edit elsewhere never resets the `[containers]`
    /// section.
    func applyContainers(to containers: inout ContainersConfig) throws {
        guard let update = self.containers else { return }
        try update.apply(to: &containers)
    }

    /// Merges a partial notifications patch onto the stored preferences, preserving every field the
    /// request omits. A nil patch is a no-op, so a dashboard edit elsewhere never resets the
    /// `[notifications]` section.
    func applyNotifications(to notifications: inout NotificationsConfig) {
        guard let update = self.notifications else { return }
        update.apply(to: &notifications)
    }

    private func applyFiles(to files: inout FilesConfig) throws {
        if let filesDenyPatterns {
            try RuneWeaverConfig.validateFilesPatterns(filesDenyPatterns, field: "files.deny_patterns")
            files.denyPatterns = filesDenyPatterns
        }
        if let filesAllowRoots {
            try RuneWeaverConfig.validateFilesPatterns(filesAllowRoots, field: "files.allow_roots")
            files.allowRoots = filesAllowRoots
        }
        if let filesRequireApprovalOnDeny {
            files.requireApprovalOnDeny = filesRequireApprovalOnDeny
        }
        if let filesWriteMode {
            // Single-sourced through the core validator so the route's 400 and
            // the TOML load path agree on accepted spellings and message; a bad
            // value throws before the merge reaches the persisted file.
            files.writeMode = try RuneWeaverConfig.validateFilesWriteMode(filesWriteMode)
        }
        if let filesWritePathRules {
            // The list and each path stay bounded exactly as the config document bounds them, so a
            // settings PUT refuses a policy the TOML load would refuse instead of persisting an
            // unbounded rule set the write-path classifier would have to fan out over.
            files.writePathRules = try Self.validatedWritePathRules(filesWritePathRules)
        }
    }

    /// Validates one `write_path_rules` patch against the bounds the config document enforces.
    private static func validatedWritePathRules(_ rules: [FilesWritePathRule]) throws -> [FilesWritePathRule] {
        guard rules.count <= FilesWritePathRule.maxRuleCount else {
            throw ConfigError.validationError(
                field: "files.write_paths",
                message: "must contain at most \(FilesWritePathRule.maxRuleCount) entries (got \(rules.count))"
            )
        }
        var validated: [FilesWritePathRule] = []
        validated.reserveCapacity(rules.count)
        for rule in rules {
            let trimmedPath = rule.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else {
                throw ConfigError.validationError(field: "files.write_paths.path", message: "must not be empty")
            }
            guard trimmedPath.count <= FilesWritePathRule.maxPathLength else {
                throw ConfigError.validationError(
                    field: "files.write_paths.path",
                    message: "must be at most \(FilesWritePathRule.maxPathLength) characters (got \(trimmedPath.count))"
                )
            }
            validated.append(FilesWritePathRule(path: trimmedPath, posture: rule.posture))
        }
        return validated
    }

    private func applyBrowser(to browser: inout BrowserConfig) {
        if let browserSearxngURL = browserSearxngURL ?? searchSearxngURL {
            browser.searxngURL = browserSearxngURL
        }
        if let browserSearchTimeoutSeconds = browserSearchTimeoutSeconds ?? searchTimeoutSeconds {
            browser.searchTimeoutSeconds = browserSearchTimeoutSeconds
        }
        if let browserMaxResults = browserMaxResults ?? searchMaxResults {
            browser.maxResults = browserMaxResults
        }
        if let browserTimeoutSeconds {
            browser.timeoutSeconds = browserTimeoutSeconds
        }
        if let browserFetchTimeoutSeconds {
            browser.fetchTimeoutSeconds = browserFetchTimeoutSeconds
        }
    }

    private func applyEmail(to email: inout EmailConfig) {
        if let emailAccounts {
            email.accounts = emailAccounts
        }
    }

    private func applyPlugins(to plugins: inout PluginConfig) {
        if let pluginsDir {
            plugins.pluginsDir = pluginsDir
        }
        if let pluginsMarketplaceIndexURL {
            plugins.marketplaceIndexURL = pluginsMarketplaceIndexURL
        }
        if let pluginsAutoRescan {
            plugins.autoRescan = pluginsAutoRescan
        }
    }

    /// Applies the `[server]` bind patch, preserving every key the request omits.
    private func applyServer(to server: inout ServerEndpointConfig) throws {
        if let serverHostname {
            // Validates the exact-host shape (scheme, wildcard, slash, userinfo, query, fragment,
            // whitespace, controls, normalized-empty, and `:port` for non-IPv6) before storing so
            // `http://evil` and sibling shapes never reach the file.
            try RuneWeaverConfig.validateServerHostname(serverHostname)
            server.hostname = serverHostname.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let serverPort {
            guard (1 ... 65535).contains(serverPort) else {
                throw ConfigError.validationError(
                    field: "server.port",
                    message: "must be between 1 and 65535 (got \(serverPort))"
                )
            }
            server.port = serverPort
        }
        if let serverAllowedHosts {
            // Validate the raw entries before port stripping hides a widening shape: stripping
            // first would carve `http` from `http://evil.com` and let a scheme slip through as an
            // exact host.
            try RuneWeaverConfig.validateAllowedHosts(serverAllowedHosts)
            // Single-sourced through `dedupeNormalizedHosts` so file-load, the
            // PUT, the health snapshot, and the Host gate store identically.
            let deduped = ServerEndpointConfig.dedupeNormalizedHosts(serverAllowedHosts)
            for entry in deduped {
                guard !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigError.validationError(field: "server.allowed_hosts", message: "must not contain empty strings")
                }
            }
            server.allowedHosts = deduped
        }
    }
}

/// Request flags and hostname helpers for `UpdateSettingsRequest`.
extension UpdateSettingsRequest {
    /// Whether this request carries any bind-affecting `[server]` key.
    /// The settings route uses this to mark `requiresRestart` without
    /// live-reloading the socket or the middleware set.
    public var carriesServerPatch: Bool {
        serverHostname != nil || serverPort != nil || serverAllowedHosts != nil
    }

    /// Whether this request carries any `[memory] recall_*` budget key.
    public var carriesRecallPatch: Bool {
        memoryRecallPerTierLimit != nil || memoryRecallAutoLimit != nil || memoryRecallThreshold != nil
            || memoryRecallMaxChars != nil || memoryRecallPerHitChars != nil
            || memoryRecallDocPoolMultiplier != nil || memoryRecallEpisodicWeight != nil
    }

    /// Whether this request carries any `[files]` key, including the per-path
    /// write rules. The settings route uses this to apply the saved policy to
    /// the live gate and rebuild the file tools without a restart.
    public var carriesFilesPatch: Bool {
        filesDenyPatterns != nil || filesAllowRoots != nil || filesRequireApprovalOnDeny != nil
            || filesWriteMode != nil || filesWritePathRules != nil
    }

    /// Whether this request carries a `[notifications]` patch. The settings route uses this to
    /// push the saved preferences into the live boxes without a restart.
    public var carriesNotificationsPatch: Bool {
        notifications != nil
    }

    /// Whether this request carries a `[heartbeat]` patch (applied live without restart).
    public var carriesHeartbeatPatch: Bool {
        heartbeat != nil
    }

    /// Whether a hostname binds loopback only. Non-loopback binds need a resolvable owner token and
    /// fail closed otherwise.
    public static func isLoopbackHostname(_ hostname: String) -> Bool {
        ServerConfig.isLoopbackHostname(hostname)
    }

    /// Normalizes one `allowed_hosts` entry to the compared Host form.
    static func normalizedAllowedHost(_ entry: String) -> String {
        ServerEndpointConfig.normalizeHost(entry)
    }
}
