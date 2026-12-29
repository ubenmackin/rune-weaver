// Rune Weaver Server — Scheduler store lifecycle: run recording, loading, and bootstrap hydration.

import Foundation
import RuneWeaverCore

extension SchedulerStore {
    /// Records the end of a successful run, advancing the framework-owned cursor.
    public func recordSuccessfulRun(id: UUID, endedAt: Date = Date()) async {
        guard var existing = jobs[id] else { return }
        existing.lastSuccessfulRunEndedAt = endedAt
        existing.updatedAt = endedAt
        jobs[id] = existing
        if let dbPath {
            #if canImport(SQLite3)
                let jobToWrite = existing
                await SQLiteSerialIO.runUncancellable {
                    SQLiteSchedulerJobStore.write(job: jobToWrite, dbPath: dbPath)
                }
            #endif
        }
    }

    /// Loads a store hydrated from durable SQLite state.
    public static func load(from config: SchedulerConfig = .empty, dbPath: String? = nil) async -> SchedulerStore {
        let store = SchedulerStore(dbPath: dbPath)
        await store.bootstrap(from: config)
        return store
    }

    /// Hydrates runtime state from durable SQLite state.
    public func bootstrap(from config: SchedulerConfig) async {
        guard let dbPath else {
            jobs = Self.seedInMemory(from: config)
            return
        }
        #if canImport(SQLite3)
            // Sends reload first so a boot that fails reading jobs still
            // reports the whole persisted picture.
            await bootstrapScheduledSends()
            let existing: [SchedulerJob]
            do {
                existing = try await SQLiteSerialIO.run {
                    SQLiteSchedulerJobStore.read(dbPath: dbPath)
                }
            } catch {
                RuneWeaverLog.stores.error("SchedulerStore: failed reading jobs from SQLite: \(error.localizedDescription)")
                existing = []
            }
            if !existing.isEmpty {
                // Durable state wins over the config seed: replace the registry
                // so a store seeded in memory plus a later bootstrap never
                // reports a seed-plus-database union.
                jobs = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                return
            }
            let seeded = Self.seedInMemory(from: config)
            jobs = seeded
            for job in seeded.values {
                await SQLiteSerialIO.runUncancellable {
                    SQLiteSchedulerJobStore.write(job: job, dbPath: dbPath)
                }
            }
        #else
            jobs = Self.seedInMemory(from: config)
        #endif
    }
}
