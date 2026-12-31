// Rune Weaver Server — Adapter bridging SchedulerStore and WSHub to SchedulerJobManaging.

import Foundation
import RuneWeaverCore

/// Adapts ``SchedulerStore`` mutations to ``SchedulerJobManaging`` with live dashboard broadcasts.
public struct SchedulerStoreJobAdapter: SchedulerJobManaging, Sendable {
    private let store: SchedulerStore
    private let hub: WSHub
    private let monitorStates: MonitorStateStore?

    public init(store: SchedulerStore, hub: WSHub, monitorStates: MonitorStateStore? = nil) {
        self.store = store
        self.hub = hub
        self.monitorStates = monitorStates
    }

    public func listJobs(includeDisabled: Bool, spaceID: UUID?) async -> [SchedulerJobSummary] {
        let now = Date()
        let jobs = await store.list()
        return jobs.compactMap { job in
            if !includeDisabled, !job.enabled { return nil }
            if let spaceID, job.spaceID != spaceID { return nil }
            return Self.makeSummary(from: job, now: now)
        }
    }

    public func createJob(_ draft: SchedulerJobCreateDraft) async throws -> SchedulerJobSummary {
        let payload = NewSchedulerJob(
            name: draft.name,
            schedule: draft.schedule ?? "",
            prompt: draft.prompt,
            enabled: true,
            misfirePolicy: draft.misfirePolicy?.rawValue,
            runAt: draft.runAt,
            expiresAt: draft.expiresAt,
            createdBy: draft.createdBy,
            originSessionID: draft.originSessionID,
            spaceID: draft.spaceID,
            isMonitor: draft.isMonitor
        )
        do {
            let created = try await store.create(payload)
            await hub.broadcastSchedulerJobsChanged()
            return Self.makeSummary(from: created, now: Date())
        } catch let error as SchedulerStoreError {
            throw Self.mapStoreError(error)
        }
    }

    public func updateJob(id: UUID, _ draft: SchedulerJobUpdateDraft) async throws -> SchedulerJobSummary {
        let payload = UpdateSchedulerJob(
            name: draft.name,
            schedule: draft.schedule,
            prompt: draft.prompt,
            enabled: draft.enabled,
            misfirePolicy: draft.misfirePolicy?.rawValue,
            runAt: draft.runAt,
            clearRunAt: draft.clearRunAt ? true : nil,
            expiresAt: draft.expiresAt,
            clearExpiresAt: draft.clearExpiresAt ? true : nil,
            spaceID: draft.spaceID,
            isMonitor: draft.isMonitor
        )
        do {
            let updated = try await store.update(id: id, payload)
            await hub.broadcastSchedulerJobsChanged()
            return Self.makeSummary(from: updated, now: Date())
        } catch let error as SchedulerStoreError {
            throw Self.mapStoreError(error)
        }
    }

    public func deleteJob(id: UUID) async throws -> Bool {
        let removed = await store.delete(id: id)
        if removed {
            await monitorStates?.deleteState(for: id)
            await hub.broadcastSchedulerJobsChanged()
        }
        return removed
    }

    private static func makeSummary(from job: SchedulerJob, now: Date) -> SchedulerJobSummary {
        let nextFire: Date? = if !job.enabled {
            nil
        } else if job.isOneOff {
            job.firedAt == nil ? job.runAt : nil
        } else if job.hasCronTrigger {
            (try? CronSchedule.parse(job.schedule))?.nextFire(after: now)
        } else {
            nil
        }
        return SchedulerJobSummary(
            id: job.id,
            name: job.name,
            schedule: job.schedule,
            runAt: job.runAt,
            expiresAt: job.expiresAt,
            firedAt: job.firedAt,
            prompt: job.prompt,
            enabled: job.enabled,
            misfirePolicy: job.misfirePolicy,
            createdBy: job.createdBy,
            originSessionID: job.originSessionID,
            spaceID: job.spaceID,
            isMonitor: job.isMonitor,
            nextFireAt: nextFire,
            lastSuccessfulRunEndedAt: job.lastSuccessfulRunEndedAt,
            createdAt: job.createdAt,
            updatedAt: job.updatedAt
        )
    }

    private static func mapStoreError(_ error: SchedulerStoreError) -> SchedulerJobManagementError {
        switch error {
        case let .invalidField(detail):
            .invalidField(detail)
        case let .unknownJob(detail):
            .notFound(detail)
        }
    }
}
