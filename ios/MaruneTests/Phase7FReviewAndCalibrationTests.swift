import Foundation
import Testing
@testable import Marune

@Suite("Phase 7F review periods and historical target evidence")
struct Phase7FReviewPeriodAndTargetTests {
    private let calendar = Phase7FTestSupport.calendar

    @Test("F1 F2 F3 F4 last completed week and current week use shared half-open semantics")
    func periodSemantics() throws {
        let asOf = Phase7FTestSupport.date(day: 19, hour: 15)
        let resolver = ReviewPeriodResolver(calendar: calendar)
        let last = try resolver.resolve(.lastCompletedWeek, asOf: asOf)
        let current = try resolver.resolve(.currentWeekToDate, asOf: asOf)

        #expect(last.start == Phase7FTestSupport.date(day: 10))
        #expect(last.end == Phase7FTestSupport.date(day: 17))
        #expect(current.start == last.end)
        #expect(current.end == asOf)
        #expect(last.end == current.start, "the shared boundary belongs to the next half-open period")
    }

    @Test("F29 exact historical bounded intent is used")
    func exactBoundedIntent() throws {
        let source = ReviewCommitmentSource.projectStep(Phase7FTestSupport.stepID)
        let period = Phase7FTestSupport.lastWeek
        let target = AllocationTargetIntent.desired(.duration(try PlanningDuration(minutes: 240)))
        let intent = try Phase7FTestSupport.intent(
            source: .projectStep(projectStepID: Phase7FTestSupport.stepID),
            target: target,
            scope: .horizonOverride(period)
        )
        let result = ReviewTargetResolver().resolve(
            source: source,
            period: period,
            selection: .lastCompletedWeek,
            asOf: Phase7FTestSupport.asOf,
            intents: [Phase7FTestSupport.persisted(intent, at: period.start.addingTimeInterval(-60))],
            metadata: nil
        )

        #expect(result == .exact(target: target, provenance: .exactBoundedIntent))
    }

    @Test("F30 current target never substitutes an unavailable historical target")
    func changedPersistentTargetIsUnavailable() throws {
        let target = AllocationTargetIntent.desired(.duration(try PlanningDuration(minutes: 480)))
        let intent = try Phase7FTestSupport.intent(
            source: .projectStep(projectStepID: Phase7FTestSupport.stepID),
            target: target,
            scope: .persistent
        )
        let changedAfterPeriodBegan = Phase7FTestSupport.persisted(
            intent,
            at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(60)
        )

        #expect(ReviewTargetResolver().resolve(
            source: .projectStep(Phase7FTestSupport.stepID),
            period: Phase7FTestSupport.lastWeek,
            selection: .lastCompletedWeek,
            asOf: Phase7FTestSupport.asOf,
            intents: [changedAfterPeriodBegan],
            metadata: nil
        ) == .unavailable(.changedDuringOrAfterPeriod))
    }

    @Test("F31 explicit target none is preserved rather than converted to zero")
    func noneTargetPreserved() throws {
        let intent = try Phase7FTestSupport.intent(
            source: .projectStep(projectStepID: Phase7FTestSupport.stepID),
            target: .none,
            scope: .persistent
        )
        let evidence = ReviewTargetResolver().resolve(
            source: .projectStep(Phase7FTestSupport.stepID),
            period: Phase7FTestSupport.lastWeek,
            selection: .lastCompletedWeek,
            asOf: Phase7FTestSupport.asOf,
            intents: [Phase7FTestSupport.persisted(
                intent,
                at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(-60)
            )],
            metadata: nil
        )
        #expect(evidence == .exact(target: .none, provenance: .unchangedPersistentIntent))
    }
}

@Suite("Phase 7F review aggregation")
struct Phase7FReviewAggregationTests {
    @Test("F14 F15 F16 F17 F18 F19 known and uncertain outcomes remain separate facts")
    func outcomeBuckets() throws {
        let blocks = (0..<6).map { Phase7FTestSupport.block(ordinal: $0) }
        let executions = [
            Phase7FTestSupport.execution(ordinal: 0, block: blocks[0], state: .completed, minutes: 75),
            Phase7FTestSupport.execution(ordinal: 1, block: blocks[1], state: .partial, minutes: 25),
            Phase7FTestSupport.execution(ordinal: 2, block: blocks[2], state: .notDone, minutes: 0),
            Phase7FTestSupport.execution(ordinal: 4, block: blocks[4], state: .completed, minutes: 40),
            Phase7FTestSupport.execution(ordinal: 5, block: blocks[4], state: .partial, minutes: 20),
            Phase7FTestSupport.ongoingExecution(ordinal: 6, block: blocks[5]),
        ]
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(blocks: blocks, executions: executions),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )

        let summary = try #require(review.commitmentSummaries.first)
        guard case .factualOnly(let buckets) = summary.coverage else {
            Issue.record("expected factual-only coverage without historical target")
            return
        }
        #expect(buckets.completedActual.minutes == 75)
        #expect(buckets.partialActual.minutes == 25)
        #expect(buckets.explicitlyNotDonePlanned.minutes == 60)
        #expect(buckets.unknownPlanned.minutes == 60)
        #expect(buckets.conflictingPlanned.minutes == 60)
        #expect(buckets.ongoingObserved.minutes > 0)
        #expect(summary.completeness == .incomplete)
        #expect(Set(review.planExecutionFacts.map(\.outcome)) == [
            .completed, .partial, .explicitlyNotDone, .unknown, .conflicting, .ongoing,
        ])
    }

    @Test("F21 F26 desired duration clamps ahead deficit to zero and fabricates no minimum")
    func desiredDurationAhead() throws {
        let block = Phase7FTestSupport.block(ordinal: 0)
        let target = AllocationTargetIntent.desired(.duration(try PlanningDuration(minutes: 60)))
        let intent = try Phase7FTestSupport.intent(
            source: .project(projectID: Phase7FTestSupport.projectID),
            target: target,
            scope: .horizonOverride(Phase7FTestSupport.lastWeek)
        )
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [block],
                executions: [Phase7FTestSupport.execution(
                    ordinal: 0, block: block, state: .completed, minutes: 90
                )],
                intents: [Phase7FTestSupport.persisted(
                    intent,
                    at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(-60)
                )]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        let delta = try #require(review.commitmentSummaries.first?.targetDelta)
        #expect(delta.minimumDeficit == nil)
        #expect(delta.desiredDeficit == .duration(.zero))
    }

    @Test("F23 F24 occurrence completion remains integral and partial remains separate")
    func occurrenceCoverage() throws {
        let first = Phase7FTestSupport.routineBlock(ordinal: 0)
        let second = Phase7FTestSupport.routineBlock(ordinal: 1)
        let target = AllocationTargetIntent.desired(try .occurrences(3))
        let intent = try Phase7FTestSupport.intent(
            source: .routine(routineID: Phase7FTestSupport.routineID),
            target: target,
            scope: .horizonOverride(Phase7FTestSupport.lastWeek)
        )
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [first, second],
                executions: [
                    Phase7FTestSupport.execution(ordinal: 0, block: first, state: .completed, minutes: 30),
                    Phase7FTestSupport.execution(ordinal: 1, block: second, state: .partial, minutes: 10),
                ],
                intents: [Phase7FTestSupport.persisted(
                    intent,
                    at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(-60)
                )],
                sources: [Phase7FTestSupport.routineMetadata]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        let summary = try #require(review.commitmentSummaries.first)
        guard case .occurrences(let values) = summary.coverage else {
            Issue.record("expected occurrence coverage")
            return
        }
        #expect(values.completed == 1)
        #expect(values.partial == 1)
        let remaining = try TargetAmount.occurrences(2)
        #expect(summary.targetDelta?.desiredDeficit == remaining)
    }

    @Test("F7 review-period facts exclude unrelated evidence while calibration lookback stays separate")
    func reviewPeriodAndCalibrationEvidenceStaySeparate() throws {
        let inPeriod = Phase7FTestSupport.block(ordinal: 0)
        let outsidePeriod = Phase7FTestSupport.block(ordinal: 7)
        let inPeriodExecution = Phase7FTestSupport.execution(
            ordinal: 0, block: inPeriod, state: .completed, minutes: 60
        )
        let outsideExecution = Phase7FTestSupport.execution(
            ordinal: 7, block: outsidePeriod, state: .completed, minutes: 180
        )
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [inPeriod],
                executions: [inPeriodExecution],
                calibrationBlocks: [inPeriod, outsidePeriod],
                calibrationExecutions: [inPeriodExecution, outsideExecution],
                sources: [Phase7FTestSupport.stepMetadata]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )

        #expect(review.planExecutionFacts.map(\.scheduledBlockID) == [inPeriod.id])
        // The task's two completed blocks are one sample (after S11): the lookback holds the block
        // outside the period too, 60 + 180 minutes, under the first record's ID.
        #expect(review.calibrationFacts.first?.samples.map(\.duration.minutes) == [240])
        #expect(review.calibrationFacts.first?.samples.map(\.evidenceID) == [inPeriodExecution.id])
    }

    @Test("F22 band target preserves distinct minimum and desired deficits")
    func bandTargetDeficits() throws {
        let block = Phase7FTestSupport.block(ordinal: 0)
        let target = AllocationTargetIntent.band(try AllocationTargetBand(
            minimum: .duration(try PlanningDuration(minutes: 120)),
            desired: .duration(try PlanningDuration(minutes: 240))
        ))
        let intent = try Phase7FTestSupport.intent(
            source: .project(projectID: Phase7FTestSupport.projectID),
            target: target,
            scope: .horizonOverride(Phase7FTestSupport.lastWeek)
        )
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [block],
                executions: [Phase7FTestSupport.execution(
                    ordinal: 0, block: block, state: .completed, minutes: 60
                )],
                intents: [Phase7FTestSupport.persisted(
                    intent,
                    at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(-60)
                )]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        let delta = try #require(review.commitmentSummaries.first?.targetDelta)
        #expect(delta.minimumDeficit == TargetAmount.duration(
            try PlanningDuration(minutes: 60)
        ))
        #expect(delta.desiredDeficit == TargetAmount.duration(
            try PlanningDuration(minutes: 180)
        ))
    }

    @Test("F61 F62 F63 uncertainty blocks exact deficit while preserving known facts")
    func uncertaintyBlocksExactDeficitOnly() throws {
        let blocks = (0..<3).map { Phase7FTestSupport.block(ordinal: $0) }
        let target = AllocationTargetIntent.desired(
            .duration(try PlanningDuration(minutes: 180))
        )
        let intent = try Phase7FTestSupport.intent(
            source: .project(projectID: Phase7FTestSupport.projectID),
            target: target,
            scope: .horizonOverride(Phase7FTestSupport.lastWeek)
        )
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: blocks,
                executions: [
                    Phase7FTestSupport.execution(
                        ordinal: 0, block: blocks[0], state: .completed, minutes: 60
                    ),
                    Phase7FTestSupport.execution(
                        ordinal: 1, block: blocks[1], state: .completed, minutes: 40
                    ),
                    Phase7FTestSupport.execution(
                        ordinal: 2, block: blocks[1], state: .partial, minutes: 20
                    ),
                ],
                intents: [Phase7FTestSupport.persisted(
                    intent,
                    at: Phase7FTestSupport.lastWeek.start.addingTimeInterval(-60)
                )]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        let summary = try #require(review.commitmentSummaries.first)
        guard case .duration(let buckets) = summary.coverage else {
            Issue.record("expected duration coverage")
            return
        }
        #expect(summary.completeness == .incomplete)
        #expect(summary.targetDelta == nil)
        #expect(buckets.completedActual.minutes == 60)
        #expect(buckets.conflictingPlanned.minutes == 60)
        #expect(buckets.unknownPlanned.minutes == 60)
    }

    @Test("F5 F8 ordering and revision ignore input order and display-only titles")
    func deterministicSemanticRevision() throws {
        let blocks = [Phase7FTestSupport.block(ordinal: 0), Phase7FTestSupport.block(ordinal: 1)]
        let executions = [
            Phase7FTestSupport.execution(ordinal: 0, block: blocks[0], state: .completed, minutes: 60),
            Phase7FTestSupport.execution(ordinal: 1, block: blocks[1], state: .completed, minutes: 70),
        ]
        let first = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(blocks: blocks, executions: executions),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        let second = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: Array(blocks.reversed()),
                executions: Array(executions.reversed()),
                titlePrefix: "다른 표시 제목"
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )

        #expect(first.reviewRevision == second.reviewRevision)
        #expect(first.planExecutionFacts.map(\.scheduledBlockID)
            == second.planExecutionFacts.map(\.scheduledBlockID))
    }

    @Test("F20 unlinked execution stays separate and never calibrates a source")
    func unlinkedExecution() throws {
        let unlinked = Phase7FTestSupport.unlinkedExecution(ordinal: 8, minutes: 180)
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(blocks: [], executions: [unlinked]),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        #expect(review.unlinkedExecution.map(\.recordID) == [unlinked.id])
        #expect(review.commitmentSummaries.isEmpty)
        #expect(review.calibrationFacts.allSatisfy { $0.samples.isEmpty })
        #expect(review.calibrationSuggestions.isEmpty)
    }
}

@Suite("Phase 7F shared duration calibration policy")
struct Phase7FDurationCalibrationPolicyTests {
    @Test("F39 F40 F41 F43 F44 shared policy preserves sparse values and uses consistent median")
    func sampleCalibration() throws {
        let policy = DurationCalibrationPolicy()
        let nominal = try PlanningDuration(minutes: 120)
        #expect(try policy.evaluate(nominal: nominal, samples: []).planningDuration == nominal)
        #expect(try policy.evaluate(
            nominal: nominal,
            samples: [Phase7FTestSupport.sample(0, 180)]
        ).confidence == .medium)
        #expect(try policy.evaluate(
            nominal: nominal,
            samples: [Phase7FTestSupport.sample(0, 180), Phase7FTestSupport.sample(1, 192)]
        ).planningDuration == nominal)

        let consistent = try policy.evaluate(
            nominal: nominal,
            samples: [
                Phase7FTestSupport.sample(0, 180),
                Phase7FTestSupport.sample(1, 192),
                Phase7FTestSupport.sample(2, 186),
            ]
        )
        #expect(consistent.planningDuration.minutes == 186)
        #expect(consistent.confidence == .high)
        #expect(consistent.nominalIsOutsideConsistencyBand)

        let inconsistent = try policy.evaluate(
            nominal: nominal,
            samples: [
                Phase7FTestSupport.sample(0, 118),
                Phase7FTestSupport.sample(1, 120),
                Phase7FTestSupport.sample(2, 10_000),
            ]
        )
        #expect(inconsistent.planningDuration.minutes == 120)
        #expect(inconsistent.confidence == .medium)
    }

    @Test("F42 repeated overestimate can produce a shorter suggestion")
    func repeatedOverestimate() throws {
        let result = try DurationCalibrationPolicy().evaluate(
            nominal: PlanningDuration(minutes: 120),
            samples: [
                Phase7FTestSupport.sample(0, 60),
                Phase7FTestSupport.sample(1, 66),
                Phase7FTestSupport.sample(2, 63),
            ]
        )
        #expect(result.planningDuration.minutes == 63)
        #expect(result.confidence == .high)
    }

    @Test("Now planned-percentage completion never becomes duration calibration evidence")
    func plannedPercentageCompletionDoesNotCalibrateDuration() throws {
        let blocks = (0..<3).map { Phase7FTestSupport.block(ordinal: $0) }
        let history = (
            blocks: blocks,
            executions: blocks.indices.map { index in
                Phase7FTestSupport.execution(
                    ordinal: index,
                    block: blocks[index],
                    state: .completed,
                    minutes: 60,
                    source: .plannedPercentageEstimate
                )
            }
        )

        let snapshot = try Phase7FTestSupport.reviewForCalibration(history)

        #expect(snapshot.calibrationFacts.allSatisfy { $0.samples.isEmpty })
        #expect(snapshot.calibrationSuggestions.isEmpty)
    }

    @Test("A shortened Routine completion never becomes duration calibration evidence")
    func shortenedCompletionDoesNotCalibrateDuration() throws {
        func review(_ variant: RoutineDurationVariant?) throws -> ReviewSnapshot {
            let blocks = (0..<3).map { Phase7FTestSupport.routineBlock(ordinal: $0) }
            return try ReviewSnapshotBuilder().build(
                reality: Phase7FTestSupport.reality(
                    blocks: [], executions: [],
                    calibrationBlocks: blocks,
                    calibrationExecutions: blocks.indices.map { index in
                        Phase7FTestSupport.execution(
                            ordinal: index,
                            block: blocks[index],
                            state: .completed,
                            minutes: 10,
                            durationVariant: variant
                        )
                    },
                    sources: [Phase7FTestSupport.routineMetadata]
                ),
                selection: .lastCompletedWeek,
                period: Phase7FTestSupport.lastWeek,
                asOf: Phase7FTestSupport.asOf
            )
        }

        for variant in [RoutineDurationVariant.reduced, .minimum] {
            let shortened = try review(variant)
            #expect(shortened.calibrationFacts.allSatisfy { $0.samples.isEmpty })
            #expect(shortened.calibrationSuggestions.isEmpty)
        }
        #expect(try review(.normal).calibrationFacts.first?.samples.count == 3)
        #expect(try review(nil).calibrationFacts.first?.samples.count == 3)
    }

    /// 박건, 2026-11-26: a task done in pieces is one sample, so it is never offered one piece's
    /// length (on the code before, 60, 75, and 90 gave a suggestion of 75 for a task of 2 hours).
    @Test("A task's completed pieces are one sample, their observed minutes summed, and a routine's occurrences are a sample each")
    func aTasksPiecesAreOneSample() throws {
        let task = Phase7FTestSupport.calibrationHistory(minutes: [60, 75, 90])
        let routineBlocks = (0..<3).map { Phase7FTestSupport.routineBlock(ordinal: $0) }
        let routineExecutions = routineBlocks.indices.map { index in
            Phase7FTestSupport.execution(
                ordinal: 10 + index, block: routineBlocks[index], state: .completed, minutes: [30, 35, 40][index]
            )
        }
        let review = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [], executions: [],
                calibrationBlocks: task.blocks + routineBlocks,
                calibrationExecutions: task.executions + routineExecutions,
                sources: [Phase7FTestSupport.stepMetadata, Phase7FTestSupport.routineMetadata]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )

        let taskFact = try #require(review.calibrationFacts.first {
            $0.source == .workItem(Phase7FTestSupport.stepID)
        })
        #expect(taskFact.samples.map(\.duration.minutes) == [225])
        #expect(taskFact.samples.map(\.evidenceID) == [task.executions[0].id])
        #expect(!review.calibrationSuggestions.contains { $0.source == .workItem(Phase7FTestSupport.stepID) })
        let routineFact = try #require(review.calibrationFacts.first {
            $0.source == .routine(Phase7FTestSupport.routineID)
        })
        #expect(routineFact.samples.map(\.duration.minutes) == [30, 35, 40])
    }

    @Test("F41 F46 F47 F48 suggestions require supported active source and strong evidence")
    func suggestionEligibility() throws {
        // A routine's three occurrences are three samples. A task's pieces are one sample (after
        // S11), so a task never has the three a suggestion needs.
        let calibration = Phase7FTestSupport.routineCalibrationHistory(minutes: [180, 192, 186])
        let active = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [], executions: [],
                calibrationBlocks: calibration.blocks,
                calibrationExecutions: calibration.executions,
                sources: [Phase7FTestSupport.routineMetadata]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        #expect(active.calibrationSuggestions.count == 1)
        #expect(active.calibrationSuggestions[0].suggestedDuration.minutes == 186)
        #expect(active.calibrationSuggestions[0].source == .routine(Phase7FTestSupport.routineID))

        var inactive = Phase7FTestSupport.routineMetadata
        inactive = ReviewSourceMetadata(
            source: inactive.source,
            displayTitle: inactive.displayTitle,
            createdAt: inactive.createdAt,
            updatedAt: inactive.updatedAt,
            lifecycle: .inactive,
            currentDuration: inactive.currentDuration,
            routineTargetOccurrences: inactive.routineTargetOccurrences
        )
        let archived = try ReviewSnapshotBuilder().build(
            reality: Phase7FTestSupport.reality(
                blocks: [], executions: [],
                calibrationBlocks: calibration.blocks,
                calibrationExecutions: calibration.executions,
                sources: [inactive]
            ),
            selection: .lastCompletedWeek,
            period: Phase7FTestSupport.lastWeek,
            asOf: Phase7FTestSupport.asOf
        )
        #expect(archived.calibrationFacts.count == 1)
        #expect(archived.calibrationSuggestions.isEmpty)
    }

    @Test("F5 suggestion identity and evidence are permutation stable")
    func deterministicSuggestion() throws {
        // A routine, whose occurrences still give a suggestion (after S11).
        let routine = [Phase7FTestSupport.routineMetadata]
        let history = Phase7FTestSupport.routineCalibrationHistory(minutes: [180, 192, 186])
        let first = try Phase7FTestSupport.reviewForCalibration(history, sources: routine)
        let reversed = (
            blocks: Array(history.blocks.reversed()),
            executions: Array(history.executions.reversed())
        )
        let second = try Phase7FTestSupport.reviewForCalibration(reversed, sources: routine)
        #expect(!first.calibrationSuggestions.isEmpty)
        #expect(first.calibrationSuggestions == second.calibrationSuggestions)
        #expect(first.reviewRevision == second.reviewRevision)

        // A task's pieces, summed into one sample, are as stable.
        let task = Phase7FTestSupport.calibrationHistory(minutes: [180, 192, 186])
        let reversedTask = (
            blocks: Array(task.blocks.reversed()),
            executions: Array(task.executions.reversed())
        )
        #expect(try Phase7FTestSupport.reviewForCalibration(task).reviewRevision
            == Phase7FTestSupport.reviewForCalibration(reversedTask).reviewRevision)
    }

    @Test("F44 inconsistent calibration facts remain presentationally visible without a CTA")
    func inconsistentFactPresentation() throws {
        // A routine's three occurrences, since a task's pieces are one sample (after S11).
        let history = Phase7FTestSupport.routineCalibrationHistory(minutes: [118, 120, 10_000])
        let snapshot = try Phase7FTestSupport.reviewForCalibration(
            history, sources: [Phase7FTestSupport.routineMetadata]
        )
        let presentation = ReviewPresentationMapper(
            calendar: Phase7FTestSupport.calendar
        ).map(snapshot)

        #expect(snapshot.calibrationFacts.count == 1)
        #expect(snapshot.calibrationFacts.first?.samples.count == 3)
        #expect(snapshot.calibrationSuggestions.isEmpty)
        #expect(presentation.calibrations.count == 1)
        #expect(presentation.calibrations[0].suggestion == nil)
        #expect(presentation.calibrations[0].actionTitle == nil)
        #expect(presentation.calibrations[0].proposed.contains("변경 제안 없음"))
    }

    @Test("the calibration lines count recent completions and give every length as hours and minutes")
    func calibrationLinesCountCompletions() throws {
        let mapper = ReviewPresentationMapper(calendar: Phase7FTestSupport.calendar)

        // A routine of two hours, whose occurrences still give a suggestion (after S11).
        let enough = mapper.map(try Phase7FTestSupport.reviewForCalibration(
            Phase7FTestSupport.routineCalibrationHistory(minutes: [180, 192, 186]),
            sources: [Phase7FTestSupport.routineMetadata(currentMinutes: 120)]
        ))
        let row = try #require(enough.calibrations.first)
        #expect(row.current == "현재 예상 2시간")
        #expect(row.samples == "최근 완료 3건 · 3시간 / 3시간 12분 / 3시간 6분")
        #expect(row.proposed == "제안 3시간 6분")
        #expect(row.actionTitle == "3시간 6분으로 바꾸기")

        let none = mapper.map(try Phase7FTestSupport.reviewForCalibration(
            Phase7FTestSupport.calibrationHistory(minutes: [])
        ))
        #expect(none.calibrations.first?.samples == "최근 완료 0건")
        let lines = (enough.calibrations + none.calibrations).map(\.samples)
        #expect(!lines.contains { $0.contains("관측") })
    }
}

@Suite("Phase 7F static architecture boundaries")
struct Phase7FStaticArchitectureTests {
    @Test("F36 F38 F58 review has no score, judgment, target adaptation, or Iru authority")
    func noReviewAuthorityExpansion() throws {
        let sources = try sourceText([
            "Marune/AppCore/Planning/Review/Phase7FReviewDomain.swift",
            "Marune/AppCore/Planning/Review/ReviewSnapshotBuilder.swift",
            "Marune/Features/PlanningCommand/ReviewPresentation.swift",
            "Marune/Features/PlanningCommand/ReviewView.swift",
        ])
        for forbidden in [
            "overallScore", "weightedScore", "priorityScore", "productivityScore",
            "applyAllCalibrations", "targetAdjustmentSuggestion", "LLM", "OpenAI",
        ] {
            #expect(!sources.contains(forbidden))
        }
    }

    @Test("F45 DemandEstimator and Review share one calibration implementation")
    func oneCalibrationPolicy() throws {
        let demand = try sourceText(["Marune/AppCore/Planning/Modeling/DemandEstimator.swift"])
        let review = try sourceText(["Marune/AppCore/Planning/Review/ReviewSnapshotBuilder.swift"])
        #expect(demand.contains("DurationCalibrationPolicy().evaluate"))
        #expect(review.contains("DurationCalibrationPolicy().evaluate"))
        #expect(!review.contains("average("))
    }

    @Test("F59 F60 review DTO and UI add no persistence model or schedule authority")
    func persistenceIsolation() throws {
        let review = try sourceText([
            "Marune/AppCore/Planning/Review/Phase7FReviewDomain.swift",
            "Marune/AppCore/Planning/Review/Phase7FReviewIdentity.swift",
            "Marune/AppCore/Planning/Review/Phase7FReviewService.swift",
            "Marune/AppCore/Planning/Review/ReviewSnapshotBuilder.swift",
            "Marune/Features/PlanningCommand/ReviewCoordinator.swift",
            "Marune/Features/PlanningCommand/ReviewView.swift",
        ])
        #expect(!review.contains("@Model"))
        #expect(!review.contains("ModelContext"))
        #expect(!review.contains("ScheduledBlock("))
        #expect(!review.contains("PlanningApproval("))
        #expect(!review.contains("ConfirmedPlanningIntent("))
    }

    private func sourceText(_ paths: [String]) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try paths.map {
            try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
    }
}

private enum Phase7FTestSupport {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        value.firstWeekday = 2
        value.minimumDaysInFirstWeek = 4
        return value
    }

    static let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000007F01")!
    static let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000007F02")!
    static let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000007F03")!
    static var asOf: Date { date(day: 19, hour: 15) }
    static var lastWeek: DateInterval {
        DateInterval(start: date(day: 10), end: date(day: 17))
    }

    static var stepMetadata: ReviewSourceMetadata {
        ReviewSourceMetadata(
            source: .workItem(stepID),
            displayTitle: "예상시간이 있는 단계",
            createdAt: date(day: 1),
            updatedAt: date(day: 1),
            lifecycle: .eligible,
            currentDuration: try! PlanningDuration(minutes: 120),
            routineTargetOccurrences: nil
        )
    }

    static var routineMetadata: ReviewSourceMetadata { routineMetadata(currentMinutes: 30) }

    static func routineMetadata(currentMinutes: Int) -> ReviewSourceMetadata {
        ReviewSourceMetadata(
            source: .routine(routineID),
            displayTitle: "주간 루틴",
            createdAt: date(day: 1),
            updatedAt: date(day: 1),
            lifecycle: .eligible,
            currentDuration: try! PlanningDuration(minutes: currentMinutes),
            routineTargetOccurrences: 3
        )
    }

    static func date(day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026, month: 8, day: day, hour: hour, minute: minute
        ))!
    }

    static func sample(_ ordinal: Int, _ minutes: Int) -> DurationCalibrationSample {
        DurationCalibrationSample(
            evidenceID: id(8_000 + ordinal),
            duration: try! PlanningDuration(minutes: minutes)
        )
    }

    static func intent(
        source: CommitmentSource,
        target: AllocationTargetIntent,
        scope: CommitmentIntentScope
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: target
            ),
            intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
            scope: scope
        )
    }

    static func persisted(
        _ intent: ConfirmedCommitmentIntent,
        at date: Date
    ) -> ReviewPersistedIntentSnapshot {
        ReviewPersistedIntentSnapshot(
            id: id(8_100), intent: intent, confirmedAt: date,
            createdAt: date, updatedAt: date
        )
    }

    static func block(ordinal: Int) -> PlanningSnapshotScheduledBlock {
        let start = date(day: 11 + ordinal, hour: 10)
        return PlanningSnapshotScheduledBlock(
            id: id(7_000 + ordinal), kind: .projectStepWork, planState: .planned,
            constraint: .flexible, timeSemantics: .absolute, availability: .busy,
            approvalSource: .planningProposal, plannedStart: start,
            plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            timeZoneIdentifier: calendar.timeZone.identifier, isAllDay: false,
            allDayStartDateKey: nil, allDayEndDateKey: nil, deadline: nil,
            earliestStart: nil, latestEnd: nil, isUserLocked: false,
            blocksPlanning: true, lifeAreaID: nil, activityCategoryID: nil,
            projectID: projectID, projectStepID: stepID, routineID: nil
        )
    }

    static func routineBlock(ordinal: Int) -> PlanningSnapshotScheduledBlock {
        let start = date(day: 11 + ordinal, hour: 8)
        return PlanningSnapshotScheduledBlock(
            id: id(7_100 + ordinal), kind: .routineOccurrence, planState: .planned,
            constraint: .flexible, timeSemantics: .absolute, availability: .busy,
            approvalSource: .planningProposal, plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800), estimatedMinutes: 30,
            timeZoneIdentifier: calendar.timeZone.identifier, isAllDay: false,
            allDayStartDateKey: nil, allDayEndDateKey: nil, deadline: nil,
            earliestStart: nil, latestEnd: nil, isUserLocked: false,
            blocksPlanning: true, lifeAreaID: nil, activityCategoryID: nil,
            projectID: nil, projectStepID: nil, routineID: routineID
        )
    }

    static func execution(
        ordinal: Int,
        block: PlanningSnapshotScheduledBlock,
        state: ExecutionState,
        minutes: Int,
        source: ExecutionSource = .manualDuration,
        durationVariant: RoutineDurationVariant? = nil
    ) -> PlanningSnapshotExecution {
        let duration = minutes * 60
        return PlanningSnapshotExecution(
            id: id(7_200 + ordinal), scheduledBlockID: block.id, state: state,
            source: source,
            routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: block.plannedStart,
            actualEnd: block.plannedStart.addingTimeInterval(Double(duration)),
            actualDurationSeconds: duration,
            isFinalized: true, hasActiveSession: false,
            durationVariant: durationVariant
        )
    }

    static func ongoingExecution(
        ordinal: Int,
        block: PlanningSnapshotScheduledBlock
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: id(7_200 + ordinal), scheduledBlockID: block.id, state: .inProgress,
            source: .exactTimer,
            routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: block.plannedStart,
            actualEnd: nil, actualDurationSeconds: nil,
            isFinalized: false, hasActiveSession: true,
            sessions: [PlanningSnapshotExecutionSession(
                id: id(7_300 + ordinal), startedAt: block.plannedStart,
                endedAt: nil, durationSeconds: 0, source: .exactTimer
            )]
        )
    }

    static func unlinkedExecution(ordinal: Int, minutes: Int) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: id(7_400 + ordinal), scheduledBlockID: nil, state: .completed,
            source: .manualDuration, routineID: nil, projectStepID: stepID,
            plannedStart: date(day: 12, hour: 9), actualStart: date(day: 12, hour: 9),
            actualEnd: date(day: 12, hour: 9).addingTimeInterval(Double(minutes * 60)),
            actualDurationSeconds: minutes * 60, isFinalized: true,
            hasActiveSession: false
        )
    }

    static func calibrationHistory(
        minutes: [Int]
    ) -> (blocks: [PlanningSnapshotScheduledBlock], executions: [PlanningSnapshotExecution]) {
        let blocks = minutes.indices.map { block(ordinal: $0) }
        return (blocks, zip(blocks.indices, blocks).map { index, block in
            execution(ordinal: index, block: block, state: .completed, minutes: minutes[index])
        })
    }

    /// Occurrences of the routine, one a day, each completed in `minutes`.
    static func routineCalibrationHistory(
        minutes: [Int]
    ) -> (blocks: [PlanningSnapshotScheduledBlock], executions: [PlanningSnapshotExecution]) {
        let blocks = minutes.indices.map { routineBlock(ordinal: $0) }
        return (blocks, zip(blocks.indices, blocks).map { index, block in
            execution(ordinal: index, block: block, state: .completed, minutes: minutes[index])
        })
    }

    static func reviewForCalibration(
        _ history: (blocks: [PlanningSnapshotScheduledBlock], executions: [PlanningSnapshotExecution]),
        sources: [ReviewSourceMetadata] = [Phase7FTestSupport.stepMetadata]
    ) throws -> ReviewSnapshot {
        try ReviewSnapshotBuilder().build(
            reality: reality(
                blocks: [], executions: [], calibrationBlocks: history.blocks,
                calibrationExecutions: history.executions, sources: sources
            ),
            selection: .lastCompletedWeek,
            period: lastWeek,
            asOf: asOf
        )
    }

    static func reality(
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        intents: [ReviewPersistedIntentSnapshot] = [],
        calibrationBlocks: [PlanningSnapshotScheduledBlock]? = nil,
        calibrationExecutions: [PlanningSnapshotExecution]? = nil,
        sources: [ReviewSourceMetadata] = [],
        titlePrefix: String = "계획"
    ) -> Phase7FReviewReality {
        let planningHorizon = DateInterval(start: date(day: 19), end: date(day: 26))
        let revision = PlanningRevision(rawValue: "phase7f-test-revision")
        let scope = try! PlanningRevisionScope(
            referenceNow: asOf, horizon: planningHorizon, evidenceStart: lastWeek.start,
            entityLimit: 10_000, confirmedIntents: []
        )
        let periodSnapshot = snapshot(
            horizon: lastWeek, blocks: blocks, executions: executions, revision: revision
        )
        return Phase7FReviewReality(
            periodSnapshot: periodSnapshot,
            calibrationSnapshot: snapshot(
                horizon: DateInterval(start: date(day: 1), end: asOf),
                blocks: calibrationBlocks ?? blocks,
                executions: calibrationExecutions ?? executions,
                revision: revision
            ),
            planningSnapshot: snapshot(
                horizon: planningHorizon, blocks: [], executions: [], revision: revision
            ),
            planningRevisionScope: scope,
            persistedIntents: intents,
            sources: sources,
            titlesByBlockID: Dictionary(uniqueKeysWithValues: blocks.map {
                ($0.id, "\(titlePrefix) \($0.id.uuidString.suffix(4))")
            }),
            lifeAreas: [],
            lifeAreaIDsByBlockID: [:]
        )
    }

    static func snapshot(
        horizon: DateInterval,
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        revision: PlanningRevision
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: asOf, horizon: horizon, revision: revision,
            projects: [], projectSteps: [], routines: [], scheduledBlocks: blocks,
            executions: executions, externalEvents: [], intentInputs: []
        )
    }

    static func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }
}
