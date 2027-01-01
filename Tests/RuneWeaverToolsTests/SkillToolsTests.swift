// Rune Weaver Tools Tests — SkillTools approval gating, dryRun previews, and mutations.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

private actor TestSkillCounter {
    var count = 0
    func increment() { count += 1 }
}

struct SkillToolsTests {
    @Test func `save and delete require approval and readOnly tools do not`() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-skill-tools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SkillStore(directory: dir)
        let counter = TestSkillCounter()
        let tools = SkillTools.makeTools(manager: store) {
            await counter.increment()
        }

        let byName = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })
        #expect(byName["skill.list"]?.permissionLevel == .readOnly)
        #expect(byName["skill.read"]?.permissionLevel == .readOnly)
        #expect(byName["skill.save"]?.permissionLevel == .requiresApproval)
        #expect(byName["skill.delete"]?.permissionLevel == .requiresApproval)

        let convID = UUID()
        let ctx = ToolContext(conversationID: convID)
        let dryCtx = ToolContext(conversationID: convID, dryRun: true)
        let saveArgs = #"{"name":"Morning Brief","description":"Summarize mail and calendar","body":"1. Check email.\n2. Check calendar."}"#
        let saveTool = try #require(byName["skill.save"])
        let preview = try await saveTool.execute(input: ToolInput(toolName: "skill.save", argumentsJSON: saveArgs), context: dryCtx)
        #expect(!preview.isError)
        #expect(preview.content.contains("Create playbook"))
        #expect(preview.content.contains("morning-brief"))

        let executed = try await saveTool.execute(input: ToolInput(toolName: "skill.save", argumentsJSON: saveArgs), context: ctx)
        #expect(!executed.isError)
        #expect(await counter.count == 1)

        let readTool = try #require(byName["skill.read"])
        let readResult = try await readTool.execute(input: ToolInput(toolName: "skill.read", argumentsJSON: #"{"slug":"morning-brief"}"#), context: ctx)
        #expect(!readResult.isError)
        #expect(readResult.content.contains("Check email"))

        let deleteTool = try #require(byName["skill.delete"])
        let delPreview = try await deleteTool.execute(input: ToolInput(toolName: "skill.delete", argumentsJSON: #"{"slug":"morning-brief"}"#), context: dryCtx)
        #expect(!delPreview.isError)
        let delResult = try await deleteTool.execute(input: ToolInput(toolName: "skill.delete", argumentsJSON: #"{"slug":"morning-brief"}"#), context: ctx)
        #expect(!delResult.isError)
        #expect(await counter.count == 2)
    }
}
