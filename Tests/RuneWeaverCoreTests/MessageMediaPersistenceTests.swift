// Rune Weaver Core Tests — Message media persistence and migration tests.

import Foundation
@testable import RuneWeaverCore
import Testing
#if canImport(SQLite3)
    import SQLite3
#endif

@Suite("Message Media Persistence")
struct MessageMediaPersistenceTests {
    private func temporaryDBPath() -> (base: URL, dbPath: String) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("message-media-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return (base, base.appendingPathComponent("episodes.db").path)
    }

    private func reference(id: UUID = UUID(), kind: MediaKind = .image, source: MediaSource = .chatAttachment) -> MediaReference {
        MediaReference(
            id: id,
            kind: kind,
            fileName: "photo.png",
            mimeType: kind == .pdf ? "application/pdf" : "image/png",
            byteCount: 1234,
            source: source
        )
    }

    /// Executes one raw statement against the fixture database.
    /// Fixture setup bypasses the stores so the schema under test is not
    /// produced by the writer path.
    @discardableResult
    private func execRaw(dbPath: String, sql: String) -> Bool {
        #if canImport(SQLite3)
            let expanded = (dbPath as NSString).expandingTildeInPath
            var handle: OpaquePointer?
            guard expanded.withCString({ sqlite3_open($0, &handle) }) == SQLITE_OK, let handle else { return false }
            defer { sqlite3_close(handle) }
            return sql.withCString { sqlite3_exec(handle, $0, nil, nil, nil) } == SQLITE_OK
        #else
            return false
        #endif
    }

    /// Declared columns for a table in order, lowercased, duplicates kept.
    private func rawColumnNames(dbPath: String, table: String) -> [String] {
        #if canImport(SQLite3)
            var names: [String] = []
            let expanded = (dbPath as NSString).expandingTildeInPath
            var handle: OpaquePointer?
            guard expanded.withCString({ sqlite3_open($0, &handle) }) == SQLITE_OK, let handle else { return names }
            defer { sqlite3_close(handle) }
            // The table name is a fixed literal from the test body, never user input.
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "PRAGMA table_info(\(table));", -1, &statement, nil) == SQLITE_OK,
                  let statement
            else { return names }
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW {
                if let text = sqlite3_column_text(statement, 1) {
                    names.append(String(cString: text).lowercased())
                }
            }
            return names
        #else
            return []
        #endif
    }

    @Test
    func `SQLite round-trip preserves media on user and assistant messages`() async throws {
        #if canImport(SQLite3)
            let (base, dbPath) = temporaryDBPath()
            defer { try? FileManager.default.removeItem(at: base) }
            let userRef = reference(kind: .image, source: .chatAttachment)
            let assistantRef = reference(kind: .pdf, source: .generatedImage)

            let manager = ConversationManager(episodesDBPath: dbPath)
            let sessionID = UUID()
            await manager.ensureSession(id: sessionID, title: "Media Test")
            await manager.append(
                Message(role: .user, content: "see attached", media: [userRef]),
                to: sessionID
            )
            await manager.append(
                Message(role: .assistant, content: "generated", media: [assistantRef]),
                to: sessionID
            )

            // A fresh manager reads single-session rows from disk only.
            let reopened = ConversationManager(episodesDBPath: dbPath)
            let reloaded = try #require(await reopened.session(id: sessionID))
            let userMsg = try #require(reloaded.messages.first { $0.role == .user })
            let assistantMsg = try #require(reloaded.messages.first { $0.role == .assistant })
            #expect(userMsg.media == [userRef])
            #expect(assistantMsg.media == [assistantRef])

            // The all-sessions read path carries the same references.
            let all = try SessionStoreIO.read(dbPath: dbPath)
            let stored = try #require(all.first { $0.id == sessionID })
            #expect(stored.messages.first { $0.role == .user }?.media == [userRef])
            #expect(stored.messages.first { $0.role == .assistant }?.media == [assistantRef])
        #endif
    }

    @Test
    func `Old-schema database migrates and reads legacy rows with nil media`() async throws {
        #if canImport(SQLite3)
            let (base, dbPath) = temporaryDBPath()
            defer { try? FileManager.default.removeItem(at: base) }
            let sessionID = UUID()
            let messageID = UUID()
            // Hand-created pre-media schema, exactly the old CREATE TABLE shape.
            let schemaSQL = """
            CREATE TABLE sessions(
                id TEXT PRIMARY KEY,
                title TEXT,
                summary TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                source TEXT,
                goal_id TEXT,
                parent_session_id TEXT,
                is_archived INTEGER DEFAULT 0
            );
            CREATE TABLE messages(
                id TEXT PRIMARY KEY,
                session_id TEXT NOT NULL,
                role TEXT NOT NULL,
                content TEXT NOT NULL,
                tool_call_id TEXT,
                is_error INTEGER,
                created_at REAL NOT NULL,
                error_kind TEXT,
                reasoning TEXT,
                exit_code INTEGER,
                FOREIGN KEY(session_id) REFERENCES sessions(id) ON DELETE CASCADE
            );
            CREATE INDEX idx_messages_session ON messages(session_id);
            INSERT INTO sessions(id, title, summary, created_at, updated_at, source, goal_id, parent_session_id, is_archived)
                VALUES('\(sessionID.uuidString)', 'Legacy', NULL, 1700000000.0, 1700000000.0, NULL, NULL, NULL, 0);
            INSERT INTO messages(id, session_id, role, content, tool_call_id, is_error, created_at, error_kind, reasoning, exit_code)
                VALUES('\(messageID.uuidString)', '\(sessionID.uuidString)', 'user', 'legacy hello', NULL, NULL, 1700000000.0, NULL, NULL, NULL);
            """
            #expect(execRaw(dbPath: dbPath, sql: schemaSQL) == true)
            #expect(rawColumnNames(dbPath: dbPath, table: "messages").contains("media_json") == false)

            let reopened = ConversationManager(episodesDBPath: dbPath)
            let reloaded = try #require(await reopened.session(id: sessionID))
            let legacy = try #require(reloaded.messages.first { $0.id == messageID })
            #expect(legacy.content == "legacy hello")
            #expect(legacy.media == nil)
            #expect(rawColumnNames(dbPath: dbPath, table: "messages").filter { $0 == "media_json" }.count == 1)

            // A second open re-runs the probe and must not add the column twice.
            let reopenedAgain = ConversationManager(episodesDBPath: dbPath)
            _ = try #require(await reopenedAgain.session(id: sessionID))
            #expect(rawColumnNames(dbPath: dbPath, table: "messages").filter { $0 == "media_json" }.count == 1)
            let all = try SessionStoreIO.read(dbPath: dbPath)
            #expect(all.first { $0.id == sessionID }?.messages.first { $0.id == messageID }?.media == nil)
        #endif
    }

    @Test
    func `Message copies preserve media verbatim`() {
        let ref = reference()
        let other = reference(kind: .textFile, source: .fileView)
        let message = Message(role: .user, content: "before", media: [ref])

        #expect(message.withContent("after").media == [ref])
        #expect(message.withContent("after").content == "after")
        #expect(message.withReasoning("why").media == [ref])
        #expect(message.withCreatedAt(Date(timeIntervalSince1970: 1_700_000_000)).media == [ref])
        #expect(message.withMedia([other]).media == [other])
        #expect(message.withMedia(nil).media == nil)
    }

    @Test
    func `Message JSON round-trips media and decodes legacy payloads`() throws {
        let ref = reference()
        let message = Message(
            id: UUID(),
            role: .user,
            content: "with media",
            media: [ref],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(Message.self, from: data)
        #expect(decoded == message)

        // A payload without the media key predates media and decodes to nil.
        let legacy = """
        {"id":"00000000-0000-0000-0000-000000000001","role":"user","content":"hi","createdAt":0}
        """
        let legacyDecoded = try JSONDecoder().decode(Message.self, from: Data(legacy.utf8))
        #expect(legacyDecoded.content == "hi")
        #expect(legacyDecoded.media == nil)
    }

    @Test
    func `UserInput and OrchestratorResponse Codable round-trip media`() throws {
        let ref = reference()
        let sessionID = UUID()

        let input = UserInput(text: "look", sessionID: sessionID, source: "dashboard", media: [ref])
        let inputData = try JSONEncoder().encode(input)
        #expect(try JSONDecoder().decode(UserInput.self, from: inputData) == input)

        let bareInput = UserInput(text: "plain", sessionID: sessionID)
        let bareInputData = try JSONEncoder().encode(bareInput)
        #expect(try JSONDecoder().decode(UserInput.self, from: bareInputData) == bareInput)
        #expect(try JSONDecoder().decode(UserInput.self, from: bareInputData).media == nil)

        let legacyInput = """
        {"text":"hi","sessionID":"\(sessionID.uuidString)","source":"text"}
        """
        let legacyDecoded = try JSONDecoder().decode(UserInput.self, from: Data(legacyInput.utf8))
        #expect(legacyDecoded.media == nil)

        let response = OrchestratorResponse(text: "done", sessionID: sessionID, media: [ref])
        let responseData = try JSONEncoder().encode(response)
        #expect(try JSONDecoder().decode(OrchestratorResponse.self, from: responseData) == response)

        let bareResponse = OrchestratorResponse(text: "done", sessionID: sessionID)
        let bareResponseData = try JSONEncoder().encode(bareResponse)
        #expect(try JSONDecoder().decode(OrchestratorResponse.self, from: bareResponseData) == bareResponse)

        let legacyResponse = """
        {"text":"done","sessionID":"\(sessionID.uuidString)","isParked":false}
        """
        let legacyResponseDecoded = try JSONDecoder().decode(OrchestratorResponse.self, from: Data(legacyResponse.utf8))
        #expect(legacyResponseDecoded.media == nil)
        #expect(legacyResponseDecoded.text == "done")
    }

    @Test
    func `liveMediaIDs unions across sessions and drops removed ids`() async {
        let shared = reference()
        let onlyA = reference(kind: .pdf)
        let onlyB = reference(kind: .textFile, source: .presentedImage)

        let manager = ConversationManager()
        let sessionA = UUID()
        let sessionB = UUID()
        await manager.ensureSession(id: sessionA)
        await manager.ensureSession(id: sessionB)
        await manager.append(Message(role: .user, content: "a", media: [shared, onlyA]), to: sessionA)
        await manager.append(Message(role: .user, content: "b", media: [shared, onlyB]), to: sessionB)

        #expect(await manager.liveMediaIDs() == [shared.id, onlyA.id, onlyB.id])

        await manager.removeSession(id: sessionA)
        #expect(await manager.liveMediaIDs() == [shared.id, onlyB.id])
    }
}
