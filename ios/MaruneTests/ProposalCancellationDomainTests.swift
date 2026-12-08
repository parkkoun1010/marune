import Foundation
import Testing
@testable import Marune

@Suite("Proposal cancellation exact-selection domain")
struct ProposalCancellationDomainTests {
    @Test("Exact caller selection binds canonical source, before-state, and override identity")
    func exactSelectionBindsCanonicalFacts() async throws {
        let first = block(1, hoursFromNow: 2)
        let second = block(2, hoursFromNow: 26)
        let fixture = try await build(blocks: [second, first], desired: 0)

        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [second.id, first.id]
        )

        #expect(draft.scheduleCandidates.isEmpty)
        #expect(draft.existingBlockChanges.isEmpty)
        #expect(draft.existingBlockCancellations.map(\.blockID) == [first.id, second.id])
        #expect(draft.existingBlockCancellations.allSatisfy {
            $0.routineID == routineID
                && $0.sourceKind == .routineOccurrence
                && $0.beforePlanState == .planned
                && $0.overrideIdentity == fixture.intent.logicalKey
        })
        #expect(draft.existingBlockCancellations[0].before == interval(of: first))
    }

    @Test("A partial exact selection is accepted and the builder never adds blocks")
    func partialSelectionIsAcceptedWithoutDerivation() async throws {
        let blocks = [
            block(1, hoursFromNow: 2),
            block(2, hoursFromNow: 26),
            block(3, hoursFromNow: 50),
        ]
        let fixture = try await build(blocks: blocks, desired: 1)

        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [blocks[1].id]
        )

        #expect(draft.existingBlockCancellations.map(\.blockID) == [blocks[1].id])
    }

    @Test("Selection cannot lower future coverage below desired minus realized")
    func coverageFloorIsEnforced() async throws {
        let first = block(1, hoursFromNow: 2)
        let second = block(2, hoursFromNow: 26)
        let fixture = try await build(blocks: [first, second], desired: 1)

        #expect(throws: ProposalCancellationError.coverageFloorViolated(
            routineID: routineID,
            requiredFuture: 1,
            remainingFuture: 0
        )) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id, second.id]
            )
        }
    }

    @Test("Explicit zero minimum remains explicit and does not create a different floor")
    func explicitMinimumIsPreservedWithoutFabrication() async throws {
        let future = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [future], desired: 0, minimum: 0)

        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        #expect(draft.existingBlockCancellations.count == 1)
        #expect(fixture.build.context.proposalCancellationReadModel.overrides.first?.minimum == .zero)
    }

    @Test("Move and cancellation targets must be disjoint")
    func moveCancellationOverlapIsRejected() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [first], desired: 0)
        let plan = AllocationPlan(grants: [], deficits: [], tradeoffs: [])
        let mixed = PlacementDraft(
            allocationPlanKey: PlacementIdentity.allocationPlanKey(plan),
            allocationPlan: plan,
            scheduleCandidates: [],
            existingBlockChanges: [ExistingBlockChange(
                blockID: first.id,
                before: interval(of: first),
                after: try PlanningTimeInterval(
                    start: first.plannedStart.addingTimeInterval(3_600),
                    end: first.plannedEnd.addingTimeInterval(3_600)
                ),
                cost: .low
            )],
            quality: .neutral,
            searchEvidence: .none
        )

        #expect(throws: ProposalCancellationError.mutationOverlap(first.id)) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id],
                composing: mixed
            )
        }
    }

    @Test("Duplicate cancellation DTOs fail independently of caller Set uniqueness")
    func duplicateCancellationDTOsAreRejected() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [first], desired: 0)
        let cancellation = try #require(try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [first.id]
        ).existingBlockCancellations.first)

        #expect(throws: ProposalCancellationError.duplicateBlockID(first.id)) {
            try ProposalCancellationEligibilityValidator().validateSelection(
                [cancellation, cancellation],
                in: fixture.build.context,
                movingBlockIDs: []
            )
        }
    }

    @Test("A different bounded override identity cannot authorize the same block")
    func wrongOverrideIdentityIsRejected() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [first], desired: 0)
        let wrong = PlanningIntentLogicalKey(
            source: .routine(routineID: routineID),
            scope: .bounded(
                start: period.start.addingTimeInterval(60),
                end: period.end
            )
        )

        #expect(throws: ProposalCancellationError.invalidOverrideIdentity) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: wrong,
                selectedBlockIDs: [first.id]
            )
        }
    }

    @Test("A persisted bounded override is authority only while its exact period is current")
    func futureOverrideIsNotApplicableYet() async throws {
        let futurePeriod = DateInterval(
            start: now.addingTimeInterval(24 * 3_600),
            end: now.addingTimeInterval(48 * 3_600)
        )
        let future = block(24, hoursFromNow: 26)
        let fixture = try await build(
            blocks: [future],
            desired: 0,
            overridePeriod: futurePeriod
        )

        #expect(throws: ProposalCancellationError.invalidOverrideIdentity) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [future.id]
            )
        }
    }

    @Test("An under-observed override cannot authorize cancellation")
    func underObservedOverrideFailsClosed() async throws {
        let first = block(1, hoursFromNow: 2)
        let shortHorizon = DateInterval(
            start: horizon.start,
            end: period.end.addingTimeInterval(-1)
        )
        let fixture = try await build(
            blocks: [first],
            desired: 0,
            requestedHorizon: shortHorizon
        )

        #expect(fixture.build.context.routinePeriodTargetEvidence.isEmpty)
        #expect(throws: ProposalCancellationError.invalidOverrideIdentity) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id]
            )
        }
    }

    @Test("Cancellation requires a Routine whose LifeArea is active in the snapshot")
    func missingOrArchivedAreaIsRejectedByPureGate() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [first],
            lifeAreas: [],
            desired: 0
        )

        #expect(throws: ProposalCancellationError.ineligibleBlock(
            first.id,
            .inactiveRoutine
        )) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id]
            )
        }
    }

    @Test("Cancellation rejects an archived ActivityCategory omitted from active snapshot facts")
    func archivedCategoryIsRejectedByPureGate() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [first],
            activityCategories: [],
            desired: 0
        )

        #expect(throws: ProposalCancellationError.ineligibleBlock(
            first.id,
            .inactiveRoutine
        )) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id]
            )
        }
    }

    @Test("Cancellation rejects an ActivityCategory reparented away from the Routine LifeArea")
    func reparentedCategoryIsRejectedByPureGate() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [first],
            lifeAreas: [lifeArea, otherLifeArea],
            activityCategories: [PlanningSnapshotActivityCategory(
                id: categoryID,
                lifeAreaID: otherAreaID
            )],
            desired: 0
        )

        #expect(throws: ProposalCancellationError.ineligibleBlock(
            first.id,
            .inactiveRoutine
        )) {
            try ExactProposalCancellationBuilder().build(
                from: fixture.build,
                overrideIdentity: fixture.intent.logicalKey,
                selectedBlockIDs: [first.id]
            )
        }
    }

    @Test("Cancellation accepts an active ActivityCategory owned by the Routine LifeArea")
    func validCategoryOwnershipIsAcceptedByPureGate() async throws {
        let first = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [first], desired: 0)

        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [first.id]
        )

        #expect(draft.existingBlockCancellations.map(\.blockID) == [first.id])
    }

    @Test("Every non-authorized block class is rejected by the shared pure gate")
    func ineligibleBlockClassesAreRejected() async throws {
        let otherRoutineID = id(900)
        let cases: [(String, PlanningSnapshotScheduledBlock, [PlanningSnapshotRoutine], [PlanningSnapshotExecution], [PlanningSnapshotExternalEvent])] = [
            ("wrong-kind", block(10, hoursFromNow: 2, kind: .projectStepWork), routines(), [], []),
            ("cancelled", block(11, hoursFromNow: 2, planState: .cancelled), routines(), [], []),
            ("direct-user", block(12, hoursFromNow: 2, approvalSource: .directUser), routines(), [], []),
            ("dormant-routine", block(13, hoursFromNow: 2), routines(pace: .dormant), [], []),
            ("hard", block(14, hoursFromNow: 2, constraint: .hard), routines(), [], []),
            ("free", block(15, hoursFromNow: 2, availability: .free), routines(), [], []),
            ("nonblocking", block(16, hoursFromNow: 2, blocksPlanning: false), routines(), [], []),
            ("locked", block(17, hoursFromNow: 2, isUserLocked: true), routines(), [], []),
            ("started", block(18, hoursFromNow: -1), routines(), [], []),
            ("outside-period", block(19, start: period.end, minutes: 30), routines(), [], []),
            ("other-routine", block(20, hoursFromNow: 2, routineID: otherRoutineID), routines() + routines(id: otherRoutineID), [], []),
            ("life-kind", block(21, hoursFromNow: 2, kind: .lifeMaintenance), routines(), [], []),
            ("execution-linked", block(22, hoursFromNow: 2), routines(), [execution(blockID: id(22))], []),
            ("external-linked", block(23, hoursFromNow: 2), routines(), [], [external(blockID: id(23))]),
        ]

        for (name, value, routineValues, executions, externalEvents) in cases {
            let fixture = try await build(
                blocks: [value],
                routines: routineValues,
                executions: executions,
                externalEvents: externalEvents,
                desired: 0
            )
            do {
                _ = try ExactProposalCancellationBuilder().build(
                    from: fixture.build,
                    overrideIdentity: fixture.intent.logicalKey,
                    selectedBlockIDs: [value.id]
                )
                Issue.record("Expected ineligible cancellation for \(name)")
            } catch let error as ProposalCancellationError {
                guard case .ineligibleBlock(let blockID, _) = error else {
                    Issue.record("Expected ineligible block for \(name), got \(error)")
                    continue
                }
                #expect(blockID == value.id)
            }
        }
    }

    private var routineID: UUID { Phase6BTestSupport.routineID }
    private var now: Date { Phase6BTestSupport.now }
    private var horizon: DateInterval { Phase6BTestSupport.horizon }
    private var period: DateInterval {
        MaruneWeekSemantics.interval(containing: now, calendar: Phase6BTestSupport.calendar())
    }
    private var areaID: UUID { id(901) }
    private var otherAreaID: UUID { id(902) }
    private var categoryID: UUID { id(903) }
    private var lifeArea: PlanningSnapshotLifeArea {
        PlanningSnapshotLifeArea(id: areaID, sortOrder: 0)
    }
    private var otherLifeArea: PlanningSnapshotLifeArea {
        PlanningSnapshotLifeArea(id: otherAreaID, sortOrder: 1)
    }
    private var activityCategory: PlanningSnapshotActivityCategory {
        PlanningSnapshotActivityCategory(id: categoryID, lifeAreaID: areaID)
    }

    private func build(
        blocks: [PlanningSnapshotScheduledBlock],
        routines: [PlanningSnapshotRoutine]? = nil,
        executions: [PlanningSnapshotExecution] = [],
        externalEvents: [PlanningSnapshotExternalEvent] = [],
        lifeAreas: [PlanningSnapshotLifeArea]? = nil,
        activityCategories: [PlanningSnapshotActivityCategory]? = nil,
        desired: Int,
        minimum: Int? = nil,
        overridePeriod: DateInterval? = nil,
        requestedHorizon: DateInterval? = nil
    ) async throws -> (build: PlanningContextBuildResult, intent: ConfirmedCommitmentIntent) {
        let target: AllocationTargetIntent
        if let minimum {
            target = .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(minimum)),
                desired: .occurrences(try PlanningOccurrenceCount(desired))
            ))
        } else {
            target = .desired(.occurrences(try PlanningOccurrenceCount(desired)))
        }
        let intent = try Phase6BTestSupport.intent(
            source: .routine(routineID: routineID),
            strength: .intended,
            role: .unspecified,
            target: target,
            provenance: .horizonOverride,
            scope: .horizonOverride(overridePeriod ?? period)
        )
        let source = PlanningSnapshotSource(
            lifeAreas: lifeAreas ?? [lifeArea],
            activityCategories: activityCategories ?? [activityCategory],
            projects: [],
            projectSteps: [],
            routines: routines ?? self.routines(),
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: externalEvents,
            persistedIntents: [intent]
        )
        let build = try await PlanningContextBuilder(
            sourceReader: Phase6BSnapshotReader(source: source),
            calendar: Phase6BTestSupport.calendar()
        ).build(request: PlanningRequest(
            now: now,
            horizon: requestedHorizon ?? horizon,
            capacityAuthority: .userRequestedCandidateTime
        ))
        return (build, intent)
    }

    private func routines(
        id: UUID? = nil,
        pace: PaceState = .maintenance,
        lifeAreaID: UUID? = nil,
        activityCategoryID: UUID? = nil
    ) -> [PlanningSnapshotRoutine] {
        let base = Phase6BTestSupport.routine(id: id ?? routineID, target: 3)
        return [PlanningSnapshotRoutine(
            id: base.id,
            pace: pace,
            normalMinutes: base.normalMinutes,
            reducedMinutes: base.reducedMinutes,
            minimumMinutes: base.minimumMinutes,
            targetOccurrencesPerWeek: base.targetOccurrencesPerWeek,
            sortOrder: base.sortOrder,
            lifeAreaID: lifeAreaID ?? areaID,
            activityCategoryID: activityCategoryID ?? categoryID,
            createdAt: base.createdAt
        )]
    }

    private func block(
        _ seed: Int,
        hoursFromNow: Int,
        kind: ScheduledBlockKind = .routineOccurrence,
        planState: ScheduledPlanState = .planned,
        approvalSource: ScheduleApprovalSource = .planningProposal,
        constraint: ScheduleConstraint = .flexible,
        availability: ScheduleAvailability = .busy,
        blocksPlanning: Bool = true,
        isUserLocked: Bool = false,
        routineID: UUID? = nil
    ) -> PlanningSnapshotScheduledBlock {
        block(
            seed,
            start: now.addingTimeInterval(Double(hoursFromNow) * 3_600),
            minutes: 30,
            kind: kind,
            planState: planState,
            approvalSource: approvalSource,
            constraint: constraint,
            availability: availability,
            blocksPlanning: blocksPlanning,
            isUserLocked: isUserLocked,
            routineID: routineID
        )
    }

    private func block(
        _ seed: Int,
        start: Date,
        minutes: Int,
        kind: ScheduledBlockKind = .routineOccurrence,
        planState: ScheduledPlanState = .planned,
        approvalSource: ScheduleApprovalSource = .planningProposal,
        constraint: ScheduleConstraint = .flexible,
        availability: ScheduleAvailability = .busy,
        blocksPlanning: Bool = true,
        isUserLocked: Bool = false,
        routineID: UUID? = nil
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: id(seed),
            kind: kind,
            planState: planState,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: availability,
            approvalSource: approvalSource,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes,
            timeZoneIdentifier: nil,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: nil,
            projectStepID: nil,
            routineID: routineID ?? self.routineID
        )
    }

    private func execution(blockID: UUID) -> PlanningSnapshotExecution {
        Phase6BTestSupport.execution(
            id: id(700),
            scheduledBlockID: blockID,
            routineID: routineID,
            state: .partial,
            actualStart: now,
            actualDurationSeconds: 60,
            isFinalized: true
        )
    }

    private func external(blockID: UUID) -> PlanningSnapshotExternalEvent {
        PlanningSnapshotExternalEvent(
            id: id(800),
            scheduledBlockID: blockID,
            provider: .appleCalendar,
            acceptedContentHash: "hash",
            sourceFingerprint: nil,
            calendarFingerprint: nil,
            isDetachedOccurrence: false,
            sourceMissingAt: nil,
            detachedAt: nil
        )
    }

    private func interval(of block: PlanningSnapshotScheduledBlock) -> PlanningTimeInterval {
        try! PlanningTimeInterval(start: block.plannedStart, end: block.plannedEnd)
    }

    private func id(_ seed: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", seed))!
    }
}
