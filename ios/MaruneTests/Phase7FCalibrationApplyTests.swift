import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 7F duration calibration apply")
struct Phase7FCalibrationApplyTests {
    @Test("F6 opening and rebuilding ReviewSnapshot writes zero")
    func reviewIsReadOnly() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .projectStep)
        let before = try fixture.capture()
        _ = try await fixture.review()
        _ = try await fixture.review()
        #expect(try fixture.capture() == before)
    }

    /// The tests of the apply path below calibrate the routine: a task's completed pieces are one
    /// sample (박건, 2026-11-26), so a task never has the three a suggestion needs.
    @Test("F49 F52 exact approval changes only the Routine's length and updatedAt")
    func exactMutationSurface() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        let before = try fixture.capture()

        let result = try await fixture.apply(suggestion)
        let after = try fixture.capture()

        guard case .applied(let previous, let next) = result else {
            Issue.record("expected an applied calibration")
            return
        }
        #expect(previous == suggestion.basedOnPlanningRevision)
        #expect(next != previous)
        #expect(after.routineValues.normalMinutes == suggestion.suggestedDuration.minutes)
        #expect(after.routineValues.updatedAt == fixture.approvedAt)
        #expect(after.projectValues == before.projectValues)
        #expect(after.stepEstimatedMinutes == before.stepEstimatedMinutes)
        #expect(after.stepUpdatedAt == before.stepUpdatedAt)
        #expect(after.blockValues == before.blockValues)
        #expect(after.executionValues == before.executionValues)
        #expect(after.counts == before.counts)
        let trust = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        #expect(trust.events.count == 1)
        guard case .valid(.durationCalibration(let payload)) = trust.events.first?.decoded else {
            Issue.record("expected calibration trust event")
            return
        }
        #expect(payload.oldMinutes == suggestion.currentDuration.minutes)
        #expect(payload.newMinutes == suggestion.suggestedDuration.minutes)
        #expect(payload.evidenceCount == suggestion.evidenceCount)
        #expect(payload.medianMinutes == suggestion.observedMedian.minutes)
    }

    @Test("F48 F52 Routine calibration changes normal duration only")
    func exactRoutineMutationSurface() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        let before = try fixture.capture()

        _ = try await fixture.apply(suggestion)
        let after = try fixture.capture()

        #expect(after.routineValues.normalMinutes == suggestion.suggestedDuration.minutes)
        #expect(after.routineValues.updatedAt == fixture.approvedAt)
        #expect(after.routineValues.reducedMinutes == before.routineValues.reducedMinutes)
        #expect(after.routineValues.minimumMinutes == before.routineValues.minimumMinutes)
        #expect(after.routineValues.target == before.routineValues.target)
        #expect(after.stepEstimatedMinutes == before.stepEstimatedMinutes)
        #expect(after.blockValues == before.blockValues)
        #expect(after.executionValues == before.executionValues)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    /// 2026-11-22: planning no longer reads a routine's stored reduced and minimum lengths, so a
    /// calibration below them lowers them just enough to keep their order. Before, the planning
    /// snapshot rejected the unordered routine and the calibration could not apply.
    @Test("Routine calibration below the stored shorter lengths applies and keeps their order")
    func routineCalibrationBelowShorterLengths() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine, executionMinutes: [50, 55, 52])
        let suggestion = try await fixture.suggestion()
        let before = try fixture.capture()
        #expect(suggestion.suggestedDuration.minutes == 52)
        #expect(before.routineValues.reducedMinutes == 90)
        #expect(before.routineValues.minimumMinutes == 60)

        guard case .applied = try await fixture.apply(suggestion) else {
            Issue.record("A calibration below the stored shorter lengths must apply")
            return
        }
        let after = try fixture.capture()

        #expect(after.routineValues.normalMinutes == 52)
        #expect(after.routineValues.reducedMinutes == 52)
        #expect(after.routineValues.minimumMinutes == 52)
        #expect(after.routineValues.updatedAt == fixture.approvedAt)
    }

    /// 박건, 2026-11-26: a task's completed pieces are one sample, their minutes summed, so a task of
    /// a project or of its own is never offered a 예상 시간; a routine's occurrences are a sample
    /// each. Before, this test applied a standalone task's suggestion from these three blocks.
    @Test("A task's three completed pieces give one sample, their minutes summed, and no suggestion")
    func aTasksPiecesGiveNoSuggestion() async throws {
        for source in [Phase7FCalibrationFixture.Source.projectStep, .standaloneWorkItem] {
            let fixture = try Phase7FCalibrationFixture(source: source)
            let task = source == .projectStep ? fixture.stepID : fixture.standaloneID
            let before = try fixture.capture()

            let review = try await fixture.review()

            let fact = try #require(review.calibrationFacts.first { $0.source == .workItem(task) })
            #expect(fact.samples.map(\.duration.minutes) == [180 + 192 + 186])
            #expect(!review.calibrationSuggestions.contains { $0.source == .workItem(task) })
            #expect(try fixture.capture() == before)
        }
        let routine = try Phase7FCalibrationFixture(source: .routine)
        let review = try await routine.review()
        #expect(review.calibrationFacts.first { $0.source == .routine(routine.routineID) }?.samples.count == 3)
    }

    @Test("F50 changed source value stales the exact suggestion and writes zero")
    func staleSourceValue() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        try fixture.changeRoutineLength(to: 130)
        let before = try fixture.capture()

        let result = try await fixture.apply(suggestion)
        let after = try fixture.capture()

        guard case .stale = result else {
            Issue.record("expected stale calibration")
            return
        }
        #expect(after == before)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("F50 F64 changed execution evidence stales review and writes zero")
    func staleExecutionEvidence() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        try fixture.changeExecutionDuration(to: 181)
        let beforeApply = try fixture.capture()

        let result = try await fixture.apply(suggestion)
        guard case .stale = result else {
            Issue.record("expected stale calibration after evidence correction")
            return
        }
        #expect(try fixture.capture() == beforeApply)
    }

    @Test("F49 approval is exact and mismatched content never writes")
    func approvalMismatch() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        let before = try fixture.capture()
        var approval = fixture.approval(suggestion)
        approval = DurationCalibrationApproval(
            suggestionID: DurationCalibrationSuggestionID(rawValue: "tampered"),
            source: approval.source,
            currentDuration: approval.currentDuration,
            suggestedDuration: approval.suggestedDuration,
            reviewRevision: approval.reviewRevision,
            basedOnPlanningRevision: approval.basedOnPlanningRevision,
            evidenceFingerprint: approval.evidenceFingerprint,
            sourceValueFingerprint: approval.sourceValueFingerprint,
            approvedAt: approval.approvedAt
        )

        await #expect(throws: DurationCalibrationApplyError.approvalMismatch) {
            _ = try await DurationCalibrationApplyService(writer: fixture.owner).apply(
                suggestion: suggestion,
                approval: approval
            )
        }
        #expect(try fixture.capture() == before)
    }

    @Test("a suggestion read for a month or a year applies, and writes what a week's suggestion writes")
    func suggestionOfALongerPeriodApplies() async throws {
        let week = try await Phase7FCalibrationFixture(source: .routine).suggestion()
        for selection in [
            ReviewPeriodSelection(unit: .month, periodsBack: 0),
            ReviewPeriodSelection(unit: .year, periodsBack: 0),
        ] {
            let fixture = try Phase7FCalibrationFixture(source: .routine)
            let suggestion = try await fixture.suggestion(selection: selection)
            // The evidence is the same whatever period is read. The review it came from is not.
            #expect(suggestion.periodSelection == selection)
            #expect(suggestion.source == week.source)
            #expect(suggestion.suggestedDuration == week.suggestedDuration)
            #expect(suggestion.reviewRevision != week.reviewRevision)
            let before = try fixture.capture()

            let result = try await fixture.apply(suggestion)
            let after = try fixture.capture()

            guard case .applied = result else {
                Issue.record("expected an applied calibration for \(selection.identity)")
                continue
            }
            #expect(after.routineValues.normalMinutes == suggestion.suggestedDuration.minutes)
            #expect(after.routineValues.updatedAt == fixture.approvedAt)
            #expect(after.stepEstimatedMinutes == before.stepEstimatedMinutes)
            #expect(after.blockValues == before.blockValues)
            #expect(after.executionValues == before.executionValues)
            #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
        }
    }

    @Test("F65 applying the same exact suggestion twice cannot duplicate a semantic write")
    func doubleApply() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        guard case .applied = try await fixture.apply(suggestion) else {
            Issue.record("first application should succeed")
            return
        }
        let afterFirst = try fixture.capture()
        let second = try await fixture.apply(suggestion)
        guard case .stale = second else {
            Issue.record("second application should be stale")
            return
        }
        #expect(try fixture.capture() == afterFirst)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    @Test("F54 concurrent exact calibration approvals serialize to one write and one stale result")
    func concurrentApply() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()

        async let first = fixture.apply(suggestion)
        async let second = fixture.apply(suggestion)
        let results = try await [first, second]

        #expect(results.filter { result in
            if case .applied = result { return true }
            return false
        }.count == 1)
        #expect(results.filter { result in
            if case .stale = result { return true }
            return false
        }.count == 1)
        #expect(try fixture.capture().routineValues.normalMinutes == suggestion.suggestedDuration.minutes)
    }

    @Test("F66 calibration and execution confirmation race serializes to one winner")
    func calibrationExecutionRace() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let suggestion = try await fixture.suggestion()
        let confirmation = try await fixture.raceExecutionConfirmation(
            basedOn: suggestion
        )

        async let calibration = fixture.apply(suggestion)
        async let execution = fixture.owner.confirmPhase7EExecutionOutcome(confirmation)
        let (calibrationResult, executionResult) = try await (calibration, execution)

        let calibrationWon: Bool
        if case .applied = calibrationResult {
            calibrationWon = true
        } else {
            calibrationWon = false
            guard case .stale = calibrationResult else {
                Issue.record("losing calibration must be stale")
                return
            }
        }
        let executionWon: Bool
        if case .confirmed = executionResult {
            executionWon = true
        } else {
            executionWon = false
            guard case .stale = executionResult else {
                Issue.record("losing execution confirmation must be stale")
                return
            }
        }

        #expect(calibrationWon != executionWon)
        let after = try fixture.capture()
        #expect(after.routineValues.normalMinutes == (
            calibrationWon ? suggestion.suggestedDuration.minutes : 120
        ))
        #expect(after.executionValues.count == (executionWon ? 4 : 3))
    }

    @Test("F51 equal current and suggested duration is an explicit write-zero outcome")
    func noOp() async throws {
        let fixture = try Phase7FCalibrationFixture(source: .routine)
        let original = try await fixture.suggestion()
        let suggestion = fixture.copy(
            original,
            current: original.currentDuration,
            suggested: original.currentDuration
        )
        let before = try fixture.capture()
        let result = try await fixture.apply(suggestion)
        #expect(result == .unchanged(currentRevision: original.basedOnPlanningRevision))
        #expect(try fixture.capture() == before)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("F84 injected persistence failure rolls back the duration mutation")
    func rollback() async throws {
        let fixture = try Phase7FCalibrationFixture(
            source: .routine,
            beforeSave: { throw Phase7FInjectedFailure() }
        )
        let suggestion = try await fixture.suggestion()
        let before = try fixture.capture()

        await #expect(throws: DurationCalibrationApplyError.atomicWriteFailure) {
            _ = try await fixture.apply(suggestion)
        }
        #expect(try fixture.capture() == before)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("F60 calibration adds no model and no migration stage")
    func schemaUnchanged() {
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }
}

private struct Phase7FInjectedFailure: Error {}

@MainActor
private final class Phase7FCalibrationFixture {
    enum Source { case projectStep, standaloneWorkItem, routine }

    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let calendar: Calendar
    let asOf: Date
    let approvedAt: Date
    let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000007F51")!
    let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000007F52")!
    let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000007F53")!
    let raceBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000007F54")!
    let areaID = UUID(uuidString: "00000000-0000-0000-0000-000000007F55")!
    let standaloneID = UUID(uuidString: "00000000-0000-0000-0000-000000007F56")!
    private let source: Source

    init(
        source: Source,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil,
        executionMinutes: [Int] = [180, 192, 186]
    ) throws {
        self.source = source
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        self.calendar = calendar
        asOf = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026, month: 8, day: 19, hour: 15
        ))!
        approvedAt = asOf.addingTimeInterval(3_600)
        let newPersistence = try PersistenceController.preview()
        persistence = newPersistence
        owner = beforeSave.map {
            ScheduleStoreActor(modelContainer: newPersistence.container, beforeSave: $0)
        } ?? newPersistence.planningOwner

        let context = persistence.container.mainContext
        let createdAt = asOf.addingTimeInterval(-30 * 86_400)
        let area = LifeArea(
            id: areaID,
            name: "Calibration Area",
            createdAt: createdAt
        )
        let project = Project(
            id: projectID,
            title: "Calibration Project",
            deadline: asOf.addingTimeInterval(30 * 86_400),
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: createdAt
        )
        let step = ProjectStep(
            id: stepID,
            title: "Calibration Step",
            status: .notStarted,
            estimatedMinutes: 120,
            project: project,
            createdAt: createdAt
        )
        let routine = Routine(
            id: routineID,
            title: "Calibration Routine",
            paceState: .maintenance,
            normalMinutes: 120,
            reducedMinutes: 90,
            minimumMinutes: 60,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            createdAt: createdAt
        )
        let standalone = WorkItem(
            id: standaloneID,
            title: "Standalone Calibration Work",
            estimatedMinutes: 120,
            standaloneLifeArea: area,
            createdAt: createdAt
        )
        context.insert(area)
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        context.insert(standalone)

        for (ordinal, minutes) in executionMinutes.enumerated() {
            let start = calendar.date(from: DateComponents(
                timeZone: calendar.timeZone,
                year: 2026, month: 8, day: 11 + ordinal, hour: 10
            ))!
            let blockID = Self.id(7_600 + ordinal)
            let block = ScheduledBlock(
                id: blockID,
                title: source == .routine ? "Routine plan" : "WorkItem plan",
                kind: source == .routine ? .routineOccurrence : .projectStepWork,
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
            if source == .projectStep {
                context.insert(ProjectWorkBlock(
                    projectIDSnapshot: projectID,
                    projectStepIDSnapshot: stepID,
                    projectTitleSnapshot: project.title,
                    stepTitleSnapshot: step.title,
                    estimatedMinutesSnapshot: 120,
                    projectStep: step,
                    scheduledBlock: block,
                    createdAt: createdAt
                ))
            } else if source == .standaloneWorkItem {
                context.insert(ProjectWorkBlock(
                    projectIDSnapshot: nil,
                    workItemIDSnapshot: standaloneID,
                    projectTitleSnapshot: nil,
                    workItemTitleSnapshot: standalone.title,
                    estimatedMinutesSnapshot: 120,
                    workItem: standalone,
                    scheduledBlock: block,
                    createdAt: createdAt
                ))
            } else {
                context.insert(RoutineOccurrence(
                    routineIDSnapshot: routineID,
                    titleSnapshot: routine.title,
                    durationVariant: .normal,
                    plannedMinutesSnapshot: 120,
                    generationKey: "phase7f-\(ordinal)",
                    routine: routine,
                    scheduledBlock: block,
                    createdAt: createdAt
                ))
            }
            context.insert(ExecutionRecord(
                id: Self.id(7_700 + ordinal),
                executionState: .completed,
                source: .manualDuration,
                scheduledBlockIDSnapshot: blockID,
                actualStart: start,
                actualEnd: start.addingTimeInterval(Double(minutes * 60)),
                actualDurationSeconds: minutes * 60,
                titleSnapshot: block.title,
                originKind: block.kind,
                routineIDSnapshot: source == .routine ? routineID : nil,
                projectStepIDSnapshot: source == .projectStep
                    ? stepID
                    : (source == .standaloneWorkItem ? standaloneID : nil),
                plannedStartSnapshot: block.plannedStart,
                plannedEndSnapshot: block.plannedEnd,
                durationVariant: source == .routine ? .normal : nil,
                finalizedAt: start.addingTimeInterval(Double(minutes * 60)),
                scheduledBlock: block,
                createdAt: start
            ))
        }
        let raceStart = asOf.addingTimeInterval(-7_200)
        let raceBlock = ScheduledBlock(
            id: raceBlockID,
            title: "Execution race",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: raceStart,
            plannedEnd: raceStart.addingTimeInterval(3_600),
            estimatedMinutes: 60,
            timeZoneIdentifier: calendar.timeZone.identifier,
            blocksPlanning: true,
            approvedAt: createdAt,
            createdAt: createdAt
        )
        context.insert(raceBlock)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: projectID,
            projectStepIDSnapshot: stepID,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 60,
            projectStep: step,
            scheduledBlock: raceBlock,
            createdAt: createdAt
        ))
        try context.save()
    }

    func review(
        selection: ReviewPeriodSelection = .lastCompletedWeek
    ) async throws -> ReviewSnapshot {
        try await Phase7FReviewService(
            reader: owner,
            calendar: calendar
        ).makeReview(selection: selection, asOf: asOf)
    }

    func suggestion(
        selection: ReviewPeriodSelection = .lastCompletedWeek
    ) async throws -> DurationCalibrationSuggestion {
        let review = try await review(selection: selection)
        return try #require(review.calibrationSuggestions.first {
            switch ($0.source, source) {
            case (.workItem(let id), .projectStep): id == stepID
            case (.workItem(let id), .standaloneWorkItem): id == standaloneID
            case (.routine(let id), .routine): id == routineID
            default: false
            }
        })
    }

    func approval(_ suggestion: DurationCalibrationSuggestion) -> DurationCalibrationApproval {
        DurationCalibrationApproval(
            suggestionID: suggestion.id,
            source: suggestion.source,
            currentDuration: suggestion.currentDuration,
            suggestedDuration: suggestion.suggestedDuration,
            reviewRevision: suggestion.reviewRevision,
            basedOnPlanningRevision: suggestion.basedOnPlanningRevision,
            evidenceFingerprint: suggestion.evidenceFingerprint,
            sourceValueFingerprint: suggestion.sourceValueFingerprint,
            approvedAt: approvedAt
        )
    }

    func apply(
        _ suggestion: DurationCalibrationSuggestion
    ) async throws -> DurationCalibrationApplyResult {
        try await DurationCalibrationApplyService(writer: owner).apply(
            suggestion: suggestion,
            approval: approval(suggestion)
        )
    }

    func raceExecutionConfirmation(
        basedOn suggestion: DurationCalibrationSuggestion
    ) async throws -> ExecutionOutcomeConfirmation {
        let snapshot = try await PlanningSnapshotService(
            sourceReader: owner,
            calendar: calendar
        ).makeSnapshot(scope: suggestion.planningRevisionScope)
        guard snapshot.revision == suggestion.basedOnPlanningRevision else {
            throw PlanningError.inconsistentSnapshot("phase7fRaceFixtureRevision")
        }
        let observations = try PlanExecutionObserver().observe(
            snapshot: snapshot,
            asOf: suggestion.planningRevisionScope.referenceNow
        )
        let observation = try #require(observations.observations.first {
            $0.scheduledBlockID == raceBlockID
        })
        return ExecutionOutcomeConfirmation(
            scheduledBlockID: raceBlockID,
            basedOnRevision: snapshot.revision,
            revisionScope: suggestion.planningRevisionScope,
            observationFingerprint: ExecutionObservationFingerprintGenerator.make(
                observation: observation
            ),
            outcome: .notDone,
            confirmedDuration: nil,
            confirmedAt: suggestion.planningRevisionScope.referenceNow
        )
    }

    func copy(
        _ value: DurationCalibrationSuggestion,
        current: PlanningDuration,
        suggested: PlanningDuration
    ) -> DurationCalibrationSuggestion {
        DurationCalibrationSuggestion(
            id: value.id, source: value.source, displayTitle: value.displayTitle,
            currentDuration: current, suggestedDuration: suggested,
            evidenceCount: value.evidenceCount, observedMedian: value.observedMedian,
            confidence: value.confidence, reviewPeriod: value.reviewPeriod,
            periodSelection: value.periodSelection, generatedAsOf: value.generatedAsOf,
            reviewRevision: value.reviewRevision,
            basedOnPlanningRevision: value.basedOnPlanningRevision,
            planningRevisionScope: value.planningRevisionScope,
            evidenceFingerprint: value.evidenceFingerprint,
            sourceValueFingerprint: value.sourceValueFingerprint
        )
    }

    func changeRoutineLength(to value: Int) throws {
        let context = persistence.container.mainContext
        let routine = try #require(try context.fetch(FetchDescriptor<Routine>()).first {
            $0.id == routineID
        })
        routine.normalMinutes = value
        routine.updatedAt = asOf.addingTimeInterval(120)
        try context.save()
    }

    func changeExecutionDuration(to value: Int) throws {
        let context = persistence.container.mainContext
        let record = try #require(try context.fetch(FetchDescriptor<ExecutionRecord>()).sorted {
            $0.id.uuidString < $1.id.uuidString
        }.first)
        record.actualDurationSeconds = value * 60
        record.actualEnd = record.actualStart?.addingTimeInterval(Double(value * 60))
        record.updatedAt = asOf.addingTimeInterval(180)
        try context.save()
    }

    func capture() throws -> Phase7FPersistenceCapture {
        let context = ModelContext(persistence.container)
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first {
            $0.id == projectID
        })
        let step = try #require(try context.fetch(FetchDescriptor<ProjectStep>()).first {
            $0.id == stepID
        })
        let routine = try #require(try context.fetch(FetchDescriptor<Routine>()).first {
            $0.id == routineID
        })
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>()).sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        let executions = try context.fetch(FetchDescriptor<ExecutionRecord>()).sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        return Phase7FPersistenceCapture(
            stepEstimatedMinutes: try #require(step.estimatedMinutes),
            stepUpdatedAt: step.updatedAt,
            projectValues: .init(
                status: project.status, pace: project.paceState,
                deadline: project.deadline, updatedAt: project.updatedAt
            ),
            routineValues: .init(
                normalMinutes: try #require(routine.normalMinutes),
                reducedMinutes: try #require(routine.reducedMinutes),
                minimumMinutes: try #require(routine.minimumMinutes),
                target: routine.targetOccurrencesPerWeek,
                updatedAt: routine.updatedAt
            ),
            blockValues: blocks.map {
                .init(id: $0.id, start: $0.plannedStart, end: $0.plannedEnd,
                      planState: $0.planState, updatedAt: $0.updatedAt)
            },
            executionValues: executions.map {
                .init(id: $0.id, state: $0.executionState,
                      duration: $0.actualDurationSeconds, updatedAt: $0.updatedAt)
            },
            counts: [
                try context.fetchCount(FetchDescriptor<Project>()),
                try context.fetchCount(FetchDescriptor<ProjectStep>()),
                try context.fetchCount(FetchDescriptor<Routine>()),
                try context.fetchCount(FetchDescriptor<ScheduledBlock>()),
                try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()),
                try context.fetchCount(FetchDescriptor<RoutineOccurrence>()),
                try context.fetchCount(FetchDescriptor<ExecutionRecord>()),
                try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()),
            ]
        )
    }

    private static func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }
}

private struct Phase7FPersistenceCapture: Equatable {
    struct ProjectValues: Equatable {
        let status: ProjectStatus
        let pace: PaceState
        let deadline: Date?
        let updatedAt: Date
    }
    struct RoutineValues: Equatable {
        let normalMinutes: Int
        let reducedMinutes: Int
        let minimumMinutes: Int
        let target: Int
        let updatedAt: Date
    }
    struct BlockValues: Equatable {
        let id: UUID
        let start: Date
        let end: Date
        let planState: ScheduledPlanState
        let updatedAt: Date
    }
    struct ExecutionValues: Equatable {
        let id: UUID
        let state: ExecutionState
        let duration: Int?
        let updatedAt: Date
    }

    let stepEstimatedMinutes: Int
    let stepUpdatedAt: Date
    let projectValues: ProjectValues
    let routineValues: RoutineValues
    let blockValues: [BlockValues]
    let executionValues: [ExecutionValues]
    let counts: [Int]
}
