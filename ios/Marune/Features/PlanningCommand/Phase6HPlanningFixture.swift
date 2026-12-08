#if DEBUG
import Foundation
import SwiftUI

enum Phase6HPlanningFixture {
    struct Bundle {
        let dataSource: PlanningCommandDataSource
        let calendar: Calendar
        let now: Date
    }

    static func makeBundle(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bundle {
        let scenario = Phase6HFixtureScenario(arguments: arguments)
        let fixture = try! Phase6HFixtureValues()
        let source = Phase6HFixtureSource(
            scenario: scenario,
            fixture: fixture,
            slowApply: arguments.contains("-phase6hSlowApply"),
            reviewStale: arguments.contains("-phase7fCalibrationStale"),
            reviewVariant: Phase7FReviewFixtureVariant(arguments: arguments),
            manyWorkRows: arguments.contains("-phase8ca1ManyWorkRows")
        )
        return Bundle(dataSource: source.dataSource, calendar: fixture.calendar, now: fixture.now)
    }

    @MainActor
    static func makeView() -> some View {
        let arguments = ProcessInfo.processInfo.arguments
        let bundle = makeBundle(arguments: arguments)
        return NavigationStack {
            PlanningCommandView(
                dataSource: bundle.dataSource,
                interpreter: DeterministicIruIntentInterpreter(),
                calendar: bundle.calendar,
                now: { bundle.now }
            )
        }
    }
}

private enum Phase7FReviewFixtureVariant: Sendable {
    case underestimate
    case overestimate
    case inconsistent

    init(arguments: [String]) {
        if arguments.contains("-phase7fCalibrationOverestimate") {
            self = .overestimate
        } else if arguments.contains("-phase7fCalibrationInconsistent") {
            self = .inconsistent
        } else {
            self = .underestimate
        }
    }
}

private enum Phase6HFixtureScenario: Sendable {
    case normal, intent, resolution, ambiguity, stale, edit, nothingToChange
    case phase7eSuggested, phase7eRequired, phase7eClarification
    case phase7eDeferred, phase7eResolution, phase7eStale, phase7eConflict
    case phase7eNoMaterial

    var isPhase7E: Bool {
        switch self {
        case .phase7eSuggested, .phase7eRequired, .phase7eClarification,
             .phase7eDeferred, .phase7eResolution, .phase7eStale, .phase7eConflict,
             .phase7eNoMaterial:
            true
        default:
            false
        }
    }

    init(arguments: [String]) {
        if arguments.contains("-phase7eSuggested") { self = .phase7eSuggested }
        else if arguments.contains("-phase7eRequired") { self = .phase7eRequired }
        else if arguments.contains("-phase7eClarification") { self = .phase7eClarification }
        else if arguments.contains("-phase7eDeferred") { self = .phase7eDeferred }
        else if arguments.contains("-phase7eResolution") { self = .phase7eResolution }
        else if arguments.contains("-phase7eStale") { self = .phase7eStale }
        else if arguments.contains("-phase7eConflict") { self = .phase7eConflict }
        else if arguments.contains("-phase7eNoMaterial") { self = .phase7eNoMaterial }
        else if arguments.contains("-phase6hResolution") { self = .resolution }
        else if arguments.contains("-phase6hAmbiguity") { self = .ambiguity }
        else if arguments.contains("-phase6hStale") { self = .stale }
        else if arguments.contains("-phase6hIntent") { self = .intent }
        else if arguments.contains("-phase6hEdit") { self = .edit }
        else if arguments.contains("-phase6hNothingToChange") { self = .nothingToChange }
        else { self = .normal }
    }
}

private actor Phase6HFixtureSource {
    let scenario: Phase6HFixtureScenario
    let fixture: Phase6HFixtureValues
    let slowApply: Bool
    let reviewStale: Bool
    let reviewVariant: Phase7FReviewFixtureVariant
    /// More routines and projects than a card shows, for the 모두 보기 screens.
    let manyWorkRows: Bool
    private var planningCount = 0
    private var feedbackCount = 0
    private var confirmationCount = 0
    private var calibrationApplied = false
    /// What the weekly list stored this week, by item (step 1 S5): the list reads it back, and a
    /// count stored for 운동 puts that many 운동 in the proposal.
    private var storedWeekValues: [CommitmentSource: ConfirmedCommitmentIntent] = [:]
    /// 예상 시간 changed from the list, by task.
    private var estimates: [UUID: Int?] = [:]

    init(
        scenario: Phase6HFixtureScenario,
        fixture: Phase6HFixtureValues,
        slowApply: Bool,
        reviewStale: Bool,
        reviewVariant: Phase7FReviewFixtureVariant,
        manyWorkRows: Bool = false
    ) {
        self.manyWorkRows = manyWorkRows
        self.scenario = scenario
        self.fixture = fixture
        self.slowApply = slowApply
        self.reviewStale = reviewStale
        self.reviewVariant = reviewVariant
    }

    nonisolated var dataSource: PlanningCommandDataSource {
        PlanningCommandDataSource(
            load: { _ in self.fixture.loaded },
            confirm: { draft in await self.confirm(draft) },
            plan: { _ in await self.nextOutcome() },
            apply: { proposal, approval in
                try await self.apply(proposal: proposal, approval: approval)
            },
            executionFeedback: scenario.isPhase7E
                ? ExecutionFeedbackCommandDataSource(
                    evaluate: { request in
                        await self.feedbackCycle(request: request)
                    },
                    isCurrent: { scope, revision in
                        await self.feedbackIsCurrent(scope: scope, revision: revision)
                    },
                    confirm: { confirmation in
                        await self.confirmExecution(confirmation)
                    }
                ) : nil,
            review: ReviewCommandDataSource(
                load: { selection, asOf in
                    await self.review(selection: selection, asOf: asOf)
                },
                apply: { suggestion, approval in
                    try await self.applyCalibration(suggestion, approval: approval)
                },
                // Week 1 is said to have no area time, so stepping back from the current week
                // skips it and lands on week 2, and the stepper has a week to skip. A month is
                // skipped the same way (June), the quarter and the half have one earlier period,
                // and the year has none.
                periodsWithAreaTime: { _ in
                    [.week: [2, 4], .month: [1, 3], .quarter: [1], .half: [1], .year: []]
                }
            ),
            weeklyPlanList: { now in await self.weeklyPlanList(now: now) },
            saveEstimate: { id, minutes, _ in await self.saveEstimate(id: id, minutes: minutes) }
        )
    }

    private func weeklyPlanList(now: Date) -> WeeklyPlanListSource {
        fixture.weeklyPlanList(
            now: now,
            intents: Array(storedWeekValues.values),
            estimates: estimates
        )
    }

    private func saveEstimate(id: UUID, minutes: Int?) {
        estimates[id] = minutes
    }

    /// Stores the list's values and clears for this week, as the store would.
    private func confirm(_ draft: ConfirmedIntentConfirmationDraft) -> ConfirmedIntentWriteResult {
        for intent in draft.intents {
            storedWeekValues[intent.commitmentSource] = intent
        }
        for key in draft.clears {
            storedWeekValues[key.source] = nil
        }
        return ConfirmedIntentWriteResult(
            inserted: draft.intents.count, updated: 0, deleted: draft.clears.count, unchanged: 0
        )
    }

    /// The count the list stored for 운동 this week, if any.
    private var storedExerciseCount: Int? {
        guard let target = storedWeekValues[.routine(routineID: fixture.routineID)]?.policy.allocationTarget,
              case .occurrences(let count)? = target.desired else { return nil }
        return count.value
    }

    private func review(
        selection: ReviewPeriodSelection,
        asOf: Date
    ) -> ReviewSnapshot {
        fixture.reviewSnapshot(
            selection: selection,
            asOf: asOf,
            includeCalibration: !calibrationApplied,
            variant: reviewVariant,
            manyWorkRows: manyWorkRows
        )
    }

    private func applyCalibration(
        _ suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) throws -> DurationCalibrationApplyResult {
        guard approval.suggestionID == suggestion.id,
              approval.source == suggestion.source,
              approval.currentDuration == suggestion.currentDuration,
              approval.suggestedDuration == suggestion.suggestedDuration,
              approval.reviewRevision == suggestion.reviewRevision,
              approval.basedOnPlanningRevision == suggestion.basedOnPlanningRevision,
              approval.evidenceFingerprint == suggestion.evidenceFingerprint,
              approval.sourceValueFingerprint == suggestion.sourceValueFingerprint else {
            throw DurationCalibrationApplyError.approvalMismatch
        }
        if reviewStale {
            return .stale(currentRevision: PlanningRevision(rawValue: "fixture-review-stale"))
        }
        calibrationApplied = true
        return .applied(
            previousRevision: suggestion.basedOnPlanningRevision,
            newRevision: PlanningRevision(rawValue: "fixture-review-calibrated")
        )
    }

    private func nextOutcome() -> PlanningOutcome {
        planningCount += 1
        return switch scenario {
        case .resolution where planningCount == 1:
            .resolutionRequired([
                ResolutionOption(
                    id: "missing-estimate",
                    kind: .provideMissingInformation,
                    workItemIDs: [fixture.workItemID],
                    placementFailures: [.missingDemand([fixture.workItemID])]
                ),
                ResolutionOption(id: "search-limit", kind: .searchLimitReached),
                ResolutionOption(id: "protected-time", kind: .allowProtectedTime),
            ])
        case .ambiguity where planningCount == 1:
            .proposals(fixture.ambiguousSet)
        case .nothingToChange:
            .proposals(fixture.unchangedSet)
        case .normal, .intent, .resolution, .ambiguity, .stale, .edit,
             .phase7eSuggested, .phase7eRequired, .phase7eClarification,
             .phase7eDeferred, .phase7eResolution, .phase7eStale, .phase7eConflict,
             .phase7eNoMaterial:
            .proposals(storedExerciseCount.flatMap { try? fixture.primarySet(exercise: $0) }
                ?? fixture.primarySet)
        }
    }

    private func feedbackCycle(
        request: ExecutionFeedbackRequest
    ) -> PlanningCommandExecutionFeedbackCycle {
        feedbackCount += 1
        let kind: Phase7EFixtureFeedbackKind
        if confirmationCount > 0 {
            kind = .suggested
        } else {
            kind = switch scenario {
            case .phase7eSuggested: .suggested
            case .phase7eRequired: .required
            case .phase7eClarification: .clarification
            case .phase7eDeferred: .deferred
            case .phase7eResolution: .resolution
            case .phase7eStale: .suggested
            case .phase7eConflict: .conflict
            case .phase7eNoMaterial: .noMaterial
            default: .quiet
            }
        }
        return fixture.feedbackCycle(kind: kind, trigger: request.triggerSource)
    }

    private func feedbackIsCurrent(
        scope: PlanningRevisionScope,
        revision: PlanningRevision
    ) -> Bool {
        _ = scope
        _ = revision
        return scenario != .phase7eStale
    }

    private func confirmExecution(
        _ confirmation: ExecutionOutcomeConfirmation
    ) -> ExecutionOutcomeConfirmationResult {
        confirmationCount += 1
        return .confirmed(
            record: fixture.executionRecord(
                state: confirmation.outcome.executionState,
                at: confirmation.confirmedAt
            ),
            previousRevision: confirmation.basedOnRevision,
            newRevision: PlanningRevision(rawValue: "fixture-phase7e-confirmed")
        )
    }

    private func apply(
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) async throws -> PlanningApplyResult {
        guard approval.proposalID == proposal.id,
              approval.revision == proposal.revision,
              approval.proposalFingerprint == PlanningProposalContentIdentity.make(proposal) else {
            throw PlanningApplyError.approvalMismatch
        }
        if slowApply {
            try await Task.sleep(for: .seconds(2))
        }
        if scenario == .stale {
            throw PlanningApplyError.staleProposal(
                proposal: proposal.revision,
                current: PlanningRevision(rawValue: "fixture-new-revision")
            )
        }
        return .applied(PlanningApplySuccess(
            proposalID: proposal.id,
            previousRevision: proposal.revision,
            newRevision: PlanningRevision(rawValue: "fixture-applied-revision"),
            createdBlockIDs: [UUID(uuidString: "00000000-0000-0000-0000-000000006899")!],
            movedBlockIDs: proposal.existingBlockChanges.map(\.blockID),
            appliedAt: approval.approvedAt
        ))
    }
}

private enum Phase7EFixtureFeedbackKind: Sendable {
    case quiet, suggested, required, clarification, deferred, resolution, conflict, noMaterial
}

private struct Phase6HFixtureValues: Sendable {
    let calendar: Calendar
    let now: Date
    let horizon: DateInterval
    let workItemID = WorkItemID(rawValue: "fixture-project-step")
    let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000006803")!
    let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000006801")!
    let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000006802")!
    let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000006805")!
    let commitmentID: CommitmentID
    /// 운동's commitment and its occurrences of the week, so a proposal can hold 운동.
    let exerciseCommitmentID: CommitmentID
    let loaded: PlanningCommandLoadedContext
    let primarySet: RankedProposalSet
    let ambiguousSet: RankedProposalSet
    let unchangedSet: RankedProposalSet
    private let primaryGrant: AllocationGrant
    private let primaryInterval: PlanningTimeInterval
    private let primaryChange: ExistingBlockChange
    private let alternative: PlanningProposal
    private let revision: PlanningRevision
    private let scope: PlanningRevisionScope
    private let timeState: PlanningTimeState

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        self.calendar = calendar
        now = calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 24, hour: 9
        ))!
        let start = calendar.startOfDay(for: now)
        horizon = DateInterval(
            start: start,
            end: calendar.date(byAdding: .day, value: 7, to: start)!
        )

        commitmentID = CommitmentID(rawValue: "project:\(projectID.uuidString.lowercased())")
        let target = AllocationTargetIntent.desired(.duration(
            try PlanningDuration(minutes: 180)
        ))
        let policy = CommitmentPolicy(
            strength: .intended,
            role: .focus,
            horizon: .weekly,
            allocationTarget: target
        )
        let commitment = ResolvedCommitment(
            id: commitmentID,
            source: .project(projectID: projectID),
            policy: policy,
            intentSource: .horizonOverride,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: .duration(.zero),
                alreadyScheduled: .duration(.zero)
            )
        )
        let item = PlanningWorkItem(
            id: workItemID,
            commitmentID: commitmentID,
            source: .projectStep(projectID: projectID, stepID: stepID),
            kind: .normal,
            dependencies: [],
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30)),
            executionConstraint: .unconstrained
        )
        exerciseCommitmentID = CommitmentID(rawValue: "routine:\(routineID.uuidString.lowercased())")
        let exerciseTarget = AllocationTargetIntent.desired(try .occurrences(3))
        let exerciseCommitment = ResolvedCommitment(
            id: exerciseCommitmentID,
            source: .routine(routineID: routineID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: exerciseTarget
            ),
            intentSource: .itemLevel,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: exerciseTarget,
                realized: try TargetAmount.occurrences(0),
                alreadyScheduled: try TargetAmount.occurrences(0)
            )
        )
        let weekIdentity = RoutineWeekIdentity(weekStart: start, calendar: calendar)
        let exerciseID = exerciseCommitment.id
        let exerciseRoutineID = routineID
        let exerciseItems = (0 ..< 7).map { ordinal in
            PlanningWorkItem(
                id: Self.exerciseItemID(ordinal),
                commitmentID: exerciseID,
                source: .routineOccurrence(routineID: exerciseRoutineID, weekIdentity: weekIdentity, ordinal: ordinal),
                kind: .normal,
                dependencies: [],
                divisibility: .atomic,
                executionConstraint: .unconstrained
            )
        }
        let graph = try WorkGraph(items: [item] + exerciseItems)
        let planningInterval = try PlanningTimeInterval(
            start: horizon.start,
            end: horizon.end
        )
        let resources = ResourceModel(
            horizon: planningInterval,
            windows: [ResourceWindow(interval: planningInterval, kind: .allocatable)],
            existingBlocks: []
        )
        let demand = DemandEstimate(
            workItemID: workItemID,
            nominalDuration: try PlanningDuration(minutes: 180),
            planningDuration: try PlanningDuration(minutes: 180),
            confidence: .high,
            evidence: [.projectStepEstimate(stepID: stepID, minutes: 180)]
        )
        let alignment = try AllocationAlignment(commitments: [
            CommitmentAlignment(resolvedCommitment: commitment),
            CommitmentAlignment(resolvedCommitment: exerciseCommitment),
        ])
        let pressure = TemporalPressure(
            profiles: [PressureScope.requiredOnly, .committedMinimums, .desiredPlan].map {
                PressureProfile(
                    scope: $0,
                    level: .normal,
                    checkpoints: [],
                    completeness: .complete
                )
            },
            bottlenecks: []
        )
        let timeState = PlanningTimeState(
            temporalPressure: pressure,
            sustainabilityState: SustainabilityState(
                level: .unknown,
                evidence: [.insufficientEvidence],
                confidence: .low
            ),
            allocationAlignment: alignment
        )
        let revision = PlanningRevision(rawValue: "fixture-phase6h-revision")
        let context = PlanningContext(
            revision: revision,
            now: now,
            horizon: horizon,
            commitments: [commitment, exerciseCommitment],
            workGraph: graph,
            resources: resources,
            demandEstimates: [demand],
            timeState: timeState
        )
        let scope = try PlanningRevisionScope(
            referenceNow: now,
            horizon: horizon,
            evidenceStart: horizon.start,
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
        let snapshot = PlanningSnapshot(
            capturedAt: now,
            horizon: horizon,
            revision: revision,
            projects: [PlanningSnapshotProject(
                id: projectID, status: .active, pace: .frontline,
                sortOrder: 0, deadline: horizon.end, lifeAreaID: nil
            )],
            projectSteps: [PlanningSnapshotProjectStep(
                id: stepID, projectID: projectID, status: .notStarted,
                estimatedMinutes: 180, isCritical: true, sortOrder: 0,
                completedAt: nil
            )],
            routines: [], scheduledBlocks: [], executions: [], externalEvents: [],
            intentInputs: []
        )
        let build = PlanningContextBuildResult(scope: scope, snapshot: snapshot, context: context)
        let existingStart = now.addingTimeInterval(60 * 60)
        let existingEnd = existingStart.addingTimeInterval(60 * 60)
        let reality = PlanningRealitySnapshot(
            referenceNow: now,
            timeZoneIdentifier: calendar.timeZone.identifier,
            calendarIdentifier: "gregorian",
            horizon: PlanningHorizon(
                concreteStart: now,
                concreteEnd: horizon.end,
                feasibilityEnd: horizon.end
            ),
            scheduledBlocks: [PlanningScheduledBlockSnapshot(
                id: blockID,
                displayTitle: "기존 집중 시간",
                kind: .projectStepWork,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: existingStart,
                plannedEnd: existingEnd,
                timeZoneIdentifier: calendar.timeZone.identifier,
                isAllDay: false,
                allDayStartDateKey: nil,
                allDayEndDateKey: nil,
                blocksPlanning: true,
                isUserLocked: false,
                deadline: nil,
                earliestStart: nil,
                latestEnd: nil,
                lifeAreaID: nil,
                activityCategoryID: nil,
                routineID: nil,
                projectStepID: stepID,
                updatedAt: now,
                estimatedMinutes: 60,
                moveSource: nil
            )],
            executions: [],
            projects: [PlanningProjectSnapshot(
                id: projectID,
                displayTitle: "취업 준비",
                status: .active,
                pace: .frontline,
                sortOrder: 0,
                deadline: horizon.end,
                lifeAreaID: nil,
                steps: [PlanningProjectStepSnapshot(
                    id: stepID,
                    displayTitle: "포트폴리오 정리",
                    status: .notStarted,
                    estimatedMinutes: 180,
                    sortOrder: 0,
                    updatedAt: now
                )],
                updatedAt: now
            )],
            routines: [PlanningRoutineSnapshot(
                id: routineID,
                displayTitle: "운동",
                pace: .maintenance,
                normalMinutes: 60,
                reducedMinutes: 60,
                minimumMinutes: 60,
                targetOccurrencesPerWeek: 3,
                sortOrder: 0,
                lifeAreaID: nil,
                activityCategoryID: nil,
                createdAt: now,
                updatedAt: now
            )]
        )
        loaded = PlanningCommandLoadedContext(build: build, reality: reality)

        let grant = AllocationGrant(
            commitmentID: commitmentID,
            workItemID: workItemID,
            tier: .focusDesired,
            amount: .duration(try PlanningDuration(minutes: 180)),
            scheduleCandidate: nil,
            reasons: [.advancesFocusDesired, .preservesProtectedTime]
        )
        let plan = AllocationPlan(grants: [grant], deficits: [], tradeoffs: [])
        let firstInterval = try PlanningTimeInterval(
            start: now.addingTimeInterval(3 * 60 * 60),
            end: now.addingTimeInterval(6 * 60 * 60)
        )
        let firstChange = ExistingBlockChange(
            blockID: blockID,
            before: try PlanningTimeInterval(start: existingStart, end: existingEnd),
            after: try PlanningTimeInterval(
                start: now.addingTimeInterval(7 * 60 * 60),
                end: now.addingTimeInterval(8 * 60 * 60)
            ),
            cost: .low
        )
        let first = try Self.proposal(
            revision: revision,
            scope: scope,
            plan: plan,
            commitmentID: commitmentID,
            workItemID: workItemID,
            interval: firstInterval,
            existingChange: firstChange,
            timeState: timeState
        )
        let second = try Self.proposal(
            revision: revision,
            scope: scope,
            plan: plan,
            commitmentID: commitmentID,
            workItemID: workItemID,
            interval: PlanningTimeInterval(
                start: now.addingTimeInterval(24 * 60 * 60),
                end: now.addingTimeInterval(27 * 60 * 60)
            ),
            existingChange: nil,
            timeState: timeState
        )
        primarySet = try RankedProposalSet(
            primary: first,
            alternatives: [second],
            ambiguity: nil
        )
        primaryGrant = grant
        primaryInterval = firstInterval
        primaryChange = firstChange
        alternative = second
        self.revision = revision
        self.scope = scope
        self.timeState = timeState
        ambiguousSet = try RankedProposalSet(
            primary: nil,
            alternatives: [first, second],
            ambiguity: .allocationPreferenceRequired([first.id, second.id])
        )
        unchangedSet = try RankedProposalSet(
            primary: PlanningProposal(
                id: PlanningProposalID(rawValue: "fixture-unchanged"),
                revision: first.revision,
                allocationPlan: AllocationPlan(
                    grants: [],
                    deficits: [AllocationDeficit(
                        commitmentID: first.scheduleCandidates[0].commitmentID,
                        tier: .focusDesired,
                        amount: first.scheduleCandidates[0].allocatedAmount,
                        failure: .allocationCapacityExhausted
                    )],
                    tradeoffs: []
                ),
                scheduleCandidates: [],
                reasons: [],
                validation: .valid,
                revisionScope: first.revisionScope
            ),
            alternatives: [],
            ambiguity: nil
        )
    }

    static func exerciseItemID(_ ordinal: Int) -> WorkItemID {
        WorkItemID(rawValue: "fixture-exercise-\(ordinal)")
    }

    /// The primary proposal with `count` 운동 added, one a day from tomorrow at 07:00, as the
    /// weekly list stored that count for 운동 (step 1 S5).
    func primarySet(exercise count: Int) throws -> RankedProposalSet {
        guard count > 0 else { return primarySet }
        let start = calendar.startOfDay(for: now)
        let exercise = try (0 ..< min(count, 7)).map { ordinal -> (grant: AllocationGrant, interval: PlanningTimeInterval) in
            let day = ordinal < 6
                ? calendar.date(byAdding: .day, value: ordinal + 1, to: start)!.addingTimeInterval(7 * 3_600)
                : start.addingTimeInterval(20 * 3_600)
            return (
                grant: AllocationGrant(
                    commitmentID: exerciseCommitmentID,
                    workItemID: Self.exerciseItemID(ordinal),
                    tier: .maintainDesired,
                    amount: try TargetAmount.occurrences(1),
                    scheduleCandidate: nil,
                    reasons: [.advancesMaintainDesired]
                ),
                interval: try PlanningTimeInterval(start: day, end: day.addingTimeInterval(3_600))
            )
        }
        let primary = try Self.proposal(
            revision: revision,
            scope: scope,
            placed: [(grant: primaryGrant, interval: primaryInterval)] + exercise,
            existingChange: primaryChange,
            timeState: timeState
        )
        return try RankedProposalSet(primary: primary, alternatives: [alternative], ambiguity: nil)
    }

    /// The weekly list of the fixture's week (step 1 S5): routines at each level, 쉬는 항목, a
    /// project with a begun task, a due one, one already placed, a later one, and 다른 할 일, a
    /// project on hold, and standalone tasks. `intents` are what the list stored this week.
    func weeklyPlanList(
        now: Date,
        intents: [ConfirmedCommitmentIntent],
        estimates: [UUID: Int?]
    ) -> WeeklyPlanListSource {
        func id(_ value: Int) -> UUID { Self.fixtureID(value) }
        func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        func due(_ month: Int, _ day: Int) -> WorkItemDeadline {
            (try? WorkItemDeadline.dateOnly(on: date(month, day), calendar: calendar)) ?? .none
        }
        let created = date(6, 1)
        let club = id(6_814)
        let area = id(6_824)
        func routine(
            _ value: UUID, _ title: String, _ pace: PaceState, _ target: Int, order: Int,
            rests: Bool = false, placed: Int = 0
        ) -> WeeklyPlanListSource.Routine {
            WeeklyPlanListSource.Routine(
                id: value, title: title, pace: pace, targetOccurrencesPerWeek: target,
                sortOrder: order, createdAt: created, restsWithProject: rests,
                placedThisWeek: placed
            )
        }
        func task(
            _ value: UUID, _ title: String, project: UUID?, minutes: Int?,
            deadline: WorkItemDeadline = .none, order: Int, begun: Bool = false,
            recorded: Int = 0, placed: Date? = nil
        ) -> WeeklyPlanListSource.Task {
            WeeklyPlanListSource.Task(
                id: value, title: title, projectID: project,
                lifeAreaID: project == nil ? area : nil,
                estimatedMinutes: estimates[value] ?? minutes,
                deadline: deadline, sortOrder: order, createdAt: created,
                isBegun: begun, recordedMinutes: recorded, placedStart: placed
            )
        }
        return WeeklyPlanListSource(
            now: now,
            week: PlanningWeek(calendar: calendar).overridePeriod(now: now),
            routines: [
                routine(routineID, "운동", .maintenance, 3, order: 0),
                routine(id(6_810), "영어 공부", .frontline, 4, order: 0, placed: 1),
                routine(id(6_811), "독서", .maintenance, 2, order: 1),
                routine(id(6_812), "명상", .dormant, 3, order: 0),
                routine(id(6_813), "밴드 연습", .frontline, 1, order: 1, rests: true),
            ],
            projects: [
                WeeklyPlanListSource.Project(
                    id: projectID, title: "취업 준비", classification: .maintenance,
                    deadline: nil, sortOrder: 0, createdAt: created
                ),
                WeeklyPlanListSource.Project(
                    id: club, title: "동아리", classification: .onHold,
                    deadline: date(9, 5), sortOrder: 0, createdAt: created
                ),
            ],
            tasks: [
                task(stepID, "포트폴리오 정리", project: projectID, minutes: 180, order: 0, begun: true, recorded: 60),
                task(id(6_815), "자기소개서", project: projectID, minutes: 60, deadline: due(8, 28), order: 1),
                task(id(6_816), "면접 준비", project: projectID, minutes: 90, deadline: due(9, 10), order: 2),
                task(id(6_817), "이력서 검토", project: projectID, minutes: 60, order: 3, placed: date(8, 27, 14)),
                task(id(6_818), "회사 조사", project: projectID, minutes: 90, order: 4),
                task(id(6_819), "추천서 부탁", project: projectID, minutes: nil, order: 5),
                task(id(6_820), "발표 준비", project: club, minutes: 60, deadline: due(8, 29), order: 0),
                task(id(6_821), "과제 제출", project: nil, minutes: 120, deadline: due(8, 26), order: 0),
                task(id(6_822), "은행 서류", project: nil, minutes: 30, deadline: due(9, 20), order: 1),
                task(id(6_823), "정리하기", project: nil, minutes: 45, order: 2),
            ],
            intents: intents
        )
    }

    func reviewSnapshot(
        selection: ReviewPeriodSelection,
        asOf: Date,
        includeCalibration: Bool,
        variant: Phase7FReviewFixtureVariant,
        manyWorkRows: Bool = false
    ) -> ReviewSnapshot {
        let period = try! ReviewPeriodResolver(calendar: calendar).resolve(
            selection,
            asOf: asOf
        )
        let reviewRevision = ReviewRevision(rawValue: [
            "fixture-phase7f-review",
            selection.identity,
            includeCalibration ? "calibration" : "applied",
        ].joined(separator: "|"))
        let durationBuckets = DurationReviewBuckets(
            planned: try! PlanningDuration(minutes: 300),
            completedActual: try! PlanningDuration(minutes: 150),
            partialActual: try! PlanningDuration(minutes: 30),
            explicitlyNotDonePlanned: try! PlanningDuration(minutes: 60),
            unknownPlanned: try! PlanningDuration(minutes: 60),
            conflictingPlanned: try! PlanningDuration(minutes: 60),
            ongoingObserved: try! PlanningDuration(minutes: 30)
        )
        // A target is a weekly number, so a month or a year has none, as in the real review.
        let projectTarget: ReviewTargetEvidence
        let projectCoverage: ReviewCoverage
        let routineTarget: ReviewTargetEvidence
        let routineCoverage: ReviewCoverage
        let routineDelta: ReviewTargetDelta?
        if selection.unit == .week {
            projectTarget = .exact(
                target: .desired(.duration(try! PlanningDuration(minutes: 180))),
                provenance: .exactBoundedIntent
            )
            projectCoverage = .duration(durationBuckets)
            routineTarget = .exact(
                target: .desired(try! .occurrences(3)),
                provenance: .unchangedRoutineFallback
            )
            routineCoverage = .occurrences(OccurrenceReviewBuckets(
                planned: 2,
                completed: 1,
                partial: 1,
                explicitlyNotDone: 0,
                unknown: 0,
                conflicting: 0,
                ongoing: 0
            ))
            routineDelta = ReviewTargetDelta(
                minimumDeficit: nil,
                desiredDeficit: try! .occurrences(2)
            )
        } else {
            projectTarget = .unavailable(.noHistoricallyExactTarget)
            projectCoverage = .factualOnly(durationBuckets)
            routineTarget = .unavailable(.noHistoricallyExactTarget)
            routineCoverage = .factualOnly(durationBuckets)
            routineDelta = nil
        }
        let projectSummary = CommitmentReviewSummary(
            source: .project(projectID),
            displayTitle: "취업 준비",
            targetEvidence: projectTarget,
            coverage: projectCoverage,
            targetDelta: nil,
            completeness: .incomplete
        )
        let routineSummary = CommitmentReviewSummary(
            source: .routine(routineID),
            displayTitle: "운동",
            targetEvidence: routineTarget,
            coverage: routineCoverage,
            targetDelta: routineDelta,
            completeness: selection.isCurrentPeriod ? .provisional : .exact
        )
        // The current week and the last one are the same six blocks, as the older review screen
        // has always had them. A week before those is a quieter one: two blocks, both done. A
        // longer period that is still running has those six and two more routine blocks, both
        // done, so its counts differ from the week's. A longer period that is over is the quiet one.
        let isQuiet = selection.unit == .week ? selection.periodsBack >= 2 : selection.periodsBack >= 1
        var facts: [PlanExecutionReviewFact]
        if isQuiet {
            facts = [
                reviewFact(ordinal: 0, title: "포트폴리오 정리", outcome: .completed, actual: 60, in: period),
                reviewFact(ordinal: 1, title: "운동", outcome: .completed, actual: 60, in: period),
            ]
        } else {
            facts = [
                reviewFact(ordinal: 0, title: "포트폴리오 정리", outcome: .completed, actual: 150, in: period),
                reviewFact(ordinal: 1, title: "포트폴리오 정리", outcome: .unknown, actual: nil, in: period),
                reviewFact(ordinal: 2, title: "포트폴리오 정리", outcome: .conflicting, actual: nil, in: period),
                reviewFact(ordinal: 3, title: "운동", outcome: .partial, actual: 30, in: period),
                reviewFact(ordinal: 4, title: "포트폴리오 정리", outcome: .explicitlyNotDone, actual: nil, in: period),
                reviewFact(ordinal: 5, title: "운동", outcome: .ongoing, actual: 30, in: period),
            ]
            if selection.unit != .week {
                facts.append(reviewFact(ordinal: 6, title: "운동", outcome: .completed, actual: 60, in: period))
                facts.append(reviewFact(ordinal: 7, title: "운동", outcome: .completed, actual: 60, in: period))
            }
        }
        let sampleMinutes: [Int]
        let median: Int
        let confidence: EstimateConfidence
        let suggestedMinutes: Int?
        switch variant {
        case .underestimate:
            sampleMinutes = [180, 192, 186]
            median = 186
            confidence = .high
            suggestedMinutes = 186
        case .overestimate:
            sampleMinutes = [60, 66, 63]
            median = 63
            confidence = .high
            suggestedMinutes = 63
        case .inconsistent:
            sampleMinutes = [118, 120, 10_000]
            median = 120
            confidence = .medium
            suggestedMinutes = nil
        }
        let samples = sampleMinutes.enumerated().map { ordinal, minutes in
            DurationCalibrationSample(
                evidenceID: Self.fixtureID(6_850 + ordinal),
                duration: try! PlanningDuration(minutes: minutes)
            )
        }
        let calibrationFact = DurationCalibrationFact(
            source: .projectStep(stepID),
            displayTitle: "포트폴리오 정리",
            currentDuration: try! PlanningDuration(
                minutes: includeCalibration ? 120 : (suggestedMinutes ?? 120)
            ),
            samples: samples,
            observedMedian: try! PlanningDuration(minutes: median),
            confidence: confidence
        )
        let evidence = CalibrationEvidenceFingerprint(rawValue: "fixture-evidence")
        let sourceValue = CalibrationSourceValueFingerprint(rawValue: "fixture-source")
        let suggestion = suggestedMinutes.map { suggestedMinutes in
            DurationCalibrationSuggestion(
                id: DurationCalibrationSuggestionID(rawValue: "fixture-duration-calibration"),
                source: .projectStep(stepID),
                displayTitle: "포트폴리오 정리",
                currentDuration: try! PlanningDuration(minutes: 120),
                suggestedDuration: try! PlanningDuration(minutes: suggestedMinutes),
                evidenceCount: 3,
                observedMedian: try! PlanningDuration(minutes: median),
                confidence: confidence,
                reviewPeriod: period,
                periodSelection: selection,
                generatedAsOf: asOf,
                reviewRevision: reviewRevision,
                basedOnPlanningRevision: loaded.build.context.revision,
                planningRevisionScope: loaded.build.scope,
                evidenceFingerprint: evidence,
                sourceValueFingerprint: sourceValue
            )
        }
        let (areaTime, areaBlocks) = reviewAreaTime(facts: facts)
        return ReviewSnapshot(
            period: period,
            periodSelection: selection,
            generatedAsOf: asOf,
            reviewRevision: reviewRevision,
            basedOnPlanningRevision: loaded.build.context.revision,
            commitmentSummaries: [projectSummary, routineSummary],
            planExecutionFacts: facts,
            unlinkedExecution: [UnlinkedExecutionReviewFact(
                recordID: Self.fixtureID(6_870),
                state: .completed,
                projectStepID: nil,
                routineID: nil
            )],
            areaTime: areaTime,
            calibrationFacts: [calibrationFact],
            calibrationSuggestions: includeCalibration ? suggestion.map { [$0] } ?? [] : [],
            diagnostics: [],
            workCards: reviewWorkCards(
                selection: selection,
                asOf: asOf,
                period: period,
                facts: facts,
                areaBlocks: areaBlocks,
                countedBlockIDs: areaTime.countedBlockIDs,
                manyWorkRows: manyWorkRows
            )
        )
    }

    /// The project's blocks belong to 일·커리어 and the routine's to 건강; the other areas have
    /// no time. It goes through the same calculator as the real review. Each area has the preset of
    /// its place, the color a store kept from before V9 has.
    private func reviewAreaTime(
        facts: [PlanExecutionReviewFact]
    ) -> (areaTime: ReviewAreaTime, blocks: [AreaTimeBlock]) {
        let created = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 10))!
        let career = ReviewLifeAreaMetadata(
            id: Self.fixtureID(6_880), name: "일·커리어", sortOrder: 0, isArchived: false, createdAt: created,
            color: LifeAreaColor.presets[0]
        )
        let health = ReviewLifeAreaMetadata(
            id: Self.fixtureID(6_881), name: "건강", sortOrder: 1, isArchived: false, createdAt: created,
            color: LifeAreaColor.presets[1]
        )
        let others = [("창작", 2), ("관계", 3), ("쉼", 4)].enumerated().map { offset, value in
            ReviewLifeAreaMetadata(
                id: Self.fixtureID(6_882 + offset), name: value.0, sortOrder: value.1,
                isArchived: false, createdAt: created, color: LifeAreaColor.presets[value.1]
            )
        }
        let blocks = facts.map { fact -> AreaTimeBlock in
            var isRoutine = false
            if case .routine = fact.source { isRoutine = true }
            return AreaTimeBlock(
                blockID: fact.scheduledBlockID,
                kind: isRoutine ? .routineOccurrence : .projectStepWork,
                planState: .planned,
                approvalSource: .planningProposal,
                lifeAreaID: isRoutine ? health.id : career.id,
                plannedMinutes: fact.plannedDuration.minutes,
                outcome: fact.outcome,
                observedMinutes: fact.observedDuration?.minutes
            )
        }
        return (AreaTimeShareCalculator().areaTime(blocks: blocks, areas: [career, health] + others), blocks)
    }

    /// The 루틴, 프로젝트, and 할 일 cards, through the same calculator as the real review. The
    /// routines, the project, and the tasks are made up; the blocks are the facts above. The first
    /// completed routine block is 평소 and the second is 줄임. The tasks sit around the Reflect
    /// fixture's clock (Sunday 2026-08-09 11:15): two were completed this week, one in July, four are
    /// open, one is 제외, and two are + 일정 that made them, which the card leaves out.
    private func reviewWorkCards(
        selection: ReviewPeriodSelection,
        asOf: Date,
        period: DateInterval,
        facts: [PlanExecutionReviewFact],
        areaBlocks: [AreaTimeBlock],
        countedBlockIDs: Set<UUID>,
        manyWorkRows: Bool
    ) -> ReviewWorkCards {
        var completedRoutineBlocks = 0
        let blocks = zip(facts, areaBlocks).map { fact, block -> ReviewWorkBlock in
            switch fact.source {
            case .routine(let id):
                var size: RoutineDurationVariant?
                if fact.outcome == .completed {
                    size = completedRoutineBlocks == 0 ? .normal : .reduced
                    completedRoutineBlocks += 1
                }
                return ReviewWorkBlock(block: block, owner: .routine(id), size: size)
            case .project(let id):
                return ReviewWorkBlock(block: block, owner: .project(id), size: nil)
            default:
                return ReviewWorkBlock(block: block, owner: .other, size: nil)
            }
        }
        return ReviewWorkCardsCalculator().cards(
            sources: reviewWorkSources(manyWorkRows: manyWorkRows),
            blocks: blocks,
            countedBlockIDs: countedBlockIDs,
            period: period,
            isCurrentPeriod: selection.isCurrentPeriod,
            asOf: asOf
        )
    }

    private func reviewWorkSources(manyWorkRows: Bool) -> ReviewWorkSources {
        func date(_ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        let created = date(6, 1)
        var routines = [
            ReviewWorkSources.RoutineSource(
                id: routineID, title: "운동", pace: .maintenance, isArchived: false,
                createdAt: created, sortOrder: 0
            ),
            ReviewWorkSources.RoutineSource(
                id: Self.fixtureID(6_900), title: "독서", pace: .maintenance, isArchived: false,
                createdAt: created, sortOrder: 1
            ),
            ReviewWorkSources.RoutineSource(
                id: Self.fixtureID(6_901), title: "명상", pace: .dormant, isArchived: false,
                createdAt: created, sortOrder: 2
            ),
        ]
        var projects = [
            ReviewWorkSources.ProjectSource(
                id: projectID, title: "취업 준비", pace: .frontline, status: .active,
                isArchived: false, createdAt: created, sortOrder: 0, deadline: date(8, 31),
                stepStatuses: [.completed, .inProgress, .notStarted]
            ),
        ]
        if manyWorkRows {
            for (offset, title) in ["스트레칭", "걷기", "일기", "악기 연습"].enumerated() {
                routines.append(ReviewWorkSources.RoutineSource(
                    id: Self.fixtureID(6_902 + offset), title: title, pace: .maintenance,
                    isArchived: false, createdAt: created, sortOrder: 3 + offset
                ))
            }
            for (offset, title) in ["앨범 준비", "여행 계획", "포트폴리오", "블로그", "자격증", "이사"].enumerated() {
                projects.append(ReviewWorkSources.ProjectSource(
                    id: Self.fixtureID(6_906 + offset), title: title, pace: .maintenance,
                    status: .active, isArchived: false, createdAt: created, sortOrder: 1 + offset,
                    deadline: nil, stepStatuses: []
                ))
            }
        }
        func task(
            _ ordinal: Int, _ title: String, _ status: WorkItemStatus, completed: Date? = nil,
            deadline: WorkItemDeadline = .none, scheduleEntry: Bool = false
        ) -> ReviewWorkSources.TaskSource {
            ReviewWorkSources.TaskSource(
                id: Self.fixtureID(6_920 + ordinal), title: title, status: status,
                completedAt: completed, deadline: deadline, isScheduleEntry: scheduleEntry
            )
        }
        let tasks = [
            task(0, "여권 사진", .completed, completed: date(8, 5)),
            task(1, "관공서 서류", .completed, completed: date(8, 7, 15)),
            task(2, "옛 영수증", .completed, completed: date(7, 28, 9)),
            task(3, "과제 제출", .notStarted,
                 deadline: (try? WorkItemDeadline.dateOnly(
                     localDateKey: "2026-08-12", timeZoneIdentifier: "Asia/Seoul"
                 )) ?? WorkItemDeadline.none),
            task(4, "자격증 접수", .inProgress, deadline: .exactDateTime(date(8, 11, 15))),
            task(5, "정리하기", .notStarted),
            task(6, "견적 문의", .blocked),
            task(7, "취소한 일", .excluded),
            // A + 일정 that made them: neither counts, and the first would lead the deadline line.
            task(8, "병원 예약", .notStarted, deadline: .exactDateTime(date(8, 10, 9)), scheduleEntry: true),
            task(9, "미용실", .completed, completed: date(8, 6, 11), scheduleEntry: true),
        ]
        return ReviewWorkSources(routines: routines, projects: projects, tasks: tasks)
    }

    private func reviewFact(
        ordinal: Int,
        title: String,
        outcome: PlanExecutionReviewOutcome,
        actual: Int?,
        in period: DateInterval
    ) -> PlanExecutionReviewFact {
        // Every block is at the start of the period, whatever clock the screen runs on, so a
        // block with no record is over and reads as 기록 없음 rather than 진행 중.
        let start = period.start.addingTimeInterval(Double(ordinal) * 5_400)
        return PlanExecutionReviewFact(
            scheduledBlockID: Self.fixtureID(6_860 + ordinal),
            source: title == "운동" ? .routine(routineID) : .project(projectID),
            displayTitle: title,
            plannedInterval: DateInterval(
                start: start,
                end: start.addingTimeInterval(3_600)
            ),
            plannedDuration: try! PlanningDuration(minutes: 60),
            observedStart: actual == nil ? nil : start.addingTimeInterval(600),
            observedEnd: actual.map { start.addingTimeInterval(Double($0 * 60)) },
            observedDuration: actual.map { try! PlanningDuration(minutes: $0) },
            startDeviation: actual == nil ? nil : TimeSlack(minutes: 10),
            endDeviation: actual == nil ? nil : TimeSlack(minutes: (actual ?? 60) - 60),
            outcome: outcome
        )
    }

    private static func fixtureID(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }

    func feedbackCycle(
        kind: Phase7EFixtureFeedbackKind,
        trigger: ExecutionFeedbackTriggerSource
    ) -> PlanningCommandExecutionFeedbackCycle {
        _ = trigger
        let reason: ReplanNeedReason?
        let disposition: AdaptiveReplanDisposition
        switch kind {
        case .quiet:
            reason = nil
            disposition = .noAction
        case .suggested:
            reason = .targetCoverageLost(commitmentID: commitmentID)
            disposition = .planningOutcome(.proposals(primarySet))
        case .required:
            reason = .requiredWorkInfeasible(
                commitmentID: commitmentID,
                blockID: blockID
            )
            disposition = .planningOutcome(.proposals(primarySet))
        case .clarification:
            reason = .executionOutcomeConfirmationRequired(
                blockID: blockID,
                commitmentID: commitmentID
            )
            disposition = .clarificationRequired([
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .outcomeRequired
                ),
            ])
        case .deferred:
            reason = .ongoingExecutionConflict(
                ongoingBlockID: blockID,
                futureBlockID: UUID(uuidString: "00000000-0000-0000-0000-000000006804")!,
                commitmentID: commitmentID
            )
            disposition = .planningDeferred(.ongoingExecutionActive(
                scheduledBlockIDs: [blockID]
            ))
        case .resolution:
            reason = .targetCoverageLost(commitmentID: commitmentID)
            disposition = .planningOutcome(.resolutionRequired([
                ResolutionOption(id: "phase7e-choice", kind: .resolvePlacementConflict),
            ]))
        case .conflict:
            reason = .conflictingExecutionEvidence(
                blockID: blockID,
                commitmentID: commitmentID
            )
            disposition = .clarificationRequired([
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .conflictingEvidence
                ),
            ])
        case .noMaterial:
            reason = .executionObservedWithoutPlanningImpact(blockID: blockID)
            disposition = .noMaterialChange
        }
        let reasons = reason.map { [$0] } ?? []
        let assessment = try! ReplanNeedAssessment(
            basedOnRevision: loaded.build.context.revision,
            observedAsOf: loaded.build.scope.referenceNow,
            evaluatedScope: loaded.build.scope,
            reasons: reasons
        )
        let observation = feedbackObservation(conflicting: kind == .conflict)
        return PlanningCommandExecutionFeedbackCycle(
            evaluation: ExecutionFeedbackEvaluation(
                build: loaded.build,
                observations: PlanExecutionObservationSet(
                    revision: loaded.build.context.revision,
                    asOf: loaded.build.scope.referenceNow,
                    observations: (kind == .clarification || kind == .conflict)
                        ? [observation] : [],
                    unlinkedEvidence: [],
                    diagnostics: []
                ),
                planHealth: CurrentPlanHealth(
                    basedOnRevision: loaded.build.context.revision,
                    evaluatedAsOf: loaded.build.scope.referenceNow,
                    issues: []
                ),
                assessment: assessment,
                adaptiveResult: AdaptiveReplanResult(
                    assessment: assessment,
                    disposition: disposition
                )
            ),
            reality: loaded.reality
        )
    }

    func executionRecord(
        state: ExecutionState,
        at: Date
    ) -> ExecutionRecordSnapshot {
        ExecutionRecordSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000006899")!,
            executionState: state,
            source: .manualDuration,
            scheduledBlockID: blockID,
            scheduledBlockIDSnapshot: blockID,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: state == .notDone ? 0 : 1_800,
            plannedPercentage: nil,
            titleSnapshot: "기존 집중 시간",
            originKind: .projectStepWork,
            routineIDSnapshot: nil,
            projectStepIDSnapshot: nil,
            lifeAreaIDSnapshot: nil,
            categoryIDSnapshot: nil,
            plannedStartSnapshot: now.addingTimeInterval(-3_600),
            plannedEndSnapshot: now.addingTimeInterval(-1_800),
            durationVariant: nil,
            finalizedAt: at,
            voidedAt: nil,
            supersedesRecordID: nil,
            sessions: [],
            createdAt: at,
            updatedAt: at
        )
    }

    private func feedbackObservation(
        conflicting: Bool
    ) -> PlanExecutionObservation {
        let recordIDs = [
            UUID(uuidString: "00000000-0000-0000-0000-000000006891")!,
            UUID(uuidString: "00000000-0000-0000-0000-000000006892")!,
        ]
        return PlanExecutionObservation(
            scheduledBlockID: blockID,
            source: .project(projectID: nil, projectStepID: nil),
            plannedInterval: DateInterval(
                start: now.addingTimeInterval(-3_600),
                end: now.addingTimeInterval(-1_800)
            ),
            plannedDuration: try! PlanningDuration(minutes: 30),
            executionEvidence: conflicting
                ? .conflicting(ConflictingExecutionEvidence(
                    recordIDs: recordIDs,
                    sources: recordIDs.map {
                        .record(id: $0, source: .manualDuration)
                    }
                )) : .none,
            timing: nil,
            duration: nil,
            completion: .unknown,
            observedAsOf: now
        )
    }

    private static func proposal(
        revision: PlanningRevision,
        scope: PlanningRevisionScope,
        plan: AllocationPlan,
        commitmentID: CommitmentID,
        workItemID: WorkItemID,
        interval: PlanningTimeInterval,
        existingChange: ExistingBlockChange?,
        timeState: PlanningTimeState
    ) throws -> PlanningProposal {
        try proposal(
            revision: revision,
            scope: scope,
            placed: [(grant: plan.grants[0], interval: interval)],
            existingChange: existingChange,
            timeState: timeState
        )
    }

    /// A proposal that places each grant at its interval.
    private static func proposal(
        revision: PlanningRevision,
        scope: PlanningRevisionScope,
        placed: [(grant: AllocationGrant, interval: PlanningTimeInterval)],
        existingChange: ExistingBlockChange?,
        timeState: PlanningTimeState
    ) throws -> PlanningProposal {
        let plan = AllocationPlan(grants: placed.map(\.grant), deficits: [], tradeoffs: [])
        let key = PlacementIdentity.allocationPlanKey(plan)
        let candidates = placed.enumerated().map { index, value in
            ScheduleCandidate(
                commitmentID: value.grant.commitmentID,
                workItemID: value.grant.workItemID,
                allocationGrantKey: PlacementIdentity.grantKey(
                    planKey: key,
                    canonicalIndex: index,
                    grant: value.grant
                ),
                allocatedAmount: value.grant.amount,
                interval: value.interval,
                tier: value.grant.tier,
                reasons: value.grant.reasons
            )
        }
        let changes = existingChange.map { [$0] } ?? []
        let quality = PlacementQualityFacts(
            criticalWindowsConsumed: 0,
            remainingAlternativeWindows: 1,
            lowConfidenceTightPlacements: 0,
            tightReservePlacements: 0,
            existingBlockChangeCount: changes.count,
            changeCosts: ScheduleChangeCostCounts(
                low: changes.isEmpty ? 0 : 1, medium: 0, high: 0
            ),
            planExecutionFit: .evidenceUnavailable,
            continuity: .evidenceUnavailable
        )
        let placement = PlacementDraft(
            allocationPlanKey: key,
            allocationPlan: plan,
            scheduleCandidates: candidates,
            existingBlockChanges: changes,
            quality: quality,
            searchEvidence: .none
        )
        return PlanningProposal(
            id: PlacementIdentity.proposalID(revision: revision, placement: placement),
            revision: revision,
            allocationPlanKey: key,
            allocationPlan: plan,
            scheduleCandidates: candidates,
            existingBlockChanges: changes,
            projectedState: timeState,
            tradeoffs: changes.isEmpty ? [] : [ProposalTradeoff(kind: .usesSystemMovableBlock)],
            quality: quality,
            searchEvidence: .none,
            reasons: [.advancesFocusDesired, .preservesProtectedTime],
            validation: .valid,
            revisionScope: scope
        )
    }
}
#endif
