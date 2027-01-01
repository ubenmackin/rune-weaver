// Rune Weaver Server — Async wait-for-reply evaluation and resumption inside ServerSchedulerWorker.

import Foundation
import RuneWeaverCore

private struct WaitEmailEnvelope: Decodable {
    struct Item: Decodable {
        let id: String
        let subject: String?
        let from: String?
        let snippet: String?
        let date: String?
        let mailbox: String?
        let account: String?
    }

    let messages: [Item]
}

private struct WaitMessagesEnvelope: Decodable {
    let messages: [WaitMessageItem]
}

private struct WaitMessageItem: Decodable {
    let id: String
    let text: String
    let date: String?
    let isFromMe: Bool?
    let sender: String?
    let chatID: String?
    let chatDisplayName: String?

    enum CodingKeys: String, CodingKey {
        case id, text, date, isFromMe, sender
        case chatID = "chatId"
        case chatDisplayName
    }
}

private struct WaitResumePrompt: Sendable {
    let text: String
    let eventKind: ProactiveEventKind
    let badgeTitle: String
}

private struct MatchedWaitReply: Sendable {
    let channel: String
    let toolName: String
    let summary: String
    let rawPayload: String
}

extension ServerSchedulerWorker {
    static let waitPollIntervalSeconds: TimeInterval = 60

    /// Evaluates active wait-for-reply workflows, checking deadlines first and then inbound replies.
    /// Returns `true` if any wait changed status so callers can broadcast `waits_changed`.
    func evaluateActiveWaits(now: Date) async -> Bool {
        guard let waitStore else { return false }
        let active: [WaitCondition]
        do {
            active = try await waitStore.listActive()
        } catch {
            await logger?("Wait scan failed: \(error.localizedDescription)")
            return false
        }
        let liveIDs = Set(active.map(\.id))
        lastWaitPoll = lastWaitPoll.filter { liveIDs.contains($0.key) }
        guard !active.isEmpty else { return false }

        var mutated = false
        for wait in active {
            if now >= wait.expiresAt {
                if let claimed = try? await waitStore.claimTimedOut(id: wait.id, now: now) {
                    mutated = true
                    await executeWaitResume(wait: claimed, reply: nil, now: now)
                }
                continue
            }
            if let last = lastWaitPoll[wait.id], now.timeIntervalSince(last) < Self.waitPollIntervalSeconds {
                continue
            }
            lastWaitPoll[wait.id] = now

            guard let match = await findMatchingReply(for: wait) else { continue }
            if let claimed = try? await waitStore.claimReplied(id: wait.id, matchedSummary: match.summary, now: now) {
                mutated = true
                await executeWaitResume(wait: claimed, reply: match, now: now)
            }
        }
        return mutated
    }

    private func findMatchingReply(for wait: WaitCondition) async -> MatchedWaitReply? {
        let baseline = Set(wait.baselineIDs)
        if wait.channel == .email || wait.channel == .any, let hit = await checkEmailReply(for: wait, baseline: baseline) {
            return hit
        }
        if wait.channel == .messages || wait.channel == .any, let hit = await checkMessagesReply(for: wait, baseline: baseline) {
            return hit
        }
        return nil
    }

    private func checkEmailReply(for wait: WaitCondition, baseline: Set<String>) async -> MatchedWaitReply? {
        var args: [String: Any] = [
            "account": WaitValidation.normalizedOptional(wait.emailAccount) ?? "default",
            "limit": 20
        ]
        if let sender = WaitValidation.normalizedOptional(wait.expectedSender) {
            args["from"] = sender
        }
        if let keyword = WaitValidation.normalizedOptional(wait.subjectOrKeyword) {
            args["query"] = keyword
        }
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let json = String(data: data, encoding: .utf8)
        else { return nil }

        let result = await toolBus.execute(
            toolCall: ToolInput(toolName: "email.search", argumentsJSON: json),
            context: ToolContext(conversationID: UUID())
        )
        guard !result.isError,
              let payload = result.content.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(WaitEmailEnvelope.self, from: payload)
        else { return nil }

        for item in decoded.messages {
            let key = "email:\(item.id)"
            if baseline.contains(key) { continue }
            if let itemDate = parseFlexibleISO(item.date), itemDate < wait.createdAt {
                continue
            }
            let sender = item.from ?? ""
            let subject = item.subject ?? ""
            let snippet = item.snippet ?? ""
            guard WaitValidation.matchesMessage(wait: wait, sender: sender, subject: subject, body: snippet, chatID: nil) else {
                continue
            }
            let summary = "Email from \(sender.isEmpty ? "unknown" : sender)\(subject.isEmpty ? "" : ": \(subject)")"
            let raw = "From: \(sender)\nSubject: \(subject)\nDate: \(item.date ?? "")\nMailbox: \(item.mailbox ?? "INBOX")\n\n\(snippet)"
            return MatchedWaitReply(channel: "email", toolName: "email.search", summary: summary, rawPayload: raw)
        }
        return nil
    }

    private func checkMessagesReply(for wait: WaitCondition, baseline: Set<String>) async -> MatchedWaitReply? {
        let result = await toolBus.execute(
            toolCall: ToolInput(toolName: "messages.search", argumentsJSON: #"{"limit":25}"#),
            context: ToolContext(conversationID: UUID())
        )
        guard !result.isError,
              let payload = result.content.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(WaitMessagesEnvelope.self, from: payload)
        else { return nil }

        for item in decoded.messages {
            if item.isFromMe == true { continue }
            let key = "messages:\(item.id)"
            if baseline.contains(key) { continue }
            if let itemDate = parseFlexibleISO(item.date), itemDate < wait.createdAt {
                continue
            }
            let sender = item.sender ?? ""
            guard WaitValidation.matchesMessage(wait: wait, sender: sender, subject: "", body: item.text, chatID: item.chatID) else {
                continue
            }
            let preview = String(item.text.prefix(100))
            let summary = "Message from \(sender.isEmpty ? "unknown" : sender): \(preview)"
            let raw = "From: \(sender)\nChat: \(item.chatDisplayName ?? item.chatID ?? "")\nDate: \(item.date ?? "")\n\n\(item.text)"
            return MatchedWaitReply(channel: "messages", toolName: "messages.search", summary: summary, rawPayload: raw)
        }
        return nil
    }

    private func executeWaitResume(wait: WaitCondition, reply: MatchedWaitReply?, now: Date) async {
        let startTime = now
        let sessionID: UUID
        if let origin = wait.originSessionID, await conversations.session(id: origin) != nil {
            sessionID = origin
        } else {
            let created = await conversations.createSession(goalID: wait.goalID, spaceID: wait.spaceID)
            sessionID = created.id
        }

        let resume = buildWaitResumePrompt(wait: wait, reply: reply)
        let initialEntry = await runs.append(
            kind: "wait_resume",
            status: "running",
            message: resume.badgeTitle,
            sessionID: sessionID,
            durationMs: 0
        )
        await hub.broadcastRun(initialEntry)

        do {
            let response = try await orchestrator.process(
                input: UserInput(
                    text: resume.text,
                    sessionID: sessionID,
                    source: "wait_resume"
                ),
                onEvent: { [hub] event in
                    await broadcastWSEventFrame(event, sessionID: sessionID, hub: hub)
                }
            )
            let finishedAt = Date()
            let durationMs = Int(finishedAt.timeIntervalSince(startTime) * 1000)
            let status = response.isParked ? "awaiting_approval" : (response.isBudgetExceeded ? "error" : "ok")
            if let entry = await runs.update(
                id: initialEntry.id,
                status: status,
                response: response.text,
                toolActions: response.toolActions,
                totalTokens: response.totalTokens,
                durationMs: durationMs
            ) {
                await hub.broadcastRun(entry)
            }
            if let goalID = wait.goalID, let goalStore {
                let note = reply != nil ? "Reply received for '\(wait.title)'." : "Wait '\(wait.title)' timed out."
                _ = try? await goalStore.appendEvent(goalID: goalID, kind: .note, message: note)
            }
            let decision = await outcomeGate.decide(event: ProactiveEvent(
                kind: resume.eventKind,
                title: wait.title,
                outcome: response.text.isEmpty ? (reply?.summary ?? "Wait deadline reached.") : response.text
            ))
            if decision.surface, shouldSurfaceNotifications(.schedulerRun) {
                await notifyKindAware(
                    notifier,
                    kind: .schedulerRun,
                    config: notificationsBox.current,
                    title: "Rune Weaver: \(resume.badgeTitle)",
                    body: ProactiveEvent.makePreview(response.text.isEmpty ? (reply?.summary ?? "") : response.text),
                    identifier: NotifyID.normalize(nil)
                )
                await broadcastProactive(kind: resume.eventKind, title: wait.title, headline: decision.headline, sessionID: sessionID)
            }
        } catch {
            let finishedAt = Date()
            let durationMs = Int(finishedAt.timeIntervalSince(startTime) * 1000)
            if let entry = await runs.update(
                id: initialEntry.id,
                status: "error",
                response: "Wait resumption failed: \(error.localizedDescription)",
                totalTokens: 0,
                durationMs: durationMs
            ) {
                await hub.broadcastRun(entry)
            }
        }
    }

    private func buildWaitResumePrompt(wait: WaitCondition, reply: MatchedWaitReply?) -> WaitResumePrompt {
        if let reply {
            let labeled = ContentTrustLabeler.label(toolName: reply.toolName, content: reply.rawPayload)
            let text = """
            [Wait-for-Reply Resumed: \(wait.title)]
            A matching \(reply.channel) reply arrived.

            \(labeled)

            Follow-up instructions:
            \(wait.resumePrompt)
            """
            return WaitResumePrompt(text: text, eventKind: .waitReplyReceived, badgeTitle: "Reply Received: \(wait.title)")
        }
        let timeoutBody = wait.timeoutPrompt ?? "No matching reply arrived before the deadline. Summarize the situation and suggest next steps."
        let text = """
        [Wait-for-Reply Timed Out: \(wait.title)]
        The deadline expired without receiving a matching reply on \(wait.channel.rawValue).

        Follow-up instructions:
        \(timeoutBody)
        """
        return WaitResumePrompt(text: text, eventKind: .waitTimedOut, badgeTitle: "Wait Timed Out: \(wait.title)")
    }

    private func parseFlexibleISO(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return isoFrac.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }
}
