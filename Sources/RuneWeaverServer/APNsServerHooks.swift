// Rune Weaver Server — Shared APNs alert & Live Activity fan-out helpers.

import Foundation
import RuneWeaverCore

/// Creates the production or hermetic `APNsSender` during server boot.
func makeBootAPNsSender(dbPath: String, notificationsBox: NotificationsConfigBox) -> APNsSender {
    let isHermetic = ProcessInfo.processInfo.environment["RUNEWEAVER_HERMETIC_TESTS"] == "1"
    return APNsSender(
        keyStore: isHermetic ? InMemoryAPNsKeyStore() : KeychainAPNsKeyStore(),
        deviceStore: APNsDeviceStore(dbPath: dbPath),
        transport: isHermetic ? NoOpAPNsTransport() : URLSessionAPNsTransport(),
        notificationsBox: notificationsBox
    )
}

/// Broadcasts an `RW_APPROVAL` push alert for a newly filed permission request.
func broadcastAPNsApprovalAlert(_ request: PermissionRequest, apnsSender: APNsSender) async {
    let label = request.assessment?.severity.rawValue ?? "unknown"
    _ = await apnsSender.broadcastAlert(APNsAlertPayload(
        title: "Action Requires Attention",
        body: "\(request.toolName) (\(label)) — Decide in Inbox.",
        category: "RW_APPROVAL",
        approvalID: request.id,
        sessionID: request.sessionID,
        toolName: request.toolName,
        displayTarget: request.displayTarget,
        severity: label,
        url: "runeweaver://approval/\(request.id.uuidString)",
        collapseID: "approval-\(request.id.uuidString)",
        threadID: "approvals"
    ))
}

/// Maps run log transitions to ActivityKit Live Activity `update` / `end` APNs pushes.
func broadcastLiveActivityForRun(_ entry: RunLogEntry, apnsSender: APNsSender) async {
    let lower = entry.status.lowercased()
    let isTerminal = ["ok", "error", "failed", "cancelled", "denied", "budget_exceeded", "skipped"].contains(lower)
    let needsApproval = lower == "awaiting_approval"
    let mood = needsApproval ? "attention" : (isTerminal ? "idle" : "working")
    let phase = needsApproval ? "Approval needed" : (isTerminal ? lower.capitalized : "Working…")
    let state = APNsLiveActivityContentState(
        status: lower,
        phaseLabel: phase,
        toolName: entry.toolActions.last?.toolName,
        needsApproval: needsApproval,
        wispMood: mood
    )
    _ = await apnsSender.broadcastLiveActivityUpdate(
        runID: entry.id,
        sessionID: entry.sessionID,
        event: isTerminal ? "end" : "update",
        state: state
    )
}
