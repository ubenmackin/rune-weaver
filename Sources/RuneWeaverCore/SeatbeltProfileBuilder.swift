// Rune Weaver Core — macOS Seatbelt (SBPL) profile generator for sandbox-exec.

import Foundation

/// Builder for macOS Seatbelt (SBPL) profiles used by `sandbox-exec`.
public struct SeatbeltProfileBuilder: Sendable, Equatable {
    /// Directories permitted for read-only access (in addition to system defaults).
    public var allowedReadPaths: Set<String>
    /// Directories permitted for read and write access.
    public var allowedWritePaths: Set<String>
    /// Seatbelt-confined temp dirs for staged document writes.
    public var allowedTempPaths: Set<String>
    /// Explicitly forbidden paths (overriding read/write allowances).
    public var deniedPaths: Set<String>
    /// Whether outbound and inbound network access is permitted.
    public var allowNetwork: Bool
    /// Declared hosts for supervisor screening; SBPL stays blanket.
    /// This value never narrows the profile: per-host enforcement lives in the supervisor.
    public var allowedEgressHosts: [String]

    /// Default system read paths essential for standard binaries and runtimes.
    /// Managed venv expands at access so SBPL never sees `~`; xcode-select
    /// links stay host-tier only via `hostToolchainReadPaths`.
    public static var defaultSystemReadPaths: [String] {
        [
            "/System",
            "/usr",
            "/bin",
            "/sbin",
            "/Library",
            "/opt/homebrew",
            "/Applications/Xcode.app",
            "/Library/Developer/CommandLineTools",
            BrowserConfig.managedPythonVenvDirURL().path,
            "/private/var/folders",
            "/var/folders",
            "/private/etc",
            "/etc",
            "/dev",
            "/private/var/db/dyld"
        ]
    }

    /// Default temporary write paths required by compilers, shells, and runtimes.
    public static let defaultSystemWritePaths: [String] = [
        "/private/tmp",
        "/tmp",
        "/private/var/folders",
        "/var/folders"
    ]

    /// High-risk user paths denied by default across all sandboxed executions.
    public static let defaultDeniedPaths: [String] = [
        "~/.ssh",
        "~/.aws",
        "~/.gnupg",
        "~/Library/Keychains",
        "~/.config/gcloud",
        "~/.netrc",
        "~/.runeweaver/memory",
        "~/.runeweaver/memory/vectors",
        "~/.runeweaver/media",
        "~/.runeweaver/browser_profiles",
        "~/.runeweaver/config.toml",
        "~/.runeweaver/policy.toml",
        "~/.runeweaver/auth_token",
        "~/.runeweaver/searxng",
        "~/.git-credentials",
        "~/.gitcookies",
        "~/.rclone.conf",
        "~/.npmrc",
        "~/.pypirc",
        "~/.Xauthority",
        "~/.emulator_console_auth_token",
        "~/.kube",
        "~/.docker",
        "~/.chia_keys",
        "~/.zshrc",
        "~/.zprofile",
        "~/.zshenv",
        "~/.zlogin",
        "~/.bashrc",
        "~/.bash_profile",
        "~/.profile",
        "~/.bash_login",
        "~/.bash_logout",
        "~/Library/LaunchAgents",
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons"
    ]

    /// Filename-level denies applied anywhere in the tree via SBPL regex.
    public static let defaultSensitiveFileRegexes: [String] = [
        #"/\.env[^/]*$"#,
        #"/\.netrc$"#,
        #"/secrets\.json$"#,
        #"/config\.toml$"#,
        #"/[^/]*\.pem$"#,
        #"/[^/]*\.key$"#,
        #"/[^/]*keychain[^/]*"#,
        #"/\.ssh/"#,
        #"/\.aws/"#,
        #"/\.gnupg/"#,
        #"/\.runeweaver/memory/"#,
        #"/\.runeweaver/memory/vectors/"#,
        #"/\.runeweaver/media/"#,
        #"/\.runeweaver/browser_profiles/"#,
        // The bearer-token deny is filename-level so a `token_file` relocated
        // outside the default path still refuses; the SearXNG tree covers the
        // per-install Flask secret generated beside the app's config.
        #"/[^/]*auth_token$"#,
        #"/\.runeweaver/searxng/"#,
        #"/\.zshrc$"#,
        #"/\.zprofile$"#,
        #"/\.zshenv$"#,
        #"/\.zlogin$"#,
        #"/\.bashrc$"#,
        #"/\.bash_profile$"#,
        #"/\.profile$"#,
        #"/\.bash_login$"#,
        #"/\.bash_logout$"#,
        #"/[^/]*\.bashrc$"#,
        #"/[^/]*\.zshrc$"#,
        #"/[^/]*\.profile$"#,
        #"/[^/]*\.bash_profile$"#,
        #"/[^/]*\.zshenv$"#,
        #"/[^/]*\.zprofile$"#,
        #"/[^/]*\.zlogin$"#,
        #"/[^/]*\.bash_login$"#,
        #"/[^/]*\.bash_logout$"#,
        #"/[^/]*_history$"#,
        #"/\.zsh_sessions/"#,
        #"/Library/LaunchAgents/"#,
        #"/Library/LaunchDaemons/"#
    ]

    /// Standard public root CA certificate files required for TLS verification on macOS.
    public static let defaultTrustBundleLiterals: [String] = [
        "/private/etc/ssl/cert.pem",
        "/etc/ssl/cert.pem",
        "/System/Library/Keychains/SystemRootCertificates.keychain"
    ]

    /// Standard public root CA certificate directories for OpenSSL and Homebrew.
    public static let defaultTrustBundleSubpaths: [String] = [
        "/private/etc/ssl/certs",
        "/etc/ssl/certs",
        "/opt/homebrew/etc/ca-certificates",
        "/opt/homebrew/etc/openssl@3",
        "/opt/homebrew/etc/openssl"
    ]

    /// Standard public CA bundle filenames used by runtime packages (e.g. Python certifi).
    public static let defaultTrustBundleRegexes: [String] = [
        #"/cacert\.pem$"#,
        #"/ca-bundle\.crt$"#,
        #"/ca-bundle\.trust\.crt$"#,
        #"/ca-certificates\.crt$"#
    ]

    /// Maximum declared egress hosts honored per profile.
    public static let maxEgressHosts = 10

    /// Creates a Seatbelt profile builder.
    public init(
        allowedReadPaths: [String] = [],
        allowedWritePaths: [String] = [],
        allowedTempPaths: [String] = [],
        deniedPaths: [String] = [],
        allowNetwork: Bool = false,
        allowedEgressHosts: [String] = []
    ) {
        self.allowedReadPaths = Set(allowedReadPaths)
        self.allowedWritePaths = Set(allowedWritePaths)
        self.allowedTempPaths = Set(allowedTempPaths)
        self.deniedPaths = Set(deniedPaths)
        self.allowNetwork = allowNetwork
        self.allowedEgressHosts = allowedEgressHosts
    }

    /// Creates a Seatbelt-confined temp directory for staged document writes.
    public static func makeConfinedTempDirectory(prefix: String = "runeweaver-doc-") throws -> URL {
        let base = FileManager.default.temporaryDirectory
        let name = "\(prefix)\(UUID().uuidString)"
        let url = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    /// Resolves and expands tildes in path list.
    private static func expandPaths(_ paths: [String]) -> [String] {
        paths.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return (trimmed as NSString).expandingTildeInPath
        }
    }

    /// Allowlisted roots safe to interpolate into SBPL subpaths.
    private static func sanitizedAllowPaths(_ paths: Set<String>) -> [String] {
        expandPaths(Array(paths)).compactMap { expanded in
            guard expanded.hasPrefix("/"), expanded != "/", !expanded.contains("\n"), !expanded.contains("\r"), !expanded.contains("\0") else { return nil }
            return expanded
        }
    }

    /// Deny roots safe to interpolate; malformed entries are dropped fail-closed.
    private static func sanitizedDenyPaths(_ paths: Set<String>) -> [String] {
        expandPaths(Array(paths)).compactMap { expanded in
            guard expanded.hasPrefix("/"), !expanded.contains("\n"), !expanded.contains("\r"), !expanded.contains("\0") else { return nil }
            return expanded
        }
    }

    /// Synthesizes the complete SBPL Scheme string for `/usr/bin/sandbox-exec -p`.
    public func buildProfile() -> String {
        var lines: [String] = []
        lines.append("(version 1)")
        lines.append("(deny default)")
        lines.append("")
        appendNetworkPolicy(to: &lines)
        lines.append("")
        appendProcessCompat(to: &lines)
        lines.append(contentsOf: bootstrapLiterals())
        // Binary launch stays covered by the process exec/fork allows above combined with the file-
        // read and executable-mapping allows below: the kernel reads binaries through file-read
        // rights and maps them through file-map-executable rights, so both stay scoped to the same...
        let sanitizedTemp = Set(Self.sanitizedAllowPaths(allowedTempPaths))
        appendWriteIsolation(to: &lines, sanitizedTemp: sanitizedTemp)
        appendReadPolicy(to: &lines, sanitizedTemp: sanitizedTemp)
        appendExecPolicy(to: &lines, sanitizedTemp: sanitizedTemp)
        appendDenyPolicy(to: &lines)
        if allowNetwork {
            appendNetworkTrustPolicy(to: &lines)
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - SBPL Policy Construction

extension SeatbeltProfileBuilder {
    /// Bootstrap traversal rules keeping dyld launchable under deny-default.
    private func bootstrapLiterals() -> [String] {
        [
            ";; Bootstrap traversal for dyld and path resolution",
            "(allow file-read* file-test-existence",
            "    (literal \"/\")",
            "    (literal \"/.CFUserTextEncoding\")",
            ")",
            "(allow file-read-metadata file-test-existence",
            "    (literal \"/etc\")",
            "    (literal \"/tmp\")",
            "    (literal \"/var\")",
            "    (literal \"/private/etc/localtime\")",
            ")",
            "(allow file-read* file-test-existence",
            "    (subpath \"/private/var/db/timezone\")",
            "    (subpath \"/var/db/timezone\")",
            ")",
            ""
        ]
    }

    /// Appends deny-default write isolation plus narrow device sinks.
    private func appendWriteIsolation(to lines: inout [String], sanitizedTemp: Set<String>) {
        lines.append(";; Filesystem write isolation: block all writes by default")
        lines.append("(deny file-write* (subpath \"/\"))")
        // Expand defaults so a `~` entry never reaches SBPL unexpanded.
        var allWrite = Set(Self.expandPaths(Self.defaultSystemWritePaths))
        allWrite.formUnion(Self.sanitizedAllowPaths(allowedWritePaths))
        allWrite.formUnion(sanitizedTemp)
        let sortedWrite = allWrite.sorted()
        if !sortedWrite.isEmpty {
            lines.append("(allow file-write*")
            for path in sortedWrite {
                lines.append("    (subpath \"\(escapeScheme(path))\")")
            }
            lines.append(")")
            lines.append("")
        }
        lines.append("(allow file-write*")
        lines.append("    (literal \"/dev/null\")")
        lines.append("    (literal \"/dev/zero\")")
        lines.append("    (literal \"/dev/dtracehelper\")")
        lines.append(")")
        lines.append("")
    }

    /// Appends blanket network posture; supervisor remains the per-host gate.
    /// SBPL host filters stay inexpressible, so the flag alone decides.
    private func appendNetworkPolicy(to lines: inout [String]) {
        lines.append(";; Network access policy")
        if allowNetwork {
            lines.append("(allow network*)")
        } else {
            lines.append("(deny network*)")
        }
    }

    /// Appends process and system-service compat for deny-default launch.
    ///
    /// - Parameter lines: Profile lines to append to.
    private func appendProcessCompat(to lines: inout [String]) {
        // Process and system-service compat: a deny-default sandbox cannot launch the dynamic
        // linker or query kernel state without these, so they reopen only execution and discovery
        // while file and network confinement below still holds.
        lines.append(";; Process and system-service compat for macOS 14+ dyld")
        lines.append("(allow process-fork)")
        lines.append("(allow process-exec*)")
        // No blanket metadata allow: `file-read*` below already grants
        // metadata on allowed roots, so a global allow would widen stat.
        // Process introspection stays open for self only in spirit: libSystem
        // queries its own pid and process list during startup, and denying
        // these aborts before main runs even though no other process is touched.
        lines.append("(allow process-info*)")
        lines.append("(allow sysctl-read)")
        lines.append("(allow mach-lookup)")
        lines.append("(allow signal)")
        // Execution prerequisites that stay denied by default but are required for libSystem and
        // dyld to finish launching: shared-memory setup for dispatch, system-domain sockets for
        // service discovery, and ioctls for inherited stdio.
        lines.append("(allow ipc-posix-shm*)")
        // Dispatch may back semaphores with posix semaphores on some OS
        // releases, so both shared-memory flavors stay open while filesystem
        // and network confinement below still holds.
        lines.append("(allow ipc-posix-sem*)")
        lines.append("(allow system-socket)")
        lines.append("(allow file-ioctl)")
        lines.append("")
    }

    /// Appends filesystem read isolation for system and workspace roots.
    private func appendReadPolicy(to lines: inout [String], sanitizedTemp: Set<String>) {
        // Filesystem read policy: deny-default already blocks reads, so reopen only minimal system
        // roots plus caller workspace roots.
        lines.append(";; Filesystem read isolation: allow only system and workspace roots")
        // Expand defaults so a `~` entry never reaches SBPL unexpanded.
        var allRead = Set(Self.expandPaths(Self.defaultSystemReadPaths))
        allRead.formUnion(Self.expandPaths(Self.defaultSystemWritePaths))
        allRead.formUnion(Self.sanitizedAllowPaths(allowedReadPaths))
        allRead.formUnion(Self.sanitizedAllowPaths(allowedWritePaths))
        allRead.formUnion(sanitizedTemp)
        let sortedRead = allRead.sorted()
        if !sortedRead.isEmpty {
            lines.append("(allow file-read* file-test-existence")
            for path in sortedRead {
                lines.append("    (subpath \"\(escapeScheme(path))\")")
            }
            lines.append(")")
            lines.append("")
        }
    }

    /// Appends executable-mapping confinement excluding temp staging.
    private func appendExecPolicy(to lines: inout [String], sanitizedTemp: Set<String>) {
        // Executable mapping stays confined to the same roots as reads minus temp: dyld maps system
        // libraries and the target binary via file-map-executable rather than file-read, so deny-
        // default would otherwise abort before main runs.
        // Expand defaults so a `~` entry never reaches SBPL unexpanded.
        var allRead = Set(Self.expandPaths(Self.defaultSystemReadPaths))
        allRead.formUnion(Self.expandPaths(Self.defaultSystemWritePaths))
        allRead.formUnion(Self.sanitizedAllowPaths(allowedReadPaths))
        allRead.formUnion(Self.sanitizedAllowPaths(allowedWritePaths))
        allRead.formUnion(sanitizedTemp)
        let executablePaths = allRead.sorted().filter { !sanitizedTemp.contains($0) }
        if !executablePaths.isEmpty {
            lines.append("(allow file-map-executable")
            for path in executablePaths {
                lines.append("    (subpath \"\(escapeScheme(path))\")")
            }
            lines.append(")")
            lines.append("")
        }
        if !sanitizedTemp.isEmpty {
            lines.append(";; Temp staging is never executable: staged bytes move on approval, never run in place")
            lines.append("(deny file-map-executable")
            for path in sanitizedTemp.sorted() {
                lines.append("    (subpath \"\(escapeScheme(path))\")")
            }
            lines.append(")")
            lines.append("")
        }
    }

    /// Appends explicit credential denies plus filename-level secret denies.
    ///
    /// - Parameter lines: Profile lines to append to.
    private func appendDenyPolicy(to lines: inout [String]) {
        // Denied sensitive paths (highest priority overrides)
        lines.append(";; Explicit credential and sensitive directory denials")
        var allDeny = Set(Self.expandPaths(Self.defaultDeniedPaths))
        allDeny.formUnion(Self.sanitizedDenyPaths(deniedPaths))
        let sortedDeny = allDeny.sorted()
        if !sortedDeny.isEmpty {
            lines.append("(deny file-read* file-write* file-map-executable file-test-existence")
            for path in sortedDeny {
                lines.append("    (subpath \"\(escapeScheme(path))\")")
            }
            lines.append(")")
            lines.append("")
        }
        // Filename-level secret denies: catch bare names wherever they sit,
        // including inside an allowed workspace where subpath allows would
        // otherwise reopen them.
        lines.append(";; Sensitive filename denials applied anywhere in the tree")
        let sortedRegexes = Self.defaultSensitiveFileRegexes.sorted()
        if !sortedRegexes.isEmpty {
            lines.append("(deny file-read* file-write* file-map-executable file-test-existence")
            for pattern in sortedRegexes {
                lines.append("    (regex #\"\(pattern)\")")
            }
            lines.append(")")
            lines.append("")
        }
    }

    /// Appends read access for system and runtime root CA bundles so TLS verification can succeed.
    ///
    /// The filename regex deny above catches all `.pem` and `*keychain*` paths to protect user
    /// secrets and private keys, but that blanket deny inadvertently blocks public certificate
    /// authority bundles (`/etc/ssl/cert.pem`, `SystemRootCertificates.keychain`, `cacert.pem`).
    /// Reopening trust stores after the deny section restores TLS client verification while keeping
    /// private keys and user keychains sealed.
    private func appendNetworkTrustPolicy(to lines: inout [String]) {
        lines.append(";; System and runtime CA certificate bundles for TLS verification")
        lines.append("(allow file-read* file-test-existence")
        for literal in Self.defaultTrustBundleLiterals {
            lines.append("    (literal \"\(escapeScheme(literal))\")")
        }
        for subpath in Self.defaultTrustBundleSubpaths {
            lines.append("    (subpath \"\(escapeScheme(subpath))\")")
        }
        for pattern in Self.defaultTrustBundleRegexes {
            lines.append("    (regex #\"\(pattern)\")")
        }
        lines.append(")")
        lines.append("")
    }

    /// Escapes a path for interpolation inside an SBPL quoted string.
    private func escapeScheme(_ path: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(path.count)
        for character in path {
            switch character {
            case "\\":
                escaped += "\\\\"
            case "\"":
                escaped += "\\\""
            case "(":
                escaped += "\\("
            case ")":
                escaped += "\\)"
            case ";":
                escaped += "\\;"
            case "\n":
                escaped += "\\n"
            case "\r":
                escaped += "\\r"
            case "\t":
                escaped += "\\t"
            default:
                // Drop remaining C0 controls that could split directives;
                // legitimate macOS paths never rely on them, and dropping
                // fails closed to a non-matching subpath.
                if character.isASCII, let ascii = character.asciiValue, ascii < 0x20 || ascii == 0x7F {
                    continue
                }
                escaped.append(character)
            }
        }
        return escaped
    }
}

extension SeatbeltProfileBuilder {
    /// Declared-host validation failures for `network_hosts`.
    public enum DeclaredHostValidationError: Error, Sendable, Equatable {
        /// More hosts declared than `maxEgressHosts` allows.
        case tooMany(count: Int)
        /// One raw entry that is not a plain hostname or address literal.
        case invalidHost(String)

        /// Human-readable reason, safe to surface to the owner.
        public var message: String {
            switch self {
            case let .tooMany(count):
                "Invalid argument 'network_hosts': must contain at most"
                    + " \(SeatbeltProfileBuilder.maxEgressHosts)"
                    + " hosts (got \(count))."
            case let .invalidHost(rawHost):
                "Invalid argument 'network_hosts': '\(rawHost)'"
                    + " is not a valid hostname or IP address."
            }
        }
    }

    /// Validates raw `network_hosts` without touching sandbox or supervisor. Over-limit or
    /// malformed entries throw before any confinement contact so a misspelled destination never
    /// widens silently.
    public static func validatedDeclaredHosts(_ hosts: [String]) throws -> [String] {
        if hosts.count > maxEgressHosts {
            throw DeclaredHostValidationError.tooMany(count: hosts.count)
        }
        for rawHost in hosts
            where sanitizedEgressHosts([rawHost]).isEmpty
        {
            throw DeclaredHostValidationError.invalidHost(rawHost)
        }
        return sanitizedEgressHosts(hosts)
    }

    /// Validated egress hosts safe to interpolate into SBPL remote filters.
    public static func sanitizedEgressHosts(_ hosts: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in hosts {
            guard out.count < maxEgressHosts else { break }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, isValidEgressHost(trimmed) else { continue }
            let canonical = SensitiveAddressNormalization.normalizedHost(trimmed)
            guard !canonical.isEmpty, !seen.contains(canonical) else { continue }
            seen.insert(canonical)
            out.append(canonical)
        }
        return out
    }

    /// Whether one raw host is a plain hostname or address literal.
    private static func isValidEgressHost(_ host: String) -> Bool {
        if host.contains("\n") || host.contains("\r") || host.contains("\0") {
            return false
        }
        if host.contains(" ") || host.contains("\t") {
            return false
        }
        if host.contains("\"") || host.contains("(") || host.contains(")") || host.contains(";") {
            return false
        }
        // "/" already rejects "://" spellings, so no separate scheme check.
        if host.contains("/") || host.contains("*") || host.contains("\\") {
            return false
        }
        if host.contains("@") || host.contains("?") || host.contains("#") {
            return false
        }
        var bare = host
        if bare.hasPrefix("["), bare.hasSuffix("]"), bare.count >= 2 {
            bare = String(bare.dropFirst().dropLast())
        }
        if bare.isEmpty {
            return false
        }
        if bare.lowercased() == "localhost" {
            return true
        }
        // Port-qualified spellings never count as hosts: a colon means an
        // IPv6 literal or nothing, so IPv4 resolution must not see the raw
        // `host:port` text and launder its numeric tail into an address.
        if bare.contains(":") {
            return SensitiveAddressParsing.ipv6Hextets(bare) != nil
        }
        if SensitiveAddressParsing.canonicalIPv4Octets(bare) != nil {
            return true
        }
        let labels = bare.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty, labels.count <= 253 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }), !label.hasPrefix("-"),
                  !label.hasSuffix("-") else { return false }
        }
        if labels.count == 1 {
            let single = String(labels[0])
            guard let first = single.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        }
        return true
    }
}

extension SeatbeltProfileBuilder.DeclaredHostValidationError: LocalizedError {
    public var errorDescription: String? {
        message
    }
}
