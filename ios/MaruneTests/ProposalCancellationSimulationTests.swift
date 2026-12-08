import Foundation
import Testing
@testable import Marune

@Suite("Proposal cancellation simulation and identity")
struct ProposalCancellationSimulationTests {
    @Test("Cancellation-only simulation restores capacity, removes future coverage, and preserves realized evidence")
    func cancellationOnlySimulation() async throws {
        let future = block(1, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [future],
            executions: [completedExecution()],
            desired: 0
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )
        let commitment = try #require(simulated.projectedCommitments.first)

        #expect(commitment.coverage.realized == .occurrences(try PlanningOccurrenceCount(1)))
        #expect(commitment.coverage.alreadyScheduled == .occurrences(.zero))
        #expect(!simulated.projectedResources.existingBlocks.contains { $0.blockID == future.id })
        #expect(simulated.projectedResources.windows.contains {
            $0.kind == .allocatable
                && $0.interval.start <= future.plannedStart
                && $0.interval.end >= future.plannedEnd
        })
        #expect(ProposalValidator().validate(candidate: simulated, in: fixture.build.context) == .valid)
        #expect(PlanningProposalBuilder().build(from: simulated, validation: .valid)?
            .existingBlockCancellations == draft.existingBlockCancellations)
    }

    @Test("Mixed move and cancellation simulation keeps disjoint mutations")
    func mixedSimulation() async throws {
        let cancelled = block(1, hoursFromNow: 2)
        let moved = block(2, hoursFromNow: 26)
        let fixture = try await build(blocks: [cancelled, moved], desired: 0)
        let plan = AllocationPlan(grants: [], deficits: [], tradeoffs: [])
        let move = ExistingBlockChange(
            blockID: moved.id,
            before: interval(of: moved),
            after: try PlanningTimeInterval(
                start: moved.plannedStart.addingTimeInterval(3_600),
                end: moved.plannedEnd.addingTimeInterval(3_600)
            ),
            cost: .low
        )
        let base = PlacementDraft(
            allocationPlanKey: PlacementIdentity.allocationPlanKey(plan),
            allocationPlan: plan,
            scheduleCandidates: [],
            existingBlockChanges: [move],
            quality: .neutral,
            searchEvidence: .none
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [cancelled.id],
            composing: base
        )

        let simulated = try ProposalSimulator().simulate(candidate: draft, in: fixture.build.context)
        #expect(simulated.projectedResources.existingBlocks.first {
            $0.blockID == moved.id
        }?.interval == move.after)
        #expect(!simulated.projectedResources.existingBlocks.contains {
            $0.blockID == cancelled.id
        })
        #expect(ProposalValidator().validate(candidate: simulated, in: fixture.build.context) == .valid)
    }

    @Test("Candidate-time authority restores a cancelled interval in an exactly observed short override")
    func cancellationRestoresFullyOccupiedCandidateHorizon() async throws {
        let onlyBlock = block(30, hoursFromNow: 1)
        let shortHorizon = DateInterval(start: now, end: onlyBlock.plannedEnd)
        let fixture = try await build(
            blocks: [onlyBlock],
            desired: 0,
            requestedHorizon: shortHorizon,
            overridePeriod: shortHorizon
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [onlyBlock.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )

        #expect(simulated.projectedResources.windows.contains {
            $0.kind == .allocatable
                && $0.source == .derivedCandidateTime
                && $0.interval.start <= onlyBlock.plannedStart
                && $0.interval.end >= onlyBlock.plannedEnd
        })
    }

    @Test("Cancellation cannot erase an exactly overlapping unavailable recurring Reality fact")
    func cancellationPreservesUnavailableRecurringReality() async throws {
        let future = block(31, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [future],
            desired: 0,
            recurringTimePatterns: [try recurringPattern(
                id: id(731),
                treatment: .unavailable
            )]
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )

        #expect(simulated.projectedResources.windows.contains {
            $0.kind == .unavailable && $0.interval == interval(of: future)
        })
        #expect(!simulated.projectedResources.windows.contains {
            $0.kind == .allocatable
                && PlacementIntervalGeometry.overlaps($0.interval, interval(of: future))
        })
    }

    @Test("Cancellation cannot erase an exactly overlapping protected recurring Reality fact")
    func cancellationPreservesProtectedRecurringReality() async throws {
        let future = block(32, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [future],
            desired: 0,
            recurringTimePatterns: [try recurringPattern(
                id: id(732),
                treatment: .protected
            )]
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )

        #expect(simulated.projectedResources.windows.contains {
            $0.kind == .protected && $0.interval == interval(of: future)
        })
        #expect(!simulated.projectedResources.windows.contains {
            $0.kind == .allocatable
                && PlacementIntervalGeometry.overlaps($0.interval, interval(of: future))
        })
    }

    @Test("Explicit-facts-only cancellation does not fabricate replacement capacity")
    func explicitFactsOnlyCancellationDoesNotFabricateCapacity() async throws {
        let future = block(33, hoursFromNow: 2)
        let fixture = try await build(
            blocks: [future],
            desired: 0,
            capacityAuthority: .explicitFactsOnly
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )

        #expect(!simulated.projectedResources.windows.contains {
            $0.kind == .allocatable
                && PlacementIntervalGeometry.overlaps($0.interval, interval(of: future))
        })
    }

    @Test("Cancellation recomposition preserves flexible protected recurring capacity")
    func cancellationPreservesFlexibleProtectedCapacity() async throws {
        let future = block(34, hoursFromNow: 2)
        let patternID = id(734)
        let fixture = try await build(
            blocks: [future],
            desired: 0,
            recurringTimePatterns: [try RecurringTimePatternValue(
                id: patternID,
                label: "Synthetic flexible protection",
                kind: .custom,
                weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
                timeShape: .flexibleProtected(
                    windowStartMinute: 11 * 60,
                    windowLengthMinutes: 60,
                    requiredProtectedMinutes: 30
                ),
                treatment: .protected,
                origin: .manual,
                createdAt: now
            )]
        )
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )

        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: fixture.build.context
        )

        let protected = try #require(simulated.projectedResources
            .flexibleProtectedCapacities.first { $0.patternID == patternID })
        #expect(protected.requiredMinutes == 30)
        #expect(protected.window.start == future.plannedStart)
        #expect(protected.window.end == future.plannedStart.addingTimeInterval(3_600))
    }

    @Test("Validator independently rejects before-state, source, scope, duplicate, and move overlap tampering")
    func validatorRejectsCancellationTampering() async throws {
        let future = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [future], desired: 0)
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )
        let original = try #require(draft.existingBlockCancellations.first)
        let wrongBefore = ExistingBlockCancellation(
            blockID: original.blockID,
            routineID: original.routineID,
            sourceKind: original.sourceKind,
            before: try PlanningTimeInterval(
                start: original.before.start.addingTimeInterval(60),
                end: original.before.end
            ),
            beforePlanState: original.beforePlanState,
            overrideIdentity: original.overrideIdentity
        )
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: fixture.build.context)
        let wrongSource = ExistingBlockCancellation(
            blockID: original.blockID,
            routineID: id(998),
            sourceKind: original.sourceKind,
            before: original.before,
            beforePlanState: original.beforePlanState,
            overrideIdentity: original.overrideIdentity
        )
        let wrongScope = ExistingBlockCancellation(
            blockID: original.blockID,
            routineID: original.routineID,
            sourceKind: original.sourceKind,
            before: original.before,
            beforePlanState: original.beforePlanState,
            overrideIdentity: PlanningIntentLogicalKey(
                source: .routine(routineID: routineID),
                scope: .bounded(
                    start: period.start.addingTimeInterval(60),
                    end: period.end
                )
            )
        )
        let overlap = ExistingBlockChange(
            blockID: original.blockID,
            before: original.before,
            after: original.before,
            cost: .low
        )
        let cases = [
            replacing(draft, cancellations: [wrongBefore]),
            replacing(draft, cancellations: [wrongSource]),
            replacing(draft, cancellations: [wrongScope]),
            replacing(draft, cancellations: [wrongBefore, wrongBefore]),
            replacing(draft, changes: [overlap], cancellations: [original]),
        ]

        for tampered in cases {
            let failures = validationFailures(
                for: tampered,
                projectedFrom: simulated,
                context: fixture.build.context
            )
            #expect(failures.contains(.illegalExistingBlockCancellation(future.id))
                || failures.contains(.overlappingExistingBlockMutation(future.id)))
        }
    }

    @Test("Validator independently rechecks the cancellation coverage floor")
    func validatorRechecksCoverageFloor() async throws {
        let first = block(1, hoursFromNow: 2)
        let second = block(2, hoursFromNow: 26)
        let fixture = try await build(blocks: [first, second], desired: 1)
        let valid = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [first.id]
        )
        let firstCancellation = try #require(valid.existingBlockCancellations.first)
        let secondCancellation = ExistingBlockCancellation(
            blockID: second.id,
            routineID: routineID,
            sourceKind: .routineOccurrence,
            before: interval(of: second),
            beforePlanState: .planned,
            overrideIdentity: fixture.intent.logicalKey
        )
        let simulated = try ProposalSimulator().simulate(
            candidate: valid,
            in: fixture.build.context
        )
        let tampered = replacing(
            valid,
            cancellations: [firstCancellation, secondCancellation]
        )

        #expect(validationFailures(
            for: tampered,
            projectedFrom: simulated,
            context: fixture.build.context
        ).contains(.routineCancellationCoverageFloor(routineID)))
    }

    @Test("Cancellation content changes proposal identity and approval fingerprint")
    func cancellationTamperingChangesIdentityAndFingerprint() async throws {
        let future = block(1, hoursFromNow: 2)
        let fixture = try await build(blocks: [future], desired: 0)
        let draft = try ExactProposalCancellationBuilder().build(
            from: fixture.build,
            overrideIdentity: fixture.intent.logicalKey,
            selectedBlockIDs: [future.id]
        )
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: fixture.build.context)
        let raw = try #require(PlanningProposalBuilder().build(from: simulated, validation: .valid))
        let original = bind(raw, scope: fixture.build.scope)
        let cancellation = try #require(original.existingBlockCancellations.first)
        let tamperedCancellation = ExistingBlockCancellation(
            blockID: cancellation.blockID,
            routineID: id(999),
            sourceKind: cancellation.sourceKind,
            before: cancellation.before,
            beforePlanState: cancellation.beforePlanState,
            overrideIdentity: cancellation.overrideIdentity
        )
        let tampered = replacing(original, cancellations: [tamperedCancellation])

        #expect(PlanningProposalContentIdentity.expectedProposalID(tampered) != original.id)
        #expect(PlanningProposalContentIdentity.make(tampered) != PlanningProposalContentIdentity.make(original))
    }

    @Test("No-cancellation proposal identity and fingerprint keep their Phase 6 goldens")
    func noCancellationIdentityGolden() throws {
        let plan = AllocationPlan(grants: [], deficits: [], tradeoffs: [])
        let planKey = PlacementIdentity.allocationPlanKey(plan)
        let revision = PlanningRevision(fingerprint: "cancellation-golden-revision")
        let draft = PlacementDraft(
            allocationPlanKey: planKey,
            allocationPlan: plan,
            scheduleCandidates: [],
            existingBlockChanges: [],
            quality: .neutral,
            searchEvidence: .none
        )
        let proposalID = PlacementIdentity.proposalID(revision: revision, placement: draft)
        let proposal = PlanningProposal(
            id: proposalID,
            revision: revision,
            allocationPlanKey: planKey,
            allocationPlan: plan,
            scheduleCandidates: [],
            reasons: [],
            validation: .valid
        )

        #expect(proposalID.rawValue == "228ef74db25ce402fe1286f1f113fda6d16504b143162fe73d53a2f335b534ec")
        #expect(PlanningProposalContentIdentity.make(proposal).rawValue
            == "d34935dc6c69d75105d7941dccb2959a453b6a4ae6ee13831dfad082178eab35")
    }

    private var routineID: UUID { Phase6BTestSupport.routineID }
    private var now: Date { Phase6BTestSupport.now }
    private var horizon: DateInterval { Phase6BTestSupport.horizon }
    private var period: DateInterval {
        MaruneWeekSemantics.interval(containing: now, calendar: Phase6BTestSupport.calendar())
    }

    private func build(
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution] = [],
        desired: Int,
        requestedHorizon: DateInterval? = nil,
        overridePeriod: DateInterval? = nil,
        capacityAuthority: PlanningCapacityAuthority = .userRequestedCandidateTime,
        recurringTimePatterns: [RecurringTimePatternValue] = []
    ) async throws -> (build: PlanningContextBuildResult, intent: ConfirmedCommitmentIntent) {
        let intent = try Phase6BTestSupport.intent(
            source: .routine(routineID: routineID),
            strength: .intended,
            role: .unspecified,
            target: .desired(.occurrences(try PlanningOccurrenceCount(desired))),
            provenance: .horizonOverride,
            scope: .horizonOverride(overridePeriod ?? period)
        )
        let source = PlanningSnapshotSource(
            lifeAreas: [PlanningSnapshotLifeArea(id: lifeAreaID, sortOrder: 0)],
            activityCategories: [PlanningSnapshotActivityCategory(
                id: activityCategoryID,
                lifeAreaID: lifeAreaID
            )],
            projects: [],
            projectSteps: [],
            routines: [ownedRoutine()],
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: [],
            recurringTimePatterns: recurringTimePatterns,
            persistedIntents: [intent]
        )
        let build = try await PlanningContextBuilder(
            sourceReader: Phase6BSnapshotReader(source: source),
            calendar: Phase6BTestSupport.calendar()
        ).build(request: PlanningRequest(
            now: now,
            horizon: requestedHorizon ?? horizon,
            capacityAuthority: capacityAuthority
        ))
        return (build, intent)
    }

    private var lifeAreaID: UUID { id(700) }
    private var activityCategoryID: UUID { id(701) }

    private func ownedRoutine() -> PlanningSnapshotRoutine {
        PlanningSnapshotRoutine(
            id: routineID,
            pace: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            sortOrder: 0,
            lifeAreaID: lifeAreaID,
            activityCategoryID: activityCategoryID,
            createdAt: now.addingTimeInterval(-86_400 * 30)
        )
    }

    private func block(_ seed: Int, hoursFromNow: Int) -> PlanningSnapshotScheduledBlock {
        Phase6BTestSupport.block(
            id: id(seed),
            kind: .routineOccurrence,
            start: now.addingTimeInterval(Double(hoursFromNow) * 3_600),
            minutes: 30,
            routineID: routineID
        )
    }

    private func recurringPattern(
        id: UUID,
        treatment: RecurringTimePatternTreatment
    ) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: id,
            label: "Synthetic overlapping Reality",
            kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
            timeShape: .fixed(startMinute: 11 * 60, durationMinutes: 30),
            treatment: treatment,
            origin: .manual,
            createdAt: now
        )
    }

    private func completedExecution() -> PlanningSnapshotExecution {
        Phase6BTestSupport.execution(
            id: id(500),
            scheduledBlockID: nil,
            routineID: routineID,
            state: .completed,
            actualStart: now.addingTimeInterval(-3_600),
            actualDurationSeconds: 1_800,
            isFinalized: true
        )
    }

    private func interval(of block: PlanningSnapshotScheduledBlock) -> PlanningTimeInterval {
        try! PlanningTimeInterval(start: block.plannedStart, end: block.plannedEnd)
    }

    private func replacing(
        _ draft: PlacementDraft,
        changes: [ExistingBlockChange]? = nil,
        cancellations: [ExistingBlockCancellation]
    ) -> PlacementDraft {
        PlacementDraft(
            allocationPlanKey: draft.allocationPlanKey,
            allocationPlan: draft.allocationPlan,
            scheduleCandidates: draft.scheduleCandidates,
            existingBlockChanges: changes ?? draft.existingBlockChanges,
            existingBlockCancellations: cancellations,
            quality: draft.quality,
            searchEvidence: draft.searchEvidence
        )
    }

    private func validationFailures(
        for placement: PlacementDraft,
        projectedFrom simulated: SimulatedScheduleCandidate,
        context: PlanningContext
    ) -> [ValidationFailure] {
        let wrapper = SimulatedScheduleCandidate(
            placement: placement,
            basedOnRevision: simulated.basedOnRevision,
            projectedCommitments: simulated.projectedCommitments,
            projectedWorkGraph: simulated.projectedWorkGraph,
            projectedResources: simulated.projectedResources,
            projectedDemandEstimates: simulated.projectedDemandEstimates,
            projectedState: simulated.projectedState
        )
        guard case .invalid(let failures) = ProposalValidator().validate(
            candidate: wrapper,
            in: context
        ) else {
            Issue.record("Expected independent cancellation validation failure")
            return []
        }
        return failures
    }

    private func replacing(
        _ proposal: PlanningProposal,
        cancellations: [ExistingBlockCancellation]
    ) -> PlanningProposal {
        PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: cancellations,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: proposal.revisionScope
        )
    }

    private func bind(_ proposal: PlanningProposal, scope: PlanningRevisionScope) -> PlanningProposal {
        PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: scope
        )
    }

    private func id(_ seed: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", seed))!
    }
}
