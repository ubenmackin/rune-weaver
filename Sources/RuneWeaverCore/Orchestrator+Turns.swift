// Rune Weaver Core — Turn helpers, token emission, and recall history for Orchestrator.

import Foundation

extension Orchestrator {
    /// Emits turn-token progress to the request event sink.
    func emitTurnTokens(
        billed: Int?,
        billedTokens: inout Int?,
        roundIndex: Int,
        request: TurnLoopRequest,
        contextTokens: Int?
    ) async {
        guard let billed, billed >= 0 else { return }
        billedTokens = (billedTokens ?? 0) + billed
        if let turnTotal = billedTokens {
            let cumulativeTurnTotal = if let prior = request.priorBilledTokens, prior >= 0 {
                prior + turnTotal
            } else {
                turnTotal
            }
            await request.onEvent?(.turnTokens(
                roundIndex: roundIndex,
                roundTokens: billed,
                turnTotalTokens: cumulativeTurnTotal,
                contextTokens: contextTokens
            ))
        }
    }

    /// Builds the working-memory note recording one tool round's intent.
    func assistantNoteMessage(text: String, calls: [ToolInput], reasoning: String? = nil) -> Message {
        Message(
            role: .assistant,
            content: OrchestratorToolLoop.assistantNoteContent(text: text, calls: calls),
            reasoning: reasoning
        )
    }

    /// Stable recall slot keeping the prefix identical across rounds.
    public static func stableHistoryWithRecall(_ history: [Message], recall: Message?) -> [Message] {
        MemoryEngine.historyWithRecall(history, recall: recall)
    }

    /// Safe single-line recall observability, never content. IDs, sources, and scores are safe to
    /// log; hit content and queries never enter this line.
    public static func recallDiagnosticsLogLine(_ diagnostics: RecallDiagnostics) -> String {
        "Orchestrator: recall \(diagnostics.logLine)"
    }

    /// Stable two-slot history keeping the prefix identical across rounds.
    public static func stableHistoryWithRecallAndStarter(
        _ history: [Message],
        recall: Message?,
        starterPack: Message?
    ) -> [Message] {
        let withRecall = MemoryEngine.historyWithRecall(history, recall: recall)
        return MemoryEngine.historyWithRecall(withRecall, recall: starterPack)
    }

    /// Combines the trusted starter pack and optional active Space footing into one
    /// prefix-cache-safe system message placed immediately before the last user turn.
    public static func mergeStarterAndSpace(starterPack: Message?, spaceContext: Message?) -> Message? {
        mergeStarterContext(starterPack: starterPack, spaceContext: spaceContext, skillCatalog: nil)
    }

    /// Combines the trusted starter pack, active Space footing, and compact playbook catalog
    /// into one prefix-cache-safe system message placed immediately before the last user turn.
    public static func mergeStarterContext(
        starterPack: Message?,
        spaceContext: Message?,
        skillCatalog: Message?
    ) -> Message? {
        let parts = [starterPack?.content, spaceContext?.content, skillCatalog?.content].compactMap(\.self)
        guard !parts.isEmpty else { return nil }
        return Message(role: .system, content: parts.joined(separator: "\n\n"))
    }

    /// Shared turn wiring for automatic recall plus starter footing.
    public static func resolveTurnRecallAndStarter(
        engine: MemoryEngine,
        query: String,
        sessionID: UUID,
        embedder: any EmbeddingsBackend?,
        labelingEnabled: Bool,
        budgets: RecallBudgets,
        currentDate: Date = Date()
    ) async throws -> TurnRecallAndStarter {
        let effectiveBudgets = budgets.clamped()
        let plan = MemoryQueryRouter.plan(for: query, currentDate: currentDate, budgets: effectiveBudgets)
        let (recall, diagnostics) = try await engine.recallMessageWithDiagnostics(
            for: query,
            sessionID: sessionID,
            embedder: embedder,
            labelingEnabled: labelingEnabled,
            budgets: effectiveBudgets,
            plan: plan
        )
        let starterPack = await RecallStarterPack.build(for: engine, goalLine: nil, budgets: effectiveBudgets)
        return TurnRecallAndStarter(recall: recall, starterPack: starterPack, diagnostics: diagnostics, plan: plan)
    }

    /// Refreshes recall-augmented history after one tool round.
    /// A nil current ID derives the last user message so resumed turns
    /// keep the same inline-versus-manifest split as the opening round.
    func refreshedWorkingMessages(
        sessionID: UUID,
        recall: Message?,
        starterPack: Message?,
        systemPrompt: String?,
        currentUserMessageID: UUID? = nil
    ) async -> [Message] {
        let base = await conversations.workingHistory(for: sessionID, systemPrompt: systemPrompt ?? self.systemPrompt)
        let stable = Self.stableHistoryWithRecallAndStarter(base, recall: recall, starterPack: starterPack)
        let effectiveCurrentUserID = currentUserMessageID ?? stable.last(where: { $0.role == .user })?.id
        return await MediaMessageMaterializer.materialize(
            messages: stable,
            currentUserMessageID: effectiveCurrentUserID,
            store: mediaStore
        )
    }

    /// Stores the final assistant text when it carries user-visible content or presented media.
    /// Returns the persisted note so callers can stamp the response completion from the same
    /// creation instant the history reload path reads, keeping live and reload in agreement.
    @discardableResult
    func storeFinalAssistantText(
        _ finalText: String,
        reasoning: String? = nil,
        media: [MediaReference] = [],
        sessionID: UUID,
        pendingEpisodic: inout [(content: String, role: Message.Role)]
    ) async -> Message? {
        // Presented media alone justifies a note: a media turn with blank text must still
        // persist so the refs survive history reload, mirroring the assistant media turn.
        guard OrchestratorToolLoop.shouldStoreAssistantText(finalText) || !media.isEmpty else { return nil }
        let note = Message(role: .assistant, content: finalText, media: media.isEmpty ? nil : media, reasoning: reasoning)
        // Stamp from the stored instant so the live response and the history reload share one time.
        let persisted = await conversations.append(note, to: sessionID)
        pendingEpisodic.append((finalText, .assistant))
        return persisted
    }
}
