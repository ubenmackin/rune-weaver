// Rune Weaver Core — Async wait-for-reply workflow models, validation, and seams.

import Foundation

/// Channel monitored while waiting for a real-world reply.
public enum WaitChannel: String, Sendable, Codable, CaseIterable, Equatable {
    case email
    case messages
    case any
}

/// Durable lifecycle state for a wait-for-reply condition.
public enum WaitStatus: String, Sendable, Codable, CaseIterable, Equatable {
    case waiting
    case replied
    case timedOut = "timed_out"
    case cancelled

    public var isTerminal: Bool {
        self != .waiting
    }
}

/// One durable async wait-for-reply workflow condition stored in `episodes.db`.
public struct WaitCondition: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let channel: WaitChannel
    public let expectedSender: String?
    public let subjectOrKeyword: String?
    public let emailAccount: String?
    public let chatID: String?
    public let resumePrompt: String
    public let timeoutPrompt: String?
    public var status: WaitStatus
    public let expiresAt: Date
    public let originSessionID: UUID?
    public var spaceID: UUID?
    public let goalID: UUID?
    public let baselineIDs: [String]
    public var matchedSummary: String?
    public let createdAt: Date
    public var updatedAt: Date
    public var resolvedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        channel: WaitChannel,
        expectedSender: String? = nil,
        subjectOrKeyword: String? = nil,
        emailAccount: String? = nil,
        chatID: String? = nil,
        resumePrompt: String,
        timeoutPrompt: String? = nil,
        status: WaitStatus = .waiting,
        expiresAt: Date,
        originSessionID: UUID? = nil,
        spaceID: UUID? = nil,
        goalID: UUID? = nil,
        baselineIDs: [String] = [],
        matchedSummary: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        resolvedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.channel = channel
        self.expectedSender = expectedSender
        self.subjectOrKeyword = subjectOrKeyword
        self.emailAccount = emailAccount
        self.chatID = chatID
        self.resumePrompt = resumePrompt
        self.timeoutPrompt = timeoutPrompt
        self.status = status
        self.expiresAt = expiresAt
        self.originSessionID = originSessionID
        self.spaceID = spaceID
        self.goalID = goalID
        self.baselineIDs = baselineIDs
        self.matchedSummary = matchedSummary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
    }

    /// True if at least one matching predicate is configured.
    public var hasMatcher: Bool {
        let sender = expectedSender?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let keyword = subjectOrKeyword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chat = chatID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !sender.isEmpty || !keyword.isEmpty || !chat.isEmpty
    }
}

/// Bundled input for creating a wait condition (keeps parameter counts tight).
public struct WaitCreateInput: Sendable, Equatable {
    public let title: String
    public let channel: WaitChannel
    public let expectedSender: String?
    public let subjectOrKeyword: String?
    public let emailAccount: String?
    public let chatID: String?
    public let resumePrompt: String
    public let timeoutPrompt: String?
    public let expiresAt: Date
    public let originSessionID: UUID?
    public let spaceID: UUID?
    public let goalID: UUID?

    public init(
        title: String,
        channel: WaitChannel,
        expectedSender: String? = nil,
        subjectOrKeyword: String? = nil,
        emailAccount: String? = nil,
        chatID: String? = nil,
        resumePrompt: String,
        timeoutPrompt: String? = nil,
        expiresAt: Date,
        originSessionID: UUID? = nil,
        spaceID: UUID? = nil,
        goalID: UUID? = nil
    ) {
        self.title = title
        self.channel = channel
        self.expectedSender = expectedSender
        self.subjectOrKeyword = subjectOrKeyword
        self.emailAccount = emailAccount
        self.chatID = chatID
        self.resumePrompt = resumePrompt
        self.timeoutPrompt = timeoutPrompt
        self.expiresAt = expiresAt
        self.originSessionID = originSessionID
        self.spaceID = spaceID
        self.goalID = goalID
    }
}

/// Validation and storage errors for wait-for-reply workflows.
public enum WaitValidationError: Error, LocalizedError, Sendable, Equatable {
    case emptyTitle
    case emptyResumePrompt
    case missingMatcher
    case invalidTimeoutWindow(String)
    case notFound(UUID)
    case databaseError(String)

    public var errorDescription: String? {
        switch self {
        case .emptyTitle:
            "Wait title cannot be empty."
        case .emptyResumePrompt:
            "Wait resumePrompt cannot be empty."
        case .missingMatcher:
            "Provide at least one matcher: expectedSender, subjectOrKeyword, or chatId."
        case let .invalidTimeoutWindow(reason):
            "Invalid wait deadline: \(reason)"
        case let .notFound(id):
            "Wait condition \(id.uuidString) was not found."
        case let .databaseError(detail):
            "Wait store error: \(detail)"
        }
    }
}

/// Validation bounds for wait-for-reply deadlines and text fields.
public enum WaitValidation: Sendable {
    public static let minTimeoutSeconds: TimeInterval = 5 * 60
    public static let maxTimeoutSeconds: TimeInterval = 30 * 24 * 60 * 60
    public static let maxTitleChars = 160
    public static let maxPromptChars = 4000
    public static let maxSummaryChars = 400

    public static func validateCreate(_ input: WaitCreateInput, now: Date = Date()) throws {
        let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw WaitValidationError.emptyTitle
        }
        let resume = input.resumePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resume.isEmpty else {
            throw WaitValidationError.emptyResumePrompt
        }
        let sender = input.expectedSender?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let keyword = input.subjectOrKeyword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chat = input.chatID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sender.isEmpty || !keyword.isEmpty || !chat.isEmpty else {
            throw WaitValidationError.missingMatcher
        }
        let delta = input.expiresAt.timeIntervalSince(now)
        if delta < minTimeoutSeconds {
            throw WaitValidationError.invalidTimeoutWindow("Deadline must be at least 5 minutes in the future.")
        }
        if delta > maxTimeoutSeconds {
            throw WaitValidationError.invalidTimeoutWindow("Deadline cannot be more than 30 days in the future.")
        }
    }

    public static func normalizedOptional(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Case-insensitive substring matcher shared across Email and Messages checks.
    public static func matchesMessage(
        wait: WaitCondition,
        sender: String,
        subject: String,
        body: String,
        chatID: String?
    ) -> Bool {
        if let expectedChat = normalizedOptional(wait.chatID) {
            guard let actualChat = chatID,
                  actualChat.range(of: expectedChat, options: [.caseInsensitive]) != nil
            else { return false }
        }
        if let expectedSender = normalizedOptional(wait.expectedSender) {
            guard sender.range(of: expectedSender, options: [.caseInsensitive]) != nil else {
                return false
            }
        }
        if let keyword = normalizedOptional(wait.subjectOrKeyword) {
            let haystack = subject + "\n" + body
            guard haystack.range(of: keyword, options: [.caseInsensitive]) != nil else {
                return false
            }
        }
        return true
    }
}

/// Narrow seam allowing `RuneWeaverTools` to arm, inspect, and cancel waits.
public protocol WaitConditionManaging: Sendable {
    func createWait(_ input: WaitCreateInput) async throws -> WaitCondition
    func listWaits(includeResolved: Bool) async throws -> [WaitCondition]
    func cancelWait(id: UUID) async throws -> WaitCondition
}
