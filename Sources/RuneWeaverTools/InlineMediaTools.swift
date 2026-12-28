// Rune Weaver Tools — Inline media presentation and image generation tools.

import Foundation
import RuneWeaverCore

/// Shared helper for constructing the inline media tools.
public enum InlineMediaTools {
    /// Stable tool name for presenting an existing image inline in chat.
    public static let presentToolName = "media.present_image"
    /// Stable tool name for generating a new image with the configured provider.
    public static let generateToolName = "media.generate_image"

    /// Inline media tool names in registration order.
    public static let toolNames: [String] = [
        presentToolName,
        generateToolName
    ]

    /// Builds the inline media tools. Both register unconditionally; nil dependencies fail closed
    /// inside `execute`.
    public static func makeTools(
        mediaStore: MediaStore? = nil,
        imageGenerator: any ImageGenerating? = nil,
        homeDirectoryURL: URL? = nil,
        filesConfig: FilesConfig = FilesConfig()
    ) -> [any Tool] {
        [
            MediaPresentImageTool(
                mediaStore: mediaStore,
                homeDirectoryURL: homeDirectoryURL,
                filesConfig: filesConfig
            ),
            MediaGenerateImageTool(
                mediaStore: mediaStore,
                imageGenerator: imageGenerator
            )
        ]
    }
}

/// Envelope wrapping a `media.present_image` or `media.generate_image` success output.
/// Carries the mediaID only: inline pixels never ride tool results into logs or frames.
public struct MediaImageEnvelope: Sendable, Equatable, Codable {
    /// Stored media artifact id; callers may reference it by `mediaID` later.
    public let mediaID: String
    /// Original file name the artifact was stored under.
    public let fileName: String
    /// Content-validated MIME type of the stored image.
    public let mimeType: String
    /// Stored image byte count (original, not downscaled).
    public let sizeBytes: Int

    /// Creates an inline image envelope.
    public init(mediaID: String, fileName: String, mimeType: String, sizeBytes: Int) {
        self.mediaID = mediaID
        self.fileName = fileName
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
    }
}

/// Pure JSON encoding for the inline media tool output documents.
public enum MediaToolEncoding {
    /// Encodes an inline media envelope as the tool output document.
    public static func encode(_ envelope: MediaImageEnvelope) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(envelope)
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}

/// Arguments for `media.present_image`; validated for arity in the tool.
public struct MediaPresentArgs: Sendable, Equatable, Decodable {
    /// Raster image path inside the allowed roots.
    public let path: String?
    /// Existing media artifact id from a prior read, attachment, or generation.
    public let mediaID: String?

    /// Creates present arguments.
    public init(path: String? = nil, mediaID: String? = nil) {
        self.path = path
        self.mediaID = mediaID
    }

    /// Trimmed path, nil when absent or blank.
    public var trimmedPath: String? {
        guard let path else { return nil }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Trimmed media id, nil when absent or blank.
    public var trimmedMediaID: String? {
        guard let mediaID else { return nil }
        let trimmed = mediaID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Arguments for `media.generate_image`.
public struct MediaGenerateArgs: Sendable, Equatable, Decodable {
    /// Allowed generation sizes.
    public static let allowedSizes = ["1024x1024", "1024x1792", "1792x1024"]
    /// Default size when omitted.
    public static let defaultSize = "1024x1024"

    /// Natural-language generation prompt.
    public let prompt: String
    /// Requested dimensions; defaults to `1024x1024`.
    public let size: String

    /// Creates generate arguments.
    public init(prompt: String, size: String = defaultSize) {
        self.prompt = prompt
        self.size = size
    }

    /// Trimmed prompt.
    public var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Trimmed size.
    public var trimmedSize: String {
        size.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case prompt
        case size
    }

    /// Decodes arguments, defaulting an omitted `size` to `1024x1024`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let prompt = try container.decode(String.self, forKey: .prompt)
        let rawSize = try container.decodeIfPresent(String.self, forKey: .size) ?? Self.defaultSize
        self.init(prompt: prompt, size: rawSize)
    }
}

/// Read-only tool that shows an image inline in chat and returns a downscaled inspection copy.
public struct MediaPresentImageTool: Tool, MediaStoreSharing, Sendable {
    /// Stable tool name.
    public let name = InlineMediaTools.presentToolName
    /// When the model should use this tool.
    public let description =
        "Shows an image to the user inline in chat and returns a downscaled copy for your own inspection. "
            + "Pass exactly one of path (a raster image inside allowed roots) or mediaID (from files.read, "
            + "an attachment, or a previous generation)."
    /// Strict schema advertising both optional selectors; arity is validated in execute.
    public let inputSchema = JSONSchema(
        rawValue: """
        {
          "type": "object",
          "properties": {
            "path": {
              "type": "string",
              "description": "Raster image file path inside the allowed roots"
            },
            "mediaID": {
              "type": "string",
              "description": "Stored media artifact id from files.read, an attachment, or a previous generation"
            }
          },
          "required": [],
          "additionalProperties": false
        }
        """
    )
    /// Always allowed: presentation reads and stores, never mutates external state.
    public let permissionLevel = PermissionLevel.readOnly

    /// Shared media artifact store; nil fails closed.
    let mediaStore: MediaStore?
    /// Home boundary override for tests. Nil means the real home.
    private let homeDirectoryURL: URL?
    /// `[files]` policy enforced through the shared guard.
    private let filesConfig: FilesConfig

    /// Creates a present-image tool.
    public init(
        mediaStore: MediaStore? = nil,
        homeDirectoryURL: URL? = nil,
        filesConfig: FilesConfig = FilesConfig()
    ) {
        self.mediaStore = mediaStore
        self.homeDirectoryURL = homeDirectoryURL
        self.filesConfig = filesConfig
    }

    /// Resolves the one selector, then presents by mediaID or by guarded path.
    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        let args: MediaPresentArgs
        do {
            args = try JSONDecoder().decode(MediaPresentArgs.self, from: Data(input.argumentsJSON.utf8))
        } catch {
            return .failure(Self.invalidArgumentsMessage, callID: input.callID)
        }
        let path = args.trimmedPath
        let mediaID = args.trimmedMediaID
        // Exactly one selector: env/config mistakes must not silently prefer one branch.
        guard (path == nil) != (mediaID == nil) else {
            return .failure(Self.invalidArgumentsMessage, callID: input.callID)
        }
        guard let mediaStore else {
            return .failure("Media store unavailable: media.present_image is disabled in this process.", callID: input.callID)
        }
        if let path {
            return await presentByPath(path: path, mediaStore: mediaStore, callID: input.callID)
        }
        return await presentByMediaID(mediaID: mediaID ?? "", mediaStore: mediaStore, callID: input.callID)
    }

    /// Exact arity failure shared by malformed and ambiguous present arguments.
    private static let invalidArgumentsMessage =
        "Invalid media.present_image arguments: pass exactly one of \"path\" or \"mediaID\"."

    /// Guards, reads, stores, and presents a raster image path.
    private func presentByPath(path: String, mediaStore: MediaStore, callID: String) async -> ToolOutput {
        let decision = FilesAccessGuard.evaluate(
            path: path,
            homeDirectoryURL: homeDirectoryURL,
            filesConfig: filesConfig
        )
        guard decision.allowed else {
            return FilesReadHelpers.deniedOutput(
                resolvedPath: decision.resolvedPath,
                reason: decision.reason,
                requiresApproval: decision.requiresApproval,
                callID: callID
            )
        }
        let read: FilesReadPayload
        switch FilesReadHelpers.readPinnedMediaBytes(
            rawPath: path,
            decision: decision,
            homeDirectoryURL: homeDirectoryURL,
            filesConfig: filesConfig,
            cap: MediaLimits.maxImageBytes,
            callID: callID
        ) {
        case let .success(bytes):
            read = bytes
        case let .failure(failure):
            return failure.output
        }
        if read.truncated {
            return .failure("Image exceeds the 10 MiB presentation cap: \(read.validatedPath)", callID: callID)
        }
        // Store classifies by content and refuses non-image bytes before any presentation envelope.
        let reference: MediaReference
        do {
            reference = try await mediaStore.store(
                data: read.data,
                fileName: (read.validatedPath as NSString).lastPathComponent,
                source: .presentedImage
            )
        } catch let error as MediaStoreError {
            return .failure(mediaStoreFailureReason(error), callID: callID)
        } catch {
            return .failure("Could not store image: \(error.localizedDescription)", callID: callID)
        }
        return await presentedEnvelope(reference: reference, mediaStore: mediaStore, callID: callID)
    }

    /// Parses the id, confirms it names an image, and presents the stored bytes.
    private func presentByMediaID(mediaID: String, mediaStore: MediaStore, callID: String) async -> ToolOutput {
        guard let id = UUID(uuidString: mediaID) else {
            return .failure("Invalid mediaID '\(mediaID)': expected a UUID.", callID: callID)
        }
        guard let reference = await mediaStore.reference(id: id) else {
            return .failure("Unknown mediaID \(id.uuidString): no stored media with that id.", callID: callID)
        }
        guard reference.kind == .image else {
            return .failure("mediaID \(id.uuidString) is a \(reference.kind.rawValue) file, not an image.", callID: callID)
        }
        return await presentedEnvelope(reference: reference, mediaStore: mediaStore, callID: callID)
    }

    /// Builds the envelope and stamps the artifact id for orchestrator media surfacing.
    private func presentedEnvelope(reference: MediaReference, mediaStore: MediaStore, callID: String) async -> ToolOutput {
        guard await mediaStore.downscaledDataURL(for: reference.id) != nil else {
            return .failure("Stored media \(reference.id.uuidString) is not a decodable image.", callID: callID)
        }
        let envelope = MediaImageEnvelope(
            mediaID: reference.id.uuidString,
            fileName: reference.fileName,
            mimeType: reference.mimeType,
            sizeBytes: reference.byteCount
        )
        do {
            let content = try MediaToolEncoding.encode(envelope)
            return .success(content, callID: callID, mediaIDs: [reference.id])
        } catch {
            return .failure(error.localizedDescription, callID: callID)
        }
    }
}

/// Approval-gated tool that generates one image and presents it inline.
public struct MediaGenerateImageTool: Tool, MediaStoreSharing, Sendable {
    /// Stable tool name.
    public let name = InlineMediaTools.generateToolName
    /// When the model should use this tool.
    public let description =
        "Generates one image with the configured image provider, shows it to the user inline in chat, "
            + "and returns a downscaled copy for your own inspection. Generation requires approval and "
            + "may incur provider cost."
    /// Strict schema for `prompt` and optional `size`.
    public let inputSchema = JSONSchema(
        rawValue: """
        {
          "type": "object",
          "properties": {
            "prompt": {
              "type": "string",
              "description": "Natural-language description of the image to generate"
            },
            "size": {
              "type": "string",
              "enum": ["1024x1024", "1024x1792", "1792x1024"],
              "default": "1024x1024",
              "description": "Output dimensions; defaults to 1024x1024"
            }
          },
          "required": ["prompt"],
          "additionalProperties": false
        }
        """
    )
    /// Generation may incur provider cost and is gated behind approval.
    public let permissionLevel = PermissionLevel.requiresApproval

    /// Shared media artifact store; nil fails closed.
    let mediaStore: MediaStore?
    /// Configured image provider; nil fails closed.
    private let imageGenerator: any ImageGenerating?

    /// Creates a generate-image tool.
    public init(mediaStore: MediaStore? = nil, imageGenerator: any ImageGenerating? = nil) {
        self.mediaStore = mediaStore
        self.imageGenerator = imageGenerator
    }

    /// Whether an image generator is wired so boot tests can assert the client reached the tool.
    /// - Returns: True when a generation client was injected at construction.
    public var hasImageGenerator: Bool {
        imageGenerator != nil
    }

    /// Validates arguments, generates one image, stores it, and returns the inline envelope.
    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        let args: MediaGenerateArgs
        do {
            args = try JSONDecoder().decode(MediaGenerateArgs.self, from: Data(input.argumentsJSON.utf8))
        } catch {
            return .failure("Invalid media.generate_image arguments: \"prompt\" is required and must be at most 4000 characters.", callID: input.callID)
        }
        let prompt = args.trimmedPrompt
        guard !prompt.isEmpty, prompt.count <= MediaLimits.maxImageGenerationPromptChars else {
            return .failure("Invalid media.generate_image arguments: \"prompt\" is required and must be at most 4000 characters.", callID: input.callID)
        }
        let size = args.trimmedSize
        guard MediaGenerateArgs.allowedSizes.contains(size) else {
            return .failure(
                "Invalid media.generate_image arguments: \"size\" must be one of 1024x1024, 1024x1792, 1792x1024.",
                callID: input.callID
            )
        }
        guard let imageGenerator else {
            return .failure(
                "Image generation is not configured: enable supports_image_generation on a provider, "
                    + "set its model, and restart Rune Weaver.",
                callID: input.callID
            )
        }
        guard let mediaStore else {
            return .failure("Media store unavailable: media.generate_image is disabled in this process.", callID: input.callID)
        }
        let bytes: Data
        do {
            bytes = try await imageGenerator.generateImage(prompt: prompt, size: size)
        } catch {
            return .failure("Image generation failed: \(error.localizedDescription)", callID: input.callID)
        }
        let fileName = "generated-\(UUID().uuidString.prefix(8)).png"
        let reference: MediaReference
        do {
            reference = try await mediaStore.store(data: bytes, fileName: fileName, source: .generatedImage)
        } catch let error as MediaStoreError {
            return .failure(mediaStoreFailureReason(error), callID: input.callID)
        } catch {
            return .failure("Could not store image: \(error.localizedDescription)", callID: input.callID)
        }
        guard await mediaStore.downscaledDataURL(for: reference.id) != nil else {
            return .failure("Stored media \(reference.id.uuidString) is not a decodable image.", callID: input.callID)
        }
        let envelope = MediaImageEnvelope(
            mediaID: reference.id.uuidString,
            fileName: reference.fileName,
            mimeType: reference.mimeType,
            sizeBytes: reference.byteCount
        )
        do {
            let content = try MediaToolEncoding.encode(envelope)
            return .success(content, callID: input.callID, mediaIDs: [reference.id])
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
    }
}
