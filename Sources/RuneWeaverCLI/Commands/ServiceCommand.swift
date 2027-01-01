// Rune Weaver CLI — `rune-weaver service install | status | uninstall` LaunchAgent manager.

import ArgumentParser
import Foundation
import RuneWeaverCore

struct ServiceCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "service",
        abstract: "Manage user LaunchAgent auto-start and crash recovery.",
        subcommands: [
            ServiceInstallCommand.self,
            ServiceStatusCommand.self,
            ServiceUninstallCommand.self
        ]
    )
}

struct ServiceInstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install and load a user LaunchAgent plist."
    )

    @Flag(name: .long, help: "Install headless 'rune-weaver serve' instead of Rune Weaver.app.")
    var headless: Bool = false

    @Option(name: .long, help: "Explicit path to Rune Weaver.app (default: /Applications/Rune Weaver.app).")
    var appPath: String?

    func run() async throws {
        let label = headless ? LaunchAgentPlistBuilder.headlessLabel : LaunchAgentPlistBuilder.appLabel
        let plistURL = LaunchAgentPlistBuilder.defaultAgentURL(label: label)
        let logsDir = LaunchAgentPlistBuilder.defaultLogsDirectory()
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: logsDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let data: Data
        if headless {
            guard let cliPath = resolveCLIPath() else {
                cliPrintError("Could not locate the rune-weaver executable path.")
                throw ExitCode.failure
            }
            data = try LaunchAgentPlistBuilder.buildHeadlessAgentPlist(cliPath: cliPath, logsDirectory: logsDir)
        } else {
            let bundlePath = appPath ?? "/Applications/Rune Weaver.app"
            let execPath = URL(fileURLWithPath: bundlePath)
                .appendingPathComponent("Contents/MacOS/RuneWeaverApp")
                .path
            guard fileManager.isExecutableFile(atPath: execPath) else {
                cliPrintError("Executable not found at \(execPath). Pass --app-path or install Rune Weaver.app in /Applications.")
                throw ExitCode.failure
            }
            data = try LaunchAgentPlistBuilder.buildAppAgentPlist(executablePath: execPath, logsDirectory: logsDir)
        }

        try data.write(to: plistURL, options: [.atomic])
        let domain = "gui/\(getuid())"
        _ = runLaunchctl(["bootout", "\(domain)/\(label)"])
        let bootResult = runLaunchctl(["bootstrap", domain, plistURL.path])
        guard bootResult.status == 0 else {
            cliPrintError("Failed to load LaunchAgent: \(bootResult.stderr)")
            throw ExitCode.failure
        }
        print(TerminalStyle.success("Installed and loaded \(label) at \(plistURL.path)"))
    }

    private func resolveCLIPath() -> String? {
        let raw = CommandLine.arguments.first ?? ""
        if raw.hasPrefix("/") {
            return raw
        }
        let cwd = FileManager.default.currentDirectoryPath
        let candidate = URL(fileURLWithPath: cwd).appendingPathComponent(raw).standardizedFileURL.path
        return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
    }
}

struct ServiceStatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show installed Rune Weaver LaunchAgent status."
    )

    func run() async throws {
        let fileManager = FileManager.default
        let domain = "gui/\(getuid())"
        for label in [LaunchAgentPlistBuilder.appLabel, LaunchAgentPlistBuilder.headlessLabel] {
            let url = LaunchAgentPlistBuilder.defaultAgentURL(label: label)
            let installed = fileManager.fileExists(atPath: url.path)
            let loaded = runLaunchctl(["print", "\(domain)/\(label)"]).status == 0
            let state = loaded ? "loaded" : (installed ? "installed (not loaded)" : "not installed")
            print("\(label): \(state)")
            if installed {
                print("  plist: \(url.path)")
            }
        }
    }
}

struct ServiceUninstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "Unload and remove the user LaunchAgent plist."
    )

    @Flag(name: .long, help: "Uninstall headless 'rune-weaver serve' instead of Rune Weaver.app.")
    var headless: Bool = false

    func run() async throws {
        let label = headless ? LaunchAgentPlistBuilder.headlessLabel : LaunchAgentPlistBuilder.appLabel
        let plistURL = LaunchAgentPlistBuilder.defaultAgentURL(label: label)
        let domain = "gui/\(getuid())"
        _ = runLaunchctl(["bootout", "\(domain)/\(label)"])
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
            print(TerminalStyle.success("Removed \(label) (\(plistURL.path))"))
        } else {
            print("\(label) was not installed.")
        }
    }
}

private struct LaunchctlResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

private func runLaunchctl(_ arguments: [String]) -> LaunchctlResult {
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
        return LaunchctlResult(status: -1, stdout: "", stderr: error.localizedDescription)
    }
    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return LaunchctlResult(
        status: process.terminationStatus,
        stdout: out.trimmingCharacters(in: .whitespacesAndNewlines),
        stderr: err.trimmingCharacters(in: .whitespacesAndNewlines)
    )
}
