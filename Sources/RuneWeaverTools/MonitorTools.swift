// Rune Weaver Tools — Turn-scoped `monitor.report` tool for stateful monitors and heartbeat turns.

import Foundation
import RuneWeaverCore

/// Suite constructor for `monitor.report`.
public enum MonitorTools {
    /// Tool names in canonical registration order.
    public static let toolNames: [String] = ["monitor.report"]

    /// Builds the `monitor.report` tool backed by the shared turn-scoped inbox.
    public static func makeTools(inbox: MonitorReportInbox) -> [any Tool] {
        [MonitorReportTool(inbox: inbox)]
    }
}

/// Reports whether a stateful monitor or proactive heartbeat turn observed a meaningful change.
/// Fails closed outside active monitor/heartbeat runs.
public struct MonitorReportTool: Tool, Sendable {
    public let name = "monitor.report"
    public let description =
        "Records the structured verdict for the current stateful monitor or heartbeat check. "
            + "Pass status='unchanged' to stay silent and archive this run, or status='changed' "
            + "with a concise summary to notify the owner. Optionally pass a compact JSON state "
            + "object to persist for comparison on the next check. Only valid during monitor or heartbeat turns."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""status":{"type":"string","enum":["unchanged","changed"],"description":"Whether something meaningful changed since the prior check"},"#
            + #""summary":{"type":"string","description":"Concise human-readable summary of what was observed"},"#
            + #""state":{"description":"Optional compact JSON object or value stored as the baseline for the next check"},"#
            + #""title":{"type":"string","description":"Optional Briefing card headline when status='changed'"},"#
            + #""kind":{"type":"string","enum":["alert","digest","update"],"description":"Optional Briefing card type (default alert)"},"#
            + #""severity":{"type":"string","enum":["info","notable","urgent"],"description":"Optional Briefing urgency (default notable)"},"#
            + #""body":{"type":"string","description":"Optional markdown details rendered inside a collapsible section on the Briefing card"},"#
            + #""metrics":{"type":"array","items":{"type":"object","properties":{"#
            + #""label":{"type":"string"},"value":{"type":"string"},"#
            + #""tone":{"type":"string","enum":["default","positive","warning","danger"]}},"#
            + #""required":["label","value"]},"description":"Optional compact metric chips (max 6)"},"#
            + #""highlights":{"type":"array","items":{"type":"object","properties":{"#
            + #""badge":{"type":"string"},"tone":{"type":"string","enum":["default","positive","warning","danger"]},"#
            + #""title":{"type":"string"},"subtitle":{"type":"string"},"#
            + #""sessionId":{"type":"string"},"approvalId":{"type":"string"}},"#
            + #""required":["badge","title"]},"description":"Optional structured highlight rows (max 6)"},"#
            + #""actionUrl":{"type":"string","description":"Optional http(s) URL for the Briefing action button"},"#
            + #""actionLabel":{"type":"string","description":"Optional label for the Briefing action button"}},"#
            + #""required":["status","summary"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.trusted

    private let inbox: MonitorReportInbox

    /// Creates a `monitor.report` tool bound to `inbox`.
    public init(inbox: MonitorReportInbox) {
        self.inbox = inbox
    }

    private struct ResponseEnvelope: Encodable {
        let recorded: Bool
        let status: MonitorReportStatus
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let data = Data(input.argumentsJSON.utf8)
        let rawObject: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure("Invalid monitor.report arguments: expected a JSON object.", callID: input.callID)
            }
            rawObject = parsed
        } catch {
            return .failure("Invalid monitor.report arguments: malformed JSON.", callID: input.callID)
        }
        guard let statusRaw = (rawObject["status"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            let status = MonitorReportStatus(rawValue: statusRaw)
        else {
            return .failure("Invalid monitor.report status: expected 'unchanged' or 'changed'.", callID: input.callID)
        }
        guard let summaryRaw = (rawObject["summary"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !summaryRaw.isEmpty
        else {
            return .failure("Invalid monitor.report summary: must be a non-empty string.", callID: input.callID)
        }
        var stateJSON: String?
        if let stateValue = rawObject["state"], !(stateValue is NSNull) {
            if let text = stateValue as? String {
                stateJSON = MonitorStateStore.boundedStateJSON(text)
            } else if JSONSerialization.isValidJSONObject(stateValue),
                      let encoded = try? JSONSerialization.data(withJSONObject: stateValue, options: [.sortedKeys]),
                      let text = String(data: encoded, encoding: .utf8)
            {
                stateJSON = MonitorStateStore.boundedStateJSON(text)
            }
        }
        let boundedSummary = MonitorStateStore.boundedSummary(summaryRaw) ?? summaryRaw
        let briefingDraft = status == .changed ? BriefingDraft.parse(from: rawObject) : nil
        let report = MonitorReport(status: status, summary: boundedSummary, stateJSON: stateJSON, briefing: briefingDraft)
        let accepted = await inbox.record(sessionID: context.conversationID, report: report)
        guard accepted else {
            return .failure(
                "monitor.report is only available during an active stateful monitor or heartbeat run.",
                callID: input.callID
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = (try? encoder.encode(ResponseEnvelope(recorded: true, status: status)))
            .flatMap { String(data: $0, encoding: .utf8) }
            ?? "{\"recorded\":true,\"status\":\"\(status.rawValue)\"}"
        return .success(payload, callID: input.callID)
    }
}
