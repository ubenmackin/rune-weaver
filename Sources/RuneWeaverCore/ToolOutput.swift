// Rune Weaver Core — Tool execution output and failure constructors.

import Foundation

/// Result returned from a tool execution.
public struct ToolOutput: Sendable, Codable, Equatable {
    /// Human- or machine-readable result content.
    public let content: String
    /// Whether the execution failed.
    public let isError: Bool
    /// Correlation identifier matching the originating ``ToolInput/callID``.
    public let callID: String?
    /// Classification of the failure if failed, or nil when the tool left it for the bus to infer.
    public let errorKind: ToolErrorKind?
    /// Process exit status captured directly by tools that spawn a process. Typed metadata recorded
    /// at termination, never parsed from `content`, so clients can render honest exit badges without
    /// inspecting untrusted output.
    public let exitCode: Int32?
    /// Media artifact ids this output presented, resolved into references where results are folded
    /// into the loop and stamped onto the final assistant message. Empty for tools that present none.
    public let mediaIDs: [UUID]

    /// Creates a tool output.
    public init(
        content: String,
        isError: Bool = false,
        callID: String? = nil,
        errorKind: ToolErrorKind? = nil,
        exitCode: Int32? = nil,
        mediaIDs: [UUID] = []
    ) {
        self.content = content
        self.isError = isError
        self.callID = callID
        // An unspecified failure category stays nil so ``ToolResult`` can classify it by
        // content prefix at the bus boundary. Forcing `.executionError` here would make
        // argument errors indistinguishable from runtime failures. Successes carry none.
        self.errorKind = isError ? errorKind : nil
        self.exitCode = exitCode
        self.mediaIDs = mediaIDs
    }

    /// Convenience success output.
    public static func success(
        _ content: String,
        callID: String? = nil,
        exitCode: Int32? = nil,
        mediaIDs: [UUID] = []
    ) -> ToolOutput {
        ToolOutput(content: content, isError: false, callID: callID, errorKind: nil, exitCode: exitCode, mediaIDs: mediaIDs)
    }

    /// Convenience failure output.
    public static func failure(
        _ content: String,
        callID: String? = nil,
        errorKind: ToolErrorKind? = nil,
        exitCode: Int32? = nil
    ) -> ToolOutput {
        ToolOutput(content: content, isError: true, callID: callID, errorKind: errorKind, exitCode: exitCode)
    }
}
