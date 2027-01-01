// Rune Weaver Tools — Turn-scoped `briefing.publish` tool for background digests and alerts.

import Foundation
import RuneWeaverCore

/// Suite constructor for `briefing.publish`.
public enum BriefingTools {
    /// Tool names in canonical registration order.
    public static let toolNames: [String] = ["briefing.publish"]

    /// Builds the `briefing.publish` tool backed by the shared gate and store.
    public static func makeTools(
        gate: BriefingPublishGate,
        store: BriefingStore,
        onPublished: (@Sendable (BriefingItem) async -> Void)? = nil
    ) -> [any Tool] {
        [BriefingPublishTool(gate: gate, store: store, onPublished: onPublished)]
    }
}

/// Publishes a structured, dismissible Briefing card onto the owner's Dashboard.
/// Fails closed outside active scheduled, monitor, heartbeat, or goal runs.
public struct BriefingPublishTool: Tool, Sendable {
    public let name = "briefing.publish"
    public let description =
        "Publishes one structured, dismissible Briefing card onto the owner's Dashboard. "
            + "Use during scheduled digests, monitors, heartbeat checks, or goal runs to surface "
            + "alerts, key metrics, and urgent highlights cleanly without requiring the owner to open the run transcript. "
            + "Only valid during active background runs (max 3 per run)."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""title":{"type":"string","description":"Concise card headline"},"#
            + #""summary":{"type":"string","description":"Short human-readable summary"},"#
            + #""kind":{"type":"string","enum":["alert","digest","update"],"description":"Card type (default digest)"},"#
            + #""severity":{"type":"string","enum":["info","notable","urgent"],"description":"Urgency level (default notable)"},"#
            + #""body":{"type":"string","description":"Optional markdown details rendered inside a collapsible section"},"#
            + #""metrics":{"type":"array","items":{"type":"object","properties":{"#
            + #""label":{"type":"string"},"value":{"type":"string"},"#
            + #""tone":{"type":"string","enum":["default","positive","warning","danger"]}},"#
            + #""required":["label","value"]},"description":"Up to 6 compact metric chips"},"#
            + #""highlights":{"type":"array","items":{"type":"object","properties":{"#
            + #""badge":{"type":"string"},"tone":{"type":"string","enum":["default","positive","warning","danger"]},"#
            + #""title":{"type":"string"},"subtitle":{"type":"string"},"#
            + #""sessionId":{"type":"string"},"approvalId":{"type":"string"}},"#
            + #""required":["badge","title"]},"description":"Up to 6 structured highlight rows"},"#
            + #""actionUrl":{"type":"string","description":"Optional http(s) URL for the primary action button"},"#
            + #""actionLabel":{"type":"string","description":"Optional label for the action button"}},"#
            + #""required":["title","summary"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.trusted

    private let gate: BriefingPublishGate
    private let store: BriefingStore
    private let onPublished: (@Sendable (BriefingItem) async -> Void)?

    public init(
        gate: BriefingPublishGate,
        store: BriefingStore,
        onPublished: (@Sendable (BriefingItem) async -> Void)? = nil
    ) {
        self.gate = gate
        self.store = store
        self.onPublished = onPublished
    }

    private struct ResponseEnvelope: Encodable {
        let published: Bool
        let id: UUID
        let kind: BriefingKind
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let data = Data(input.argumentsJSON.utf8)
        let rawObject: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure("Invalid briefing.publish arguments: expected a JSON object.", callID: input.callID)
            }
            rawObject = parsed
        } catch {
            return .failure("Invalid briefing.publish arguments: malformed JSON.", callID: input.callID)
        }
        guard let draft = BriefingDraft.parse(from: rawObject), draft.title != nil, draft.summary != nil else {
            return .failure("Invalid briefing.publish arguments: non-empty 'title' and 'summary' are required.", callID: input.callID)
        }
        let result = await gate.record(sessionID: context.conversationID, draft: draft)
        guard result.accepted, let item = result.item else {
            return .failure(
                result.reason ?? "briefing.publish is only available during active background runs.",
                callID: input.callID
            )
        }
        let saved = await store.create(item)
        if let onPublished {
            await onPublished(saved)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = (try? encoder.encode(ResponseEnvelope(published: true, id: saved.id, kind: saved.kind)))
            .flatMap { String(data: $0, encoding: .utf8) }
            ?? "{\"published\":true,\"id\":\"\(saved.id.uuidString)\",\"kind\":\"\(saved.kind.rawValue)\"}"
        return .success(payload, callID: input.callID)
    }
}
