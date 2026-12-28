// Rune Weaver Tools Tests — Inline media presentation and image generation tools.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

/// Isolated filesystem and image fixtures for the media tool suites.
private enum MediaTestSupport {
    /// Creates a fresh temp base with an isolated fake home.
    static func makeBaseAndHome() throws -> (base: URL, home: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("runeweaver-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return (base, home)
    }

    /// Removes a temp base best-effort.
    static func cleanup(_ base: URL) {
        try? FileManager.default.removeItem(at: base)
    }

    /// Minimal 1x1 PNG bytes decoded without a client-side image library.
    static func onePixelPNG() -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") ?? Data()
    }

    /// Decoded shape of the inline media success envelope.
    struct Envelope: Decodable {
        /// Stored artifact id.
        let mediaID: String
        /// Stored file name.
        let fileName: String
        /// Content-validated MIME type.
        let mimeType: String
        /// Stored byte count.
        let sizeBytes: Int
    }
}

/// Stub image generator returning canned bytes or a scripted failure.
private struct StubImageGenerator: ImageGenerating {
    /// Bytes returned on success.
    let bytes: Data
    /// Scripted failure message; when set the call throws.
    let failure: String?

    func generateImage(prompt _: String, size _: String) async throws -> Data {
        if let failure {
            throw StubImageError(message: failure)
        }
        return bytes
    }
}

/// Error thrown by ``StubImageGenerator``.
private struct StubImageError: LocalizedError {
    /// Failure description surfaced by the tool.
    let message: String

    var errorDescription: String? {
        message
    }
}

@Suite("MediaTools")
struct MediaToolsTests {
    @Test
    func `Present by path stores a presentedImage artifact and stamps mediaIDs`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let image = home.appendingPathComponent("pixel.png")
        try MediaTestSupport.onePixelPNG().write(to: image, options: .atomic)
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"path":"\#(image.path)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == false)
        let decoded = try JSONDecoder().decode(MediaTestSupport.Envelope.self, from: Data(output.content.utf8))
        #expect(decoded.fileName == "pixel.png")
        #expect(decoded.mimeType == "image/png")
        let mediaID = try #require(UUID(uuidString: decoded.mediaID))
        #expect(output.mediaIDs == [mediaID])
        let stored = try #require(await store.reference(id: mediaID))
        #expect(stored.source == .presentedImage)
        #expect(stored.kind == .image)
        #expect(!output.content.contains("imageDataBase64"))
        #expect(!output.content.contains("data:image"))
    }

    @Test
    func `Present by mediaID reuses the existing artifact`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let stored = try await store.store(
            data: MediaTestSupport.onePixelPNG(),
            fileName: "from-read.png",
            source: .fileView
        )
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"mediaID":"\#(stored.id.uuidString)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == false)
        let decoded = try JSONDecoder().decode(MediaTestSupport.Envelope.self, from: Data(output.content.utf8))
        #expect(decoded.mediaID == stored.id.uuidString)
        #expect(decoded.fileName == "from-read.png")
        #expect(output.mediaIDs == [stored.id])
        #expect(!output.content.contains("imageDataBase64"))
    }

    @Test
    func `Present rejects both or neither selector`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let both = try await tool.execute(
            input: ToolInput(
                toolName: "media.present_image",
                argumentsJSON: #"{"path":"/tmp/pixel.png","mediaID":"\#(UUID().uuidString)"}"#
            ),
            context: ToolContext(conversationID: UUID())
        )
        let neither = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: "{}"),
            context: ToolContext(conversationID: UUID())
        )
        let expected = "Invalid media.present_image arguments: pass exactly one of \"path\" or \"mediaID\"."
        #expect(both.isError == true)
        #expect(both.content == expected)
        #expect(neither.isError == true)
        #expect(neither.content == expected)
    }

    @Test
    func `Present denies a path outside the allowed roots`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let outside = base.appendingPathComponent("outside.png")
        try MediaTestSupport.onePixelPNG().write(to: outside, options: .atomic)
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"path":"\#(outside.path)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == true)
        #expect(output.content.contains("approvalRequired"))
        #expect(output.mediaIDs.isEmpty)
    }

    @Test
    func `Present rejects a non-image mediaID`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let stored = try await store.store(
            data: Data("plain text notes".utf8),
            fileName: "notes.txt",
            source: .fileView
        )
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"mediaID":"\#(stored.id.uuidString)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == true)
        #expect(output.content == "mediaID \(stored.id.uuidString) is a textFile file, not an image.")
        #expect(output.mediaIDs.isEmpty)
    }

    @Test
    func `Present rejects an unknown or malformed mediaID`() async throws {
        let (base, home) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tool = MediaPresentImageTool(mediaStore: store, homeDirectoryURL: home)
        let malformed = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"mediaID":"not-a-uuid"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(malformed.isError == true)
        #expect(malformed.content == "Invalid mediaID 'not-a-uuid': expected a UUID.")
        let missingID = UUID()
        let unknown = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"mediaID":"\#(missingID.uuidString)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(unknown.isError == true)
        #expect(unknown.content == "Unknown mediaID \(missingID.uuidString): no stored media with that id.")
    }

    @Test
    func `Present fails closed when the media store is unavailable`() async throws {
        let tool = MediaPresentImageTool(mediaStore: nil)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.present_image", argumentsJSON: #"{"path":"/tmp/pixel.png"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == true)
        #expect(output.content == "Media store unavailable: media.present_image is disabled in this process.")
    }

    @Test
    func `Generate stores a generatedImage artifact and stamps mediaIDs`() async throws {
        let (base, _) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let generator = StubImageGenerator(bytes: MediaTestSupport.onePixelPNG(), failure: nil)
        let tool = MediaGenerateImageTool(mediaStore: store, imageGenerator: generator)
        let output = try await tool.execute(
            input: ToolInput(
                toolName: "media.generate_image",
                argumentsJSON: #"{"prompt":"a red square","size":"1024x1792"}"#
            ),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == false)
        let decoded = try JSONDecoder().decode(MediaTestSupport.Envelope.self, from: Data(output.content.utf8))
        let mediaID = try #require(UUID(uuidString: decoded.mediaID))
        #expect(output.mediaIDs == [mediaID])
        #expect(decoded.fileName.hasPrefix("generated-"))
        #expect(decoded.fileName.hasSuffix(".png"))
        #expect(decoded.fileName.count == "generated-".count + 8 + ".png".count)
        let stored = try #require(await store.reference(id: mediaID))
        #expect(stored.source == .generatedImage)
        #expect(stored.kind == .image)
        #expect(!output.content.contains("imageDataBase64"))
        #expect(!output.content.contains("data:image"))
    }

    @Test
    func `Generate fails closed when no image provider is configured`() async throws {
        let (base, _) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let tool = MediaGenerateImageTool(mediaStore: store, imageGenerator: nil)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.generate_image", argumentsJSON: #"{"prompt":"a red square"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == true)
        #expect(output.content == "Image generation is not configured: enable supports_image_generation on a provider, set its model, and restart Rune Weaver.")
    }

    @Test
    func `Generate rejects an over-long or blank prompt and an invalid size`() async throws {
        let (base, _) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let generator = StubImageGenerator(bytes: MediaTestSupport.onePixelPNG(), failure: nil)
        let tool = MediaGenerateImageTool(mediaStore: store, imageGenerator: generator)
        let tooLong = String(repeating: "a", count: MediaLimits.maxImageGenerationPromptChars + 1)
        let longOutput = try await tool.execute(
            input: ToolInput(toolName: "media.generate_image", argumentsJSON: #"{"prompt":"\#(tooLong)"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(longOutput.isError == true)
        #expect(longOutput.content == "Invalid media.generate_image arguments: \"prompt\" is required and must be at most 4000 characters.")
        let blankOutput = try await tool.execute(
            input: ToolInput(toolName: "media.generate_image", argumentsJSON: #"{"prompt":"   "}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(blankOutput.isError == true)
        #expect(blankOutput.content == "Invalid media.generate_image arguments: \"prompt\" is required and must be at most 4000 characters.")
        let sizeOutput = try await tool.execute(
            input: ToolInput(toolName: "media.generate_image", argumentsJSON: #"{"prompt":"a red square","size":"512x512"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(sizeOutput.isError == true)
        #expect(sizeOutput.content.contains("1024x1024"))
        #expect(sizeOutput.content.contains("1024x1792"))
        #expect(sizeOutput.content.contains("1792x1024"))
    }

    @Test
    func `Generate surfaces a provider failure`() async throws {
        let (base, _) = try MediaTestSupport.makeBaseAndHome()
        defer { MediaTestSupport.cleanup(base) }
        let store = MediaStore(rootURL: base.appendingPathComponent("media", isDirectory: true))
        let generator = StubImageGenerator(bytes: Data(), failure: "upstream timeout")
        let tool = MediaGenerateImageTool(mediaStore: store, imageGenerator: generator)
        let output = try await tool.execute(
            input: ToolInput(toolName: "media.generate_image", argumentsJSON: #"{"prompt":"a red square"}"#),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError == true)
        #expect(output.content == "Image generation failed: upstream timeout")
    }

    @Test
    func `Tool metadata pins names, permissions, and strict schemas`() {
        let present = MediaPresentImageTool()
        #expect(present.name == "media.present_image")
        #expect(present.permissionLevel == .readOnly)
        #expect(present
            .description ==
            "Shows an image to the user inline in chat and returns a downscaled copy for your own inspection. Pass exactly one of path (a raster image inside allowed roots) or mediaID (from files.read, an attachment, or a previous generation).")
        #expect(present.inputSchema.rawValue.contains(#""additionalProperties": false"#))
        #expect(present.inputSchema.rawValue.contains(#""required": []"#))
        let generate = MediaGenerateImageTool()
        #expect(generate.name == "media.generate_image")
        #expect(generate.permissionLevel == .requiresApproval)
        #expect(generate
            .description ==
            "Generates one image with the configured image provider, shows it to the user inline in chat, and returns a downscaled copy for your own inspection. Generation requires approval and may incur provider cost.")
        #expect(generate.inputSchema.rawValue.contains(#""required": ["prompt"]"#))
        #expect(generate.inputSchema.rawValue.contains("1024x1792"))
    }

    @Test
    func `Only generate ships disabled while present stays enabled`() {
        #expect(InlineMediaTools.toolNames == ["media.present_image", "media.generate_image"])
        #expect(BuiltinToolPlugins.shipsDisabledToolNames.contains("media.generate_image"))
        #expect(!BuiltinToolPlugins.shipsDisabledToolNames.contains("media.present_image"))
    }
}
