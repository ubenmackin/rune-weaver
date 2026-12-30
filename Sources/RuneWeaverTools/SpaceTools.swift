// Rune Weaver Tools — Agent-facing project Space tools (`space.*`).

import Foundation
import RuneWeaverCore

/// Suite constructor for `space.list`, `space.read`, `space.create`, `space.update`, `space.item`, and `space.link`.
public enum SpaceTools {
    public static let toolNames: [String] = [
        "space.list",
        "space.read",
        "space.create",
        "space.update",
        "space.item",
        "space.link"
    ]

    public static func makeTools(
        store: SpaceStore,
        conversations: ConversationManager? = nil,
        onMutated: (@Sendable () async -> Void)? = nil
    ) -> [any Tool] {
        [
            SpaceListTool(store: store),
            SpaceReadTool(store: store, conversations: conversations),
            SpaceCreateTool(store: store, conversations: conversations, onMutated: onMutated),
            SpaceUpdateTool(store: store, conversations: conversations, onMutated: onMutated),
            SpaceItemTool(store: store, conversations: conversations, onMutated: onMutated),
            SpaceLinkTool(store: store, conversations: conversations, onMutated: onMutated)
        ]
    }
}

private enum SpaceToolHelper {
    static func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    static func parseUUID(_ raw: String?, field: String) throws -> UUID? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let id = UUID(uuidString: trimmed) else {
            throw SpaceStoreError.invalidField("\(field) must be a valid UUID")
        }
        return id
    }

    static func resolveSpaceID(
        explicit: String?,
        sessionID: UUID,
        conversations: ConversationManager?
    ) async throws -> UUID {
        if let explicitID = try parseUUID(explicit, field: "spaceId") {
            return explicitID
        }
        if let sessionSpace = await conversations?.session(id: sessionID)?.spaceID {
            return sessionSpace
        }
        throw SpaceStoreError.invalidField("No spaceId provided and this chat is not linked to a Space.")
    }

    static func decodeArgs<T: Decodable>(_ raw: String) throws -> T {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = trimmed.isEmpty ? Data("{}".utf8) : Data(trimmed.utf8)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

private struct SpaceListEntry: Encodable {
    let id: UUID
    let name: String
    let summary: String
    let status: SpaceStatus
    let colorToken: String?
    let checklistDone: Int
    let checklistTotal: Int
    let updatedAt: Date
}

private struct SpaceListEnvelope: Encodable {
    let count: Int
    let spaces: [SpaceListEntry]
}

private struct SpaceDetailEnvelope: Encodable {
    let space: Space
    let items: [SpaceItem]
}

/// Lists project Spaces with their summaries and checklist progress.
public struct SpaceListTool: Tool, Sendable {
    public let name = "space.list"
    public let description =
        "Lists project Spaces with their name, summary, status, color token, and checklist counts. "
            + "Use to find an existing Space before creating a duplicate or linking a chat."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""includeArchived":{"type":"boolean","description":"Include archived Spaces (default false)"}},"#
            + #""required":[],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.readOnly
    private let store: SpaceStore

    public init(store: SpaceStore) {
        self.store = store
    }

    private struct Args: Decodable {
        let includeArchived: Bool?
    }

    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.list arguments.", callID: input.callID)
        }
        let spaces = try await store.list(includeArchived: args.includeArchived ?? false)
        var entries: [SpaceListEntry] = []
        for space in spaces {
            let counts = try await store.checklistCounts(spaceID: space.id)
            entries.append(SpaceListEntry(
                id: space.id,
                name: space.name,
                summary: space.summary,
                status: space.status,
                colorToken: space.colorToken,
                checklistDone: counts.done,
                checklistTotal: counts.total,
                updatedAt: space.updatedAt
            ))
        }
        return try .success(SpaceToolHelper.encode(SpaceListEnvelope(count: entries.count, spaces: entries)), callID: input.callID)
    }
}

/// Reads one Space's brief and ordered items.
public struct SpaceReadTool: Tool, Sendable {
    public let name = "space.read"
    public let description =
        "Reads a project Space's full brief, notes, checklists, and links. "
            + "If spaceId is omitted, reads the Space linked to the current chat session."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""spaceId":{"type":"string","description":"Optional Space UUID (defaults to current chat's Space)"}},"#
            + #""required":[],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.readOnly
    private let store: SpaceStore
    private let conversations: ConversationManager?

    public init(store: SpaceStore, conversations: ConversationManager? = nil) {
        self.store = store
        self.conversations = conversations
    }

    private struct Args: Decodable {
        let spaceId: String?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.read arguments.", callID: input.callID)
        }
        let spaceID: UUID
        do {
            spaceID = try await SpaceToolHelper.resolveSpaceID(explicit: args.spaceId, sessionID: context.conversationID, conversations: conversations)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        guard let space = try await store.get(id: spaceID) else {
            return .failure("Space \(spaceID) not found.", callID: input.callID)
        }
        let items = try await store.listItems(spaceID: spaceID)
        return try .success(SpaceToolHelper.encode(SpaceDetailEnvelope(space: space, items: items)), callID: input.callID)
    }
}

/// Creates a project Space and optionally links the current chat session to it.
public struct SpaceCreateTool: Tool, Sendable {
    public let name = "space.create"
    public let description =
        "Creates a new project Space to organize briefs, notes, checklists, chats, goals, and scheduled check-ins. "
            + "Links the current chat session to the new Space by default (pass linkCurrentSession: false to skip)."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""name":{"type":"string","description":"Short project Space name"},"#
            + #""summary":{"type":"string","description":"Optional one-line summary"},"#
            + #""brief":{"type":"string","description":"Optional longer context brief injected into Space chats"},"#
            + #""colorToken":{"type":"string","enum":["purple","teal","sky","amber","green"],"description":"Optional color accent"},"#
            + #""linkCurrentSession":{"type":"boolean","description":"Attach the current chat to the new Space (default true)"}},"#
            + #""required":["name"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval
    private let store: SpaceStore
    private let conversations: ConversationManager?
    private let onMutated: (@Sendable () async -> Void)?

    public init(store: SpaceStore, conversations: ConversationManager? = nil, onMutated: (@Sendable () async -> Void)? = nil) {
        self.store = store
        self.conversations = conversations
        self.onMutated = onMutated
    }

    private struct Args: Decodable {
        let name: String
        let summary: String?
        let brief: String?
        let colorToken: String?
        let linkCurrentSession: Bool?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.create arguments: expected name and optional summary/brief/colorToken.", callID: input.callID)
        }
        let validName: String
        do {
            validName = try SpaceBounds.validateText(args.name, field: "name", maxChars: SpaceBounds.maxNameChars, allowEmpty: false)
            _ = try SpaceBounds.normalizedColorToken(args.colorToken)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        let shouldLink = args.linkCurrentSession ?? true
        if context.dryRun {
            return .success("Dry run: would create Space '\(validName)'\(shouldLink ? " and link this chat" : "").", callID: input.callID)
        }
        do {
            let space = try await store.create(
                name: validName,
                summary: args.summary ?? "",
                brief: args.brief ?? "",
                colorToken: args.colorToken
            )
            if shouldLink, let conversations {
                await conversations.linkSession(context.conversationID, toSpace: space.id)
            }
            await onMutated?()
            return try .success(SpaceToolHelper.encode(space), callID: input.callID)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
    }
}

/// Updates an existing project Space.
public struct SpaceUpdateTool: Tool, Sendable {
    public let name = "space.update"
    public let description =
        "Updates a project Space's name, summary, brief, status (active/archived), or colorToken. "
            + "If spaceId is omitted, updates the Space linked to the current chat session."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""spaceId":{"type":"string","description":"Optional Space UUID (defaults to current chat's Space)"},"#
            + #""name":{"type":"string"},"#
            + #""summary":{"type":"string"},"#
            + #""brief":{"type":"string"},"#
            + #""status":{"type":"string","enum":["active","archived"]},"#
            + #""colorToken":{"type":"string","enum":["purple","teal","sky","amber","green"]}},"#
            + #""required":[],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval
    private let store: SpaceStore
    private let conversations: ConversationManager?
    private let onMutated: (@Sendable () async -> Void)?

    public init(store: SpaceStore, conversations: ConversationManager? = nil, onMutated: (@Sendable () async -> Void)? = nil) {
        self.store = store
        self.conversations = conversations
        self.onMutated = onMutated
    }

    private struct Args: Decodable {
        let spaceId: String?
        let name: String?
        let summary: String?
        let brief: String?
        let status: String?
        let colorToken: String?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.update arguments.", callID: input.callID)
        }
        let spaceID: UUID
        do {
            spaceID = try await SpaceToolHelper.resolveSpaceID(explicit: args.spaceId, sessionID: context.conversationID, conversations: conversations)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        let parsedStatus: SpaceStatus?
        if let rawStatus = args.status?.trimmingCharacters(in: .whitespacesAndNewlines), !rawStatus.isEmpty {
            guard let status = SpaceStatus(rawValue: rawStatus.lowercased()) else {
                return .failure("status must be 'active' or 'archived'.", callID: input.callID)
            }
            parsedStatus = status
        } else {
            parsedStatus = nil
        }
        if context.dryRun {
            return .success("Dry run: would update Space \(spaceID.uuidString.prefix(8)).", callID: input.callID)
        }
        do {
            let updated = try await store.update(
                id: spaceID,
                name: args.name,
                summary: args.summary,
                brief: args.brief,
                status: parsedStatus,
                colorToken: args.colorToken
            )
            await onMutated?()
            return try .success(SpaceToolHelper.encode(updated), callID: input.callID)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
    }
}

/// Adds, updates, or deletes a note, checklist entry, or link inside a Space.
public struct SpaceItemTool: Tool, Sendable {
    public let name = "space.item"
    public let description =
        "Adds, updates, or deletes a note, checklist item, or link inside a project Space. "
            + "If spaceId is omitted, targets the Space linked to the current chat session."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""action":{"type":"string","enum":["add","update","delete"]},"#
            + #""spaceId":{"type":"string","description":"Optional Space UUID (defaults to current chat's Space)"},"#
            + #""itemId":{"type":"string","description":"Item UUID (required for update/delete)"},"#
            + #""kind":{"type":"string","enum":["note","checklist","link"],"description":"Item kind (required for add)"},"#
            + #""title":{"type":"string"},"#
            + #""body":{"type":"string"},"#
            + #""isDone":{"type":"boolean"}},"#
            + #""required":["action"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval
    private let store: SpaceStore
    private let conversations: ConversationManager?
    private let onMutated: (@Sendable () async -> Void)?

    public init(store: SpaceStore, conversations: ConversationManager? = nil, onMutated: (@Sendable () async -> Void)? = nil) {
        self.store = store
        self.conversations = conversations
        self.onMutated = onMutated
    }

    private struct Args: Decodable {
        let action: String
        let spaceId: String?
        let itemId: String?
        let kind: String?
        let title: String?
        let body: String?
        let isDone: Bool?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.item arguments.", callID: input.callID)
        }
        let action = args.action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let spaceID: UUID
        do {
            spaceID = try await SpaceToolHelper.resolveSpaceID(explicit: args.spaceId, sessionID: context.conversationID, conversations: conversations)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            return .success("Dry run: would \(action) Space item '\(args.title ?? args.itemId ?? "")'.", callID: input.callID)
        }
        do {
            switch action {
            case "add":
                guard let kindRaw = args.kind?.lowercased(), let kind = SpaceItemKind(rawValue: kindRaw) else {
                    return .failure("kind must be 'note', 'checklist', or 'link' when adding an item.", callID: input.callID)
                }
                guard let title = args.title else {
                    return .failure("title is required when adding a Space item.", callID: input.callID)
                }
                let item = try await store.addItem(
                    spaceID: spaceID,
                    kind: kind,
                    title: title,
                    body: args.body ?? "",
                    isDone: args.isDone ?? false
                )
                await onMutated?()
                return try .success(SpaceToolHelper.encode(item), callID: input.callID)
            case "update":
                guard let itemID = try SpaceToolHelper.parseUUID(args.itemId, field: "itemId") else {
                    return .failure("itemId is required when updating a Space item.", callID: input.callID)
                }
                let item = try await store.updateItem(spaceID: spaceID, itemID: itemID, title: args.title, body: args.body, isDone: args.isDone)
                await onMutated?()
                return try .success(SpaceToolHelper.encode(item), callID: input.callID)
            case "delete":
                guard let itemID = try SpaceToolHelper.parseUUID(args.itemId, field: "itemId") else {
                    return .failure("itemId is required when deleting a Space item.", callID: input.callID)
                }
                let deleted = try await store.deleteItem(spaceID: spaceID, itemID: itemID)
                guard deleted else { return .failure("Space item \(itemID) not found.", callID: input.callID) }
                await onMutated?()
                return .success("{\"deleted\":true,\"itemId\":\"\(itemID.uuidString)\"}", callID: input.callID)
            default:
                return .failure("action must be 'add', 'update', or 'delete'.", callID: input.callID)
            }
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
    }
}

/// Attaches or detaches the current chat session from a project Space.
public struct SpaceLinkTool: Tool, Sendable {
    public let name = "space.link"
    public let description =
        "Links the current chat session to an existing project Space, or detaches it when clear is true."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""spaceId":{"type":"string","description":"Space UUID to link the current chat to"},"#
            + #""clear":{"type":"boolean","description":"Set true to detach this chat from its current Space"}},"#
            + #""required":[],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval
    private let store: SpaceStore
    private let conversations: ConversationManager?
    private let onMutated: (@Sendable () async -> Void)?

    public init(store: SpaceStore, conversations: ConversationManager? = nil, onMutated: (@Sendable () async -> Void)? = nil) {
        self.store = store
        self.conversations = conversations
        self.onMutated = onMutated
    }

    private struct Args: Decodable {
        let spaceId: String?
        let clear: Bool?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do { args = try SpaceToolHelper.decodeArgs(input.argumentsJSON) } catch {
            return .failure("Invalid space.link arguments.", callID: input.callID)
        }
        guard let conversations else {
            return .failure("Conversation manager unavailable for space.link.", callID: input.callID)
        }
        if args.clear == true {
            if context.dryRun {
                return .success("Dry run: would detach this chat from its Space.", callID: input.callID)
            }
            await conversations.linkSession(context.conversationID, toSpace: nil)
            await onMutated?()
            return .success("{\"linkedSpaceId\":null}", callID: input.callID)
        }
        let targetID: UUID?
        do {
            targetID = try SpaceToolHelper.parseUUID(args.spaceId, field: "spaceId")
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        guard let targetID else {
            return .failure("Provide spaceId to link, or clear: true to detach.", callID: input.callID)
        }
        guard let space = try await store.get(id: targetID) else {
            return .failure("Space \(targetID) not found.", callID: input.callID)
        }
        if context.dryRun {
            return .success("Dry run: would link this chat to Space '\(space.name)'.", callID: input.callID)
        }
        await conversations.linkSession(context.conversationID, toSpace: targetID)
        await onMutated?()
        return .success("{\"linkedSpaceId\":\"\(targetID.uuidString)\",\"spaceName\":\"\(space.name)\"}", callID: input.callID)
    }
}
