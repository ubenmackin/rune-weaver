// Rune Weaver App — Mutually exclusive Always-On coordinator (SMAppService vs LaunchAgent).

import Foundation
import RuneWeaverCore

/// Errors raised while configuring Always-On startup or crash supervision.
public enum AlwaysOnError: Error, LocalizedError, Sendable, Equatable {
    case requiresAppBundle
    case unavailable(String)
    case launchctlFailed(String)

    public var errorDescription: String? {
        switch self {
        case .requiresAppBundle:
            "Always-On requires running from the packaged Rune Weaver.app bundle."
        case let .unavailable(detail):
            detail
        case let .launchctlFailed(detail):
            "launchctl failed: \(detail)"
        }
    }
}

/// Coordinates the 3 mutually exclusive modes so `SMAppService` and `LaunchAgent` never double-launch.
public final class AlwaysOnService: Sendable {
    public typealias LaunchctlRunner = @Sendable (_ arguments: [String]) -> Result<String, AlwaysOnError>

    public let loginItems: any LaunchAtLoginManaging
    public let agentPlistURL: URL
    public let logsDirectory: URL
    public let appExecutablePath: String?
    private let launchctlRunner: LaunchctlRunner
    private let uidProvider: @Sendable () -> UInt32

    public init(
        loginItems: any LaunchAtLoginManaging = SystemLaunchAtLoginService(),
        agentPlistURL: URL = LaunchAgentPlistBuilder.defaultAgentURL(label: LaunchAgentPlistBuilder.appLabel),
        logsDirectory: URL = LaunchAgentPlistBuilder.defaultLogsDirectory(),
        appExecutablePath: String? = AlwaysOnService.defaultBundledExecutablePath(),
        launchctlRunner: @escaping LaunchctlRunner = AlwaysOnService.runSystemLaunchctl,
        uidProvider: @escaping @Sendable () -> UInt32 = { getuid() }
    ) {
        self.loginItems = loginItems
        self.agentPlistURL = agentPlistURL
        self.logsDirectory = logsDirectory
        self.appExecutablePath = appExecutablePath
        self.launchctlRunner = launchctlRunner
        self.uidProvider = uidProvider
    }

    public static func defaultBundledExecutablePath(bundle: Bundle = .main) -> String? {
        guard bundle.bundleURL.pathExtension.lowercased() == "app" else { return nil }
        return bundle.executableURL?.path
    }

    /// True when running from a packaged `.app` bundle (Login Items and LaunchAgent require it).
    public var isBundled: Bool {
        appExecutablePath != nil
    }

    /// Detects the active mode directly from disk + Login Item state.
    public func currentMode() -> AlwaysOnMode {
        if FileManager.default.fileExists(atPath: agentPlistURL.path) {
            return .crashGuarded
        }
        switch loginItems.currentStatus() {
        case .enabled, .requiresApproval:
            return .loginItem
        case .notRegistered, .unavailable:
            return .manual
        }
    }

    public var needsLoginItemApproval: Bool {
        loginItems.currentStatus() == .requiresApproval
    }

    public func openLoginItemsSettings() {
        loginItems.openSystemSettings()
    }

    /// Applies one of the 3 mutually exclusive modes cleanly.
    public func setMode(_ mode: AlwaysOnMode) throws {
        let domainTarget = "gui/\(uidProvider())"
        switch mode {
        case .manual:
            removeLaunchAgent(domainTarget: domainTarget)
            try? loginItems.unregister()
        case .loginItem:
            guard isBundled || loginItems.currentStatus() != .unavailable else {
                throw AlwaysOnError.requiresAppBundle
            }
            removeLaunchAgent(domainTarget: domainTarget)
            try loginItems.register()
        case .crashGuarded:
            guard let executablePath = appExecutablePath, !executablePath.isEmpty else {
                throw AlwaysOnError.requiresAppBundle
            }
            // Unregister Login Item first so login never spawns two instances.
            try? loginItems.unregister()
            let plistData = try LaunchAgentPlistBuilder.buildAppAgentPlist(
                executablePath: executablePath,
                logsDirectory: logsDirectory
            )
            try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
            let parent = agentPlistURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try plistData.write(to: agentPlistURL, options: [.atomic])
            _ = launchctlRunner(["bootout", "\(domainTarget)/\(LaunchAgentPlistBuilder.appLabel)"])
            if case let .failure(error) = launchctlRunner(["bootstrap", domainTarget, agentPlistURL.path]) {
                throw error
            }
        }
    }

    private func removeLaunchAgent(domainTarget: String) {
        if FileManager.default.fileExists(atPath: agentPlistURL.path) {
            _ = launchctlRunner(["bootout", "\(domainTarget)/\(LaunchAgentPlistBuilder.appLabel)"])
            try? FileManager.default.removeItem(at: agentPlistURL)
        }
    }

    public static func runSystemLaunchctl(_ arguments: [String]) -> Result<String, AlwaysOnError> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return .failure(.launchctlFailed(error.localizedDescription))
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if process.terminationStatus == 0 {
            return .success(outText)
        }
        return .failure(.launchctlFailed(errText.isEmpty ? "exit code \(process.terminationStatus)" : errText))
    }
}
