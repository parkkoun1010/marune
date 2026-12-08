import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 7G final E2E and serialized Reality closure")
struct Phase7GFinalE2EValidationTests {
    @Test("G26 exact consent chain reaches fresh calibrated planning without authority leakage")
    func goldenRevisionAndConsentLoop() async throws {
        let fixture = try Phase7GStoreFixture()
        let initial = try await fixture.snapshotBinding()
        let initialCapture = try fixture.capture()
        let intentDraft = try fixture.intentDraft(
            style: .persistentRequired,
            binding: initial
        )

        let intentResult = try await IntentConfirmationService(
            store: fixture.owner
        ).confirm(draft: intentDraft)
        #expect(intentResult.inserted == 1)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.map(\.eventKind)
            == [.confirmedIntentBatchApplied])
        let afterIntent = try await fixture.snapshotBinding()
        #expect(afterIntent.snapshot.revision != initial.snapshot.revision)
        #expect(try fixture.capture().scheduledBlockCount == initialCapture.scheduledBlockCount)

        let proposal = try await fixture.proposal(transientRequired: false)
        let beforeApproval = try fixture.capture()
        let applyResult = try await fixture.apply(proposal)
        guard case .applied(let applySuccess) = applyResult else {
            Issue.record("Expected exact schedule approval to apply")
            return
        }
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.map(\.eventKind)
            == [.scheduleProposalApplied, .confirmedIntentBatchApplied])
        #expect(applySuccess.previousRevision == proposal.revision)
        #expect(try fixture.capture().scheduledBlockCount
            == beforeApproval.scheduledBlockCount + proposal.scheduleCandidates.count)

        let confirmation = try await fixture.executionConfirmation()
        let beforeExecution = try fixture.capture()
        let executionResult = try await ExecutionOutcomeConfirmationService(
            store: fixture.owner
        ).confirm(confirmation)
        guard case .confirmed(_, let previous, let executionRevision) = executionResult else {
            Issue.record("Expected explicit notDone evidence")
            return
        }
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.map(\.eventKind)
            == [
                .executionOutcomeMutationApplied,
                .scheduleProposalApplied,
                .confirmedIntentBatchApplied,
            ])
        #expect(previous == confirmation.basedOnRevision)
        #expect(executionRevision != previous)
        #expect(try fixture.capture().executionRecordCount
            == beforeExecution.executionRecordCount + 1)

        let feedbackBefore = try fixture.capture()
        let feedback = try await ExecutionFeedbackPipeline(
            contextBuilder: fixture.contextBuilder()
        ).evaluate(request: ExecutionFeedbackRequest(
            planningRequest: fixture.planningRequest(transientRequired: false),
            triggerSource: .executionFinalized
        ))
        #expect(feedback.build.context.revision == executionRevision)
        #expect(feedback.observations.observations.contains {
            $0.scheduledBlockID == fixture.executionBlockID
                && $0.completion.isExplicitlyNotExecuted
        })
        #expect(try fixture.capture() == feedbackBefore)

        let suggestion = try await fixture.calibrationSuggestion()
        #expect(suggestion.currentDuration.minutes == 120)
        #expect(suggestion.suggestedDuration.minutes == 186)
        let calibrationResult = try await fixture.apply(suggestion)
        guard case .applied(let calibrationPrevious, let calibrationRevision)
                = calibrationResult else {
            Issue.record("Expected exact calibration approval to apply")
            return
        }
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.map(\.eventKind)
            == [
                .durationCalibrationApplied,
                .executionOutcomeMutationApplied,
                .scheduleProposalApplied,
                .confirmedIntentBatchApplied,
            ])
        #expect(calibrationPrevious == suggestion.basedOnPlanningRevision)
        #expect(calibrationRevision != calibrationPrevious)
        #expect(try fixture.capture().routineNormalMinutes == 186)

        let nextStart = fixture.horizon.end
        let nextHorizon = DateInterval(
            start: nextStart,
            end: fixture.calendar.date(byAdding: .day, value: 7, to: nextStart)!
        )
        let freshSnapshot = try await PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        ).makeSnapshot(
            now: nextStart.addingTimeInterval(3_600),
            horizon: nextHorizon
        )
        let freshCommitments = try CommitmentResolver(
            calendar: fixture.calendar
        ).resolve(snapshot: freshSnapshot)
        let freshGraph = try WorkGraphResolver(
            calendar: fixture.calendar
        ).resolve(snapshot: freshSnapshot, commitments: freshCommitments)
        let freshDemand = try DemandEstimator().estimate(
            workGraph: freshGraph,
            snapshot: freshSnapshot,
            commitments: freshCommitments
        )
        let routineItems = freshGraph.items.filter {
            if case .routineOccurrence(let id, _, _) = $0.source {
                return id == fixture.routineID
            }
            return false
        }
        #expect(!routineItems.isEmpty)
        let routineItemIDs = Set(routineItems.map(\.id))
        let routineDemand = freshDemand.filter {
            routineItemIDs.contains($0.workItemID)
        }
        #expect(!routineDemand.isEmpty)
        #expect(routineDemand.allSatisfy {
            $0.nominalDuration.minutes == 186
                && $0.planningDuration.minutes == 186
                && $0.evidence.contains(.routineNormalEstimate(
                    routineID: fixture.routineID,
                    minutes: 186
                ))
        })
        #expect(try fixture.capture().confirmedIntentCount == 1)
    }

    @Test("I/E/S/C six-pair matrix rejects every second old-Reality consent")
    func fourWriteDeterministicInterleavingMatrix() async throws {
        let pairs: [(Phase7GWriteKind, Phase7GWriteKind)] = [
            (.intent, .execution),
            (.intent, .schedule),
            (.intent, .calibration),
            (.execution, .schedule),
            (.execution, .calibration),
            (.schedule, .calibration),
        ]

        // Both serial orders are explicit deterministic interleavings. Two
        // fresh repetitions per order protect against hidden source ordering.
        for (lhs, rhs) in pairs {
            for (first, second) in [(lhs, rhs), (rhs, lhs)] {
                for _ in 0 ..< 2 {
                    let fixture = try Phase7GStoreFixture()
                    let prepared = try await fixture.preparedWrites()
                    let before = try fixture.capture()

                    #expect(try await fixture.perform(first, prepared: prepared) == .applied)
                    let afterFirst = try fixture.capture()
                    try fixture.expectOnly(first, changed: before, to: afterFirst, prepared: prepared)

                    #expect(try await fixture.perform(second, prepared: prepared) == .stale)
                    #expect(try fixture.capture() == afterFirst)
                }
            }
        }
    }

#if !MARUNE_CONTROLLED_VALIDATION_TESTS
    @Test("Phase 7G static audit preserves four consent and write boundaries")
    func staticArchitectureAudit() throws {
        let root = #filePath.replacingOccurrences(
            of: "MaruneTests/Phase7GFinalE2EValidationTests.swift",
            with: "Marune"
        )
        let forbidden = [
            "productivityScore", "adherenceScore", "complianceRate",
            "executionScore", "planningHealthScore", "replanScore",
            "overallScore", "weightedScore", "priorityScore",
            "autoTargetAdjustment", "applyAllCalibrations", "autoApply",
            "planAndApply", "backgroundPlanning", "procrastination",
            "motivationScore", "userPerformance",
        ]
        let planningFiles = try FileManager.default.subpathsOfDirectory(atPath: root)
            .filter { $0.hasSuffix(".swift") }
        let production = try planningFiles.map {
            try String(contentsOfFile: root + "/" + $0, encoding: .utf8)
        }.joined(separator: "\n")
        for token in forbidden {
            #expect(!production.localizedCaseInsensitiveContains(token))
        }

        let iruRoot = root + "/AppCore/Planning/Iru"
        let iru = try FileManager.default.contentsOfDirectory(atPath: iruRoot)
            .filter { $0.hasSuffix(".swift") }
            .map { try String(contentsOfFile: iruRoot + "/" + $0, encoding: .utf8) }
            .joined(separator: "\n")
        for forbiddenAuthority in [
            "ScheduleStoreActor", "PlanningApplyService",
            "ExecutionOutcomeConfirmationService", "DurationCalibrationApplyService",
        ] {
            #expect(!iru.contains(forbiddenAuthority))
        }

        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
        #expect(AllocationPolicyEngine.maximumPlanBranches == 128)
        #expect(SchedulePlacementEngine.maximumExploredStates == 20_000)
        #expect(SchedulePlacementEngine.maximumPlacementCandidates == 64)
    }
#endif
}

private enum Phase7GWriteKind: String, CaseIterable, Sendable {
    case intent
    case execution
    case schedule
    case calibration
}

private enum Phase7GWriteOutcome: Equatable, Sendable {
    case applied
    case stale
}

private struct Phase7GPreparedWrites: Sendable {
    let intent: ConfirmedIntentConfirmationDraft
    let execution: ExecutionOutcomeConfirmation
    let proposal: PlanningProposal
    let calibration: DurationCalibrationSuggestion
}

private struct Phase7GSnapshotBinding: Sendable {
    let scope: PlanningRevisionScope
    let snapshot: PlanningSnapshot
}

private struct Phase7GStoreCapture: Equatable {
    let confirmedIntentCount: Int
    let executionRecordCount: Int
    let scheduledBlockCount: Int
    let projectWorkBlockCount: Int
    let routineOccurrenceCount: Int
    let projectStepEstimatedMinutes: Int
    let routineNormalMinutes: Int
    let trustOrdinals: [Int64]
}

@MainActor
private final class Phase7GStoreFixture {
    enum IntentStyle { case persistentRequired, boundedDesired }

    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let calendar: Calendar
    let now: Date
    let horizon: DateInterval
    let projectID = Phase7GStoreFixture.id(7_901)
    let stepID = Phase7GStoreFixture.id(7_902)
    let routineID = Phase7GStoreFixture.id(7_903)
    let executionBlockID = Phase7GStoreFixture.id(7_904)
    private let availability: [PlanningTimeInterval]

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        self.calendar = calendar
        now = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026, month: 8, day: 19, hour: 15
        ))!
        let start = calendar.startOfDay(for: now)
        horizon = DateInterval(
            start: start,
            end: calendar.date(byAdding: .day, value: 7, to: start)!
        )
        availability = [try PlanningTimeInterval(
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(12 * 3_600)
        )]
        persistence = try PersistenceController.preview()
        owner = persistence.planningOwner

        let context = persistence.container.mainContext
        let createdAt = now.addingTimeInterval(-30 * 86_400)
        let area = LifeArea(
            name: "Phase 7G Area",
            createdAt: createdAt,
            updatedAt: createdAt
        )
        let project = Project(
            id: projectID,
            title: "Phase 7G Project",
            deadline: horizon.end,
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: createdAt
        )
        let step = ProjectStep(
            id: stepID,
            title: "Phase 7G Step",
            status: .notStarted,
            estimatedMinutes: 60,
            project: project,
            createdAt: createdAt
        )
        let routine = Routine(
            id: routineID,
            title: "Phase 7G Routine",
            paceState: .maintenance,
            normalMinutes: 120,
            reducedMinutes: 90,
            minimumMinutes: 60,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            createdAt: createdAt
        )
        context.insert(area)
        context.insert(project)
        context.insert(step)
        context.insert(routine)

        for (ordinal, minutes) in [180, 192, 186].enumerated() {
            let start = calendar.date(from: DateComponents(
                timeZone: calendar.timeZone,
                year: 2026, month: 8, day: 11 + ordinal, hour: 10
            ))!
            let blockID = Self.id(7_910 + ordinal)
            let block = ScheduledBlock(
                id: blockID,
                title: "Historical routine",
                kind: .routineOccurrence,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(7_200),
                estimatedMinutes: 120,
                timeZoneIdentifier: calendar.timeZone.identifier,
                blocksPlanning: true,
                approvedAt: createdAt,
                createdAt: createdAt
            )
            context.insert(block)
            context.insert(RoutineOccurrence(
                routineIDSnapshot: routineID,
                titleSnapshot: routine.title,
                durationVariant: .normal,
                plannedMinutesSnapshot: 120,
                generationKey: "phase7g-\(ordinal)",
                routine: routine,
                scheduledBlock: block,
                createdAt: createdAt
            ))
            context.insert(ExecutionRecord(
                id: Self.id(7_920 + ordinal),
                executionState: .completed,
                source: .manualDuration,
                scheduledBlockIDSnapshot: blockID,
                actualStart: start,
                actualEnd: start.addingTimeInterval(Double(minutes * 60)),
                actualDurationSeconds: minutes * 60,
                titleSnapshot: block.title,
                originKind: block.kind,
                routineIDSnapshot: routineID,
                plannedStartSnapshot: block.plannedStart,
                plannedEndSnapshot: block.plannedEnd,
                durationVariant: .normal,
                finalizedAt: start.addingTimeInterval(Double(minutes * 60)),
                scheduledBlock: block,
                createdAt: start
            ))
        }

        let executionStart = now.addingTimeInterval(-7_200)
        let executionBlock = ScheduledBlock(
            id: executionBlockID,
            title: "Past required work",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: executionStart,
            plannedEnd: executionStart.addingTimeInterval(3_600),
            estimatedMinutes: 60,
            timeZoneIdentifier: calendar.timeZone.identifier,
            deadline: project.deadline,
            blocksPlanning: true,
            approvedAt: createdAt,
            createdAt: createdAt
        )
        context.insert(executionBlock)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: projectID,
            projectStepIDSnapshot: stepID,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 60,
            projectStep: step,
            scheduledBlock: executionBlock,
            createdAt: createdAt
        ))
        try context.save()
    }

    func contextBuilder() -> Phase6GStoreContextBuilder {
        Phase6GStoreContextBuilder(
            store: owner,
            calendar: calendar,
            availability: availability
        )
    }

    func planningRequest(transientRequired: Bool) -> PlanningRequest {
        PlanningRequest(
            now: now,
            horizon: horizon,
            intentEvidence: transientRequired ? [requiredIntentEvidence()] : []
        )
    }

    func snapshotBinding() async throws -> Phase7GSnapshotBinding {
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let scope = try service.makeRevisionScope(now: now, horizon: horizon)
        return Phase7GSnapshotBinding(
            scope: scope,
            snapshot: try await service.makeSnapshot(scope: scope)
        )
    }

    func intentDraft(
        style: IntentStyle,
        binding: Phase7GSnapshotBinding
    ) throws -> ConfirmedIntentConfirmationDraft {
        let intent: ConfirmedCommitmentIntent
        switch style {
        case .persistentRequired:
            intent = try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .required,
                    role: .focus,
                    horizon: .until(horizon.end),
                    allocationTarget: .none
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
        case .boundedDesired:
            intent = try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .focus,
                    horizon: .weekly,
                    allocationTarget: .desired(.duration(
                        try PlanningDuration(minutes: 180)
                    ))
                ),
                intentSource: .horizonOverride,
                scope: .horizonOverride(horizon)
            )
        }
        return try ConfirmedIntentConfirmationDraft(
            intents: [intent],
            origin: .structuredUI,
            confirmedAt: now,
            basedOnRevision: binding.snapshot.revision,
            revisionScope: binding.scope
        )
    }

    func proposal(transientRequired: Bool) async throws -> PlanningProposal {
        let outcome = try await PlanningOrchestrator(
            contextBuilder: contextBuilder()
        ).plan(request: planningRequest(transientRequired: transientRequired))
        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary else {
            throw PlanningError.internalInvariantViolation("phase7gProposalMissing")
        }
        return proposal
    }

    func executionConfirmation() async throws -> ExecutionOutcomeConfirmation {
        let binding = try await snapshotBinding()
        let observations = try PlanExecutionObserver().observe(
            snapshot: binding.snapshot,
            asOf: now
        )
        let observation = try #require(observations.observations.first {
            $0.scheduledBlockID == executionBlockID
        })
        return ExecutionOutcomeConfirmation(
            scheduledBlockID: executionBlockID,
            basedOnRevision: binding.snapshot.revision,
            revisionScope: binding.scope,
            observationFingerprint: ExecutionObservationFingerprintGenerator.make(
                observation: observation
            ),
            outcome: .notDone,
            confirmedDuration: nil,
            confirmedAt: now
        )
    }

    func calibrationSuggestion() async throws -> DurationCalibrationSuggestion {
        let review = try await Phase7FReviewService(
            reader: owner,
            calendar: calendar
        ).makeReview(selection: .lastCompletedWeek, asOf: now)
        return try #require(review.calibrationSuggestions.first {
            $0.source == .routine(routineID)
        })
    }

    func preparedWrites() async throws -> Phase7GPreparedWrites {
        let proposal = try await proposal(transientRequired: true)
        let scope = try #require(proposal.revisionScope)
        let binding = Phase7GSnapshotBinding(
            scope: scope,
            snapshot: try await PlanningSnapshotService(
                sourceReader: owner,
                calendar: calendar
            ).makeSnapshot(scope: scope)
        )
        return Phase7GPreparedWrites(
            intent: try intentDraft(style: .boundedDesired, binding: binding),
            execution: try await executionConfirmation(),
            proposal: proposal,
            calibration: try await calibrationSuggestion()
        )
    }

    func apply(_ proposal: PlanningProposal) async throws -> PlanningApplyResult {
        try await PlanningApplyService(
            contextBuilder: contextBuilder(),
            writer: owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal, at: now)
        )
    }

    func apply(
        _ suggestion: DurationCalibrationSuggestion
    ) async throws -> DurationCalibrationApplyResult {
        try await DurationCalibrationApplyService(writer: owner).apply(
            suggestion: suggestion,
            approval: DurationCalibrationApproval(
                suggestionID: suggestion.id,
                source: suggestion.source,
                currentDuration: suggestion.currentDuration,
                suggestedDuration: suggestion.suggestedDuration,
                reviewRevision: suggestion.reviewRevision,
                basedOnPlanningRevision: suggestion.basedOnPlanningRevision,
                evidenceFingerprint: suggestion.evidenceFingerprint,
                sourceValueFingerprint: suggestion.sourceValueFingerprint,
                approvedAt: now
            )
        )
    }

    func perform(
        _ kind: Phase7GWriteKind,
        prepared: Phase7GPreparedWrites
    ) async throws -> Phase7GWriteOutcome {
        switch kind {
        case .intent:
            do {
                _ = try await IntentConfirmationService(store: owner).confirm(
                    draft: prepared.intent
                )
                return .applied
            } catch let error as ConfirmedIntentStoreError {
                guard case .stale = error else { throw error }
                return .stale
            }
        case .execution:
            let result = try await ExecutionOutcomeConfirmationService(
                store: owner
            ).confirm(prepared.execution)
            switch result {
            case .confirmed: return .applied
            case .stale: return .stale
            case .correctionRequired:
                throw PlanningError.internalInvariantViolation("phase7gUnexpectedCorrection")
            }
        case .schedule:
            do {
                guard case .applied = try await apply(prepared.proposal) else {
                    throw PlanningError.internalInvariantViolation("phase7gScheduleNoChange")
                }
                return .applied
            } catch let error as PlanningApplyError {
                guard case .staleProposal = error else { throw error }
                return .stale
            }
        case .calibration:
            switch try await apply(prepared.calibration) {
            case .applied: return .applied
            case .stale: return .stale
            case .unchanged:
                throw PlanningError.internalInvariantViolation("phase7gCalibrationNoChange")
            }
        }
    }

    func capture() throws -> Phase7GStoreCapture {
        let context = ModelContext(persistence.container)
        context.autosaveEnabled = false
        let step = try #require(try context.fetch(FetchDescriptor<ProjectStep>()).first {
            $0.id == stepID
        })
        let routine = try #require(try context.fetch(FetchDescriptor<Routine>()).first {
            $0.id == routineID
        })
        let trustRows = try context.fetch(FetchDescriptor<PlanningTrustEvent>(
            sortBy: [SortDescriptor(\.localOrdinal)]
        ))
        return Phase7GStoreCapture(
            confirmedIntentCount: try context.fetchCount(
                FetchDescriptor<ConfirmedPlanningIntent>()
            ),
            executionRecordCount: try context.fetchCount(FetchDescriptor<ExecutionRecord>()),
            scheduledBlockCount: try context.fetchCount(FetchDescriptor<ScheduledBlock>()),
            projectWorkBlockCount: try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()),
            routineOccurrenceCount: try context.fetchCount(FetchDescriptor<RoutineOccurrence>()),
            projectStepEstimatedMinutes: try #require(step.estimatedMinutes),
            routineNormalMinutes: try #require(routine.normalMinutes),
            trustOrdinals: trustRows.map(\.localOrdinal)
        )
    }

    func expectOnly(
        _ kind: Phase7GWriteKind,
        changed before: Phase7GStoreCapture,
        to after: Phase7GStoreCapture,
        prepared: Phase7GPreparedWrites
    ) throws {
        #expect(after.trustOrdinals.count == before.trustOrdinals.count + 1)
        #expect(Set(after.trustOrdinals).count == after.trustOrdinals.count)
        #expect(after.trustOrdinals.last == Int64(after.trustOrdinals.count))
        switch kind {
        case .intent:
            #expect(after.confirmedIntentCount == before.confirmedIntentCount + 1)
            #expect(after.executionRecordCount == before.executionRecordCount)
            #expect(after.scheduledBlockCount == before.scheduledBlockCount)
            #expect(after.routineNormalMinutes == before.routineNormalMinutes)
        case .execution:
            #expect(after.confirmedIntentCount == before.confirmedIntentCount)
            #expect(after.executionRecordCount == before.executionRecordCount + 1)
            #expect(after.scheduledBlockCount == before.scheduledBlockCount)
            #expect(after.routineNormalMinutes == before.routineNormalMinutes)
        case .schedule:
            let createCount = prepared.proposal.scheduleCandidates.count
            #expect(after.confirmedIntentCount == before.confirmedIntentCount)
            #expect(after.executionRecordCount == before.executionRecordCount)
            #expect(after.scheduledBlockCount == before.scheduledBlockCount + createCount)
            #expect(
                after.projectWorkBlockCount + after.routineOccurrenceCount
                    == before.projectWorkBlockCount
                        + before.routineOccurrenceCount
                        + createCount
            )
            #expect(after.routineNormalMinutes == before.routineNormalMinutes)
        case .calibration:
            #expect(after.confirmedIntentCount == before.confirmedIntentCount)
            #expect(after.executionRecordCount == before.executionRecordCount)
            #expect(after.scheduledBlockCount == before.scheduledBlockCount)
            #expect(after.routineNormalMinutes == prepared.calibration.suggestedDuration.minutes)
        }
        #expect(after.projectStepEstimatedMinutes == before.projectStepEstimatedMinutes)
        if kind != .schedule {
            #expect(after.projectWorkBlockCount == before.projectWorkBlockCount)
            #expect(after.routineOccurrenceCount == before.routineOccurrenceCount)
        }
    }

    private func requiredIntentEvidence() -> PlanningIntentEvidence {
        .confirmed(try! ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: projectID),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(horizon.end),
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        ))
    }

    private static func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }
}

private extension CompletionEvidence {
    var isExplicitlyNotExecuted: Bool {
        if case .explicitlyNotExecuted = self { return true }
        return false
    }
}
