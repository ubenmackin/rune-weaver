// Rune Weaver App — Native SMAppService.mainApp Launch at Login wrapper.

import Foundation
#if canImport(ServiceManagement)
    import ServiceManagement
#endif

/// Result status for the macOS Login Item registration.
public enum LaunchAtLoginStatus: String, Sendable, Equatable {
    case enabled
    case notRegistered = "not_registered"
    case requiresApproval = "requires_approval"
    case unavailable
}

/// Narrow testable protocol abstracting `SMAppService.mainApp`.
public protocol LaunchAtLoginManaging: Sendable {
    func currentStatus() -> LaunchAtLoginStatus
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// Production Login Item service backed by Apple's `SMAppService.mainApp`.
public struct SystemLaunchAtLoginService: LaunchAtLoginManaging, Sendable {
    private let isBundledApp: Bool

    public init(bundleURL: URL = Bundle.main.bundleURL) {
        self.isBundledApp = bundleURL.pathExtension.lowercased() == "app"
    }

    public func currentStatus() -> LaunchAtLoginStatus {
        guard isBundledApp else { return .unavailable }
        #if canImport(ServiceManagement)
            switch SMAppService.mainApp.status {
            case .enabled:
                return .enabled
            case .requiresApproval:
                return .requiresApproval
            case .notRegistered, .notFound:
                return .notRegistered
            @unknown default:
                return .notRegistered
            }
        #else
            return .unavailable
        #endif
    }

    public func register() throws {
        guard isBundledApp else {
            throw AlwaysOnError.requiresAppBundle
        }
        #if canImport(ServiceManagement)
            try SMAppService.mainApp.register()
        #else
            throw AlwaysOnError.unavailable("ServiceManagement is unavailable on this platform.")
        #endif
    }

    public func unregister() throws {
        guard isBundledApp else { return }
        #if canImport(ServiceManagement)
            try SMAppService.mainApp.unregister()
        #endif
    }

    public func openSystemSettings() {
        #if canImport(ServiceManagement)
            SMAppService.openSystemSettingsLoginItems()
        #endif
    }
}
