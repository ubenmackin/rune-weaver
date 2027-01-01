// Rune Weaver iOS — Work Hub REST extensions (Spaces, Goals, Schedules, Waits, Playbooks).

import Foundation

extension RuneWeaverAPIClient {
    // MARK: - Spaces

    func fetchSpace(id: UUID) async throws -> SpaceDetailDTO {
        try await get("spaces/\(id.uuidString)")
    }

    func createSpace(_ request: CreateSpaceRequestDTO) async throws -> SpaceDetailDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "POST", path: "spaces", body: encoded)
        return try decode(SpaceDetailDTO.self, from: data)
    }

    func patchSpace(id: UUID, _ request: UpdateSpaceRequestDTO) async throws -> SpaceDetailDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "PATCH", path: "spaces/\(id.uuidString)", body: encoded)
        return try decode(SpaceDetailDTO.self, from: data)
    }

    func deleteSpace(id: UUID) async throws {
        _ = try await send(method: "DELETE", path: "spaces/\(id.uuidString)", body: nil)
    }

    func addSpaceItem(spaceID: UUID, _ request: CreateSpaceItemRequestDTO) async throws -> SpaceItemDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "POST", path: "spaces/\(spaceID.uuidString)/items", body: encoded)
        return try decode(SpaceItemDTO.self, from: data)
    }

    func deleteSpaceItem(spaceID: UUID, itemID: UUID) async throws {
        _ = try await send(method: "DELETE", path: "spaces/\(spaceID.uuidString)/items/\(itemID.uuidString)", body: nil)
    }

    // MARK: - Goals

    func fetchGoals(status: String? = nil, spaceID: UUID? = nil) async throws -> [GoalDTO] {
        var items: [URLQueryItem] = []
        if let status, !status.isEmpty {
            items.append(URLQueryItem(name: "status", value: status))
        }
        if let spaceID {
            items.append(URLQueryItem(name: "spaceId", value: spaceID.uuidString))
        }
        let response: GoalsListResponseDTO = try await get("goals", queryItems: items)
        return response.goals
    }

    func fetchGoal(id: UUID) async throws -> GoalDetailDTO {
        try await get("goals/\(id.uuidString)")
    }

    func createGoal(_ request: GoalCreateRequestDTO) async throws -> GoalDetailDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "POST", path: "goals", body: encoded)
        return try decode(GoalDetailDTO.self, from: data)
    }

    func patchGoal(id: UUID, _ request: GoalPatchRequestDTO) async throws -> GoalDetailDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "PATCH", path: "goals/\(id.uuidString)", body: encoded)
        return try decode(GoalDetailDTO.self, from: data)
    }

    func deleteGoal(id: UUID, purge: Bool = false) async throws {
        let query = purge ? [URLQueryItem(name: "purge", value: "true")] : []
        _ = try await send(method: "DELETE", path: "goals/\(id.uuidString)", queryItems: query, body: nil)
    }

    func advanceGoal(id: UUID) async throws -> GoalAdvanceResponseDTO {
        let data = try await send(method: "POST", path: "goals/\(id.uuidString)/advance", body: Data("{}".utf8), timeoutInterval: 60)
        return try decode(GoalAdvanceResponseDTO.self, from: data)
    }

    func patchGoalStep(goalID: UUID, stepID: UUID, status: String, note: String? = nil) async throws -> GoalStepDTO {
        let encoded = try encoder.encode(GoalStepPatchRequestDTO(status: status, note: note))
        let data = try await send(
            method: "PATCH",
            path: "goals/\(goalID.uuidString)/steps/\(stepID.uuidString)",
            body: encoded
        )
        return try decode(GoalStepDTO.self, from: data)
    }

    // MARK: - Schedules & Monitors

    func createJob(_ request: NewSchedulerJobDTO) async throws -> SchedulerJobDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "POST", path: "scheduler/jobs", body: encoded)
        return try decode(SchedulerJobDTO.self, from: data)
    }

    func updateJob(id: UUID, _ request: UpdateSchedulerJobDTO) async throws -> SchedulerJobDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "PUT", path: "scheduler/jobs/\(id.uuidString)", body: encoded)
        return try decode(SchedulerJobDTO.self, from: data)
    }

    func deleteJob(id: UUID) async throws {
        _ = try await send(method: "DELETE", path: "scheduler/jobs/\(id.uuidString)", body: nil)
    }

    func runJobNow(id: UUID) async throws {
        _ = try await send(method: "POST", path: "scheduler/jobs/\(id.uuidString)/run", body: Data("{}".utf8), timeoutInterval: 60)
    }

    // MARK: - Waits

    func deleteWait(id: String) async throws {
        _ = try await send(method: "DELETE", path: "waits/\(id)", body: nil)
    }

    // MARK: - Playbooks (SKILL.md)

    func fetchSkills(includeDisabled: Bool = true) async throws -> [SkillSummaryDTO] {
        let response: SkillListResponseDTO = try await get("skills", queryItems: [
            URLQueryItem(name: "includeDisabled", value: includeDisabled ? "true" : "false")
        ])
        return response.skills
    }

    func fetchSkill(slug: String) async throws -> SkillDocumentDTO {
        try await get("skills/\(slug)")
    }

    func createSkill(_ request: CreateSkillRequestDTO) async throws -> SkillDocumentDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "POST", path: "skills", body: encoded)
        return try decode(SkillDocumentDTO.self, from: data)
    }

    func updateSkill(slug: String, _ request: UpdateSkillRequestDTO) async throws -> SkillDocumentDTO {
        let encoded = try encoder.encode(request)
        let data = try await send(method: "PUT", path: "skills/\(slug)", body: encoded)
        return try decode(SkillDocumentDTO.self, from: data)
    }

    func deleteSkill(slug: String) async throws {
        _ = try await send(method: "DELETE", path: "skills/\(slug)", body: nil)
    }

    // MARK: - Shared Decoder

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw RWAPIError.decoding(error.localizedDescription)
        }
    }
}
