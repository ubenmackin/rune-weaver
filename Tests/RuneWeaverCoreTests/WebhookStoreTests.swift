// Rune Weaver Core Tests — WebhookStore CRUD, SHA-256 digest-only storage, Space unlink, and OutcomeGate.

import Foundation
@testable import RuneWeaverCore
import Testing

struct WebhookStoreTests {
    private func makeTempDB() throws -> (String, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-webhook-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir.appendingPathComponent("episodes.db").path, dir)
    }

    @Test func `crud round-trip stores only SHA-256 digest and rotates cleanly`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = WebhookStore(dbPath: dbPath)
        let created = try await store.create(WebhookCreateFields(
            name: "Morning Briefing",
            slug: "morning-briefing",
            promptTemplate: "Summarize my day.",
            rateLimitPerMinute: 12
        ))
        #expect(created.secret.hasPrefix(WebhookSecret.rawPrefix))
        #expect(created.webhook.secretPrefix.hasPrefix(WebhookSecret.rawPrefix))

        // Confirm raw secret never appears in SQLite file bytes.
        let dbBytes = try Data(contentsOf: URL(fileURLWithPath: dbPath))
        let rawNeedle = Data(created.secret.utf8)
        #expect(dbBytes.range(of: rawNeedle) == nil)

        // Verify constant-time hash check against stored record.
        let loaded = try #require(await store.record(slug: "morning-briefing"))
        #expect(WebhookSecret.verify(candidate: created.secret, againstHash: loaded.secretHash))
        #expect(!WebhookSecret.verify(candidate: "rw_hook_wrong", againstHash: loaded.secretHash))

        // Rotate secret and confirm old secret stops verifying.
        let rotated = try await store.rotateSecret(id: created.webhook.id)
        #expect(rotated.secret != created.secret)
        let afterRotate = try #require(await store.record(slug: "morning-briefing"))
        #expect(!WebhookSecret.verify(candidate: created.secret, againstHash: afterRotate.secretHash))
        #expect(WebhookSecret.verify(candidate: rotated.secret, againstHash: afterRotate.secretHash))

        // Record trigger updates count and timestamp.
        let triggerTime = Date(timeIntervalSince1970: 1_700_123_456)
        try await store.recordTrigger(id: created.webhook.id, at: triggerTime)
        let fetched = try #require(await store.get(id: created.webhook.id))
        #expect(fetched.triggerCount == 1)
        #expect(fetched.lastTriggeredAt == triggerTime)

        #expect(try await store.delete(id: created.webhook.id))
        #expect(try await store.list().isEmpty)
    }

    @Test func `slug and rate limit validation fail closed`() throws {
        #expect(try WebhookStore.validatedSlug("  My-Hook-1 ") == "my-hook-1")
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedSlug("a") }
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedSlug("-leading") }
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedSlug("double--dash") }
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedSlug("bad/slash") }
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedRateLimit(0) }
        #expect(throws: WebhookStoreError.self) { try WebhookStore.validatedRateLimit(61) }
    }

    @Test func `duplicate slug throws duplicateSlug error`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = WebhookStore(dbPath: dbPath)
        _ = try await store.create(WebhookCreateFields(name: "One", slug: "same-slug", promptTemplate: "First"))
        await #expect(throws: WebhookStoreError.duplicateSlug("same-slug")) {
            _ = try await store.create(WebhookCreateFields(name: "Two", slug: "same-slug", promptTemplate: "Second"))
        }
    }

    @Test func `deleting a Space unlinks associated webhooks`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let spaces = SpaceStore(dbPath: dbPath)
        let webhooks = WebhookStore(dbPath: dbPath)
        let space = try await spaces.create(name: "Home", summary: "", brief: "", colorToken: "purple")
        let hook = try await webhooks.create(WebhookCreateFields(
            name: "Doorbell",
            slug: "doorbell",
            promptTemplate: "Note doorbell event",
            spaceID: space.id
        ))
        #expect(hook.webhook.spaceID == space.id)
        #expect(try await spaces.delete(id: space.id))
        let after = try #require(await webhooks.get(id: hook.webhook.id))
        #expect(after.spaceID == nil)
    }

    @Test func `webhookTriggered breaks through milestones gate`() async {
        let gate = OutcomeGate(mode: .milestones)
        let decision = await gate.decide(
            event: ProactiveEvent(kind: .webhookTriggered, title: "Doorbell", outcome: "Someone arrived")
        )
        #expect(decision.surface == true)
    }
}
