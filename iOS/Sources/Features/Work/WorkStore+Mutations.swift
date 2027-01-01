// Rune Weaver iOS — WorkStore mutations (Spaces, Goals, Schedules, Waits, Playbooks).

import Foundation

extension WorkStore {
    // MARK: - Spaces

    func createSpace(name: String, summary: String, brief: String, colorToken: String) async -> SpaceDetailDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let created = try await apiClient.createSpace(CreateSpaceRequestDTO(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
                brief: brief,
                colorToken: colorToken
            ))
            selectedSpaceDetail = created
            workError = nil
            await refreshArchivedSpacesIfNeeded()
            return created
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func updateSpace(id: UUID, _ request: UpdateSpaceRequestDTO) async -> SpaceDetailDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try await apiClient.patchSpace(id: id, request)
            if selectedSpaceDetail?.space.id == id {
                selectedSpaceDetail = updated
            }
            workError = nil
            await refreshArchivedSpacesIfNeeded()
            return updated
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func deleteSpace(id: UUID) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await apiClient.deleteSpace(id: id)
            if selectedSpaceDetail?.space.id == id {
                selectedSpaceDetail = nil
            }
            allSpacesIncludingArchived.removeAll(where: { $0.id == id })
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func addSpaceItem(spaceID: UUID, kind: String, title: String, body: String) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await apiClient.addSpaceItem(
                spaceID: spaceID,
                CreateSpaceItemRequestDTO(
                    kind: kind,
                    title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                    body: body.trimmingCharacters(in: .whitespacesAndNewlines),
                    isDone: false
                )
            )
            await loadSpaceDetail(id: spaceID)
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func deleteSpaceItem(spaceID: UUID, itemID: UUID) async -> Bool {
        do {
            try await apiClient.deleteSpaceItem(spaceID: spaceID, itemID: itemID)
            await loadSpaceDetail(id: spaceID)
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    // MARK: - Goals

    func createGoal(title: String, statement: String, stepIntervalMinutes: Int, spaceId: UUID?) async -> GoalDetailDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let detail = try await apiClient.createGoal(GoalCreateRequestDTO(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                statement: statement.trimmingCharacters(in: .whitespacesAndNewlines),
                stepIntervalMinutes: stepIntervalMinutes,
                spaceId: spaceId
            ))
            selectedGoalDetail = detail
            upsertGoal(detail.goal)
            workError = nil
            return detail
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func patchGoal(id: UUID, _ request: GoalPatchRequestDTO) async -> GoalDetailDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let detail = try await apiClient.patchGoal(id: id, request)
            if selectedGoalDetail?.goal.id == id {
                selectedGoalDetail = detail
            }
            upsertGoal(detail.goal)
            workError = nil
            return detail
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func deleteGoal(id: UUID, purge: Bool = false) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await apiClient.deleteGoal(id: id, purge: purge)
            if purge {
                goals.removeAll(where: { $0.id == id })
            } else {
                await loadWorkLists(silent: true)
            }
            if selectedGoalDetail?.goal.id == id {
                selectedGoalDetail = nil
            }
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func advanceGoal(id: UUID) async -> Bool {
        advancingGoalID = id
        defer { advancingGoalID = nil }
        do {
            _ = try await apiClient.advanceGoal(id: id)
            await loadGoalDetail(id: id)
            await loadWorkLists(silent: true)
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func updateGoalStep(goalID: UUID, stepID: UUID, status: String, note: String? = nil) async -> Bool {
        do {
            _ = try await apiClient.patchGoalStep(goalID: goalID, stepID: stepID, status: status, note: note)
            await loadGoalDetail(id: goalID)
            if let updatedGoal = selectedGoalDetail?.goal {
                upsertGoal(updatedGoal)
            }
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    // MARK: - Schedules & Waits

    func createJob(_ request: NewSchedulerJobDTO) async -> SchedulerJobDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let job = try await apiClient.createJob(request)
            workError = nil
            return job
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func updateJob(id: UUID, _ request: UpdateSchedulerJobDTO) async -> SchedulerJobDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try await apiClient.updateJob(id: id, request)
            workError = nil
            return updated
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func deleteJob(id: UUID) async -> Bool {
        do {
            try await apiClient.deleteJob(id: id)
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func runJobNow(id: UUID) async -> Bool {
        runningJobID = id
        defer { runningJobID = nil }
        do {
            try await apiClient.runJobNow(id: id)
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    func deleteWait(id: String) async -> Bool {
        do {
            try await apiClient.deleteWait(id: id)
            allWaitsIncludingResolved.removeAll(where: { $0.id == id })
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    // MARK: - Playbooks (SKILL.md)

    func createSkill(name: String, description: String, body: String, enabled: Bool) async -> SkillDocumentDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let doc = try await apiClient.createSkill(CreateSkillRequestDTO(
                slug: nil,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                body: body,
                enabled: enabled
            ))
            selectedSkillDocument = doc
            await loadWorkLists(silent: true)
            workError = nil
            return doc
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func updateSkill(slug: String, _ request: UpdateSkillRequestDTO) async -> SkillDocumentDTO? {
        isSaving = true
        defer { isSaving = false }
        do {
            let doc = try await apiClient.updateSkill(slug: slug, request)
            if selectedSkillDocument?.slug == slug {
                selectedSkillDocument = doc
            }
            upsertSkillSummary(from: doc)
            workError = nil
            return doc
        } catch {
            workError = error.localizedDescription
            return nil
        }
    }

    func toggleSkillEnabled(slug: String) async {
        guard let idx = skills.firstIndex(where: { $0.slug == slug }) else { return }
        let original = skills[idx]
        let nextEnabled = !original.enabled
        skills[idx] = SkillSummaryDTO(
            slug: original.slug,
            name: original.name,
            description: original.description,
            enabled: nextEnabled,
            source: original.source,
            updatedAt: original.updatedAt
        )
        do {
            let updated = try await apiClient.updateSkill(slug: slug, UpdateSkillRequestDTO(enabled: nextEnabled))
            if selectedSkillDocument?.slug == slug {
                selectedSkillDocument = updated
            }
            upsertSkillSummary(from: updated)
            workError = nil
        } catch {
            if let rollbackIdx = skills.firstIndex(where: { $0.slug == slug }) {
                skills[rollbackIdx] = original
            }
            workError = error.localizedDescription
        }
    }

    func deleteSkill(slug: String) async -> Bool {
        do {
            try await apiClient.deleteSkill(slug: slug)
            skills.removeAll(where: { $0.slug == slug })
            if selectedSkillDocument?.slug == slug {
                selectedSkillDocument = nil
            }
            workError = nil
            return true
        } catch {
            workError = error.localizedDescription
            return false
        }
    }

    // MARK: - Helpers

    private func upsertGoal(_ goal: GoalDTO) {
        if let idx = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[idx] = goal
        } else {
            goals.insert(goal, at: 0)
        }
    }

    private func upsertSkillSummary(from doc: SkillDocumentDTO) {
        let summary = SkillSummaryDTO(
            slug: doc.slug,
            name: doc.name,
            description: doc.description,
            enabled: doc.enabled,
            source: doc.source,
            updatedAt: doc.updatedAt
        )
        if let idx = skills.firstIndex(where: { $0.slug == doc.slug }) {
            skills[idx] = summary
        } else {
            skills.insert(summary, at: 0)
        }
    }
}
