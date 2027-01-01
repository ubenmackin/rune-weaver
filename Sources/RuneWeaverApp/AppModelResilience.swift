// Rune Weaver App — Always-On mode management and bounded in-app server auto-recovery.

import Foundation
import RuneWeaverCore

@MainActor
extension AppModel {
    static let recoveryBackoffSeconds: [TimeInterval] = [2, 5, 15]
    static let recoveryWindowSeconds: TimeInterval = 10 * 60
    static let maxRecoveriesPerWindow = 3

    /// Applies one of the 3 mutually exclusive Always-On modes and refreshes published status.
    public func setAlwaysOnMode(_ mode: AlwaysOnMode) {
        alwaysOnError = nil
        do {
            try alwaysOnService.setMode(mode)
            alwaysOnMode = alwaysOnService.currentMode()
            needsLoginItemApproval = alwaysOnService.needsLoginItemApproval
        } catch {
            alwaysOnError = error.localizedDescription
            alwaysOnMode = alwaysOnService.currentMode()
            needsLoginItemApproval = alwaysOnService.needsLoginItemApproval
            RuneWeaverLog.app.warning("Always-On mode switch to \(mode.rawValue) failed: \(error.localizedDescription)")
        }
    }

    /// Read-only resilience telemetry surfaced on `GET /health`.
    public func resilienceSnapshot(now: Date = Date()) -> ResilienceSnapshot {
        ResilienceSnapshot(
            mode: alwaysOnMode,
            uptimeSeconds: max(0, Int(now.timeIntervalSince(bootedAt))),
            serverRestarts: serverRestartCount,
            needsLoginItemApproval: needsLoginItemApproval,
            lastRecoveryAt: lastServerRecoveryAt?.timeIntervalSince1970
        )
    }

    /// Decides whether an unexpected server exit should trigger automatic bounded recovery.
    func recoveryDelayIfEligible(now: Date = Date()) -> TimeInterval? {
        guard !isTerminated, !isRestarting, isRunning, !isServerFailed else {
            return nil
        }
        recentRecoveryDates = recentRecoveryDates.filter { now.timeIntervalSince($0) < Self.recoveryWindowSeconds }
        guard recentRecoveryDates.count < Self.maxRecoveriesPerWindow else {
            return nil
        }
        let attemptIndex = min(recentRecoveryDates.count, Self.recoveryBackoffSeconds.count - 1)
        return Self.recoveryBackoffSeconds[attemptIndex]
    }

    /// Automatically restarts the embedded server with bounded backoff when it exits unexpectedly.
    func handleUnexpectedServerExit() {
        guard !isTerminated, !isRestarting else { return }
        let now = Date()
        guard let delay = recoveryDelayIfEligible(now: now) else {
            if isRunning {
                setServerFailed(detail: "Server stopped repeatedly; use Retry Server.")
            }
            return
        }
        recentRecoveryDates.append(now)
        serverRestartCount += 1
        lastServerRecoveryAt = now
        RuneWeaverLog.app.warning(
            "Embedded server exited unexpectedly; auto-recovering in \(Int(delay))s (attempt \(recentRecoveryDates.count)/\(Self.maxRecoveriesPerWindow))."
        )
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !self.isTerminated else { return }
            self.restartServerToAdoptToken()
        }
    }
}
