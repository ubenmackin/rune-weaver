// Rune Weaver iOS — SwiftData offline cache sync and hydration for Work Hub entities.

import Foundation
import SwiftData

extension WorkStore {
    func hydrateFromCache() {
        guard let modelContext else { return }
        if let cachedGoals = try? modelContext.fetch(FetchDescriptor<CachedGoal>()) {
            goals = cachedGoals.map {
                GoalDTO(
                    id: $0.id,
                    title: $0.title,
                    statement: $0.statement,
                    status: $0.status,
                    progress: GoalProgressDTO(done: $0.doneSteps, total: $0.totalSteps),
                    stepIntervalMinutes: $0.stepIntervalMinutes,
                    spaceId: $0.spaceID,
                    updatedAt: $0.updatedAt
                )
            }
        }
        if let cachedSkills = try? modelContext.fetch(FetchDescriptor<CachedSkill>()) {
            skills = cachedSkills.map {
                SkillSummaryDTO(
                    slug: $0.slug,
                    name: $0.name,
                    description: $0.skillDescription,
                    enabled: $0.enabled,
                    source: $0.source,
                    updatedAt: $0.updatedAtText
                )
            }
        }
    }

    func cachedJobs() -> [SchedulerJobDTO] {
        guard let modelContext,
              let rows = try? modelContext.fetch(FetchDescriptor<CachedSchedulerJob>())
        else { return [] }
        return rows.map {
            SchedulerJobDTO(
                id: $0.id,
                name: $0.name,
                schedule: $0.schedule,
                prompt: $0.prompt,
                enabled: $0.enabled,
                runAt: $0.runAt,
                firedAt: $0.firedAt,
                isMonitor: $0.isMonitor,
                createdBy: $0.createdBy,
                spaceID: $0.spaceID,
                monitorState: $0.monitorSummary.map { MonitorStateSummaryDTO(lastSummary: $0) },
                updatedAt: $0.updatedAt
            )
        }
    }

    func cachedWaits() -> [WaitConditionDTO] {
        guard let modelContext,
              let rows = try? modelContext.fetch(FetchDescriptor<CachedWaitCondition>())
        else { return [] }
        return rows.map {
            WaitConditionDTO(
                id: $0.id,
                title: $0.title,
                channel: $0.channel,
                expectedSender: $0.expectedSender,
                subjectOrKeyword: $0.subjectOrKeyword,
                resumePrompt: $0.resumePrompt,
                status: $0.status,
                expiresAt: $0.expiresAt,
                matchedSummary: $0.matchedSummary
            )
        }
    }

    func syncCache(jobs: [SchedulerJobDTO], waits: [WaitConditionDTO]) {
        guard let modelContext else { return }
        try? modelContext.delete(model: CachedGoal.self)
        for goal in goals {
            modelContext.insert(CachedGoal(
                id: goal.id,
                title: goal.title,
                statement: goal.statement,
                status: goal.status,
                doneSteps: goal.progress.done,
                totalSteps: goal.progress.total,
                stepIntervalMinutes: goal.stepIntervalMinutes,
                spaceID: goal.spaceId,
                updatedAt: goal.updatedAt ?? Date()
            ))
        }
        try? modelContext.delete(model: CachedSchedulerJob.self)
        for job in jobs {
            modelContext.insert(CachedSchedulerJob(
                id: job.id,
                name: job.name,
                schedule: job.schedule,
                prompt: job.prompt,
                enabled: job.enabled,
                runAt: job.runAt,
                firedAt: job.firedAt,
                isMonitor: job.isMonitor,
                createdBy: job.createdBy,
                spaceID: job.spaceID,
                monitorSummary: job.monitorState?.lastSummary,
                updatedAt: job.updatedAt ?? Date()
            ))
        }
        try? modelContext.delete(model: CachedWaitCondition.self)
        for wait in waits {
            modelContext.insert(CachedWaitCondition(
                id: wait.id,
                title: wait.title,
                channel: wait.channel,
                expectedSender: wait.expectedSender,
                subjectOrKeyword: wait.subjectOrKeyword,
                resumePrompt: wait.resumePrompt,
                status: wait.status,
                expiresAt: wait.expiresAt,
                matchedSummary: wait.matchedSummary
            ))
        }
        try? modelContext.delete(model: CachedSkill.self)
        for skill in skills {
            modelContext.insert(CachedSkill(
                slug: skill.slug,
                name: skill.name,
                skillDescription: skill.description,
                enabled: skill.enabled,
                source: skill.source,
                updatedAtText: skill.updatedAt
            ))
        }
        try? modelContext.save()
    }
}
