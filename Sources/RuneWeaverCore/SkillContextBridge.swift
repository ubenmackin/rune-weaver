// Rune Weaver Core — Bridge providing prefix-cache-safe playbook catalog to Orchestrator.

import Foundation

/// Connects ``SkillStore`` through the narrow ``SkillContextProviding`` seam so the lead system
/// prompt remains byte-for-byte stable across playbook changes.
public struct SkillContextBridge: SkillContextProviding, Sendable {
    public let skills: SkillStore

    public init(skills: SkillStore) {
        self.skills = skills
    }

    public func skillCatalogMessage() async -> Message? {
        guard let catalog = await skills.promptCatalog() else {
            return nil
        }
        return Message(role: .system, content: catalog)
    }
}
