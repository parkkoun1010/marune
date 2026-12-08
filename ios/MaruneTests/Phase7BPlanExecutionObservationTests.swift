import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 7B plan-execution observation")
struct Phase7BPlanExecutionObservationTests {
    private let observer = PlanExecutionObserver()
    private let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000007B01")!
    private let recordID = UUID(uuidString: "00000000-0000-0000-0000-000000007B02")!
    private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000007B03")!
    private let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000007B04")!
    private let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000007B05")!

    @Test("B7-B10 no evidence remains unknown even after the planned end")
    func noEvidenceIsOnlyNone() throws {
        let value = try observation(
            block: block(),
            executions: [],
            asOf: time(hour: 20)
        )

        #expect(value.executionEvidence == .none)
        #expect(value.completion == .unknown)
        #expect(value.timing == nil)
        #expect(value.duration == nil)
    }

    @Test("B11 B16-B19 one manual record preserves signed timing, duration, and span")
    func manualRecordFacts() throws {
        let execution = record(
            source: .manualDuration,
            state: .completed,
            actualStart: time(hour: 14, minute: 10),
            actualEnd: time(hour: 16),
            actualDurationSeconds: 80 * 60,
            isFinalized: true
        )
        let value = try observation(block: projectBlock(), executions: [execution])

        #expect(value.source == .project(projectID: projectID, projectStepID: stepID))
        #expect(value.timing?.startDeviation == TimeSlack(minutes: 10))
        #expect(value.timing?.endDeviation == TimeSlack(minutes: 0))
        #expect(value.timing?.observedSpan == (try PlanningDuration(minutes: 110)))
        #expect(value.duration?.observed == (try PlanningDuration(minutes: 80)))
        #expect(value.duration?.deviation == TimeSlack(minutes: -40))
        #expect(value.completion == .explicitlyCompleted(recordID: recordID))
    }

    @Test("B12 B19 multiple timer sessions use active intervals, not their span")
    func multipleSessions() throws {
        let execution = timerRecord(sessions: [
            session(1, startHour: 14, startMinute: 10, endHour: 14, endMinute: 50),
            session(2, startHour: 15, startMinute: 20, endHour: 16, endMinute: 0),
        ])
        let value = try observation(block: block(), executions: [execution])

        #expect(value.timing?.earliestObservedStart == time(hour: 14, minute: 10))
        #expect(value.timing?.latestObservedEnd == time(hour: 16))
        #expect(value.timing?.observedSpan == (try PlanningDuration(minutes: 110)))
        #expect(value.duration?.observed == (try PlanningDuration(minutes: 80)))
        #expect(value.timing?.startDeviation == TimeSlack(minutes: 10))
        #expect(value.duration?.deviation == TimeSlack(minutes: -40))
        #expect(value.completion == .unknown)
    }

    @Test("B3 B13 overlapping timer intervals are unioned and Record duration is not added")
    func overlappingSessionsAreUnioned() throws {
        let execution = timerRecord(
            actualDurationSeconds: 120 * 60,
            sessions: [
                session(1, startHour: 14, startMinute: 0, endHour: 15, endMinute: 0),
                session(2, startHour: 14, startMinute: 30, endHour: 15, endMinute: 30),
            ]
        )
        let set = try observer.observe(
            snapshot: snapshot(blocks: [block()], executions: [execution]),
            asOf: time(hour: 18)
        )

        #expect(set.observations[0].duration?.observed == (try PlanningDuration(minutes: 90)))
        #expect(set.observations[0].duration?.deviation == TimeSlack(minutes: -30))
        #expect(set.diagnostics == [.overlappingIntervalsNormalized(
            recordID: recordID,
            sessionIDs: execution.sessions.map(\.id).sorted { $0.uuidString < $1.uuidString }
        )])
    }

    @Test("Adjacent and zero-length timer intervals have deterministic union semantics")
    func adjacentAndZeroIntervals() throws {
        let execution = timerRecord(sessions: [
            session(1, startHour: 14, startMinute: 0, endHour: 14, endMinute: 30),
            session(2, startHour: 14, startMinute: 30, endHour: 15, endMinute: 0),
            session(3, startHour: 15, startMinute: 0, endHour: 15, endMinute: 0),
        ])
        let set = try observer.observe(
            snapshot: snapshot(blocks: [block()], executions: [execution]),
            asOf: time(hour: 18)
        )

        guard case .observed(let evidence) = set.observations[0].executionEvidence else {
            Issue.record("expected observed timer evidence")
            return
        }
        #expect(evidence.normalizedIntervals == [DateInterval(
            start: time(hour: 14),
            end: time(hour: 15)
        )])
        #expect(set.observations[0].duration?.observed == (try PlanningDuration(minutes: 60)))
        #expect(set.diagnostics.isEmpty)
    }

    @Test("B14 linked execution outside the plan remains linked with signed deviation")
    func outsidePlanEvidence() throws {
        let execution = record(
            source: .manualDuration,
            state: .completed,
            actualStart: time(hour: 18),
            actualEnd: time(hour: 20),
            actualDurationSeconds: 120 * 60,
            isFinalized: true
        )
        let value = try observation(block: block(), executions: [execution])

        #expect(value.timing?.startDeviation == TimeSlack(minutes: 240))
        #expect(value.timing?.endDeviation == TimeSlack(minutes: 240))
        #expect(value.duration?.deviation == TimeSlack(minutes: 0))
    }

    @Test("B15 same-source execution without a block link remains unlinked")
    func noFuzzyAttribution() throws {
        let unlinked = record(
            linkedToBlock: false,
            source: .manualDuration,
            state: .completed,
            actualStart: time(hour: 14, minute: 5),
            actualEnd: time(hour: 15, minute: 50),
            actualDurationSeconds: 105 * 60,
            isFinalized: true,
            projectStepID: stepID
        )
        let set = try observer.observe(
            snapshot: snapshot(blocks: [projectBlock()], executions: [unlinked]),
            asOf: time(hour: 18)
        )

        #expect(set.observations[0].executionEvidence == .none)
        #expect(set.unlinkedEvidence.map(\.recordID) == [recordID])
        #expect(set.unlinkedEvidence[0].projectStepID == stepID)
    }

    @Test("B20-B21 open timer is observed exactly asOf and never completed")
    func ongoingAsOf() throws {
        let open = PlanningSnapshotExecutionSession(
            id: sessionID(1),
            startedAt: time(hour: 14),
            endedAt: nil,
            durationSeconds: 0,
            source: .exactTimer
        )
        let execution = timerRecord(hasActiveSession: true, sessions: [open])
        let value = try observation(
            block: block(),
            executions: [execution],
            asOf: time(hour: 14, minute: 45)
        )

        guard case .observed(let evidence) = value.executionEvidence else {
            Issue.record("expected observed ongoing evidence")
            return
        }
        #expect(evidence.isOngoing)
        #expect(evidence.normalizedIntervals == [DateInterval(
            start: time(hour: 14),
            end: time(hour: 14, minute: 45)
        )])
        #expect(value.duration?.observed == (try PlanningDuration(minutes: 45)))
        #expect(value.completion == .unknown)
        #expect(value.observedAsOf == time(hour: 14, minute: 45))
    }

    @Test("B9 B22-B24 completion and non-execution come only from explicit states")
    func explicitOutcomeOnly() throws {
        let pausedLongerThanPlan = timerRecord(sessions: [
            session(1, startHour: 14, startMinute: 0, endHour: 16, endMinute: 10),
        ])
        let unknown = try observation(block: block(), executions: [pausedLongerThanPlan])
        #expect(unknown.duration?.deviation == TimeSlack(minutes: 10))
        #expect(unknown.completion == .unknown)

        let partial = record(
            source: .manualDuration,
            state: .partial,
            actualDurationSeconds: 30 * 60,
            isFinalized: true
        )
        #expect(try observation(block: block(), executions: [partial]).completion
            == .explicitlyPartial(recordID: recordID))

        let notDone = record(
            source: .manualDuration,
            state: .notDone,
            actualDurationSeconds: 0,
            isFinalized: true
        )
        let explicit = try observation(block: block(), executions: [notDone])
        #expect(explicit.executionEvidence == .explicitlyNotExecuted(
            ExplicitNonExecutionEvidence(recordID: recordID, source: .manualDuration)
        ))
        #expect(explicit.completion == .explicitlyNotExecuted(recordID: recordID))
    }

    @Test("B25-B27 Project and Routine provenance use stable value IDs only")
    func provenance() throws {
        let project = projectBlock(start: time(hour: 16))
        let routine = block(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000007B10")!,
            kind: .routineOccurrence,
            start: time(hour: 14),
            projectID: nil,
            stepID: nil,
            routineID: routineID
        )
        let set = try observer.observe(
            snapshot: snapshot(blocks: [project, routine], executions: []),
            asOf: time(hour: 20)
        )

        #expect(set.observations.map(\.scheduledBlockID) == [routine.id, project.id])
        #expect(set.observations[0].source == .routine(routineID: routineID))
        #expect(set.observations[1].source
            == .project(projectID: projectID, projectStepID: stepID))
    }

    @Test("B28-B29 duplicate authoritative records remain a typed data conflict")
    func conflictingRecords() throws {
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000007B20")!
        let first = record(
            source: .manualDuration,
            state: .completed,
            actualDurationSeconds: 60 * 60,
            isFinalized: true
        )
        let second = record(
            id: secondID,
            source: .manualDuration,
            state: .partial,
            actualDurationSeconds: 30 * 60,
            isFinalized: true
        )
        let set = try observer.observe(
            snapshot: snapshot(blocks: [block()], executions: [second, first]),
            asOf: time(hour: 18)
        )

        guard case .conflicting(let conflict) = set.observations[0].executionEvidence else {
            Issue.record("expected conflict")
            return
        }
        #expect(conflict.recordIDs == [recordID, secondID].sorted { $0.uuidString < $1.uuidString })
        #expect(set.observations[0].completion == .unknown)
        #expect(set.observations[0].timing == nil)
        #expect(set.observations[0].duration == nil)
        #expect(set.diagnostics == [.duplicateLinkedRecords(
            scheduledBlockID: blockID,
            recordIDs: conflict.recordIDs
        )])
    }

    @Test("Invalid raw session interval remains a diagnostic conflict")
    func invalidInterval() throws {
        let invalid = PlanningSnapshotExecutionSession(
            id: sessionID(1),
            startedAt: time(hour: 15),
            endedAt: time(hour: 14),
            durationSeconds: 0,
            source: .exactTimer
        )
        let set = try observer.observe(
            snapshot: snapshot(
                blocks: [block()],
                executions: [timerRecord(sessions: [invalid])]
            ),
            asOf: time(hour: 18)
        )

        #expect(set.observations[0].completion == .unknown)
        #expect(set.observations[0].duration == nil)
        #expect(set.diagnostics == [.invalidExecutionInterval(
            recordID: recordID,
            evidenceID: invalid.id
        )])
    }

    @Test("Broken explicit block linkage is preserved as unlinked diagnostic evidence")
    func missingLinkedBlock() throws {
        let missing = UUID(uuidString: "00000000-0000-0000-0000-000000007B99")!
        let execution = record(
            scheduledBlockID: missing,
            source: .manualDuration,
            state: .completed,
            actualDurationSeconds: 60 * 60,
            isFinalized: true
        )
        let set = try observer.observe(
            snapshot: snapshot(blocks: [block()], executions: [execution]),
            asOf: time(hour: 18)
        )

        #expect(set.observations[0].executionEvidence == .none)
        #expect(set.unlinkedEvidence[0].declaredScheduledBlockID == missing)
        #expect(set.diagnostics == [.missingReferencedScheduledBlock(
            recordID: recordID,
            scheduledBlockID: missing
        )])
    }

    @Test("B30-B31 same snapshot and asOf are deterministic under source permutations")
    func deterministicPermutation() throws {
        let secondBlock = block(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000007B30")!,
            start: time(hour: 17)
        )
        let firstExecution = timerRecord(sessions: [
            session(2, startHour: 15, startMinute: 0, endHour: 15, endMinute: 30),
            session(1, startHour: 14, startMinute: 0, endHour: 14, endMinute: 30),
        ])
        let unlinked = record(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000007B31")!,
            linkedToBlock: false,
            source: .manualDuration,
            state: .completed,
            actualDurationSeconds: 60 * 60,
            isFinalized: true
        )
        let first = try observer.observe(
            snapshot: snapshot(
                blocks: [secondBlock, block()],
                executions: [unlinked, firstExecution]
            ),
            asOf: time(hour: 20)
        )
        let permuted = firstExecutionWithReversedSessions(firstExecution)
        let second = try observer.observe(
            snapshot: snapshot(
                blocks: [block(), secondBlock],
                executions: [permuted, unlinked]
            ),
            asOf: time(hour: 20)
        )

        #expect(first == second)
        #expect(first.revision == PlanningRevision(fingerprint: "phase7b-fixture"))
    }

    @Test("A moved stable-ID block remains the same observation identity")
    func stableBlockIdentity() throws {
        let original = try observer.observe(
            snapshot: snapshot(blocks: [block(start: time(hour: 14))], executions: []),
            asOf: time(hour: 20)
        )
        let moved = try observer.observe(
            snapshot: snapshot(blocks: [block(start: time(hour: 16))], executions: []),
            asOf: time(hour: 20)
        )

        #expect(original.observations[0].scheduledBlockID == moved.observations[0].scheduledBlockID)
        #expect(original.observations[0].plannedInterval != moved.observations[0].plannedInterval)
    }

    private func observation(
        block: PlanningSnapshotScheduledBlock,
        executions: [PlanningSnapshotExecution],
        asOf: Date = Phase6BTestSupport.date(year: 2026, month: 8, day: 12, hour: 18)
    ) throws -> PlanExecutionObservation {
        let set = try observer.observe(
            snapshot: snapshot(blocks: [block], executions: executions),
            asOf: asOf
        )
        return set.observations[0]
    }

    private func snapshot(
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution]
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: time(hour: 9),
            horizon: DateInterval(start: time(hour: 0), end: time(hour: 23, minute: 59)),
            revision: PlanningRevision(fingerprint: "phase7b-fixture"),
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: [],
            intentInputs: []
        )
    }

    private func block(
        id: UUID? = nil,
        kind: ScheduledBlockKind = .flexibleWork,
        start: Date? = nil,
        projectID: UUID? = nil,
        stepID: UUID? = nil,
        routineID: UUID? = nil
    ) -> PlanningSnapshotScheduledBlock {
        let start = start ?? time(hour: 14)
        return PlanningSnapshotScheduledBlock(
            id: id ?? blockID,
            kind: kind,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(120 * 60),
            estimatedMinutes: 120,
            timeZoneIdentifier: nil,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: false,
            blocksPlanning: true,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: projectID,
            projectStepID: stepID,
            routineID: routineID
        )
    }

    private func projectBlock(start: Date? = nil) -> PlanningSnapshotScheduledBlock {
        block(
            kind: .projectStepWork,
            start: start,
            projectID: projectID,
            stepID: stepID
        )
    }

    private func record(
        id: UUID? = nil,
        scheduledBlockID: UUID? = nil,
        linkedToBlock: Bool = true,
        source: ExecutionSource,
        state: ExecutionState,
        actualStart: Date? = nil,
        actualEnd: Date? = nil,
        actualDurationSeconds: Int?,
        isFinalized: Bool,
        hasActiveSession: Bool = false,
        routineID: UUID? = nil,
        projectStepID: UUID? = nil,
        sessions: [PlanningSnapshotExecutionSession] = []
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: id ?? recordID,
            scheduledBlockID: linkedToBlock ? (scheduledBlockID ?? blockID) : nil,
            state: state,
            source: source,
            routineID: routineID,
            projectStepID: projectStepID,
            plannedStart: time(hour: 14),
            actualStart: actualStart,
            actualEnd: actualEnd,
            actualDurationSeconds: actualDurationSeconds,
            isFinalized: isFinalized,
            hasActiveSession: hasActiveSession,
            sessions: sessions
        )
    }

    private func timerRecord(
        actualDurationSeconds: Int = 0,
        hasActiveSession: Bool = false,
        sessions: [PlanningSnapshotExecutionSession]
    ) -> PlanningSnapshotExecution {
        record(
            source: .exactTimer,
            state: .inProgress,
            actualDurationSeconds: actualDurationSeconds,
            isFinalized: false,
            hasActiveSession: hasActiveSession,
            sessions: sessions
        )
    }

    private func session(
        _ ordinal: Int,
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int
    ) -> PlanningSnapshotExecutionSession {
        let start = time(hour: startHour, minute: startMinute)
        let end = time(hour: endHour, minute: endMinute)
        return PlanningSnapshotExecutionSession(
            id: sessionID(ordinal),
            startedAt: start,
            endedAt: end,
            durationSeconds: Int(end.timeIntervalSince(start)),
            source: .exactTimer
        )
    }

    private func sessionID(_ ordinal: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", 7_100 + ordinal))!
    }

    private func firstExecutionWithReversedSessions(
        _ value: PlanningSnapshotExecution
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: value.id,
            scheduledBlockID: value.scheduledBlockID,
            state: value.state,
            source: value.source,
            routineID: value.routineID,
            projectStepID: value.projectStepID,
            plannedStart: value.plannedStart,
            actualStart: value.actualStart,
            actualEnd: value.actualEnd,
            actualDurationSeconds: value.actualDurationSeconds,
            isFinalized: value.isFinalized,
            hasActiveSession: value.hasActiveSession,
            sessions: Array(value.sessions.reversed())
        )
    }

    private func time(hour: Int, minute: Int = 0) -> Date {
        Phase6BTestSupport.calendar().date(from: DateComponents(
            timeZone: Phase6BTestSupport.calendar().timeZone,
            year: 2026,
            month: 8,
            day: 12,
            hour: hour,
            minute: minute
        ))!
    }
}

@MainActor
@Suite("Phase 7B execution snapshot integration")
struct Phase7BExecutionSnapshotIntegrationTests {
    @Test("B1-B6 production snapshot exposes exact timer sessions and observation writes zero")
    func actorProjectionAndReadOnlyObservation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let calendar = Phase6BTestSupport.calendar()
        let start = Phase6BTestSupport.date(year: 2026, month: 8, day: 12, hour: 14)
        let block = ScheduledBlock(
            title: "PRIVATE TIMER BLOCK",
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(2 * 3_600),
            createdAt: start.addingTimeInterval(-3_600)
        )
        context.insert(block)
        try context.save()
        let expectedBlockUpdatedAt = block.updatedAt
        let actor = ScheduleTestSupport.makeActor(persistence)
        let service = ExecutionLoggingService(store: actor)
        let started = try await service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: expectedBlockUpdatedAt,
            deviceID: "phase7b-device",
            at: start.addingTimeInterval(10 * 60)
        )
        let paused = try await service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: start.addingTimeInterval(50 * 60)
        )
        _ = try await service.resumeTimer(
            recordID: paused.id,
            expectedRecordUpdatedAt: paused.updatedAt,
            deviceID: "phase7b-device",
            at: start.addingTimeInterval(80 * 60)
        )
        let snapshotService = PlanningSnapshotService(
            sourceReader: actor,
            calendar: calendar
        )
        let snapshot = try await snapshotService.makeSnapshot(
            now: start,
            horizon: DateInterval(
                start: calendar.startOfDay(for: start),
                end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start))!
            )
        )
        let before = try counts(context)
        let observed = try PlanExecutionObserver().observe(
            snapshot: snapshot,
            asOf: start.addingTimeInterval(2 * 3_600)
        )

        #expect(snapshot.executions.count == 1)
        #expect(snapshot.executions[0].sessions.count == 2)
        #expect(observed.observations[0].duration?.observed
            == (try PlanningDuration(minutes: 80)))
        #expect(observed.observations[0].completion == .unknown)
        #expect(try counts(context) == before)
        #expect(context.hasChanges == false)
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }

    private func counts(_ context: ModelContext) throws -> [Int] {
        [
            try context.fetchCount(FetchDescriptor<ScheduledBlock>()),
            try context.fetchCount(FetchDescriptor<ExecutionRecord>()),
            try context.fetchCount(FetchDescriptor<ExecutionSession>()),
            try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()),
        ]
    }
}
