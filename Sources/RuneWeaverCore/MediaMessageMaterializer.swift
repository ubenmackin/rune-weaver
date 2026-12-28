// Rune Weaver Core — Model-facing media copies built from persisted references.

import Foundation

/// Turns persisted media references into transient model-facing message copies.
/// Persisted messages keep their original text and references; results here
/// are never persisted and the store is only read, never mutated.
public enum MediaMessageMaterializer {
    /// Materializes one history for a single model round.
    /// The current user message gains inline payloads; every other media
    /// message gains manifest lines naming its artifacts instead.
    public static func materialize(
        messages: [Message],
        currentUserMessageID: UUID?,
        store: MediaStore?
    ) async -> [Message] {
        var result: [Message] = []
        result.reserveCapacity(messages.count)
        for message in messages {
            guard let refs = message.media, !refs.isEmpty else {
                result.append(message)
                continue
            }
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
        }
        return result
    }

    /// Inline payload appendix for one reference on the current user message.
    private static func currentUserAppendix(for ref: MediaReference, store: MediaStore?) async -> String {
        switch ref.kind {
        case .image:
            if let store, let downscaled = await store.downscaledDataURL(for: ref.id) {
                return "\n{\"imageDataBase64\": \"\(downscaled)\"}"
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
