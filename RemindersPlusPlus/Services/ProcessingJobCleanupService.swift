import Foundation
import SwiftData
import RemindersPlusPlusCore

enum ProcessingJobCleanupService {
    @MainActor
    static func cleanup(modelContext: ModelContext) {
        let retentionDays = AppConfiguration.ProcessingJobs.retentionDays
        let maxRetainedJobs = AppConfiguration.ProcessingJobs.maxJobs
        let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date()) ?? Date()

        guard let allJobs = try? modelContext.fetch(
            FetchDescriptor<ProcessingJob>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        ) else { return }

        let afterAgeFilter = allJobs.filter {
            !($0.createdAt < cutoff && ($0.status == .done || $0.status == .failed))
        }
        let jobsToKeep = Set(afterAgeFilter.prefix(maxRetainedJobs).map(\.persistentModelID))

        for job in allJobs {
            let isStale = job.createdAt < cutoff && (job.status == .done || job.status == .failed)
            if isStale || !jobsToKeep.contains(job.persistentModelID) {
                modelContext.delete(job)
            }
        }

        try? modelContext.save()
    }
}
