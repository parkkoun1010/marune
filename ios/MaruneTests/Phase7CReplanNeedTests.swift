import Foundation
import Testing
@testable import Marune

@Suite("Phase 7C replan-need evaluation")
struct Phase7CReplanNeedTests {
    private let evaluator = ReplanNeedEvaluator()
    private let healthEvaluator = CurrentPlanHealthEvaluator()
    private let revision = PlanningRevision(fingerprint: "phase7c-fixture")

    @Test("C1-C6 no relevant evidence is none, deterministic, explicit-asOf, and pure")
    func noneAndDeterminism() throws {
        let context = try makeContext()
        let observations = observationSet([])
        let health = healthy()

        let first = try evaluator.evaluate(
            context: context,
            observations: observations,
            planHealth: health,
            scope: try evaluationScope(),
            asOf: asOf
        )
        let second = try evaluator.evaluate(
            context: context,
            observations: observations,
            planHealth: health,
            scope: try evaluationScope(),
            asOf: asOf
        )

        #expect(first == second)
        #expect(first.level == .none)
        #expect(first.reasons.isEmpty)
        #expect(first.basedOnRevision == revision)
        #expect(first.observedAsOf == asOf)
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }

    @Test("C1 a real valid approved future plan remains none")
    func validFuturePlanIsNone() throws {
        let plan = block(1, start: 120, end: 180)
        let context = try makeContext()
        let health = try planHealth(blocks: [plan], context: context)
        let result = try evaluator.evaluate(
            context: context,
            observations: observationSet([]),
            planHealth: health,
            scope: try evaluationScope(),
            asOf: asOf
        )
        #expect(health.isStructurallyValid)
        #expect(result.level == .none)
    }

    @Test("C3 mismatched explicit asOf fails as input integrity, not ReplanNeed")
    func mismatchedAsOfFailsClosed() throws {
        let context = try makeContext()
        #expect(throws: PlanningError.self) {
            try evaluator.evaluate(
                context: context,
                observations: observationSet([]),
                planHealth: healthy(),
                scope: try evaluationScope(),
                asOf: asOf.addingTimeInterval(60)
            )
        }
    }

    @Test("Phase 7D scope metadata rejects a different planning horizon")
    func mismatchedScopeHorizonFailsClosed() throws {
        let context = try makeContext()
        let scope = try PlanningRevisionScope(
            referenceNow: asOf,
            horizon: DateInterval(
                start: context.horizon.start,
                end: context.horizon.end.addingTimeInterval(60)
            ),
            evidenceStart: context.horizon.start,
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
        #expect(throws: PlanningError.self) {
            try evaluator.evaluate(
                context: context,
                observations: observationSet([]),
                planHealth: healthy(),
                scope: scope,
                asOf: asOf
            )
        }
    }

    @Test("C7-C10 completion and timing or duration magnitude alone only refresh")
    func completedDeviationOnlyRefreshes() throws {
        let commitment = try projectCommitment(strength: .required)
        let values = [
            observation(
                evidence: observedEvidence(),
                completion: .explicitlyCompleted(recordID: uuid(90)),
                startDeviation: 0,
                durationDeviation: 0
            ),
            observation(
                evidence: observedEvidence(),
                completion: .explicitlyCompleted(recordID: uuid(90)),
                startDeviation: 10,
                durationDeviation: 0
            ),
            observation(
                evidence: observedEvidence(),
                completion: .explicitlyCompleted(recordID: uuid(90)),
                startDeviation: 90,
                durationDeviation: 0
            ),
            observation(
                evidence: observedEvidence(),
                completion: .explicitlyCompleted(recordID: uuid(90)),
                startDeviation: 0,
                durationDeviation: 120
            ),
        ]
        let context = try makeContext(commitments: [commitment])

        for value in values {
            let result = try assess(context: context, observations: [value])
            #expect(result.level == .refreshOnly)
            #expect(result.reasons == [
                .executionObservedWithoutPlanningImpact(blockID: value.scheduledBlockID),
            ])
        }
        #expect(context.timeState.sustainabilityState.level == .unknown)
    }

    @Test("C11-C13 normalized optional outcomes are consumed without raw reinterpretation")
    func optionalEvidenceBoundary() throws {
        let commitment = try projectCommitment(strength: .optional)
        let context = try makeContext(commitments: [commitment])
        let notDone = observation(
            evidence: .explicitlyNotExecuted(.init(
                recordID: uuid(90),
                source: .manualDuration
            )),
            completion: .explicitlyNotExecuted(recordID: uuid(90))
        )
        let noEvidence = observation(evidence: .none, completion: .unknown)

        #expect(try assess(context: context, observations: [notDone]).level == .refreshOnly)
        #expect(try assess(context: context, observations: [noEvidence]).level == .none)
    }

    @Test("C14-C16 desired-only miss follows fresh Alignment and never fabricates minimum")
    func desiredOnlyCoverage() throws {
        let covered = try projectCommitment(
            strength: .intended,
            role: .focus,
            target: .desired(duration(120)),
            scheduled: duration(120)
        )
        let lost = try projectCommitment(
            strength: .intended,
            role: .focus,
            target: .desired(duration(120)),
            scheduled: duration(0)
        )
        let notDone = observation(
            evidence: .explicitlyNotExecuted(.init(
                recordID: uuid(90), source: .manualDuration
            )),
            completion: .explicitlyNotExecuted(recordID: uuid(90))
        )
        let unknown = observation(evidence: .none, completion: .unknown)

        let coveredResult = try assess(
            context: makeContext(commitments: [covered]),
            observations: [notDone]
        )
        let lostResult = try assess(
            context: makeContext(commitments: [lost]),
            observations: [notDone]
        )
        let unknownResult = try assess(
            context: makeContext(commitments: [lost]),
            observations: [unknown]
        )

        #expect(coveredResult.level == .refreshOnly)
        #expect(lostResult.level == .suggested)
        #expect(lostResult.reasons.contains(.targetCoverageLost(commitmentID: lost.id)))
        #expect(unknownResult.level == .none)
        #expect(try makeContext(commitments: [lost]).timeState.allocationAlignment
            .commitments[0].minimumDeficit == nil)
    }

    @Test("C17-C19 explicit minimum loss is suggested only when still uncovered")
    func minimumCoverageAndRoleNeutrality() throws {
        let covered = try projectCommitment(
            strength: .intended,
            target: band(60, 120),
            scheduled: duration(120)
        )
        let focus = try projectCommitment(
            strength: .intended,
            role: .focus,
            target: band(60, 120),
            scheduled: duration(0)
        )
        let maintain = try projectCommitment(
            strength: .intended,
            role: .maintain,
            target: band(60, 120),
            scheduled: duration(0)
        )
        let miss = explicitlyNotExecuted()

        #expect(try assess(
            context: makeContext(commitments: [covered]),
            observations: [miss]
        ).level == .refreshOnly)
        #expect(try assess(
            context: makeContext(commitments: [focus]),
            observations: [miss]
        ).level == .suggested)
        #expect(try assess(
            context: makeContext(commitments: [maintain]),
            observations: [miss]
        ).level == .suggested)
    }

    @Test("C20-C24 required feasibility drives severity, not missed duration size")
    func requiredAndOptionalSeverity() throws {
        let required = try projectCommitment(strength: .required)
        let optional = try projectCommitment(strength: .optional)
        let completed = observation(
            evidence: observedEvidence(),
            completion: .explicitlyCompleted(recordID: uuid(90))
        )
        let miss = explicitlyNotExecuted()

        #expect(try assess(
            context: makeContext(commitments: [required]),
            observations: [completed]
        ).level == .refreshOnly)
        #expect(try assess(
            context: makeContext(commitments: [required]),
            observations: [miss]
        ).level == .suggested)
        #expect(try assess(
            context: makeContext(
                commitments: [required],
                requiredPressure: .infeasible
            ),
            observations: [miss]
        ).level == .replanRequired)
        #expect(try assess(
            context: makeContext(
                commitments: [required],
                requiredPressure: .infeasible
            ),
            observations: [missWithDuration(minutes: 30)]
        ).level == .replanRequired)
        #expect(try assess(
            context: makeContext(commitments: [optional]),
            observations: [missWithDuration(minutes: 240)]
        ).level == .refreshOnly)
    }

    @Test("C25-C28 no-evidence confirmation is limited to required or explicit minimum safety")
    func unknownOutcomeSafetyBoundary() throws {
        let required = try projectCommitment(strength: .required)
        let minimum = try projectCommitment(
            strength: .intended,
            target: band(60, 120),
            scheduled: duration(0)
        )
        let desired = try projectCommitment(
            strength: .intended,
            target: .desired(duration(120)),
            scheduled: duration(0)
        )
        let optional = try projectCommitment(strength: .optional)
        let unknown = observation(evidence: .none, completion: .unknown)

        let requiredResult = try assess(
            context: makeContext(commitments: [required], requiredPressure: .atRisk),
            observations: [unknown]
        )
        let minimumResult = try assess(
            context: makeContext(commitments: [minimum]),
            observations: [unknown]
        )
        #expect(requiredResult.level == .replanRequired)
        #expect(requiredResult.reasons.contains(.executionOutcomeConfirmationRequired(
            blockID: unknown.scheduledBlockID,
            commitmentID: required.id
        )))
        #expect(minimumResult.level == .replanRequired)
        #expect(try assess(
            context: makeContext(commitments: [desired]),
            observations: [unknown]
        ).level == .none)
        #expect(try assess(
            context: makeContext(commitments: [optional]),
            observations: [unknown]
        ).level == .none)
    }

    @Test("C29-C32 conflicting evidence blocks only required or minimum safety")
    func conflictingEvidenceSafetyBoundary() throws {
        let required = try projectCommitment(strength: .required)
        let minimum = try projectCommitment(
            strength: .intended,
            target: band(60, 120),
            scheduled: duration(0)
        )
        let desired = try projectCommitment(
            strength: .intended,
            target: .desired(duration(120)),
            scheduled: duration(0)
        )
        let optional = try projectCommitment(strength: .optional)
        let conflict = conflictingObservation()

        #expect(try assess(
            context: makeContext(commitments: [required]),
            observations: [conflict]
        ).level == .replanRequired)
        #expect(try assess(
            context: makeContext(commitments: [minimum]),
            observations: [conflict]
        ).level == .replanRequired)
        #expect(try assess(
            context: makeContext(commitments: [desired]),
            observations: [conflict]
        ).level == .refreshOnly)
        #expect(try assess(
            context: makeContext(commitments: [optional]),
            observations: [conflict]
        ).level == .refreshOnly)
    }

    @Test("C33-C37 future conflicts require replan regardless of move policy and never mutate")
    func futureConflictPolicies() throws {
        for approval in [ScheduleApprovalSource.directUser, .planningProposal] {
            let plan = block(1, start: 120, end: 240, approval: approval)
            let fixed = block(
                2,
                kind: .appleFixed,
                start: 180,
                end: 300,
                approval: .calendarImport,
                constraint: .hard
            )
            let snapshot = makeSnapshot(blocks: [fixed, plan])
            let context = try makeContext()
            let observations = observationSet([])
            let health = try healthEvaluator.evaluate(
                snapshot: snapshot,
                context: context,
                observations: observations,
                asOf: asOf
            )
            let result = try evaluator.evaluate(
                context: context,
                observations: observations,
                planHealth: health,
                scope: try evaluationScope(),
                asOf: asOf
            )
            #expect(result.level == .replanRequired)
            #expect(!health.isStructurallyValid)
            #expect(snapshot.scheduledBlocks == [fixed, plan])
        }

        let locked = block(
            3,
            start: 120,
            end: 240,
            approval: .directUser,
            constraint: .hard,
            locked: true
        )
        let fixed = block(
            4,
            kind: .appleFixed,
            start: 180,
            end: 300,
            approval: .calendarImport,
            constraint: .hard
        )
        #expect(try healthAssessment(blocks: [locked, fixed]).level == .replanRequired)
    }

    @Test("C34 a fixed Reality change without actual overlap does not trigger")
    func fixedWithoutConflict() throws {
        let plan = block(1, start: 120, end: 180)
        let fixed = block(
            2,
            kind: .appleFixed,
            start: 180,
            end: 240,
            approval: .calendarImport,
            constraint: .hard
        )
        #expect(try healthAssessment(blocks: [fixed, plan]).level == .none)
    }

    @Test("C38-C39 dependencies use existing WorkGraph and half-open ordering")
    func dependencyHealth() throws {
        let commitment = try projectCommitment(strength: .required)
        let first = workItem(1, commitment: commitment, projectID: uuid(10), stepID: uuid(11))
        let second = workItem(
            2,
            commitment: commitment,
            projectID: uuid(20),
            stepID: uuid(21),
            dependencies: [first.id]
        )
        let context = try makeContext(commitments: [commitment], items: [second, first])
        let validBlocks = [
            projectBlock(1, projectID: uuid(10), stepID: uuid(11), start: 120, end: 180),
            projectBlock(2, projectID: uuid(20), stepID: uuid(21), start: 180, end: 240),
        ]
        let invalidBlocks = [
            projectBlock(1, projectID: uuid(10), stepID: uuid(11), start: 240, end: 300),
            projectBlock(2, projectID: uuid(20), stepID: uuid(21), start: 180, end: 240),
        ]

        #expect(try planHealth(blocks: validBlocks, context: context).isStructurallyValid)
        let invalid = try planHealth(blocks: invalidBlocks, context: context)
        #expect(invalid.issues.contains(.dependencyViolation(
            blockID: invalidBlocks[1].id,
            workItemID: second.id,
            dependencyID: first.id
        )))
    }

    @Test("Current Plan Health preserves valid-window and missing-source failures")
    func sourceAndWindowHealth() throws {
        let commitment = try projectCommitment(strength: .required)
        let constrained = PlanningWorkItem(
            id: WorkItemID(rawValue: "constrained"),
            commitmentID: commitment.id,
            source: .projectStep(projectID: uuid(10), stepID: uuid(11)),
            kind: .normal,
            dependencies: [],
            divisibility: .atomic,
            executionConstraint: .validWindow(try PlanningTimeInterval(
                start: date(300),
                end: date(420)
            ))
        )
        let outside = projectBlock(
            1,
            projectID: uuid(10),
            stepID: uuid(11),
            start: 120,
            end: 180
        )
        let context = try makeContext(commitments: [commitment], items: [constrained])
        #expect(try planHealth(blocks: [outside], context: context).issues.contains(
            .outsideValidExecutionWindow(blockID: outside.id, workItemID: constrained.id)
        ))

        let missing = projectBlock(
            2,
            projectID: uuid(20),
            stepID: uuid(21),
            start: 120,
            end: 180
        )
        #expect(try planHealth(blocks: [missing], context: makeContext()).issues.contains(
            .sourceNoLongerExecutable(blockID: missing.id)
        ))
    }

    @Test("Standalone WorkItem plan health preserves valid, deadline, and lifecycle semantics")
    func standaloneWorkItemPlanHealth() throws {
        let workItemID = uuid(31)
        let lifeAreaID = uuid(32)
        let commitment = try projectCommitment(strength: .intended)
        let validInterval = try PlanningTimeInterval(start: date(120), end: date(240))
        let graphItem = PlanningWorkItem(
            id: WorkItemID(rawValue: "standalone-health"),
            commitmentID: commitment.id,
            source: .standaloneWorkItem(workItemID: workItemID, lifeAreaID: lifeAreaID),
            kind: .normal,
            dependencies: [],
            divisibility: .atomic,
            executionConstraint: .validWindow(validInterval)
        )
        let context = try makeContext(commitments: [commitment], items: [graphItem])
        let valid = block(
            31, kind: .projectStepWork, start: 120, end: 180,
            projectID: nil, stepID: workItemID
        )
        let source = PlanningSnapshotStandaloneWorkItem(
            id: workItemID, lifeAreaID: lifeAreaID, status: .notStarted,
            estimatedMinutes: 60, isCritical: false, sortOrder: 0,
            completedAt: nil, deadline: .none
        )
        let healthy = try planHealth(
            blocks: [valid], context: context,
            lifeAreas: [PlanningSnapshotLifeArea(id: lifeAreaID, sortOrder: 0)],
            standaloneWorkItems: [source]
        )
        #expect(healthy.isStructurallyValid)

        let outside = block(
            32, kind: .projectStepWork, start: 300, end: 360,
            projectID: nil, stepID: workItemID
        )
        #expect(try planHealth(
            blocks: [outside], context: context,
            lifeAreas: [PlanningSnapshotLifeArea(id: lifeAreaID, sortOrder: 0)],
            standaloneWorkItems: [source]
        ).issues.contains(.outsideValidExecutionWindow(
            blockID: outside.id, workItemID: graphItem.id
        )))

        // 막힘 reads 보류 as 제외 does, so a block of a task on hold has no executable source either.
        for invalidStatus in [WorkItemStatus.completed, .excluded, .blocked] {
            let invalid = PlanningSnapshotStandaloneWorkItem(
                id: workItemID, lifeAreaID: lifeAreaID, status: invalidStatus,
                estimatedMinutes: 60, isCritical: false, sortOrder: 0,
                completedAt: invalidStatus == .completed ? asOf : nil,
                deadline: .none
            )
            #expect(try planHealth(
                blocks: [valid], context: try makeContext(),
                lifeAreas: [PlanningSnapshotLifeArea(id: lifeAreaID, sortOrder: 0)],
                standaloneWorkItems: [invalid]
            ).issues.contains(.sourceNoLongerExecutable(blockID: valid.id)))
        }
    }

    @Test("Current Plan Health ordering ignores snapshot source permutation")
    func planHealthPermutation() throws {
        let plan = block(1, start: 120, end: 240)
        let fixedA = block(
            2,
            kind: .appleFixed,
            start: 150,
            end: 180,
            approval: .calendarImport,
            constraint: .hard
        )
        let fixedB = block(
            3,
            kind: .appleFixed,
            start: 190,
            end: 220,
            approval: .calendarImport,
            constraint: .hard
        )
        let context = try makeContext()
        let first = try planHealth(blocks: [fixedB, plan, fixedA], context: context)
        let second = try planHealth(blocks: [fixedA, fixedB, plan], context: context)
        #expect(first == second)
    }

    @Test("C40 blocked WorkGraph may suggest but never automatically requires")
    func blockedWorkSuggested() throws {
        let commitment = try projectCommitment(strength: .required)
        let unblock = PlanningWorkItem(
            id: WorkItemID(rawValue: "unblock"),
            commitmentID: commitment.id,
            source: .projectStepUnblock(projectID: uuid(10), stepID: uuid(11)),
            kind: .unblock,
            dependencies: [],
            divisibility: .atomic,
            executionConstraint: .unconstrained
        )
        let result = try assess(
            context: makeContext(commitments: [commitment], items: [unblock]),
            observations: []
        )
        #expect(result.level == .suggested)
        #expect(result.reasons.contains(.requiredWorkAtRisk(
            commitmentID: commitment.id,
            blockID: nil
        )))
    }

    @Test("C41-C43 ongoing execution refreshes unless it actually overlaps a future plan")
    func ongoingBoundary() throws {
        let ongoing = observation(
            evidence: observedEvidence(ongoing: true),
            completion: .unknown,
            plannedStart: -120,
            plannedEnd: -30
        )
        let context = try makeContext()
        #expect(try assess(context: context, observations: [ongoing]).level == .refreshOnly)
        #expect(context.timeState.sustainabilityState.level == .unknown)

        let ongoingBlock = block(1, start: -120, end: 120)
        let currentPlan = block(2, start: -10, end: 60)
        let snapshot = makeSnapshot(blocks: [ongoingBlock, currentPlan])
        let set = observationSet([PlanExecutionObservation(
            scheduledBlockID: ongoingBlock.id,
            source: .scheduledBlock(kind: .flexibleWork, lifeAreaID: nil, activityCategoryID: nil),
            plannedInterval: DateInterval(
                start: date(-120),
                end: date(120)
            ),
            plannedDuration: try PlanningDuration(minutes: 240),
            executionEvidence: observedEvidence(ongoing: true),
            timing: nil,
            duration: nil,
            completion: .unknown,
            observedAsOf: asOf
        )])
        let health = try healthEvaluator.evaluate(
            snapshot: snapshot,
            context: context,
            observations: set,
            asOf: asOf
        )
        let result = try evaluator.evaluate(
            context: context,
            observations: set,
            planHealth: health,
            scope: try evaluationScope(),
            asOf: asOf
        )
        #expect(result.level == .replanRequired)
        #expect(result.reasons.contains(.ongoingExecutionConflict(
            ongoingBlockID: ongoingBlock.id,
            futureBlockID: currentPlan.id,
            commitmentID: nil
        )))
    }

    @Test("C44-C45 less-demanding overcoverage is neutral; new minimum deficit follows feasibility")
    func intentChangeMeaning() throws {
        let lessDemanding = try projectCommitment(
            strength: .intended,
            target: .desired(duration(120)),
            scheduled: duration(180)
        )
        let moreDemanding = try projectCommitment(
            strength: .intended,
            target: band(240, 240),
            scheduled: duration(120)
        )
        #expect(try assess(
            context: makeContext(commitments: [lessDemanding]),
            observations: []
        ).level == .none)
        #expect(try assess(
            context: makeContext(commitments: [moreDemanding]),
            observations: []
        ).level == .suggested)
        #expect(try assess(
            context: makeContext(
                commitments: [moreDemanding],
                minimumPressure: .infeasible
            ),
            observations: []
        ).level == .replanRequired)
    }

    @Test("Reason and source ordering are deterministic under permutations")
    func canonicalOrdering() throws {
        let first = try ReplanNeedAssessment(
            basedOnRevision: revision,
            observedAsOf: asOf,
            evaluatedScope: evaluationScope(),
            reasons: [
                .targetCoverageLost(commitmentID: CommitmentID(rawValue: "b")),
                .executionObservedWithoutPlanningImpact(blockID: uuid(2)),
                .requiredWorkInfeasible(
                    commitmentID: CommitmentID(rawValue: "a"),
                    blockID: uuid(1)
                ),
            ]
        )
        let second = try ReplanNeedAssessment(
            basedOnRevision: revision,
            observedAsOf: asOf,
            evaluatedScope: evaluationScope(),
            reasons: Array(first.reasons.reversed())
        )
        #expect(first == second)
        #expect(first.level == .replanRequired)
        #expect(first.affectedCommitments.map(\.rawValue) == ["a", "b"])
        #expect(first.affectedScheduledBlocks == [uuid(1), uuid(2)])
    }

    @Test("Ancient observations outside the active evaluation horizon are inert")
    func ancientHistoryIsInert() throws {
        let optional = try projectCommitment(strength: .optional)
        let old = explicitlyNotExecuted(plannedStart: -2_000, plannedEnd: -1_900)
        #expect(try assess(
            context: makeContext(commitments: [optional]),
            observations: [old]
        ).level == .none)
    }

    @Test("Incomplete required/minimum evidence stays typed and fail-closed")
    func incompletePlanningEvidence() throws {
        let required = try projectCommitment(strength: .required)
        let context = try makeContext(
            commitments: [required],
            requiredCompleteness: .incomplete(
                missingDemandWorkItemIDs: [WorkItemID(rawValue: "missing")],
                unknownTargetCommitmentIDs: []
            )
        )
        let result = try assess(context: context, observations: [])
        #expect(result.level == .replanRequired)
        #expect(result.reasons.contains(.planningEvidenceIncomplete(commitmentID: nil)))
    }

    @Test("A minimum no remaining day can hold cannot be recovered and is no evidence gap")
    func minimumShortOfDays() throws {
        let commitment = try projectCommitment(
            strength: .intended,
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(3))
            ))
        )
        let context = try makeContext(
            commitments: [commitment],
            minimumPressure: .atRisk,
            minimumDayShortfalls: [RoutineDayShortfall(
                commitmentID: commitment.id,
                occurrences: try PlanningOccurrenceCount(1)
            )]
        )

        let result = try assess(context: context, observations: [])

        #expect(result.level == .replanRequired)
        #expect(result.reasons.contains(.minimumCoverageLost(
            commitmentID: commitment.id,
            feasibility: .infeasible
        )))
    }

    private var asOf: Date { Phase6BTestSupport.now }

    private func date(_ minutes: Int) -> Date {
        asOf.addingTimeInterval(Double(minutes) * 60)
    }

    private func duration(_ minutes: Int) throws -> TargetAmount {
        .duration(try PlanningDuration(minutes: minutes))
    }

    private func band(_ minimum: Int, _ desired: Int) throws -> AllocationTargetIntent {
        .band(try AllocationTargetBand(
            minimum: duration(minimum),
            desired: duration(desired)
        ))
    }

    private func projectCommitment(
        strength: CommitmentStrength,
        role: CommitmentRole = .maintain,
        target: AllocationTargetIntent = .none,
        realized: TargetAmount? = nil,
        scheduled: TargetAmount? = nil
    ) throws -> ResolvedCommitment {
        ResolvedCommitment(
            id: CommitmentResolver.commitmentID(for: .projectStep(projectStepID: uuid(11))),
            source: .projectStep(projectStepID: uuid(11)),
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: .weekly,
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: realized ?? target.desired.map { TargetAmount.zero(kind: $0.kind) },
                alreadyScheduled: scheduled ?? target.desired.map { TargetAmount.zero(kind: $0.kind) }
            )
        )
    }

    private func makeContext(
        commitments: [ResolvedCommitment] = [],
        items: [PlanningWorkItem] = [],
        requiredPressure: PressureLevel = .normal,
        minimumPressure: PressureLevel = .normal,
        desiredPressure: PressureLevel = .normal,
        requiredCompleteness: PressureCompleteness = .complete,
        minimumDayShortfalls: [RoutineDayShortfall] = []
    ) throws -> PlanningContext {
        let pressure = TemporalPressure(
            profiles: [
                PressureProfile(
                    scope: .requiredOnly,
                    level: requiredPressure,
                    checkpoints: [],
                    completeness: requiredCompleteness
                ),
                PressureProfile(
                    scope: .committedMinimums,
                    level: minimumPressure,
                    checkpoints: [],
                    completeness: .complete,
                    routineDayShortfalls: minimumDayShortfalls
                ),
                PressureProfile(
                    scope: .desiredPlan,
                    level: desiredPressure,
                    checkpoints: [],
                    completeness: .complete
                ),
            ],
            bottlenecks: []
        )
        return PlanningContext(
            revision: revision,
            now: asOf,
            horizon: DateInterval(start: date(-720), end: date(7 * 24 * 60)),
            commitments: commitments.sorted { $0.id < $1.id },
            workGraph: try WorkGraph(items: items),
            resources: ResourceModel(
                horizon: try PlanningTimeInterval(
                    start: date(-720),
                    end: date(7 * 24 * 60)
                ),
                windows: [ResourceWindow(
                    interval: try PlanningTimeInterval(
                        start: date(-720),
                        end: date(7 * 24 * 60)
                    ),
                    kind: .allocatable
                )],
                existingBlocks: []
            ),
            demandEstimates: [],
            timeState: PlanningTimeState(
                temporalPressure: pressure,
                sustainabilityState: SustainabilityState(
                    level: .unknown,
                    evidence: [.insufficientEvidence],
                    confidence: .low
                ),
                allocationAlignment: try AllocationAlignmentEvaluator().evaluate(
                    commitments: commitments
                )
            )
        )
    }

    private func observation(
        evidence: ExecutionEvidenceSummary,
        completion: CompletionEvidence,
        startDeviation: Int? = nil,
        durationDeviation: Int? = nil,
        plannedStart: Int = -120,
        plannedEnd: Int = -60
    ) -> PlanExecutionObservation {
        let planned = PlanningDuration.zero
        return PlanExecutionObservation(
            scheduledBlockID: uuid(1),
            source: .project(projectID: uuid(10), projectStepID: uuid(11)),
            plannedInterval: DateInterval(
                start: date(plannedStart),
                end: date(plannedEnd)
            ),
            plannedDuration: planned,
            executionEvidence: evidence,
            timing: startDeviation.map { value in
                ExecutionTimingObservation(
                    earliestObservedStart: date(plannedStart + value),
                    latestObservedEnd: date(plannedEnd + value),
                    observedSpan: planned,
                    startDeviation: TimeSlack(minutes: value),
                    endDeviation: TimeSlack(minutes: value)
                )
            },
            duration: durationDeviation.map { value in
                ExecutionDurationObservation(
                    planned: planned,
                    observed: (try? PlanningDuration(minutes: max(0, value))) ?? .zero,
                    deviation: TimeSlack(minutes: value)
                )
            },
            completion: completion,
            observedAsOf: asOf
        )
    }

    private func explicitlyNotExecuted(
        plannedStart: Int = -120,
        plannedEnd: Int = -60
    ) -> PlanExecutionObservation {
        observation(
            evidence: .explicitlyNotExecuted(.init(
                recordID: uuid(90), source: .manualDuration
            )),
            completion: .explicitlyNotExecuted(recordID: uuid(90)),
            plannedStart: plannedStart,
            plannedEnd: plannedEnd
        )
    }

    private func missWithDuration(minutes: Int) -> PlanExecutionObservation {
        let start = -minutes - 60
        return explicitlyNotExecuted(plannedStart: start, plannedEnd: -60)
    }

    private func conflictingObservation() -> PlanExecutionObservation {
        observation(
            evidence: .conflicting(.init(
                recordIDs: [uuid(90), uuid(91)],
                sources: [
                    .record(id: uuid(90), source: .manualDuration),
                    .record(id: uuid(91), source: .manualDuration),
                ]
            )),
            completion: .unknown
        )
    }

    private func observedEvidence(ongoing: Bool = false) -> ExecutionEvidenceSummary {
        .observed(.init(
            recordID: uuid(90),
            sources: [.record(id: uuid(90), source: .manualDuration)],
            normalizedIntervals: [],
            isOngoing: ongoing
        ))
    }

    private func observationSet(
        _ values: [PlanExecutionObservation]
    ) -> PlanExecutionObservationSet {
        PlanExecutionObservationSet(
            revision: revision,
            asOf: asOf,
            observations: values,
            unlinkedEvidence: [],
            diagnostics: []
        )
    }

    private func healthy() -> CurrentPlanHealth {
        CurrentPlanHealth(
            basedOnRevision: revision,
            evaluatedAsOf: asOf,
            issues: []
        )
    }

    private func assess(
        context: PlanningContext,
        observations: [PlanExecutionObservation]
    ) throws -> ReplanNeedAssessment {
        try evaluator.evaluate(
            context: context,
            observations: observationSet(observations),
            planHealth: healthy(),
            scope: try evaluationScope(),
            asOf: asOf
        )
    }

    private func planHealth(
        blocks: [PlanningSnapshotScheduledBlock],
        context: PlanningContext,
        lifeAreas: [PlanningSnapshotLifeArea] = [],
        standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem] = []
    ) throws -> CurrentPlanHealth {
        try healthEvaluator.evaluate(
            snapshot: makeSnapshot(
                blocks: blocks,
                lifeAreas: lifeAreas,
                standaloneWorkItems: standaloneWorkItems
            ),
            context: context,
            observations: observationSet([]),
            asOf: asOf
        )
    }

    private func healthAssessment(
        blocks: [PlanningSnapshotScheduledBlock]
    ) throws -> ReplanNeedAssessment {
        let context = try makeContext()
        let health = try planHealth(blocks: blocks, context: context)
        return try evaluator.evaluate(
            context: context,
            observations: observationSet([]),
            planHealth: health,
            scope: try evaluationScope(),
            asOf: asOf
        )
    }

    private func makeSnapshot(
        blocks: [PlanningSnapshotScheduledBlock],
        lifeAreas: [PlanningSnapshotLifeArea] = [],
        standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem] = []
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: asOf,
            horizon: DateInterval(start: date(-720), end: date(7 * 24 * 60)),
            revision: revision,
            lifeAreas: lifeAreas,
            projects: [],
            projectSteps: [],
            standaloneWorkItems: standaloneWorkItems,
            routines: [],
            scheduledBlocks: blocks,
            executions: [],
            externalEvents: [],
            intentInputs: []
        )
    }

    private func evaluationScope() throws -> PlanningRevisionScope {
        try PlanningRevisionScope(
            referenceNow: asOf,
            horizon: DateInterval(start: date(-720), end: date(7 * 24 * 60)),
            evidenceStart: date(-720),
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
    }

    private func block(
        _ suffix: Int,
        kind: ScheduledBlockKind = .flexibleWork,
        start: Int,
        end: Int,
        approval: ScheduleApprovalSource = .planningProposal,
        constraint: ScheduleConstraint = .flexible,
        locked: Bool = false,
        projectID: UUID? = nil,
        stepID: UUID? = nil,
        routineID: UUID? = nil
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: uuid(suffix),
            kind: kind,
            planState: .planned,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: approval,
            plannedStart: date(start),
            plannedEnd: date(end),
            estimatedMinutes: end - start,
            timeZoneIdentifier: nil,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: locked,
            blocksPlanning: true,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: projectID,
            projectStepID: stepID,
            routineID: routineID
        )
    }

    private func projectBlock(
        _ suffix: Int,
        projectID: UUID,
        stepID: UUID,
        start: Int,
        end: Int
    ) -> PlanningSnapshotScheduledBlock {
        block(
            suffix,
            kind: .projectStepWork,
            start: start,
            end: end,
            projectID: projectID,
            stepID: stepID
        )
    }

    private func workItem(
        _ suffix: Int,
        commitment: ResolvedCommitment,
        projectID: UUID,
        stepID: UUID,
        dependencies: Set<WorkItemID> = []
    ) -> PlanningWorkItem {
        PlanningWorkItem(
            id: WorkItemID(rawValue: "work:\(suffix)"),
            commitmentID: commitment.id,
            source: .projectStep(projectID: projectID, stepID: stepID),
            kind: .normal,
            dependencies: dependencies,
            divisibility: .atomic,
            executionConstraint: .unconstrained
        )
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(
            format: "00000000-0000-0000-0000-%012d",
            70_000 + suffix
        ))!
    }
}
