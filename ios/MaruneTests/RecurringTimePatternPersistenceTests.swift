import Foundation
import SwiftData
import Testing
@testable import Marune

private struct RecurringPatternInjectedFailure: Error, Sendable {}

@MainActor
@Suite("Phase 8C-A.2D persistence, revision, and routine duration")
struct RecurringTimePatternPersistenceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("V4 to V5 preserves positive Routine and schedule without synthetic patterns or Trust")
    func v4Migration() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MaruneA2D-Migration-\(UUID())", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Marune.store")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let schema = Schema(versionedSchema: MaruneSchemaV4.self)
        let configuration = ModelConfiguration(
            "Marune", schema: schema, url: storeURL, allowsSave: true,
            cloudKitDatabase: .none
        )
        let old = try ModelContainer(for: schema, configurations: [configuration])
        let routine = MaruneSchemaV4.Routine(
            title: "Synthetic Routine",
            normalMinutes: 45,
            reducedMinutes: 30,
            minimumMinutes: 15,
            targetOccurrencesPerWeek: 4,
            createdAt: now
        )
        let block = MaruneSchemaV4.ScheduledBlock(
            title: "Synthetic fixed block",
            kind: .maruneFixed,
            plannedStart: now,
            plannedEnd: now.addingTimeInterval(3_600),
            createdAt: now
        )
        old.mainContext.insert(routine)
        old.mainContext.insert(block)
        try old.mainContext.save()

        let current = try PersistenceController.temporaryDisk(at: storeURL)
        let context = ModelContext(current.container)
        let migrated = try #require(try context.fetch(FetchDescriptor<Routine>()).first)
        #expect(migrated.normalMinutes == 45)
        #expect(migrated.reducedMinutes == 30)
        #expect(migrated.minimumMinutes == 15)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<RecurringTimePattern>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
        #expect(MaruneSchemaV5.models.count == 14)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }

    @Test("pattern mutations drive revision and PII-minimized Trust while no-op is silent")
    func mutationRevisionAndTrust() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let service = PlanningSnapshotService(
            sourceReader: owner,
            calendar: Phase6BTestSupport.calendar()
        )
        let horizon = DateInterval(start: now, end: now.addingTimeInterval(7 * 86_400))
        let before = try await service.makeSnapshot(now: now, horizon: horizon)
        let initial = try values(label: "Private recurring label", startMinute: 840)
        let created = try await owner.createRecurringTimePattern(values: initial, at: now)
        let afterCreate = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(before.revision != afterCreate.revision)
        #expect(afterCreate.recurringTimePatterns.map(\.id) == [created.id])

        let pageAfterCreate = try await owner.fetchPlanningTrustEvents(limit: 10)
        #expect(pageAfterCreate.events.count == 1)
        guard case .valid(.planningSource(let createPayload))
            = pageAfterCreate.events.first?.decoded else {
            Issue.record("Expected planning-source Trust payload")
            return
        }
        #expect(createPayload.mutations.first?.operation == .create)
        #expect(createPayload.mutations.first?.source.kind == .recurringTimePattern)
        let encoded = try PlanningTrustCodec.encode(.planningSource(createPayload))
        let repeatedEncoding = try PlanningTrustCodec.encode(.planningSource(createPayload))
        #expect(encoded == repeatedEncoding)
        #expect(!String(decoding: encoded.data, as: UTF8.self).contains("Private"))

        _ = try await owner.updateRecurringTimePattern(
            id: created.id, values: initial, at: now.addingTimeInterval(1)
        )
        #expect(try await owner.fetchPlanningTrustEvents(limit: 10).events.count == 1)
        let afterNoOp = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(afterNoOp.revision == afterCreate.revision)

        let changed = try values(label: "Renamed private label", startMinute: 900)
        _ = try await owner.updateRecurringTimePattern(
            id: created.id, values: changed, at: now.addingTimeInterval(2)
        )
        let afterUpdate = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(afterUpdate.revision != afterCreate.revision)
        #expect(try await owner.fetchPlanningTrustEvents(limit: 10).events.count == 2)

        try await owner.deleteRecurringTimePattern(
            id: created.id, at: now.addingTimeInterval(3)
        )
        let afterDelete = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(afterDelete.revision != afterUpdate.revision)
        #expect(afterDelete.recurringTimePatterns.isEmpty)
        let finalEvents = try await owner.fetchPlanningTrustEvents(limit: 10)
        #expect(finalEvents.events.count == 3)
        guard case .valid(.planningSource(let deletePayload))
            = finalEvents.events.first?.decoded else {
            Issue.record("Expected delete planning-source payload")
            return
        }
        #expect(deletePayload.mutations.first?.operation == .delete)
    }

    @Test("pattern and Trust rollback atomically when persistence fails")
    func atomicRollback() async throws {
        let persistence = try PersistenceController.preview()
        let failing = ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: { throw RecurringPatternInjectedFailure() }
        )
        await #expect(throws: RecurringPatternInjectedFailure.self) {
            _ = try await failing.createRecurringTimePattern(
                values: try values(), at: now
            )
        }
        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<RecurringTimePattern>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    @Test("a pattern mutation makes an old proposal stale with zero schedule writes")
    func patternMutationStalesProposal() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        _ = try await fixture.owner.createRecurringTimePattern(
            values: try values(),
            at: fixture.now.addingTimeInterval(30)
        )
        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(),
                writer: fixture.owner
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
        }
        let context = fixture.freshContext()
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("Routine duration may be unknown but active planning returns typed needs-input")
    func optionalRoutineDuration() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let area = try await owner.createLifeAreaForAssignment(
            name: "건강",
            symbolName: nil,
            at: now.addingTimeInterval(-1)
        )
        let created = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "Unknown duration routine",
                notes: nil,
                paceState: .maintenance,
                normalMinutes: nil,
                reducedMinutes: nil,
                minimumMinutes: nil,
                targetOccurrencesPerWeek: 4,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now
        )
        let readContext = ModelContext(persistence.container)
        let stored = try #require(try readContext
            .fetch(FetchDescriptor<Routine>()).first { $0.id == created.id })
        #expect(stored.normalMinutes == nil)
        #expect(stored.reducedMinutes == nil)
        #expect(stored.minimumMinutes == nil)

        let bandIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .routine(routineID: created.id),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(3)),
                    desired: .occurrences(try PlanningOccurrenceCount(4))
                ))
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        _ = try await owner.apply(
            batch: ConfirmedIntentMutationBatch(mutations: [
                .upsert(try ValidatedConfirmedIntent(
                    intent: bandIntent,
                    confirmationOrigin: .structuredUI,
                    confirmedAt: now
                )),
            ]),
            at: now
        )

        let calendar = Phase6BTestSupport.calendar()
        let horizon = DateInterval(start: now, end: now.addingTimeInterval(7 * 86_400))
        let snapshot = try await PlanningSnapshotService(
            sourceReader: owner, calendar: calendar
        ).makeSnapshot(now: now, horizon: horizon)
        let commitments = try CommitmentResolver(calendar: calendar).resolve(snapshot: snapshot)
        let routineCommitment = try #require(commitments.first {
            $0.source == .routine(routineID: created.id)
        })
        #expect(routineCommitment.policy.allocationTarget.minimum == .occurrences(
            try PlanningOccurrenceCount(3)
        ))
        #expect(routineCommitment.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot, commitments: commitments
        )
        let estimates = try DemandEstimator().estimate(
            workGraph: graph, snapshot: snapshot, commitments: commitments
        )
        #expect(estimates.isEmpty)
        let resources = ResourceModel(
            horizon: try PlanningTimeInterval(start: horizon.start, end: horizon.end),
            windows: [ResourceWindow(
                interval: try PlanningTimeInterval(start: horizon.start, end: horizon.end),
                kind: .allocatable
            )],
            existingBlocks: []
        )
        let context = try TimeStateEvaluator().makeContext(TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: commitments,
            workGraph: graph,
            resources: resources,
            demandEstimates: estimates
        ))
        let outcome = try AllocationPolicyEngine().allocate(context: context)
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Expected typed missing Routine duration resolution")
            return
        }
        #expect(options.map(\.kind).contains(.provideRoutineDuration))
        #expect(options.flatMap(\.routineIDs) == [created.id])
        #expect(try readContext.fetchCount(
            FetchDescriptor<ScheduledBlock>()
        ) == 0)

        await #expect(throws: DomainValidationError.self) {
            _ = try await owner.createRoutine(
                values: RoutineWriteValues(
                    title: "Invalid",
                    notes: nil,
                    paceState: .maintenance,
                    normalMinutes: 0,
                    reducedMinutes: 0,
                    minimumMinutes: 0,
                    targetOccurrencesPerWeek: 1,
                    lifeAreaID: area.id,
                    activityCategoryID: nil
                ),
                at: now
            )
        }
        await #expect(throws: DomainValidationError.self) {
            _ = try await owner.createRoutine(
                values: RoutineWriteValues(
                    title: "Invalid negative",
                    notes: nil,
                    paceState: .maintenance,
                    normalMinutes: -1,
                    reducedMinutes: -1,
                    minimumMinutes: -1,
                    targetOccurrencesPerWeek: 1,
                    lifeAreaID: area.id,
                    activityCategoryID: nil
                ),
                at: now
            )
        }

        _ = try await owner.updateRoutine(
            id: created.id,
            values: RoutineWriteValues(
                title: "Unknown duration routine",
                notes: nil,
                paceState: .maintenance,
                normalMinutes: 60,
                reducedMinutes: 40,
                minimumMinutes: 20,
                targetOccurrencesPerWeek: 4,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now.addingTimeInterval(10)
        )
        let updatedContext = ModelContext(persistence.container)
        let updated = try #require(try updatedContext
            .fetch(FetchDescriptor<Routine>()).first { $0.id == created.id })
        #expect(updated.normalMinutes == 60)

        let updatedSnapshot = try await PlanningSnapshotService(
            sourceReader: owner, calendar: calendar
        ).makeSnapshot(now: now, horizon: horizon)
        let updatedCommitments = try CommitmentResolver(calendar: calendar)
            .resolve(snapshot: updatedSnapshot)
        let updatedGraph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: updatedSnapshot,
            commitments: updatedCommitments
        )
        let updatedEstimates = try DemandEstimator().estimate(
            workGraph: updatedGraph,
            snapshot: updatedSnapshot,
            commitments: updatedCommitments
        )
        #expect(!updatedEstimates.isEmpty)
        #expect(updatedEstimates.allSatisfy { $0.planningDuration.minutes > 0 })
        let updatedPlanningContext = try TimeStateEvaluator().makeContext(
            TimeStateEvaluationInput(
                snapshot: updatedSnapshot,
                commitments: updatedCommitments,
                workGraph: updatedGraph,
                resources: resources,
                demandEstimates: updatedEstimates
            )
        )
        let updatedOutcome = try AllocationPolicyEngine().allocate(
            context: updatedPlanningContext
        )
        if case .resolutionRequired(let updatedOptions) = updatedOutcome {
            #expect(!updatedOptions.map(\.kind).contains(.provideRoutineDuration))
        }
        #expect(try updatedContext.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    private func values(
        label: String = "Private calendar class",
        startMinute: Int = 14 * 60
    ) throws -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: label,
            kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3)),
            timeShape: .fixed(startMinute: startMinute, durationMinutes: 180),
            treatment: .unavailable,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 40,
            travelAfterMinutes: 40,
            origin: .calendarConfirmed,
            provenance: RecurringTimePatternProvenance(
                providerRaw: "synthetic-provider",
                calendarIdentifier: "private-calendar-id",
                eventIdentifier: "private-event-id"
            )
        )
    }
}
