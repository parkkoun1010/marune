import Foundation

/// How a block ended, in the six names Reflect uses. The first four are the parts of the
/// 기록 bar; the last two are only counted in text.
enum ReviewRecordKind: CaseIterable, Equatable, Hashable, Sendable {
    case completed
    case partial
    case notDone
    case unknown
    case conflicting
    case ongoing

    static let barKinds: [ReviewRecordKind] = [.completed, .partial, .notDone, .unknown]

    init(outcome: PlanExecutionReviewOutcome) {
        switch outcome {
        case .completed: self = .completed
        case .partial: self = .partial
        case .explicitlyNotDone: self = .notDone
        case .unknown: self = .unknown
        case .conflicting: self = .conflicting
        case .ongoing: self = .ongoing
        }
    }

    /// How a block reads in Reflect. A block that has started, has not ended, and has no
    /// record is 진행 중 and not 기록 없음, because Now offers its record button only after the
    /// block ends. Without an `asOf` the kind is the domain's outcome as it is.
    init(fact: PlanExecutionReviewFact, asOf: Date?) {
        if fact.outcome == .unknown, let asOf, fact.plannedInterval.end > asOf {
            self = .ongoing
        } else {
            self.init(outcome: fact.outcome)
        }
    }

    var label: String {
        switch self {
        case .completed: "완료"
        case .partial: "일부"
        case .notDone: "못 함"
        case .unknown: "기록 없음"
        case .conflicting: "기록 확인 필요"
        case .ongoing: "진행 중"
        }
    }
}

/// One part of a bar: `weight` is a count of blocks or planned minutes.
struct ReviewRecordSegment: Equatable, Hashable, Sendable {
    let kind: ReviewRecordKind
    let weight: Int
}

/// The card 영역별 시간: the plan and the done as two bars, and a row for each area with its
/// share of both. The areas are in their stable order in the bars and in the rows.
struct ReviewAreaShareViewData: Equatable, Sendable {
    /// One part of a bar, sized by its minutes. `color` is the color Plan draws the area in, and nil
    /// is the neutral color of every area with none to draw (2026-11-21).
    struct Segment: Equatable, Sendable {
        let color: LifeAreaColor?
        let minutes: Int
    }

    struct Bar: Equatable, Sendable {
        /// "계획" or "한 것".
        let title: String
        /// "7시간 45분", or "0분".
        let totalText: String
        /// Empty for an empty track.
        let segments: [Segment]
        /// "계획 7시간 45분, 학업 61%, 건강 39%".
        let accessibilityLabel: String
    }

    struct Row: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let color: LifeAreaColor?
        /// "61%".
        let planPercentText: String
        let donePercentText: String
        /// Nothing planned and nothing done: the row is muted and its swatch is an outline.
        let isEmpty: Bool

        /// "학업, 계획 61%, 한 것 100%".
        var accessibilityLabel: String {
            "\(name), 계획 \(planPercentText), 한 것 \(donePercentText)"
        }
    }

    let plan: Bar
    let done: Bar
    let rows: [Row]
    /// The one line shown instead of the bars and the rows when nothing was planned.
    let emptyText: String?
    let footnote: String
}

struct ReviewRecordsViewData: Equatable, Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        let kind: ReviewRecordKind
        let count: Int

        var id: ReviewRecordKind { kind }
        var text: String { "\(kind.label) \(count)" }
    }

    /// 완료, 일부, 못 함, 기록 없음, in that order.
    let entries: [Entry]
    let needsCheck: Int
    let ongoing: Int

    var segments: [ReviewRecordSegment] {
        entries.map { ReviewRecordSegment(kind: $0.kind, weight: $0.count) }
    }

    /// Whether the four counts fit on one line of the card: five digits at most in all. Longer
    /// counts, such as a month or a year has, take the grid.
    var fitsOneLine: Bool {
        entries.reduce(0) { $0 + String($1.count).count } <= 5
    }
}

struct ReviewItemRowViewData: Identifiable, Equatable, Sendable {
    enum Visual: Equatable, Sendable {
        /// Planned minutes by how the blocks ended. A routine over a month or longer has the
        /// number of occurrences by how they ended.
        case bar([ReviewRecordSegment])
        /// One mark per occurrence, in time order, for a routine in a week.
        case dots([ReviewRecordKind])
    }

    let id: String
    let title: String
    /// "계획 4시간", or "목표 3회" for a routine.
    let amountText: String
    let visual: Visual
    /// "완료 1시간 30분 · 일부 45분 · 기록 없음 2시간", where 일부 is the minutes entered and the
    /// rest are planned minutes, or "완료 1회 · 못 함 1회" for a routine. Empty when there is nothing
    /// to add to the amount.
    let figures: String

    var accessibilityLabel: String {
        figures.isEmpty ? "\(title), \(amountText)" : "\(title), \(amountText), \(figures)"
    }
}

struct ReviewCommitmentViewData: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let target: String
    let coverage: [String]
    let status: String
    let hasUnknown: Bool
    let hasConflict: Bool
}

struct ReviewExecutionFactViewData: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let interval: String
    /// "실제 45분", only when a start and an end back it. Nil is no line at all.
    let actual: String?
    let kind: ReviewRecordKind
    /// The name of the kind, with the minutes entered beside 일부: "일부 45분".
    let outcome: String
    let deviation: String?
}

struct ReviewCalibrationViewData: Identifiable, Equatable, Sendable {
    let id: String
    let suggestion: DurationCalibrationSuggestion?
    let title: String
    let current: String
    let samples: String
    let proposed: String
    let actionTitle: String?
}

struct ReviewPresentation: Equatable, Sendable {
    let title: String
    /// "11월 9일–15일", with " · 진행 중" while the week is not over.
    let period: String
    let areaShare: ReviewAreaShareViewData
    /// The cards 루틴, 프로젝트, and 할 일.
    let routines: ReflectWorkRowsViewData<ReflectRoutineRowViewData>
    let projects: ReflectWorkRowsViewData<ReflectProjectRowViewData>
    let tasks: ReflectTasksViewData
    let records: ReviewRecordsViewData
    /// The commitments with an item behind them, the biggest plan first.
    let items: [ReviewItemRowViewData]
    /// The blocks Reflect lists and counts, one row each.
    let reflectFacts: [ReviewExecutionFactViewData]
    let commitments: [ReviewCommitmentViewData]
    let executionFacts: [ReviewExecutionFactViewData]
    let unlinkedCount: Int
    let calibrations: [ReviewCalibrationViewData]
}

struct ReviewPresentationMapper: Sendable {
    private let calendar: Calendar
    private let areaTimeCalculator = AreaTimeShareCalculator()

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    func map(_ snapshot: ReviewSnapshot) -> ReviewPresentation {
        let commitments = snapshot.commitmentSummaries.map(commitment)
        let period = ReviewPeriodLabel.text(
            for: snapshot.period,
            selection: snapshot.periodSelection,
            calendar: calendar
        )
        let asOf = snapshot.generatedAsOf
        // Reflect counts the blocks that 영역별 시간 counts, and no others. The domain's facts
        // and the older review screen keep every block of the period.
        let counted = snapshot.areaTime.countedBlockIDs
        let countedFacts = snapshot.planExecutionFacts.filter { counted.contains($0.scheduledBlockID) }
        let workCards = ReviewWorkCardsPresenter(calendar: calendar).present(
            snapshot.workCards, asOf: asOf, durationText: durationText
        )
        return ReviewPresentation(
            title: title(for: snapshot, period: period),
            period: period,
            areaShare: areaShare(snapshot.areaTime),
            routines: workCards.routines,
            projects: workCards.projects,
            tasks: workCards.tasks,
            records: records(countedFacts, asOf: asOf),
            items: items(
                summaries: snapshot.commitmentSummaries,
                facts: countedFacts,
                asOf: asOf,
                unit: snapshot.periodSelection.unit
            ),
            reflectFacts: countedFacts.map { execution($0, asOf: asOf) },
            commitments: commitments,
            executionFacts: snapshot.planExecutionFacts.map { execution($0, asOf: nil) },
            unlinkedCount: snapshot.unlinkedExecution.count,
            calibrations: snapshot.calibrationFacts.map { fact in
                calibration(
                    fact,
                    suggestion: snapshot.calibrationSuggestions.first {
                        $0.source == fact.source
                    }
                )
            }
        )
    }

    private func title(for snapshot: ReviewSnapshot, period: String) -> String {
        if snapshot.periodSelection.isCurrentWeek { return "이번 주 현재까지" }
        if snapshot.periodSelection == .lastCompletedWeek { return "지난주 돌아보기" }
        return "\(period) 돌아보기"
    }

    /// The card 영역별 시간. The percents are the calculator's: each basis has its own table,
    /// and the card only puts them side by side.
    private func areaShare(_ areaTime: ReviewAreaTime) -> ReviewAreaShareViewData {
        typealias Share = ReviewAreaShareViewData
        let plan = areaTimeCalculator.table(for: areaTime, basis: .planned)
        let done = areaTimeCalculator.table(for: areaTime, basis: .done)
        // The color of an area is the one Plan's timeline draws its 카테고리 in: its stored color
        // while it is active (2026-11-21). An archived area, and one with no color, take the neutral.
        func color(_ area: ReviewLifeAreaMetadata) -> LifeAreaColor? {
            area.isArchived ? nil : area.color
        }

        func bar(_ title: String, _ table: AreaShareTable) -> Share.Bar {
            var segments: [Share.Segment] = []
            for row in table.rows where row.minutes > 0 {
                let color = color(row.area)
                // Neighboring neutral parts are one part; two areas of one color stay two.
                if let last = segments.last, last.color == nil, color == nil {
                    segments[segments.count - 1] = Share.Segment(
                        color: nil, minutes: last.minutes + row.minutes
                    )
                } else {
                    segments.append(Share.Segment(color: color, minutes: row.minutes))
                }
            }
            let total = durationText(table.totalMinutes)
            let parts = table.rows.filter { $0.minutes > 0 }.map { "\($0.area.name) \($0.percent)%" }
            return Share.Bar(
                title: title,
                totalText: total,
                segments: segments,
                accessibilityLabel: (["\(title) \(total)"] + parts).joined(separator: ", ")
            )
        }

        let footnote = "완료는 계획한 길이로 셈 · 보호 일정과 캘린더 일정은 빼고 계산"
        guard plan.totalMinutes > 0 else {
            return Share(
                plan: bar("계획", plan),
                done: bar("한 것", done),
                rows: [],
                emptyText: "이 기간에 계획한 시간이 없어요.",
                footnote: footnote
            )
        }
        let planPercents = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.area.id, $0.percent) })
        let donePercents = Dictionary(uniqueKeysWithValues: done.rows.map { ($0.area.id, $0.percent) })
        return Share(
            plan: bar("계획", plan),
            done: bar("한 것", done),
            rows: areaTime.entries.filter {
                !$0.area.isArchived || $0.plannedMinutes > 0 || $0.doneMinutes > 0
            }.map {
                Share.Row(
                    id: $0.area.id,
                    name: $0.area.name,
                    color: color($0.area),
                    planPercentText: "\(planPercents[$0.area.id] ?? 0)%",
                    donePercentText: "\(donePercents[$0.area.id] ?? 0)%",
                    isEmpty: $0.plannedMinutes == 0 && $0.doneMinutes == 0
                )
            },
            emptyText: nil,
            footnote: footnote
        )
    }

    private func records(_ facts: [PlanExecutionReviewFact], asOf: Date) -> ReviewRecordsViewData {
        let kinds = facts.map { ReviewRecordKind(fact: $0, asOf: asOf) }
        func count(_ kind: ReviewRecordKind) -> Int {
            kinds.filter { $0 == kind }.count
        }
        return ReviewRecordsViewData(
            entries: ReviewRecordKind.barKinds.map {
                ReviewRecordsViewData.Entry(kind: $0, count: count($0))
            },
            needsCheck: count(.conflicting),
            ongoing: count(.ongoing)
        )
    }

    /// One row per project, 할 일, or routine with a counted block, the biggest plan first. The
    /// amount, the bar or dots, and the text all come from the same counted blocks.
    private func items(
        summaries: [CommitmentReviewSummary],
        facts: [PlanExecutionReviewFact],
        asOf: Date,
        unit: ReviewPeriodUnit
    ) -> [ReviewItemRowViewData] {
        let factsBySource = Dictionary(grouping: facts, by: \.source)
        let rows = summaries.compactMap { summary -> (plannedMinutes: Int, row: ReviewItemRowViewData)? in
            let isRoutine: Bool
            switch summary.source {
            case .scheduledBlock: return nil
            case .routine: isRoutine = true
            case .project, .projectStep, .workItem: isRoutine = false
            }
            guard let sourceFacts = factsBySource[summary.source] else { return nil }
            let kinds = sourceFacts.map { ReviewRecordKind(fact: $0, asOf: asOf) }
            let plannedMinutes = sourceFacts.reduce(0) { $0 + $1.plannedDuration.minutes }
            let visual: ReviewItemRowViewData.Visual
            let amountText: String
            let figures: [String]
            if isRoutine {
                // A routine counts occurrences, so every result is a number of times. One dot for
                // each occurrence reads well for a week. A longer period has too many to draw, so
                // it is a bar of the same counts.
                let times = Dictionary(grouping: kinds, by: { $0 }).mapValues(\.count)
                visual = unit == .week ? .dots(kinds) : .bar(ReviewRecordKind.barKinds.compactMap { kind in
                    guard let count = times[kind], count > 0 else { return nil }
                    return ReviewRecordSegment(kind: kind, weight: count)
                })
                amountText = routineTargetText(summary.targetEvidence)
                    ?? "계획 \(sourceFacts.count)회"
                figures = ReviewRecordKind.allCases.compactMap { kind in
                    times[kind].map { "\(kind.label) \($0)회" }
                }
            } else {
                // A project or 할 일 counts the minutes of its blocks by how each ended. The bar
                // sizes every part by planned minutes. In the text 완료 is the plan, 일부 is
                // the minutes that were entered (the basis of the 한 것 share, and no number
                // without any), and the rest are planned minutes.
                var minutes = [ReviewRecordKind: Int]()
                var enteredMinutes = 0
                for (fact, kind) in zip(sourceFacts, kinds) {
                    minutes[kind, default: 0] += fact.plannedDuration.minutes
                    if kind == .partial {
                        enteredMinutes += max(0, fact.observedDuration?.minutes ?? 0)
                    }
                }
                visual = .bar(ReviewRecordKind.barKinds.compactMap { kind in
                    guard let weight = minutes[kind], weight > 0 else { return nil }
                    return ReviewRecordSegment(kind: kind, weight: weight)
                })
                amountText = "계획 \(durationText(plannedMinutes))"
                figures = ReviewRecordKind.allCases.compactMap { kind in
                    guard let weight = minutes[kind], weight > 0 else { return nil }
                    if kind == .partial {
                        return enteredMinutes > 0
                            ? "\(kind.label) \(durationText(enteredMinutes))" : kind.label
                    }
                    return "\(kind.label) \(durationText(weight))"
                }
            }
            return (plannedMinutes, ReviewItemRowViewData(
                id: summary.source.canonicalOrderKey,
                title: summary.displayTitle,
                amountText: amountText,
                visual: visual,
                figures: figures.joined(separator: " · ")
            ))
        }
        return rows.sorted {
            if $0.plannedMinutes != $1.plannedMinutes { return $0.plannedMinutes > $1.plannedMinutes }
            if $0.row.title != $1.row.title { return $0.row.title < $1.row.title }
            return $0.row.id < $1.row.id
        }.map(\.row)
    }

    private func routineTargetText(_ evidence: ReviewTargetEvidence) -> String? {
        guard case .exact(let target, _) = evidence, let desired = target.desired else { return nil }
        return "목표 \(amount(desired))"
    }

    private func commitment(_ value: CommitmentReviewSummary) -> ReviewCommitmentViewData {
        let target: String
        switch value.targetEvidence {
        case .unavailable:
            target = "당시 목표 알 수 없음"
        case .exact(let intent, _):
            target = targetText(intent)
        }
        let coverage: [String]
        let unknown: Bool
        let conflict: Bool
        switch value.coverage {
        case .duration(let buckets), .factualOnly(let buckets):
            coverage = durationCoverage(buckets)
            unknown = buckets.unknownPlanned.minutes > 0
            conflict = buckets.conflictingPlanned.minutes > 0
        case .occurrences(let buckets):
            coverage = occurrenceCoverage(buckets)
            unknown = buckets.unknown > 0
            conflict = buckets.conflicting > 0
        }
        let status: String
        switch value.completeness {
        case .exact: status = "모두 기록됨"
        case .provisional: status = "진행 중"
        case .incomplete: status = "기록 없음 포함"
        }
        return ReviewCommitmentViewData(
            id: value.source.canonicalOrderKey,
            title: value.displayTitle,
            target: target,
            coverage: coverage,
            status: status,
            hasUnknown: unknown,
            hasConflict: conflict
        )
    }

    private func execution(
        _ value: PlanExecutionReviewFact,
        asOf: Date?
    ) -> ReviewExecutionFactViewData {
        let kind = ReviewRecordKind(fact: value, asOf: asOf)
        // The actual time is a measurement only with the start and the end it was measured
        // between. Now's 완료 stores the planned length and its 일부 the minutes entered, with
        // neither, so those two show no actual time.
        var actual: String?
        if value.observedStart != nil, value.observedEnd != nil,
           let observed = value.observedDuration {
            actual = "실제 \(duration(observed))"
        }
        var outcome = kind.label
        if kind == .partial, let entered = value.observedDuration {
            outcome += " \(duration(entered))"
        }
        let deviations = [
            value.startDeviation.map { "시작 \(signed($0))" },
            value.endDeviation.map { "종료 \(signed($0))" },
        ].compactMap { $0 }
        return ReviewExecutionFactViewData(
            id: value.scheduledBlockID,
            title: value.displayTitle,
            interval: ReviewIntervalLabel.text(for: value.plannedInterval, calendar: calendar),
            actual: actual,
            kind: kind,
            outcome: outcome,
            deviation: deviations.isEmpty ? nil : deviations.joined(separator: " · ")
        )
    }

    private func calibration(
        _ fact: DurationCalibrationFact,
        suggestion: DurationCalibrationSuggestion?
    ) -> ReviewCalibrationViewData {
        let sampleValues = fact.samples.map { duration($0.duration) }.joined(separator: " / ")
        let evidence = sampleValues.isEmpty
            ? "최근 완료 0건"
            : "최근 완료 \(fact.samples.count)건 · \(sampleValues)"
        let proposed: String
        if let suggestion {
            proposed = "제안 \(duration(suggestion.suggestedDuration))"
        } else if fact.samples.count < 3 {
            proposed = "변경 제안 없음 · 기록이 더 필요해요"
        } else if fact.confidence != .high {
            proposed = "변경 제안 없음 · 기록한 시간이 고르지 않아요"
        } else if fact.observedMedian == fact.currentDuration {
            proposed = "변경 제안 없음 · 현재 예상과 같아요"
        } else {
            proposed = "변경 제안 없음 · 지금은 바꿀 수 없는 항목이에요"
        }
        return ReviewCalibrationViewData(
            id: fact.source.canonicalOrderKey,
            suggestion: suggestion,
            title: fact.displayTitle,
            current: "현재 예상 \(duration(fact.currentDuration))",
            samples: evidence,
            proposed: proposed,
            actionTitle: suggestion.map { "\(duration($0.suggestedDuration))으로 바꾸기" }
        )
    }

    private func durationCoverage(_ value: DurationReviewBuckets) -> [String] {
        var rows = ["계획 \(duration(value.planned))"]
        if value.completedActual.minutes > 0 {
            rows.append("\(ReviewRecordKind.completed.label) \(duration(value.completedActual))")
        }
        if value.partialActual.minutes > 0 {
            rows.append("\(ReviewRecordKind.partial.label) \(duration(value.partialActual))")
        }
        if value.explicitlyNotDonePlanned.minutes > 0 {
            rows.append("\(ReviewRecordKind.notDone.label) \(duration(value.explicitlyNotDonePlanned))")
        }
        if value.unknownPlanned.minutes > 0 {
            rows.append("\(ReviewRecordKind.unknown.label) \(duration(value.unknownPlanned))")
        }
        if value.conflictingPlanned.minutes > 0 {
            rows.append("\(ReviewRecordKind.conflicting.label) \(duration(value.conflictingPlanned))")
        }
        if value.ongoingObserved.minutes > 0 {
            rows.append("\(ReviewRecordKind.ongoing.label) \(duration(value.ongoingObserved))")
        }
        return rows
    }

    private func occurrenceCoverage(_ value: OccurrenceReviewBuckets) -> [String] {
        var rows = ["계획 \(value.planned)회", "\(ReviewRecordKind.completed.label) \(value.completed)회"]
        if value.partial > 0 { rows.append("\(ReviewRecordKind.partial.label) \(value.partial)건") }
        if value.explicitlyNotDone > 0 { rows.append("\(ReviewRecordKind.notDone.label) \(value.explicitlyNotDone)건") }
        if value.unknown > 0 { rows.append("\(ReviewRecordKind.unknown.label) \(value.unknown)건") }
        if value.conflicting > 0 { rows.append("\(ReviewRecordKind.conflicting.label) \(value.conflicting)건") }
        if value.ongoing > 0 { rows.append("\(ReviewRecordKind.ongoing.label) \(value.ongoing)건") }
        return rows
    }

    private func targetText(_ target: AllocationTargetIntent) -> String {
        switch target {
        case .none: "목표 없음"
        case .desired(let targetAmount): "목표 \(amount(targetAmount))"
        case .band(let band): "최소 \(amount(band.minimum)) · 목표 \(amount(band.desired))"
        }
    }

    private func amount(_ amount: TargetAmount) -> String {
        switch amount {
        case .duration(let value): duration(value)
        case .occurrences(let value): "\(value.value)회"
        }
    }

    private func duration(_ value: PlanningDuration) -> String {
        durationText(value.minutes)
    }

    /// The one format for a length: "10시간", "1시간 30분", "30분", "0분".
    private func durationText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest)분"
        case (_, 0): return "\(hours)시간"
        default: return "\(hours)시간 \(rest)분"
        }
    }

    private func signed(_ value: TimeSlack) -> String {
        (value.minutes >= 0 ? "+" : "-") + durationText(abs(value.minutes))
    }
}
