// Rune Weaver Tools Tests — Inline media tool wiring and registration names.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

/// Stub image generator satisfying the inline media factory signature.
private struct InlineStubImageGenerator: ImageGenerating {
    func generateImage(prompt _: String, size _: String) async throws -> Data {
        Data()
    }
}

@Suite("InlineMediaTools")
struct InlineMediaToolsTests {
    @Test
    func `Inline and Arr suites own distinct tool names`() {
        #expect(InlineMediaTools.toolNames == ["media.present_image", "media.generate_image"])
        #expect(MediaTools.toolNames == ["media.arr.read", "media.arr"])
    }

    @Test
    func `All tool names carries both inline and Arr suites`() {
        let allNames = Set(BuiltinToolPlugins.allToolNames)
        #expect(allNames.contains("media.present_image"))
        #expect(allNames.contains("media.generate_image"))
        #expect(allNames.contains("media.arr.read"))
        #expect(allNames.contains("media.arr"))
    }

    @Test
    func `Only generate ships disabled`() {
        #expect(BuiltinToolPlugins.shipsDisabledToolNames.contains("media.generate_image"))
        #expect(!BuiltinToolPlugins.shipsDisabledToolNames.contains("media.present_image"))
    }

    @Test
    func `Factory builds both inline tools with pinned permissions`() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-inline-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tools = InlineMediaTools.makeTools(
            mediaStore: store,
            imageGenerator: InlineStubImageGenerator()
        )
        #expect(tools.map(\.name) == ["media.present_image", "media.generate_image"])
        #expect(tools.first?.permissionLevel == .readOnly)
        #expect(tools.last?.permissionLevel == .requiresApproval)
        let present = MediaPresentImageTool()
        #expect(present.name == "media.present_image")
        #expect(present.permissionLevel == .readOnly)
        #expect(present.inputSchema.rawValue.contains(#""required": []"#))
        #expect(present.inputSchema.rawValue.contains(#""additionalProperties": false"#))
        let generate = MediaGenerateImageTool()
        #expect(generate.name == "media.generate_image")
        #expect(generate.permissionLevel == .requiresApproval)
        #expect(generate.inputSchema.rawValue.contains(#""required": ["prompt"]"#))
        #expect(generate.inputSchema.rawValue.contains("1792x1024"))
    }

    @Test
    func `Present result carries the mediaID only with no inline pixels`() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-inline-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") ?? Data()
        let stored = try await store.store(data: png, fileName: "inline.png", source: .fileView)
        let tool = MediaPresentImageTool(mediaStore: store)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"mediaID":"\#(stored.id.uuidString)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == false)
        #expect(output.content.contains(stored.id.uuidString))
        #expect(!output.content.contains("imageDataBase64"))
        #expect(!output.content.contains("data:image"))
        #expect(await store.reference(id: stored.id) != nil)
    }
}
