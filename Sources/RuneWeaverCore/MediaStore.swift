// Rune Weaver Core — Content-validated media artifact store with SHA-256 dedupe.

import CryptoKit
import Foundation

/// Rejections raised while validating media bytes before anything is stored.
public enum MediaStoreError: Error, Sendable, Equatable {
    case unsupportedKind(fileName: String, reason: String)
    case fileTooLarge(fileName: String, limit: Int)
    case unreadableIndex
}

/// Single owner of chat/media bytes, persisted as blobs plus a JSON index under the root.
public actor MediaStore {
    /// Default artifact root, expanded against the home directory when no root is injected.
    public static let defaultRootPath = "~/.runeweaver/media"

    /// Longest stored file name persisted on a reference.
    private static let maxStoredFileNameLength = 255

    /// Directory holding `index.json` and every stored blob.
    public let rootURL: URL

    /// Wall-clock seam so sweep ages are deterministic under test.
    private let now: @Sendable () -> Date

    /// One persisted index row; `storedAt` is set at first store and kept on dedupe hits.
    private struct IndexEntry: Sendable, Codable, Equatable {
        let reference: MediaReference
        let sha256: String
        let storedAt: Date
    }

    private var entries: [IndexEntry] = []
    private var indexLoaded = false

    /// Creates a store over a root directory. rootURL: Artifact root.
    public init(rootURL: URL = MediaStore.defaultRootURL(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.rootURL = rootURL
        self.now = now
    }

    /// Default artifact root under the current home directory.
    public static func defaultRootURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".runeweaver/media", isDirectory: true)
    }

    /// Validates bytes by content, dedupes by SHA-256 within kind, then persists blob and index.
    public func store(data: Data, fileName: String, source: MediaSource) throws -> MediaReference {
        loadIndexIfNeeded()
        let sanitized = Self.sanitizedFileName(fileName)
        guard !sanitized.isEmpty, sanitized != "." else {
            throw MediaStoreError.unsupportedKind(fileName: sanitized, reason: "file name is empty or invalid")
        }
        let classified = try classify(data: data, fileName: sanitized)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let existing = entries.first(where: { $0.sha256 == digest && $0.reference.kind == classified.kind }) {
            return existing.reference
        }
        let reference = MediaReference(
            id: UUID(),
            kind: classified.kind,
            fileName: sanitized,
            mimeType: classified.mimeType,
            byteCount: data.count,
            source: source
        )
        let blobURL = blobURL(for: reference)
        try writeAtomically(data, to: blobURL)
        entries.append(IndexEntry(reference: reference, sha256: digest, storedAt: now()))
        do {
            try persistIndex()
        } catch {
            entries.removeAll { $0.reference.id == reference.id }
            try? FileManager.default.removeItem(at: blobURL)
            throw error
        }
        return reference
    }

    /// Strips control characters and caps length so a stored name cannot forge context structure.
    /// Truncation keeps the trailing extension so kind detection by extension is unchanged.
    private static func sanitizedFileName(_ fileName: String) -> String {
        let lastComponent = (fileName as NSString).lastPathComponent
        let scalars = lastComponent.unicodeScalars.filter { $0.value > 0x1F && $0.value != 0x7F }
        let stripped = String(scalars.map { Character($0) })
        guard stripped.count > maxStoredFileNameLength else {
            return stripped
        }
        let pathExtension = (stripped as NSString).pathExtension
        guard !pathExtension.isEmpty else {
            return String(stripped.prefix(maxStoredFileNameLength))
        }
        let suffix = ".\(pathExtension)"
        guard suffix.count < maxStoredFileNameLength else {
            return String(stripped.prefix(maxStoredFileNameLength))
        }
        let baseLength = maxStoredFileNameLength - suffix.count
        return String(stripped.prefix(baseLength)) + suffix
    }

    /// Returns the stored reference for an id, or nil when unknown.
    public func reference(id: UUID) -> MediaReference? {
        loadIndexIfNeeded()
        return entries.first { $0.reference.id == id }?.reference
    }

    /// Returns stored bytes for an id, or nil when unknown or the blob is missing.
    public func data(for id: UUID) -> Data? {
        loadIndexIfNeeded()
        guard let entry = entries.first(where: { $0.reference.id == id }) else { return nil }
        return try? Data(contentsOf: blobURL(for: entry.reference))
    }

    /// Returns the blob URL for an id, or nil when unknown.
    public func fileURL(for id: UUID) -> URL? {
        loadIndexIfNeeded()
        guard let entry = entries.first(where: { $0.reference.id == id }) else { return nil }
        return blobURL(for: entry.reference)
    }

    /// Returns a downscaled image data URL for an image artifact, nil for other kinds.
    public func downscaledDataURL(for id: UUID) -> String? {
        loadIndexIfNeeded()
        guard let entry = entries.first(where: { $0.reference.id == id }),
              entry.reference.kind == .image,
              let stored = try? Data(contentsOf: blobURL(for: entry.reference))
        else { return nil }
        return ImageDownscaler.downscaledDataURL(for: stored)
    }

    /// Extracts model-facing text for pdf/text artifacts, capped at the model text limit.
    public func extractedText(for ref: MediaReference) -> (text: String, truncated: Bool)? {
        guard ref.kind == .pdf || ref.kind == .textFile, let stored = data(for: ref.id) else { return nil }
        let extraction = DocumentTextExtractor().extract(data: stored, fileName: ref.fileName, contentType: ref.mimeType)
        let text = extraction.text
        if text.count > MediaLimits.maxModelTextChars {
            return (String(text.prefix(MediaLimits.maxModelTextChars)), true)
        }
        return (text, extraction.truncated)
    }

    /// Deletes every artifact not in `liveIDs` whose stored age reaches `minimumAge`, once persisted.
    public func sweep(liveIDs: Set<UUID>, minimumAge: TimeInterval) async -> (deletedCount: Int, freedBytes: Int) {
        loadIndexIfNeeded()
        let current = now()
        var kept: [IndexEntry] = []
        kept.reserveCapacity(entries.count)
        var deletedCount = 0
        var freedBytes = 0
        for entry in entries {
            if liveIDs.contains(entry.reference.id) {
                kept.append(entry)
                continue
            }
            if current.timeIntervalSince(entry.storedAt) < minimumAge {
                kept.append(entry)
                continue
            }
            try? FileManager.default.removeItem(at: blobURL(for: entry.reference))
            deletedCount += 1
            freedBytes += entry.reference.byteCount
        }
        entries = kept
        do {
            try persistIndex()
        } catch {
            RuneWeaverLog.stores.warning("MediaStore: failed to persist index after sweep")
        }
        if deletedCount > 0 {
            RuneWeaverLog.stores.info("MediaStore sweep removed \(deletedCount) artifacts (\(freedBytes) bytes)")
        }
        return (deletedCount, freedBytes)
    }

    // MARK: - Kind detection

    /// Classifies by extension allowlist plus content proof; caps run before decode-heavy sniffing.
    private func classify(data: Data, fileName: String) throws -> (kind: MediaKind, mimeType: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if MediaTextExtractor.isImageFile(fileName: fileName) {
            guard data.count <= MediaLimits.maxImageBytes else {
                throw MediaStoreError.fileTooLarge(fileName: fileName, limit: MediaLimits.maxImageBytes)
            }
            guard ImageDownscaler.downscaleToBudget(data: data) != nil else {
                throw MediaStoreError.unsupportedKind(
                    fileName: fileName,
                    reason: "image bytes could not be decoded as an image"
                )
            }
            return (.image, MediaTextExtractor.mimeType(for: fileName) ?? "image/jpeg")
        }
        if ext == "pdf" {
            guard data.count <= MediaLimits.maxPDFBytes else {
                throw MediaStoreError.fileTooLarge(fileName: fileName, limit: MediaLimits.maxPDFBytes)
            }
            guard data.prefix(5) == Data("%PDF-".utf8) else {
                throw MediaStoreError.unsupportedKind(fileName: fileName, reason: "PDF bytes do not start with the %PDF- header")
            }
            return (.pdf, "application/pdf")
        }
        let format = DocumentTextExtractor.detectFormat(fileName: fileName)
        let textFormats: Set<DocumentFormat> = [.plainText, .markdown, .csv, .json, .html, .rtf]
        if textFormats.contains(format) {
            guard data.count <= MediaLimits.maxTextBytes else {
                throw MediaStoreError.fileTooLarge(fileName: fileName, limit: MediaLimits.maxTextBytes)
            }
            guard !data.contains(0) else {
                throw MediaStoreError.unsupportedKind(fileName: fileName, reason: "text bytes contain a NUL byte")
            }
            guard String(data: data, encoding: .utf8) != nil else {
                throw MediaStoreError.unsupportedKind(fileName: fileName, reason: "text bytes are not valid UTF-8")
            }
            return (.textFile, Self.textMimeType(forExtension: ext))
        }
        throw MediaStoreError.unsupportedKind(fileName: fileName, reason: "unsupported file type")
    }

    /// Maps a text extension to its MIME type, defaulting every other text extension to plain text.
    private static func textMimeType(forExtension ext: String) -> String {
        switch ext {
        case "md", "markdown": "text/markdown"
        case "csv": "text/csv"
        case "json": "application/json"
        case "html", "htm": "text/html"
        case "rtf": "text/rtf"
        default: "text/plain"
        }
    }

    // MARK: - Persistence

    private var indexURL: URL {
        rootURL.appendingPathComponent("index.json")
    }

    /// Creates the root owner-only, re-securing a pre-existing wider directory.
    private func ensureRootDirectory() throws {
        try FileManager.default.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootURL.path)
    }

    /// Writes via a same-directory temp file renamed into place, so readers never see partial bytes.
    private func writeAtomically(_ data: Data, to url: URL) throws {
        try ensureRootDirectory()
        let tempURL = rootURL.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Persists the whole index atomically with sorted keys.
    private func persistIndex() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try writeAtomically(encoder.encode(entries), to: indexURL)
    }

    /// Loads the index on first use; a missing index is an empty store and a corrupt one logs only its size.
    private func loadIndexIfNeeded() {
        guard !indexLoaded else { return }
        indexLoaded = true
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            entries = []
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: indexURL)
        } catch {
            RuneWeaverLog.stores.warning("MediaStore: index unreadable (0 bytes); starting empty")
            entries = []
            return
        }
        do {
            entries = try JSONDecoder().decode([IndexEntry].self, from: data)
        } catch {
            RuneWeaverLog.stores.warning("MediaStore: corrupt index (\(data.count) bytes); starting empty")
            entries = []
        }
    }

    // MARK: - Blob naming

    /// Blob URL for a reference; naming derives from the reference so fresh instances resolve identically.
    private func blobURL(for ref: MediaReference) -> URL {
        rootURL.appendingPathComponent(Self.blobFileName(for: ref))
    }

    /// Blob file name: image keeps its extension (jpeg becomes jpg), pdf and text use fixed extensions.
    private static func blobFileName(for ref: MediaReference) -> String {
        switch ref.kind {
        case .image:
            var ext = (ref.fileName as NSString).pathExtension.lowercased()
            if ext == "jpeg" || ext.isEmpty { ext = "jpg" }
            return "\(ref.id.uuidString).\(ext)"
        case .pdf:
            return "\(ref.id.uuidString).pdf"
        case .textFile:
            return "\(ref.id.uuidString).txt"
        }
    }
}
