import Foundation
import Testing
@testable import Marune

@Suite("Routine period override replan evidence")
struct RoutinePeriodOverrideGateReplanNeedTests {
    private let routineID = Phase6BTestSupport.routineID
    private let evaluator = ReplanNeedEvaluator()
    private let healthEvaluator = CurrentPlanHealthEvaluator()

    @Test("Future approved surplus emits exact suggested bounded-period evidence")
    func futureSurplusIsSuggestedWithExactEvidence() async throws {
        let period = currentPeriod
        let intent = try boundedIntent(desired: 1, period: period)
        let source = source(
            blocks: [futureBlock(1, hoursFromNow: 2), futureBlock(2, hoursFromNow: 26)],
            persistedIntents: [intent]
        )

        let result = try await assess(source)
        let expected = RoutinePeriodTargetEvidence(
            routineID: routineID,
            period: period,
            desired: try PlanningOccurrenceCount(1),
            realized: .zero,
            futureScheduled: try PlanningOccurrenceCount(2)
        )

        #expect(result.build.context.routinePeriodTargetEvidence == [expected])
        #expect(result.assessment.level == .suggested)
        #expect(result.assessment.reasons == [
            .routinePeriodTargetExceeded(evidence: expected),
        ])
        #expect(result.assessment.affectedCommitments == [
            CommitmentResolver.commitmentID(for: .routine(routineID: routineID)),
        ])
        #expect(result.assessment.affectedScheduledBlocks.isEmpty)
    }

    @Test("Completed-only surplus is factual coverage and not cancellation need")
    func completedOnlySurplusIsNeutral() async throws {
        let period = currentPeriod
        let source = source(
            executions: [completedExecution(1), completedExecution(2)],
            persistedIntents: [try boundedIntent(desired: 1, period: period)]
        )

        let result = try await assess(source)

        #expect(result.build.context.routinePeriodTargetEvidence == [
            RoutinePeriodTargetEvidence(
                routineID: routineID,
                period: period,
                desired: try PlanningOccurrenceCount(1),
                realized: try PlanningOccurrenceCount(2),
                futureScheduled: .zero
            ),
        ])
        #expect(result.assessment.level == .none)
        #expect(result.assessment.reasons.isEmpty)
    }

    @Test("Expired bounded scope is inert and does not borrow the fallback target")
    func expiredScopeIsInert() async throws {
        let expired = DateInterval(
            start: now.addingTimeInterval(-7_200),
            end: now
        )
        let source = source(
            blocks: [futureBlock(1, hoursFromNow: 2), futureBlock(2, hoursFromNow: 26)],
            persistedIntents: [try boundedIntent(desired: 1, period: expired)]
        )

        let result = try await assess(source)

        #expect(result.build.context.routinePeriodTargetEvidence.isEmpty)
        #expect(result.assessment.level == .none)
        #expect(result.assessment.reasons.isEmpty)
    }

    @Test("WorkGraph omission cannot hide canonical approved surplus")
    func workGraphOmissionDoesNotSuppressSurplus() async throws {
        let period = currentPeriod
        let source = source(
            blocks: [futureBlock(1, hoursFromNow: 2), futureBlock(2, hoursFromNow: 26)],
            persistedIntents: [try boundedIntent(desired: 1, period: period)]
        )

        let result = try await assess(source)

        #expect(result.build.context.workGraph.items.isEmpty)
        #expect(result.assessment.level == .suggested)
        #expect(result.assessment.reasons == [
            .routinePeriodTargetExceeded(evidence: RoutinePeriodTargetEvidence(
                routineID: routineID,
                period: period,
                desired: try PlanningOccurrenceCount(1),
                realized: .zero,
                futureScheduled: try PlanningOccurrenceCount(2)
            )),
        ])
    }

    @Test("Bounded surplus does not weaken conflicting execution protection")
    func conflictingExecutionProtectionRemainsRequired() async throws {
        let period = currentPeriod
        let past = routineBlock(
            10,
            start: now.addingTimeInterval(-7_200),
            end: now.addingTimeInterval(-3_600)
        )
        let source = source(
            blocks: [past, futureBlock(1, hoursFromNow: 2)],
            executions: [
                partialExecution(11, blockID: past.id),
                partialExecution(12, blockID: past.id),
            ],
            persistedIntents: [
                try persistentDirection(strength: .required),
                try boundedIntent(desired: 0, period: period),
            ]
        )

        let result = try await assess(source)
        let commitmentID = CommitmentResolver.commitmentID(
            for: .routine(routineID: routineID)
        )

        #expect(result.assessment.level == .replanRequired)
        #expect(result.assessment.reasons.contains(.conflictingExecutionEvidence(
            blockID: past.id,
            commitmentID: commitmentID
        )))
        #expect(result.assessment.reasons.contains(.routinePeriodTargetExceeded(
            evidence: RoutinePeriodTargetEvidence(
                routineID: routineID,
                period: period,
                desired: .zero,
                realized: .zero,
                futureScheduled: try PlanningOccurrenceCount(1)
            )
        )))
    }

    @Test("Bounded surplus does not weaken ongoing overlap protection")
    func ongoingExecutionProtectionRemainsRequired() async throws {
        let period = currentPeriod
        let ongoingBlock = routineBlock(
            20,
            start: now.addingTimeInterval(-1_800),
            end: now.addingTimeInterval(1_800),
            blocksPlanning: false
        )
        let currentPlan = routineBlock(
            21,
            start: now.addingTimeInterval(-600),
            end: now.addingTimeInterval(3_600)
        )
        let source = source(
            blocks: [ongoingBlock, currentPlan],
            executions: [ongoingExecution(blockID: ongoingBlock.id)],
            persistedIntents: [try boundedIntent(desired: 0, period: period)]
        )

        let result = try await assess(source)

        #expect(result.assessment.level == .replanRequired)
        #expect(result.assessment.reasons.contains(.ongoingExecutionConflict(
            ongoingBlockID: ongoingBlock.id,
            futureBlockID: currentPlan.id,
            commitmentID: nil
        )))
        #expect(result.assessment.reasons.contains(.routinePeriodTargetExceeded(
            evidence: RoutinePeriodTargetEvidence(
                routineID: routineID,
                period: period,
                desired: .zero,
                realized: .zero,
                futureScheduled: try PlanningOccurrenceCount(2)
            )
        )))
    }

    @Test("Context build and assessment are single-read immutable evidence only")
    func evidencePathConstructsNoAutomaticCancellation() async throws {
        let period = currentPeriod
        let original = source(
            blocks: [futureBlock(1, hoursFromNow: 2), futureBlock(2, hoursFromNow: 26)],
            persistedIntents: [try boundedIntent(desired: 1, period: period)]
        )
        let reader = Phase6BSnapshotReader(source: original)

        let result = try await assess(reader: reader)

        #expect(await reader.readCount == 1)
        #expect(result.build.snapshot.scheduledBlocks == original.scheduledBlocks)
        #expect(result.build.snapshot.executions == original.executions)
        #expect(result.assessment.level == .suggested)
        #expect(result.assessment.affectedScheduledBlocks.isEmpty)
    }

    @Test("A Direct Add two-day planning load omits under-observed weekly evidence")
    func directAddTwoDayLoadRemainsAvailable() async throws {
        let intent = try boundedIntent(desired: 1, period: currentPeriod)
        let start = Phase6BTestSupport.calendar().startOfDay(for: now)
        let twoDayHorizon = DateInterval(
            start: start,
            end: Phase6BTestSupport.calendar().date(
                byAdding: .day,
                value: 2,
                to: start
            )!
        )
        let build = try await PlanningContextBuilder(
            sourceReader: Phase6BSnapshotReader(source: source(
                blocks: [futureBlock(1, hoursFromNow: 2)],
                persistedIntents: [intent]
            )),
            calendar: Phase6BTestSupport.calendar()
        ).build(request: PlanningRequest(
            now: now,
            horizon: twoDayHorizon
        ))

        #expect(build.snapshot.intentInputs == [intent])
        #expect(build.context.routinePeriodTargetEvidence.isEmpty)
        #expect(build.context.proposalCancellationReadModel.overrides.isEmpty)
    }

    @Test("An identical persisted and transient override has one exact evidence row")
    func identicalPersistedAndTransientOverrideIsDeduplicated() async throws {
        let intent = try boundedIntent(desired: 1, period: currentPeriod)
        let build = try await PlanningContextBuilder(
            sourceReader: Phase6BSnapshotReader(source: source(
                blocks: [futureBlock(1, hoursFromNow: 2)],
                persistedIntents: [intent]
            )),
            calendar: Phase6BTestSupport.calendar()
        ).build(request: PlanningRequest(
            now: now,
            horizon: horizon,
            intentEvidence: [.confirmed(intent)]
        ))

        #expect(build.snapshot.intentInputs == [intent])
        #expect(build.context.routinePeriodTargetEvidence.count == 1)
        #expect(build.context.proposalCancellationReadModel.overrides.count == 1)
    }

    @Test("Distinct current bounded overrides for one Routine remain ambiguous")
    func distinctCurrentOverridesRemainAmbiguous() async throws {
        let persisted = try boundedIntent(desired: 1, period: currentPeriod)
        let transient = try boundedIntent(desired: 2, period: currentPeriod)
        let reader = Phase6BSnapshotReader(source: source(
            persistedIntents: [persisted]
        ))

        await #expect(throws: PlanningError.ambiguousCommitmentIntent(
            .routine(routineID: routineID)
        )) {
            try await PlanningContextBuilder(
                sourceReader: reader,
                calendar: Phase6BTestSupport.calendar()
            ).build(request: PlanningRequest(
                now: now,
                horizon: horizon,
                intentEvidence: [.confirmed(transient)]
            ))
        }
    }

    private var now: Date { Phase6BTestSupport.now }

    private var horizon: DateInterval { Phase6BTestSupport.horizon }

    private var currentPeriod: DateInterval {
        MaruneWeekSemantics.interval(
            containing: now,
            calendar: Phase6BTestSupport.calendar()
        )
    }

    private func boundedIntent(
        desired: Int,
        period: DateInterval
    ) throws -> ConfirmedCommitmentIntent {
        try Phase6BTestSupport.intent(
            source: .routine(routineID: routineID),
            strength: .intended,
            role: .unspecified,
            target: .desired(try .occurrences(desired)),
            provenance: .horizonOverride,
            scope: .horizonOverride(period)
        )
    }

    private func persistentDirection(
        strength: CommitmentStrength
    ) throws -> ConfirmedCommitmentIntent {
        try Phase6BTestSupport.intent(
            source: .routine(routineID: routineID),
            strength: strength,
            role: .focus,
            target: .desired(try .occurrences(3))
        )
    }

    private func source(
        blocks: [PlanningSnapshotScheduledBlock] = [],
        executions: [PlanningSnapshotExecution] = [],
        persistedIntents: [ConfirmedCommitmentIntent]
    ) -> PlanningSnapshotSource {
        PlanningSnapshotSource(
            projects: [],
            projectSteps: [],
            routines: [Phase6BTestSupport.routine()],
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: [],
            persistedIntents: persistedIntents
        )
    }

    private func futureBlock(
        _ seed: Int,
        hoursFromNow: Int
    ) -> PlanningSnapshotScheduledBlock {
        let start = now.addingTimeInterval(Double(hoursFromNow) * 3_600)
        return routineBlock(seed, start: start, end: start.addingTimeInterval(1_800))
    }

    private func routineBlock(
        _ seed: Int,
        start: Date,
        end: Date,
        blocksPlanning: Bool = true
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: id(seed),
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: 30,
            timeZoneIdentifier: nil,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: false,
            blocksPlanning: blocksPlanning,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: nil,
            projectStepID: nil,
            routineID: routineID
        )
    }

    private func completedExecution(_ seed: Int) -> PlanningSnapshotExecution {
        let start = now.addingTimeInterval(Double(-seed) * 3_600)
        return PlanningSnapshotExecution(
            id: id(100 + seed),
            scheduledBlockID: nil,
            state: .completed,
            source: .manualDuration,
            routineID: routineID,
            projectStepID: nil,
            plannedStart: start,
            actualStart: start,
            actualEnd: start.addingTimeInterval(1_800),
            actualDurationSeconds: 1_800,
            isFinalized: true,
            hasActiveSession: false
        )
    }

    private func partialExecution(
        _ seed: Int,
        blockID: UUID
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: id(100 + seed),
            scheduledBlockID: blockID,
            state: .partial,
            source: .manualDuration,
            routineID: routineID,
            projectStepID: nil,
            plannedStart: now.addingTimeInterval(-7_200),
            actualStart: now.addingTimeInterval(-7_200),
            actualEnd: now.addingTimeInterval(-6_300),
            actualDurationSeconds: 900,
            isFinalized: true,
            hasActiveSession: false
        )
    }

    private func ongoingExecution(blockID: UUID) -> PlanningSnapshotExecution {
        let startedAt = now.addingTimeInterval(-1_800)
        return PlanningSnapshotExecution(
            id: id(130),
            scheduledBlockID: blockID,
            state: .inProgress,
            source: .exactTimer,
            routineID: routineID,
            projectStepID: nil,
            plannedStart: startedAt,
            actualStart: startedAt,
            actualEnd: nil,
            actualDurationSeconds: nil,
            isFinalized: false,
            hasActiveSession: true,
            sessions: [PlanningSnapshotExecutionSession(
                id: id(131),
                startedAt: startedAt,
                endedAt: nil,
                durationSeconds: 0,
                source: .exactTimer
            )]
        )
    }

    private func assess(
        _ source: PlanningSnapshotSource
    ) async throws -> EvaluationResult {
        try await assess(reader: Phase6BSnapshotReader(source: source))
    }

    private func assess(
        reader: Phase6BSnapshotReader
    ) async throws -> EvaluationResult {
        let build = try await PlanningContextBuilder(
            sourceReader: reader,
            calendar: Phase6BTestSupport.calendar()
        ).build(request: PlanningRequest(now: now, horizon: horizon))
        let observations = try PlanExecutionObserver().observe(
            snapshot: build.snapshot,
            asOf: now
        )
        let health = try healthEvaluator.evaluate(
            snapshot: build.snapshot,
            context: build.context,
            observations: observations,
            asOf: now
        )
        let assessment = try evaluator.evaluate(
            context: build.context,
            observations: observations,
            planHealth: health,
            scope: build.scope,
            asOf: now
        )
        return EvaluationResult(build: build, assessment: assessment)
    }

    private func id(_ seed: Int) -> UUID {
        UUID(uuidString: String(
            format: "00000000-0000-0000-0000-%012x",
            seed
        ))!
    }
}

private struct EvaluationResult {
    let build: PlanningContextBuildResult
    let assessment: ReplanNeedAssessment
}
