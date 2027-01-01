// Rune Weaver Core Tests — WaitStore persistence, atomic claims, and Space unlink.

import Foundation
@testable import RuneWeaverCore
import Testing

struct WaitStoreTests {
    private func makeTempDB() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-waits-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("episodes.db")
    }

    @Test func `validates required matcher and deadline bounds`() {
        let now = Date()
        let noMatcher = WaitCreateInput(
            title: "Waiting",
            channel: .email,
            resumePrompt: "Continue",
            expiresAt: now.addingTimeInterval(3600)
        )
        #expect(throws: WaitValidationError.missingMatcher) {
            try WaitValidation.validateCreate(noMatcher, now: now)
        }

        let tooSoon = WaitCreateInput(
            title: "Waiting",
            channel: .email,
            expectedSender: "alice@example.com",
            resumePrompt: "Continue",
            expiresAt: now.addingTimeInterval(60)
        )
        #expect(throws: WaitValidationError.self) {
            try WaitValidation.validateCreate(tooSoon, now: now)
        }

        let tooFar = WaitCreateInput(
            title: "Waiting",
            channel: .email,
            expectedSender: "alice@example.com",
            resumePrompt: "Continue",
            expiresAt: now.addingTimeInterval(40 * 24 * 3600)
        )
        #expect(throws: WaitValidationError.self) {
            try WaitValidation.validateCreate(tooFar, now: now)
        }
    }

    @Test func `atomic claim prevents double resume and space delete unlinks`() async throws {
        let dbURL = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }
        let spaces = SpaceStore(dbPath: dbURL.path)
        let waits = WaitStore(dbPath: dbURL.path)

        let space = try await spaces.create(name: "Disney Trip")
        let wait = WaitCondition(
            title: "Hotel Confirmation",
            channel: .email,
            expectedSender: "disney.com",
            subjectOrKeyword: "confirmation",
            resumePrompt: "Log the confirmation code.",
            expiresAt: Date().addingTimeInterval(7200),
            spaceID: space.id,
            baselineIDs: ["email:old-1"]
        )
        _ = try await waits.create(wait)

        let active = try await waits.listActive()
        #expect(active.count == 1)
        #expect(active.first?.baselineIDs == ["email:old-1"])

        // Deleting the space unlinks space_id instead of deleting the wait.
        _ = try await spaces.delete(id: space.id)
        let afterUnlink = try await waits.get(id: wait.id)
        #expect(afterUnlink != nil)
        #expect(afterUnlink?.spaceID == nil)

        let firstClaim = try await waits.claimReplied(id: wait.id, matchedSummary: "Got confirmation #123")
        #expect(firstClaim?.status == .replied)
        let secondClaim = try await waits.claimReplied(id: wait.id, matchedSummary: "Duplicate")
        #expect(secondClaim == nil)
        let timeoutClaim = try await waits.claimTimedOut(id: wait.id)
        #expect(timeoutClaim == nil)
    }

    @Test func `outcome gate treats wait events as milestones`() async {
        let gate = OutcomeGate(mode: .milestones)
        let reply = await gate.decide(event: ProactiveEvent(kind: .waitReplyReceived, title: "Hotel", outcome: "Confirmed"))
        let timeout = await gate.decide(event: ProactiveEvent(kind: .waitTimedOut, title: "Hotel", outcome: "Expired"))
        #expect(reply.surface)
        #expect(timeout.surface)
    }
}
