// Rune Weaver Core — Shared Always-On resilience types and LaunchAgent plist builder.

import Foundation

/// Mutually exclusive startup and crash-supervision modes for the macOS Menu Bar app.
public enum AlwaysOnMode: String, Sendable, Codable, CaseIterable, Equatable {
    /// Started manually only; neither Login Item nor LaunchAgent registered.
    case manual
    /// Registered via Apple's `SMAppService.mainApp` Login Item (no crash relaunch).
    case loginItem = "login_item"
    /// Managed by user LaunchAgent with `KeepAlive: { SuccessfulExit: false }` so crashes auto-restart while Quit stays quit.
    case crashGuarded = "crash_guarded"

    public var displayName: String {
        switch self {
        case .manual:
            "Off (Manual)"
        case .loginItem:
            "Start at Login"
        case .crashGuarded:
            "Always-On Guard"
        }
    }
}

/// Read-only resilience telemetry surfaced on `GET /health` and System Pulse.
public struct ResilienceSnapshot: Sendable, Codable, Equatable {
    public let mode: AlwaysOnMode
    public let uptimeSeconds: Int
    public let serverRestarts: Int
    public let needsLoginItemApproval: Bool
    public let lastRecoveryAt: Double?

    public init(
        mode: AlwaysOnMode,
        uptimeSeconds: Int,
        serverRestarts: Int = 0,
        needsLoginItemApproval: Bool = false,
        lastRecoveryAt: Double? = nil
    ) {
        self.mode = mode
        self.uptimeSeconds = max(0, uptimeSeconds)
        self.serverRestarts = max(0, serverRestarts)
        self.needsLoginItemApproval = needsLoginItemApproval
        self.lastRecoveryAt = lastRecoveryAt
    }
}

/// Deterministic builder for user-domain `~/Library/LaunchAgents/*.plist` supervision files.
public enum LaunchAgentPlistBuilder: Sendable {
    public static let appLabel = "com.runeweaver.app"
    public static let headlessLabel = "com.runeweaver.server"
    public static let defaultThrottleInterval = 10

    /// Returns the user LaunchAgents plist URL for a given label.
    public static func defaultAgentURL(
        label: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist", isDirectory: false)
    }

    /// Returns the standard log directory (`~/.runeweaver/logs`).
    public static func defaultLogsDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory.appendingPathComponent(".runeweaver/logs", isDirectory: true)
    }

    /// Builds a LaunchAgent XML plist supervising `RuneWeaverApp` (`KeepAlive: { SuccessfulExit: false }`).
    public static func buildAppAgentPlist(
        executablePath: String,
        logsDirectory: URL = defaultLogsDirectory(),
        throttleInterval: Int = defaultThrottleInterval
    ) throws -> Data {
        let logOut = logsDirectory.appendingPathComponent("app-stdout.log").path
        let logErr = logsDirectory.appendingPathComponent("app-stderr.log").path
        let dict: [String: Any] = [
            "Label": appLabel,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": max(5, throttleInterval),
            "ProcessType": "Interactive",
            "StandardOutPath": logOut,
            "StandardErrorPath": logErr
        ]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    /// Builds a LaunchAgent XML plist supervising headless `rune-weaver serve`.
    public static func buildHeadlessAgentPlist(
        cliPath: String,
        extraArguments: [String] = [],
        logsDirectory: URL = defaultLogsDirectory(),
        throttleInterval: Int = defaultThrottleInterval
    ) throws -> Data {
        let logOut = logsDirectory.appendingPathComponent("server-stdout.log").path
        let logErr = logsDirectory.appendingPathComponent("server-stderr.log").path
        let dict: [String: Any] = [
            "Label": headlessLabel,
            "ProgramArguments": [cliPath, "serve"] + extraArguments,
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": max(5, throttleInterval),
            "ProcessType": "Background",
            "StandardOutPath": logOut,
            "StandardErrorPath": logErr
        ]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }
}
