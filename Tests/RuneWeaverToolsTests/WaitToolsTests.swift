// Rune Weaver Tools Tests — WaitTools approval gating, dryRun, and space inheritance.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

private actor MockWaitManager: WaitConditionManaging {
    var created: [WaitCondition] = []

    func createWait(_ input: WaitCreateInput) async throws -> WaitCondition {
        let condition = WaitCondition(
            title: input.title,
            channel: input.channel,
            expectedSender: input.expectedSender,
            subjectOrKeyword: input.subjectOrKeyword,
            emailAccount: input.emailAccount,
            chatID: input.chatID,
            resumePrompt: input.resumePrompt,
            timeoutPrompt: input.timeoutPrompt,
            expiresAt: input.expiresAt,
            originSessionID: input.originSessionID,
            spaceID: input.spaceID,
            goalID: input.goalID
        )
        created.append(condition)
        return condition
    }

    func listWaits(includeResolved _: Bool) async throws -> [WaitCondition] {
        created
    }

    func cancelWait(id: UUID) async throws -> WaitCondition {
        guard let idx = created.firstIndex(where: { $0.id == id }) else {
            throw WaitValidationError.notFound(id)
        }
        created[idx].status = .cancelled
        return created[idx]
    }
}

struct WaitToolsTests {
    @Test func `wait for reply inherits space id and previews deadline`() async throws {
        let manager = MockWaitManager()
        let spaceID = UUID()
        let sessionID = UUID()
        let tools = WaitTools.makeTools(manager: manager) { _ in spaceID }
        let byName = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })

        #expect(byName["workflow.list_waits"]?.permissionLevel == .readOnly)
        #expect(byName["workflow.wait_for_reply"]?.permissionLevel == .requiresApproval)
        #expect(byName["workflow.cancel_wait"]?.permissionLevel == .requiresApproval)

        let waitTool = try #require(byName["workflow.wait_for_reply"])
        let ctx = ToolContext(conversationID: sessionID)
        let dryCtx = ToolContext(conversationID: sessionID, dryRun: true)
        let args = """
        {"title":"Contractor quote","channel":"email","expectedSender":"bob@build.test","timeoutHours":24,"resumePrompt":"Summarize the quote."}
        """
        let preview = try await waitTool.execute(
            input: ToolInput(toolName: "workflow.wait_for_reply", argumentsJSON: args),
            context: dryCtx
        )
        #expect(!preview.isError)
        #expect(preview.content.contains("Contractor quote"))
        #expect(preview.content.contains("UTC:"))

        let result = try await waitTool.execute(
            input: ToolInput(toolName: "workflow.wait_for_reply", argumentsJSON: args),
            context: ctx
        )
        #expect(!result.isError)
        let saved = try await manager.listWaits(includeResolved: true)
        #expect(saved.count == 1)
        #expect(saved.first?.spaceID == spaceID)
        #expect(saved.first?.originSessionID == sessionID)
    }
}
