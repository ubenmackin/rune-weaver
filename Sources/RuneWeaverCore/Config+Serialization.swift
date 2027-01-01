// Rune Weaver Core — TOML serialization for RuneWeaverConfig.

import Foundation

// MARK: - RuneWeaverConfig TOML Serialization

// swiftformat:disable extensionAccessControl

extension RuneWeaverConfig {
    /// Quotes a string for TOML output.
    public static func tomlQuoted(_ value: String) -> String {
        var out = "\""
        for character in value {
            switch character {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if character.unicodeScalars.count == 1,
                   let scalar = character.unicodeScalars.first,
                   scalar.value < 0x20
                {
                    out += String(format: "\\u%04X", scalar.value)
                } else {
                    out.append(character)
                }
            }
        }
        out += "\""
        return out
    }

    /// Renders this configuration as canonical TOML.
    public func renderTOML() -> String {
        var lines: [String] = ["# Rune Weaver configuration", ""]
        lines += renderEngineTOML()
        lines += renderServerTOML()
        lines += renderAuthTOML()
        lines += renderLLMTOML()
        lines += renderServicesTOML()
        lines += renderContainersTOML()
        lines += renderFilesTOML()
        lines += renderIndexTOML()
        lines += renderBrowserTOML()
        lines += renderEmailTOML()
        lines += renderHomeTOML()
        lines += renderSchedulerTOML()
        lines += renderPluginsTOML()
        lines += renderMediaTOML()
        lines += renderDesktopTOML()
        lines += renderSecurityTOML()
        lines += renderGoalsTOML()
        lines += renderBashTOML()
        lines += renderProactiveTOML()
        lines += renderIdeasTOML()
        lines += renderFanOutTOML()
        lines += renderWorkspaceTOML()
        lines += renderPersonaTOML()
        lines += renderNotificationsTOML()
        lines += renderHeartbeatTOML()
        return lines.joined(separator: "\n")
    }

    private func renderEngineTOML() -> [String] {
        [
            "[engine]",
            "name = \(Self.tomlQuoted(engine.name))",
            "log_level = \(Self.tomlQuoted(engine.logLevel))",
            "compaction_threshold_percent = \(engine.compactionThresholdPercent)",
            "max_tool_iterations = \(engine.maxToolIterations)",
            ""
        ]
    }

    private func renderServerTOML() -> [String] {
        var lines = [
            "[server]",
            "hostname = \(Self.tomlQuoted(server.hostname))",
            "port = \(server.port)"
        ]
        // Explicit hosts render only when set so stock files keep the
        // loopback-only shape and a round-trip never invents an entry.
        if !server.allowedHosts.isEmpty {
            lines.append("allowed_hosts = \(Self.tomlStringArray(server.allowedHosts))")
        }
        lines.append("")
        return lines
    }

    private func renderAuthTOML() -> [String] {
        var lines = ["[auth]"]
        // Only declared source names render. The token value is never a TOML
        // key, and unset sources stay omitted so a round-trip cannot invent a
        // blank entry that would read as configured.
        if let tokenEnv = auth.tokenEnv, !tokenEnv.isEmpty {
            lines.append("token_env = \(Self.tomlQuoted(tokenEnv))")
        }
        if let tokenFile = auth.tokenFile, !tokenFile.isEmpty {
            lines.append("token_file = \(Self.tomlQuoted(tokenFile))")
        }
        lines.append("")
        return lines
    }

    private func renderLLMTOML() -> [String] {
        var lines: [String] = [
            "[llm]",
            "default_provider = \(Self.tomlQuoted(llm.defaultProvider))"
        ]
        if let fallback = llm.fallbackProvider, !fallback.isEmpty {
            lines.append("fallback_provider = \(Self.tomlQuoted(fallback))")
        }
        lines.append("")
        for name in llm.providers.keys.sorted() {
            guard let entry = llm.providers[name] else { continue }
            lines.append("[llm.providers.\(name)]")
            lines.append("enabled = \(entry.enabled ? "true" : "false")")
            if let model = entry.model, !model.isEmpty {
                lines.append("model = \(Self.tomlQuoted(model))")
            }
            if let serverURL = entry.serverURL, !serverURL.isEmpty {
                lines.append("server_url = \(Self.tomlQuoted(serverURL))")
            }
            if let apiKeyEnv = entry.apiKeyEnv, !apiKeyEnv.isEmpty {
                lines.append("api_key_env = \(Self.tomlQuoted(apiKeyEnv))")
            }
            if let providerType = entry.providerType, !providerType.isEmpty {
                lines.append("provider_type = \(Self.tomlQuoted(providerType))")
            }
            lines.append("api_style = \(Self.tomlQuoted(entry.apiStyle.rawValue))")
            if let contextLength = entry.contextLength {
                lines.append("context_length = \(contextLength)")
            }
            // Persist prefix-reuse knobs only when set so older files round-trip
            // without new keys and small `--parallel` servers keep auto-assign.
            if let supportsVision = entry.supportsVision {
                lines.append("supports_vision = \(supportsVision ? "true" : "false")")
            }
            if let supportsImageGeneration = entry.supportsImageGeneration {
                lines.append("supports_image_generation = \(supportsImageGeneration ? "true" : "false")")
            }
            if let imageModel = entry.imageModel, !imageModel.isEmpty {
                // Image generation keys render only when set so older files round-trip without new keys.
                lines.append("image_model = \(Self.tomlQuoted(imageModel))")
            }
            if let slotCount = entry.slotCount {
                lines.append("slot_count = \(slotCount)")
            }
            if let cachePrompt = entry.cachePrompt {
                lines.append("cache_prompt = \(cachePrompt ? "true" : "false")")
            }
            lines.append("")
        }
        return lines
    }

    private func renderServicesTOML() -> [String] {
        [
            "[memory]",
            "vector_db_path = \(Self.tomlQuoted(memory.vectorDBPath))",
            "episodes_db_path = \(Self.tomlQuoted(memory.episodesDBPath))",
            "embedding_model = \(Self.tomlQuoted(memory.embeddingModel))",
            "embedding_backend = \(Self.tomlQuoted(memory.embeddingBackend))",
            "recall_per_tier_limit = \(memory.recallBudgets.perTierLimit)",
            "recall_auto_limit = \(memory.recallBudgets.autoLimit)",
            "recall_threshold = \(memory.recallBudgets.threshold)",
            "recall_max_chars = \(memory.recallBudgets.maxChars)",
            "recall_per_hit_chars = \(memory.recallBudgets.perHitChars)",
            "recall_doc_pool_multiplier = \(memory.recallBudgets.docPoolMultiplier)",
            "recall_episodic_weight = \(memory.recallBudgets.episodicWeight)",
            "",
            "[voice]",
            "stt_provider = \(Self.tomlQuoted(voice.sttProvider))",
            "whisper_model = \(Self.tomlQuoted(voice.whisperModel))",
            "tts_provider = \(Self.tomlQuoted(voice.ttsProvider))",
            "tts_voice = \(Self.tomlQuoted(voice.ttsVoice))",
            "tts_speed = \(voice.ttsSpeed)",
            "language = \(Self.tomlQuoted(voice.language))",
            "auto_bootstrap = \(voice.autoBootstrap)",
            "idle_unload_seconds = \(voice.idleUnloadSeconds)",
            ""
        ]
    }

    /// Renders the additive `[containers]` section.
    private func renderContainersTOML() -> [String] {
        [
            "[containers]",
            "memory_mb = \(containers.memoryMB)",
            "max_concurrent = \(containers.maxConcurrent)",
            "ttl_minutes = \(containers.ttlMinutes)",
            ""
        ]
    }

    private func renderFilesTOML() -> [String] {
        // Lists render as inline TOML arrays so the minimal parser can
        // re-read them without a full array-table implementation; each
        // element is quoted to survive spaces and glob characters.
        var lines = [
            "[files]",
            "deny_patterns = \(Self.tomlStringArray(files.denyPatterns))",
            "allow_roots = \(Self.tomlStringArray(files.allowRoots))",
            "require_approval_on_deny = \(files.requireApprovalOnDeny ? "true" : "false")",
            "write_mode = \(Self.tomlQuoted(files.writeMode.rawValue))"
        ]
        // Per-path rules render as `[[files.write_paths]]` array-of-tables so a resave preserves
        // them.
        for rule in files.writePathRules {
            lines.append("")
            lines.append("[[files.write_paths]]")
            lines.append("path = \(Self.tomlQuoted(rule.path))")
            lines.append("posture = \(Self.tomlQuoted(rule.posture.rawValue))")
        }
        lines.append("")
        return lines
    }

    private func renderIndexTOML() -> [String] {
        // Every key renders, including the disabled default, so a saved file
        // documents the full indexer policy and a round-trip never depends on
        // an implicit default silently diverging from what was written.
        [
            "[index]",
            "enabled = \(index.enabled ? "true" : "false")",
            "files = \(index.files ? "true" : "false")",
            "mail = \(index.mail ? "true" : "false")",
            "messages = \(index.messages ? "true" : "false")",
            "calendars = \(index.calendars ? "true" : "false")",
            "reminders = \(index.reminders ? "true" : "false")",
            "roots = \(Self.tomlStringArray(index.roots))",
            "exclude = \(Self.tomlStringArray(index.exclude))",
            "max_file_mb = \(index.maxFileMB)",
            "mail_vector_window = \(Self.tomlQuoted(index.mailVectorWindow))",
            "icloud_evicted = \(Self.tomlQuoted(index.iCloudEvicted))",
            "nightly_budget = \(index.nightlyBudget)",
            "db_path = \(Self.tomlQuoted(index.dbPath))",
            "effort = \(Self.tomlQuoted(index.effort))",
            "workers = \(index.workers)",
            "thermal_backoff = \(index.thermalBackoff ? "true" : "false")",
            "pause_on_battery = \(index.pauseOnBattery ? "true" : "false")",
            "max_vector_chunks_per_document = \(index.maxVectorChunksPerDocument)",
            "mailbox_deny = \(Self.tomlStringArray(index.mailboxDeny))",
            ""
        ]
    }

    /// Renders a string list as an inline TOML array.
    /// - Parameter values: Elements to quote and join.
    /// - Returns: Inline array document (e.g. `["a", "b"]` or `[]`).
    private static func tomlStringArray(_ values: [String]) -> String {
        guard !values.isEmpty else { return "[]" }
        return "[" + values.map { tomlQuoted($0) }.joined(separator: ", ") + "]"
    }

    private func renderBrowserTOML() -> [String] {
        [
            "[browser]",
            "searxng_url = \(Self.tomlQuoted(browser.searxngURL))",
            "search_timeout_seconds = \(browser.searchTimeoutSeconds)",
            "max_results = \(browser.maxResults)",
            "timeout_seconds = \(browser.timeoutSeconds)",
            "fetch_timeout_seconds = \(browser.fetchTimeoutSeconds)",
            ""
        ]
    }

    private func renderEmailTOML() -> [String] {
        var lines: [String] = []
        for account in email.accounts {
            lines.append("[[email.accounts]]")
            lines.append("name = \(Self.tomlQuoted(account.name))")
            lines.append("type = \(Self.tomlQuoted(account.type))")
            lines.append("host = \(Self.tomlQuoted(account.host))")
            lines.append("port = \(account.port)")
            lines.append("username = \(Self.tomlQuoted(account.username))")
            if let smtpHost = account.smtpHost?.trimmingCharacters(in: .whitespacesAndNewlines), !smtpHost.isEmpty {
                lines.append("smtp_host = \(Self.tomlQuoted(smtpHost))")
            }
            if let smtpPort = account.smtpPort {
                lines.append("smtp_port = \(smtpPort)")
            }
            if account.smtpSecurity != .auto {
                lines.append("smtp_security = \(Self.tomlQuoted(account.smtpSecurity.rawValue))")
            }
            lines.append("")
        }
        return lines
    }

    private func renderHomeTOML() -> [String] {
        // Home integrations persist in array order (order is user intent,
        // not a map, so no sorting). Only `token_env` names persist; token
        // values resolve at runtime via `SecretsManager` and never touch TOML.
        var lines: [String] = []
        for entry in home.homekit {
            lines.append("[[home.homekit]]")
            lines.append("enabled = \(entry.enabled ? "true" : "false")")
            lines.append("")
        }
        for entry in home.homeAssistant {
            lines.append("[[home.home_assistant]]")
            lines.append("enabled = \(entry.enabled ? "true" : "false")")
            if let url = entry.url, !url.isEmpty {
                lines.append("url = \(Self.tomlQuoted(url))")
            }
            if let tokenEnv = entry.tokenEnv, !tokenEnv.isEmpty {
                lines.append("token_env = \(Self.tomlQuoted(tokenEnv))")
            }
            lines.append("")
        }
        return lines
    }

    private func renderSchedulerTOML() -> [String] {
        var lines: [String] = []
        if scheduler.defaultMaxToolIterations != 25 {
            lines.append("[scheduler]")
            lines.append("max_tool_iterations = \(scheduler.defaultMaxToolIterations)")
            lines.append("")
        }
        for job in scheduler.jobs {
            lines.append("[[scheduler.jobs]]")
            lines.append("name = \(Self.tomlQuoted(job.name))")
            lines.append("prompt = \(Self.tomlQuoted(job.prompt))")
            lines.append("enabled = \(job.enabled ? "true" : "false")")
            if let schedule = job.schedule, !schedule.isEmpty {
                lines.append("schedule = \(Self.tomlQuoted(schedule))")
            }
            if let misfirePolicy = job.misfirePolicy {
                lines.append("misfire_policy = \(Self.tomlQuoted(misfirePolicy.rawValue))")
            }
            if let maxIter = job.maxToolIterations {
                lines.append("max_tool_iterations = \(maxIter)")
            }
            if let onLimit = job.onToolLimit, !onLimit.isEmpty {
                lines.append("on_tool_limit = \(Self.tomlQuoted(onLimit))")
            }
            if let poll = job.poll {
                lines.append("poll_account = \(Self.tomlQuoted(poll.account))")
                lines.append("poll_query = \(Self.tomlQuoted(poll.query))")
                if let mailbox = poll.mailbox, !mailbox.isEmpty {
                    lines.append("poll_mailbox = \(Self.tomlQuoted(mailbox))")
                }
                lines.append("poll_interval_seconds = \(poll.pollIntervalSeconds)")
                lines.append("poll_limit = \(poll.limit)")
            }
            lines.append("")
        }
        return lines
    }

    private func renderPluginsTOML() -> [String] {
        [
            "[plugins]",
            "plugins_dir = \(Self.tomlQuoted(plugins.pluginsDir))",
            "marketplace_index_url = \(Self.tomlQuoted(plugins.marketplaceIndexURL))",
            "auto_rescan = \(plugins.autoRescan ? "true" : "false")",
            ""
        ]
    }

    private func renderMediaTOML() -> [String] {
        var lines: [String] = []
        if media.timeoutSeconds != MediaConfig.defaultTimeoutSeconds {
            lines.append("[media]")
            lines.append("timeout_seconds = \(media.timeoutSeconds)")
            lines.append("")
        }
        lines += renderArrSection(name: "sonarr", config: media.sonarr, defaultAPIKeyEnv: ArrInstanceConfig.defaultSonarrAPIKeyEnv)
        lines += renderArrSection(name: "radarr", config: media.radarr, defaultAPIKeyEnv: ArrInstanceConfig.defaultRadarrAPIKeyEnv)
        return lines
    }

    /// Renders one `[media.<service>]` section, or nothing when stock.
    private func renderArrSection(name: String, config: ArrInstanceConfig, defaultAPIKeyEnv: String) -> [String] {
        guard config.isCustomized(defaultAPIKeyEnv: defaultAPIKeyEnv) else { return [] }
        var lines: [String] = [
            "[media.\(name)]",
            "enabled = \(config.enabled ? "true" : "false")"
        ]
        if let url = NormalizedText.value(config.url) {
            lines.append("url = \(Self.tomlQuoted(url))")
        }
        // Emitted even when it matches the conventional name so a customized
        // section stays explicit; an omitted key decodes back to stock, which is
        // why nil and default intentionally share the omitted form.
        if let apiKeyEnv = NormalizedText.value(config.apiKeyEnv) {
            lines.append("api_key_env = \(Self.tomlQuoted(apiKeyEnv))")
        }
        if let profile = NormalizedText.value(config.defaultQualityProfile) {
            lines.append("default_quality_profile = \(Self.tomlQuoted(profile))")
        }
        if let folder = NormalizedText.value(config.defaultRootFolder) {
            lines.append("default_root_folder = \(Self.tomlQuoted(folder))")
        }
        lines.append("")
        return lines
    }

    /// Saves and validates the configuration to a file URL.
    /// Creates a `.bak` backup file if the target already exists,
    /// and atomically replaces the file.
    public func save(to fileURL: URL? = nil) throws {
        let url = fileURL ?? Self.defaultConfigFileURL()
        try validate()
        let tomlText = renderTOML()
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            let backupURL = url.appendingPathExtension("bak")
            // Stale backup removal is best-effort; a missing backup is
            // expected on first save so its failure never blocks the write.
            try? FileManager.default.removeItem(at: backupURL)
            // The backup must succeed before overwriting so a copy failure
            // never leaves the config replaced without a recovery copy.
            try FileManager.default.copyItem(at: url, to: backupURL)
        }
        try tomlText.write(to: url, atomically: true, encoding: .utf8)
    }

    private func renderDesktopTOML() -> [String] {
        var lines = ["[desktop]"]
        lines.append("max_image_dimension = \(desktop.maxImageDimension)")
        lines.append("jpeg_quality = \(desktop.jpegQuality)")
        lines.append("blocked_apps = [\(desktop.blockedApps.map { Self.tomlQuoted($0) }.joined(separator: ", "))]")
        lines.append("")
        return lines
    }

    /// Renders the additive `[security]` section.
    private func renderSecurityTOML() -> [String] {
        [
            "[security]",
            "untrusted_labeling = \(security.untrustedLabeling ? "true" : "false")",
            "email_credential_filter = \(security.emailCredentialFilter ? "true" : "false")",
            ""
        ]
    }

    /// Renders the additive `[goals]` section.
    private func renderGoalsTOML() -> [String] {
        [
            "[goals]",
            "enabled = \(goals.enabled ? "true" : "false")",
            "step_interval_minutes = \(goals.stepIntervalMinutes)",
            "max_active_goals = \(goals.maxActiveGoals)",
            "max_steps_per_goal = \(goals.maxStepsPerGoal)",
            "plan_timeout_seconds = \(goals.planTimeoutSeconds)",
            "max_triggers_per_goal = \(goals.maxTriggersPerGoal)",
            "max_tool_iterations = \(goals.maxToolIterations)",
            "max_step_budget_exceeded_retries = \(goals.maxStepBudgetExceededRetries)",
            ""
        ]
    }

    /// Renders the additive `[bash]` section.
    private func renderBashTOML() -> [String] {
        var lines: [String] = [
            "[bash]",
            "enabled = \(bash.enabled ? "true" : "false")",
            "default_action = \(Self.tomlQuoted(bash.defaultAction.rawValue))",
            "timeout_seconds = \(bash.timeoutSeconds)",
            "allow_network = \(bash.allowNetwork ? "true" : "false")",
            "cpu_seconds = \(bash.cpuSeconds)",
            "memory_mb = \(bash.memoryMB)",
            "sandbox_mode = \(Self.tomlQuoted(bash.sandboxMode.rawValue))",
            "host_allow_patterns = \(Self.tomlStringArray(bash.hostAllowPatterns))",
            ""
        ]
        for rule in bash.rules {
            lines.append("[[bash.rules]]")
            lines.append("pattern = \(Self.tomlQuoted(rule.pattern))")
            lines.append("action = \(Self.tomlQuoted(rule.action.rawValue))")
            lines.append("")
        }
        return lines
    }

    /// Renders the additive `[proactive]` section.
    private func renderProactiveTOML() -> [String] {
        [
            "[proactive]",
            "mode = \(Self.tomlQuoted(proactive.mode.rawValue))",
            "judge_timeout_seconds = \(proactive.judgeTimeoutSeconds)",
            ""
        ]
    }

    /// Renders the additive `[ideas]` section.
    private func renderIdeasTOML() -> [String] {
        [
            "[ideas]",
            "enabled = \(ideas.enabled ? "true" : "false")",
            "max_per_cycle = \(ideas.maxPerCycle)",
            "timeout_seconds = \(ideas.timeoutSeconds)",
            ""
        ]
    }

    /// Renders the additive `[fanout]` section. Every knob renders so a saved file documents the
    /// fan-out policy and a round-trip never depends on an implicit default silently diverging from
    /// what was written.
    private func renderFanOutTOML() -> [String] {
        [
            "[fanout]",
            "max_workers = \(fanOut.maxWorkers)",
            "worker_timeout_seconds = \(fanOut.workerTimeoutSeconds)",
            "full_tools = \(fanOut.fullTools ? "true" : "false")",
            ""
        ]
    }

    /// Renders the additive `[workspace]` section. Every knob renders so a saved file documents the
    /// scratch quotas and a round-trip never depends on an implicit default silently diverging from
    /// what was written.
    private func renderWorkspaceTOML() -> [String] {
        [
            "[workspace]",
            "quota_mb = \(workspace.quotaMB)",
            "quota_files = \(workspace.quotaFiles)",
            "tmp_ttl_days = \(workspace.tmpTTLDays)",
            ""
        ]
    }

    /// Renders the additive `[persona]` section.
    private func renderPersonaTOML() -> [String] {
        [
            "[persona]",
            "assistant_name = \(Self.tomlQuoted(persona.assistantName))",
            "tone = \(Self.tomlQuoted(persona.tone.rawValue))",
            "style = \(Self.tomlQuoted(persona.style))",
            "user_name = \(Self.tomlQuoted(persona.userName))",
            "avatar = \(Self.tomlQuoted(persona.avatar.rawValue))",
            ""
        ]
    }

    /// Renders the additive `[notifications]` section.
    private func renderNotificationsTOML() -> [String] {
        var lines = [
            "[notifications]",
            "approval_requested = \(notifications.approvalRequested)",
            "scheduler_run = \(notifications.schedulerRun)",
            "goal_advance = \(notifications.goalAdvance)",
            "idea_proposed = \(notifications.ideaProposed)",
            "index_failed = \(notifications.indexFailed)",
            "chat_failed = \(notifications.chatFailed)"
        ]
        if !notifications.pushContact.isEmpty {
            lines.append("push_contact = \(Self.tomlQuoted(notifications.pushContact))")
        }
        if notifications.apnsEnabled {
            lines.append("apns_enabled = true")
        }
        if !notifications.apnsTeamId.isEmpty {
            lines.append("apns_team_id = \(Self.tomlQuoted(notifications.apnsTeamId))")
        }
        if !notifications.apnsKeyId.isEmpty {
            lines.append("apns_key_id = \(Self.tomlQuoted(notifications.apnsKeyId))")
        }
        if !notifications.apnsBundleId.isEmpty, notifications.apnsBundleId != "com.volcrypt.RuneWeaver" {
            lines.append("apns_bundle_id = \(Self.tomlQuoted(notifications.apnsBundleId))")
        }
        if !notifications.apnsEnvironment.isEmpty, notifications.apnsEnvironment != "sandbox" {
            lines.append("apns_environment = \(Self.tomlQuoted(notifications.apnsEnvironment))")
        }
        if !notifications.apnsPrivacyMode.isEmpty, notifications.apnsPrivacyMode != "minimal" {
            lines.append("apns_privacy_mode = \(Self.tomlQuoted(notifications.apnsPrivacyMode))")
        }
        lines.append("")
        return lines
    }
}

// swiftformat:enable extensionAccessControl
