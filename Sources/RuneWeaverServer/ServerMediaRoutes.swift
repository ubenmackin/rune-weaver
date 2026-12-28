// Rune Weaver Server — Media upload, attachment resolution, and artifact serving routes.

import Foundation
import os
import RuneWeaverCore
import Vapor

/// Registers the media upload and artifact serving routes under the engine middleware.
/// - Parameter app: Application receiving the routes.
func registerMediaRoutes(_ app: Application) {
    let media = app.grouped(PathComponent.constant(ServerPaths.media))
    let uploadLimiter = app.runeWeaverMediaUploadLimiter
    registerMediaUploadRoute(media, limiter: uploadLimiter)
    registerMediaServeRoute(media)
}

/// Registers `POST /media/uploads`.
/// - Parameters:
///   - media: Media route group.
///   - limiter: Per-identity fixed-window rate limiter gating the route.
private func registerMediaUploadRoute(_ media: RoutesBuilder, limiter: MediaUploadRateLimiter) {
    // Declared explicitly so the 25 MiB base64 body is admitted past the engine's 2mb default.
    media.on(.POST, PathComponent.constant(ServerPaths.uploads), body: .collect(maxSize: "34mb")) { req async throws -> MediaUploadResponse in
        let identity = ServerAuthRequest.clientIdentity(for: req)
        if let retryAfter = limiter.consume(identity: identity) {
            throw Abort(
                .tooManyRequests,
                headers: HTTPHeaders([("Retry-After", "\(retryAfter)")]),
                reason: "too many media uploads; retry after \(retryAfter)s"
            )
        }
        let body = try req.content.decode(MediaUploadRequest.self)
        // Reject on the encoded length before allocating or decoding: the largest supported kind
        // is a 25 MiB PDF, and anything longer cannot be stored under any kind's cap.
        guard body.dataBase64.utf8.count <= maxUploadBase64Chars else {
            throw Abort(.payloadTooLarge, reason: "attachment exceeds the 25 MiB upload cap")
        }
        guard let data = Data(base64Encoded: body.dataBase64) else {
            throw Abort(.badRequest, reason: "dataBase64 is not valid base64")
        }
        do {
            let reference = try await req.application.runeWeaver.mediaStore.store(
                data: data,
                fileName: body.fileName,
                source: .chatAttachment
            )
            return MediaUploadResponse(reference)
        } catch let error as MediaStoreError {
            throw abort(for: error)
        }
    }
}

/// Registers `GET /media/:id`.
/// - Parameter media: Media route group.
private func registerMediaServeRoute(_ media: RoutesBuilder) {
    media.get(":id") { req async throws -> Response in
        let raw = req.parameters.get("id") ?? ""
        // A UUID-only parameter can never carry a path segment, so traversal fails closed at 400.
        guard let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let store = req.application.runeWeaver.mediaStore
        guard let reference = await store.reference(id: id),
              let bytes = await store.data(for: id)
        else {
            throw Abort(.notFound, reason: "Unknown media \(raw)")
        }
        return Response(
            status: .ok,
            headers: mediaServeHeaders(mimeType: reference.mimeType),
            body: .init(data: bytes)
        )
    }
}

/// Resolves uploaded media identifiers into stored references for one chat turn.
enum ChatAttachmentResolver {
    /// Resolves attachments for a chat message, validating count, dedupe, existence, and total bytes.
    /// - Parameters:
    ///   - mediaIDs: Client-supplied identifiers; nil or empty means no attachments.
    ///   - store: Artifact store that owns the bytes.
    /// - Returns: References in first-seen order, or an empty array for no attachments.
    static func resolve(mediaIDs: [UUID]?, store: MediaStore) async throws -> [MediaReference] {
        // `MediaStore` is an actor, so resolution awaits; the API keeps one async entry point.
        guard let mediaIDs, !mediaIDs.isEmpty else {
            return []
        }
        guard mediaIDs.count <= MediaLimits.maxAttachmentsPerMessage else {
            throw Abort(.badRequest, reason: "at most \(MediaLimits.maxAttachmentsPerMessage) attachments per message")
        }
        var seen = Set<UUID>()
        var resolved: [MediaReference] = []
        for id in mediaIDs where seen.insert(id).inserted {
            guard let reference = await store.reference(id: id) else {
                throw Abort(.badRequest, reason: "Unknown attachment mediaID \(id.uuidString)")
            }
            resolved.append(reference)
        }
        // Raw bytes across the deduped set are capped here so REST and WebSocket share one gate.
        let totalBytes = resolved.reduce(0) { $0 + $1.byteCount }
        guard totalBytes <= MediaLimits.maxTotalChatBytes else {
            throw Abort(.badRequest, reason: "Attachments exceed the 32 MiB total limit.")
        }
        return resolved
    }
}

/// Base64 character ceiling for a 25 MiB raw upload rounded up, so the encoded length is bounded
/// before any decode allocation runs.
private let maxUploadBase64Chars: Int = {
    let rawCap = MediaLimits.maxPDFBytes
    return ((rawCap + 2) / 3) * 4
}()

/// Fixed-window rate limiter for the media upload route, keyed by client identity.
/// Bounds CPU/memory spent decoding and storing uploads while keeping one small table.
final class MediaUploadRateLimiter: Sendable {
    /// Requests permitted per identity in one window.
    static let maxRequestsPerWindow = 30
    /// Window length in seconds.
    static let windowSeconds: TimeInterval = 60
    /// Largest identity table kept before aged entries are evicted.
    static let maxTrackedIdentities = 512

    /// One identity's window state.
    private struct Bucket: Sendable {
        let windowStart: Date
        let count: Int
    }

    /// Clock seam so the window can be exercised deterministically in tests.
    private let now: @Sendable () -> Date
    /// Locked identity table.
    private let state = OSAllocatedUnfairLock<[String: Bucket]>(initialState: [:])

    /// Creates a limiter.
    /// - Parameter now: Wall-clock seam; defaults to `Date()`.
    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    /// Counts one request for the identity, returning a retry-after in whole seconds when the
    /// window is exhausted or nil when the request is admitted.
    func consume(identity: String) -> Int? {
        let current = now()
        return state.withLock { table in
            pruneIfNeeded(&table, now: current)
            var bucket = table[identity] ?? Bucket(windowStart: current, count: 0)
            if current.timeIntervalSince(bucket.windowStart) >= Self.windowSeconds {
                bucket = Bucket(windowStart: current, count: 0)
            }
            if bucket.count >= Self.maxRequestsPerWindow {
                let remaining = Self.windowSeconds - current.timeIntervalSince(bucket.windowStart)
                return max(1, Int(remaining.rounded(.up)))
            }
            table[identity] = Bucket(windowStart: bucket.windowStart, count: bucket.count + 1)
            return nil
        }
    }

    /// Drops aged-out buckets when the table grows, then evicts the oldest windows.
    private func pruneIfNeeded(_ table: inout [String: Bucket], now: Date) {
        guard table.count > Self.maxTrackedIdentities else { return }
        for (identity, bucket) in Array(table) where now.timeIntervalSince(bucket.windowStart) >= Self.windowSeconds {
            table.removeValue(forKey: identity)
        }
        while table.count > Self.maxTrackedIdentities, let oldest = table.min(by: { $0.value.windowStart < $1.value.windowStart })?.key {
            table.removeValue(forKey: oldest)
        }
    }
}

/// Storage key for the per-application upload limiter.
private struct MediaUploadRateLimiterKey: StorageKey {
    /// Stored limiter type.
    typealias Value = MediaUploadRateLimiter
}

extension Application {
    /// Per-application media upload rate limiter, shared by every upload request.
    var runeWeaverMediaUploadLimiter: MediaUploadRateLimiter {
        get {
            if let stored = storage[MediaUploadRateLimiterKey.self] {
                return stored
            }
            let limiter = MediaUploadRateLimiter()
            storage[MediaUploadRateLimiterKey.self] = limiter
            return limiter
        }
        set {
            storage[MediaUploadRateLimiterKey.self] = newValue
        }
    }
}

/// Maps a store rejection onto its HTTP status, keeping the store's reason verbatim.
private func abort(for error: MediaStoreError) -> Abort {
    switch error {
    case let .unsupportedKind(_, reason):
        Abort(.badRequest, reason: reason)
    case let .fileTooLarge(fileName, limit):
        Abort(.payloadTooLarge, reason: "\(fileName) exceeds the \(limit) byte limit")
    case .unreadableIndex:
        Abort(.internalServerError, reason: "media index is unreadable")
    }
}

/// Headers served with a media blob: constant content type, nosniff, sandbox, private cache.
private func mediaServeHeaders(mimeType: String) -> HTTPHeaders {
    HTTPHeaders([
        ("Content-Type", mimeType),
        ("X-Content-Type-Options", "nosniff"),
        ("Content-Security-Policy", "sandbox"),
        ("Cache-Control", "private, max-age=31536000, immutable")
    ])
}
