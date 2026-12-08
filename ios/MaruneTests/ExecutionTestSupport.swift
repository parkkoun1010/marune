import Foundation
import SwiftData
import Testing
@testable import Marune

struct InjectedExecutionSaveFailure: Error, Sendable {}

@MainActor
enum ExecutionTestSupport {
    static func makeService(
        _ persistence: PersistenceController,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) -> (actor: ScheduleStoreActor, service: ExecutionLoggingService) {
        let actor = ScheduleTestSupport.makeActor(persistence, beforeSave: beforeSave)
        return (actor, ExecutionLoggingService(store: actor))
    }

    static func insertAppleBlock(
        in persistence: PersistenceController,
        allDay: Bool = false,
        start: Date = ScheduleTestSupport.baseDate
    ) throws -> UUID {
        let context = persistence.container.mainContext
        let block = ScheduledBlock(
            title: allDay ? "Apple 종일" : "Apple 일정",
            kind: .appleFixed,
            constraint: .hard,
            timeSemantics: allDay ? .allDay : .absolute,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(allDay ? 86_400 : 3_600),
            isAllDay: allDay,
            allDayStartDateKey: allDay ? "2028-02-29" : nil,
            allDayEndDateKey: allDay ? "2028-03-01" : nil,
            approvedAt: start,
            createdAt: start,
            updatedAt: start
        )
        let link = ExternalEventLink(
            externalIdentifier: UUID().uuidString,
            acceptedContentHash: "hash",
            scheduledBlock: block,
            createdAt: start,
            updatedAt: start
        )
        context.insert(block)
        context.insert(link)
        try context.save()
        return block.id
    }

    static func fetchBlock(
        id: UUID,
        in context: ModelContext
    ) throws -> ScheduledBlock {
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try #require(try context.fetch(descriptor).first)
    }
}

@MainActor
func expectExecutionError(
    _ expected: ExecutionServiceError,
    _ operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("Expected ExecutionServiceError: \(expected)")
    } catch let error as ExecutionServiceError {
        #expect(error == expected)
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}
