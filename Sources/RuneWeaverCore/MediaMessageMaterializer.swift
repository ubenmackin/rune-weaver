// Rune Weaver Core — Model-facing media copies built from persisted references.

import Foundation

/// Turns persisted media references into transient model-facing message copies.
/// Persisted messages keep their original text and references; results here
/// are never persisted and the store is only read, never mutated.
public enum MediaMessageMaterializer {
    /// Tool names whose trusted JSON envelopes may carry an inspectable `mediaID`
    /// that is transiently materialized for the model during the active turn.
    private static let trustedImageToolNames: Set<String> = [
        "media.present_image",
        "media.generate_image",
        "files.read"
    ]

    /// Materializes one history for a single model round.
    /// Current user gains inline payloads; other media gain manifest lines;
    /// trusted current-turn non-error tool results gain transient downscaled payloads.
    public static func materialize(
        messages: [Message],
        currentUserMessageID: UUID?,
        store: MediaStore?
    ) async -> [Message] {
        let currentUserIndex = currentUserMessageID.flatMap { id in
            messages.lastIndex(where: { $0.id == id && $0.role == .user })
        }
        var toolNameByCallID: [String: String] = [:]
        if let currentUserIndex, currentUserIndex + 1 < messages.count {
            for message in messages[(currentUserIndex + 1)...] where message.role == .assistant {
                for rawLine in NormalizedText.splitLines(message.content) {
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let parsed = ToolInput.parsePlaceholderLine(line) else { continue }
                    toolNameByCallID[parsed.callID] = parsed.toolName
                }
            }
        }

        var result: [Message] = []
        result.reserveCapacity(messages.count)
        for (index, message) in messages.enumerated() {
            if let refs = message.media, !refs.isEmpty {
                let isCurrentUser = message.id == currentUserMessageID && message.role == .user
                var content = message.content
                if isCurrentUser {
                    for ref in refs {
                        content += await currentUserAppendix(for: ref, store: store)
                    }
                } else {
                    for ref in refs {
                        content += manifestLine(for: ref)
                    }
                }
                result.append(message.withContent(content))
                continue
            }

            if message.role == .tool,
               message.isError != true,
               let currentUserIndex,
               index > currentUserIndex,
               let store,
               let callID = message.toolCallID,
               let toolName = toolNameByCallID[callID],
               trustedImageToolNames.contains(toolName),
               let appendix = await toolImageAppendix(content: message.content, toolName: toolName, store: store)
            {
                result.append(message.withContent(message.content + appendix))
                continue
            }

            result.append(message)
        }
        return result
    }

    /// Inline payload appendix for one reference on the current user message.
    private static func currentUserAppendix(for ref: MediaReference, store: MediaStore?) async -> String {
        switch ref.kind {
        case .image:
            if let store, let downscaled = await store.downscaledDataURL(for: ref.id) {
                return "\n\n\(downscaled)"
            }
            return "\n[image unavailable: \(ref.fileName)]"
        case .pdf, .textFile:
            let label = ref.kind == .pdf ? "PDF" : "text file"
            let header = "\n--- Attached \(label): \(ref.fileName) ---\n"
            guard let store, let extracted = await store.extractedText(for: ref) else {
                // Missing bytes keep the attachment visible without inventing text.
                return header + "[attachment unavailable: \(ref.fileName)]"
            }
            var appendix = header + extracted.text
            if extracted.truncated {
                appendix += "\n[truncated at 50000 chars; full file referenced as mediaID \(ref.id.uuidString)]"
            }
            return appendix
        }
    }

    /// Transient downscaled image appendix for one trusted current-turn tool JSON envelope.
    private static func toolImageAppendix(
        content: String,
        toolName: String,
        store: MediaStore
    ) async -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]
        else { return nil }
        if toolName == "files.read" {
            guard (object["mimeCategory"] as? String) == "image" else { return nil }
        }
        guard let rawID = object["mediaID"] as? String,
              let mediaID = UUID(uuidString: rawID),
              let ref = await store.reference(id: mediaID),
              ref.kind == .image,
              let downscaled = await store.downscaledDataURL(for: mediaID)
        else { return nil }
        return "\n\n\(downscaled)"
    }

    /// Manifest line for one historical reference, naming it without payloads.
    private static func manifestLine(for ref: MediaReference) -> String {
        let kindWord = switch ref.kind {
        case .image:
            "image"
        case .pdf:
            "pdf"
        case .textFile:
            "text file"
        }
        return "\n[attached \(kindWord): \(ref.fileName) (mediaID \(ref.id.uuidString), "
            + "source \(ref.source.rawValue)); use media.present_image to view it again]"
    }
}
