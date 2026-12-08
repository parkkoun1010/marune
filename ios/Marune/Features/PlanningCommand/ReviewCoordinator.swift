import Foundation
import Observation

struct ReviewCommandDataSource: Sendable {
    let load: @Sendable (ReviewPeriodSelection, Date) async throws -> ReviewSnapshot
    let apply: @Sendable (
        DurationCalibrationSuggestion,
        DurationCalibrationApproval
    ) async throws -> DurationCalibrationApplyResult
    /// For each unit, the periods before the current one that have area time, as periods back
    /// from the period of the date: 1 is the last completed period. Nearest first.
    let periodsWithAreaTime: @Sendable (Date) async throws -> [ReviewPeriodUnit: [Int]]

    init(
        load: @escaping @Sendable (ReviewPeriodSelection, Date) async throws -> ReviewSnapshot,
        apply: @escaping @Sendable (
            DurationCalibrationSuggestion,
            DurationCalibrationApproval
        ) async throws -> DurationCalibrationApplyResult,
        periodsWithAreaTime: @escaping @Sendable (Date) async throws -> [ReviewPeriodUnit: [Int]] = { _ in [:] }
    ) {
        self.load = load
        self.apply = apply
        self.periodsWithAreaTime = periodsWithAreaTime
    }

    init(store: ScheduleStoreActor, calendar: Calendar) {
        let review = Phase7FReviewService(reader: store, calendar: calendar)
        let calibration = DurationCalibrationApplyService(store: store)
        load = { selection, asOf in
            try await review.makeReview(selection: selection, asOf: asOf)
        }
        apply = { suggestion, approval in
            try await calibration.apply(suggestion: suggestion, approval: approval)
        }
        periodsWithAreaTime = { asOf in
            try await review.periodsWithAreaTime(asOf: asOf)
        }
    }
}

enum ReviewUIState: Equatable, Sendable {
    case loading(ReviewPeriodSelection)
    case content(ReviewPeriodSelection, ReviewPresentation, ReviewSnapshot)
    case applyingCalibration(ReviewPeriodSelection, ReviewPresentation, ReviewSnapshot, String)
    case stale(ReviewPeriodSelection)
    case failed(ReviewPeriodSelection)
}

@MainActor
@Observable
final class ReviewCoordinator {
    private(set) var state: ReviewUIState

    private let dataSource: ReviewCommandDataSource
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let initialSelection: ReviewPeriodSelection
    private let stepsThroughPeriods: Bool
    private let mapper: ReviewPresentationMapper
    private var task: Task<Void, Never>?
    private var serial = 0
    private var periodsTask: Task<Void, Never>?
    private var periodsSerial = 0
    /// The date the selected period was last read as of, so its label does not wait for the load.
    private var referenceNow: Date

    init(
        dataSource: ReviewCommandDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        initialSelection: ReviewPeriodSelection = .lastCompletedWeek,
        stepsThroughPeriods: Bool = false
    ) {
        self.dataSource = dataSource
        self.calendar = calendar
        self.now = now
        self.initialSelection = initialSelection
        self.stepsThroughPeriods = stepsThroughPeriods
        referenceNow = now()
        state = .loading(initialSelection)
        mapper = ReviewPresentationMapper(calendar: calendar)
    }

    var selection: ReviewPeriodSelection {
        switch state {
        case .loading(let value), .content(let value, _, _),
             .applyingCalibration(let value, _, _, _), .stale(let value),
             .failed(let value): value
        }
    }

    var presentation: ReviewPresentation? {
        switch state {
        case .content(_, let value, _), .applyingCalibration(_, let value, _, _): value
        case .loading, .stale, .failed: nil
        }
    }

    /// For each unit, the periods before the current one that have area time: 1 is the last
    /// completed period.
    private var areaTimePeriods: [ReviewPeriodUnit: [Int]] = [:]

    /// The periods of `unit` before the current one that have area time: 1 is the last completed
    /// period. Empty until they are read, and when the read fails.
    func periodsWithAreaTime(for unit: ReviewPeriodUnit) -> [Int] {
        areaTimePeriods[unit] ?? []
    }

    /// The nearest earlier period of the selected unit with area time, if there is one.
    private var previousPeriod: ReviewPeriodSelection? {
        let current = selection.periodsBack
        return periodsWithAreaTime(for: selection.unit).filter { $0 > current }.min().map {
            ReviewPeriodSelection(unit: selection.unit, periodsBack: $0)
        }
    }

    /// The nearest later period with area time, or the current period, which is always reachable.
    /// A step forward from the current period goes nowhere.
    private var nextPeriod: ReviewPeriodSelection? {
        let current = selection.periodsBack
        guard current > 0 else { return nil }
        let later = periodsWithAreaTime(for: selection.unit).filter { $0 < current }.max() ?? 0
        return ReviewPeriodSelection(unit: selection.unit, periodsBack: later)
    }

    var canStepToPreviousPeriod: Bool { previousPeriod != nil }
    var canStepToNextPeriod: Bool { nextPeriod != nil }

    func stepToPreviousPeriod() {
        if let previousPeriod { select(previousPeriod) }
    }

    func stepToNextPeriod() {
        if let nextPeriod { select(nextPeriod) }
    }

    /// Shows the period of `unit` that holds the start of the period on screen. When the one on
    /// screen is the current period, it shows the current period of `unit`.
    func selectUnit(_ unit: ReviewPeriodUnit) {
        guard unit != selection.unit, !isApplying else { return }
        let resolver = ReviewPeriodResolver(calendar: calendar)
        if !selection.isCurrentPeriod,
           let shown = try? resolver.resolve(selection, asOf: referenceNow) {
            select(resolver.selection(of: unit, containing: shown.start, asOf: referenceNow))
        } else {
            select(ReviewPeriodSelection(unit: unit, periodsBack: 0))
        }
    }

    /// The selected period as a label, such as "11월 9일–15일 · 진행 중" or "2026년 11월". It
    /// follows the selection at once, before the period has loaded.
    var periodLabel: String {
        guard let period = try? ReviewPeriodResolver(calendar: calendar).resolve(
            selection, asOf: referenceNow
        ) else { return presentation?.period ?? "" }
        return ReviewPeriodLabel.text(for: period, selection: selection, calendar: calendar)
    }

    var isApplying: Bool {
        if case .applyingCalibration = state { return true }
        return false
    }

    func start() {
        load(initialSelection)
        loadPeriods()
    }

    func select(_ selection: ReviewPeriodSelection) {
        guard selection != self.selection, !isApplying else { return }
        load(selection)
    }

    func refresh() {
        load(selection)
        loadPeriods()
    }

    func apply(_ suggestion: DurationCalibrationSuggestion) {
        guard case .content(let selection, let presentation, let snapshot) = state else { return }
        let approval = DurationCalibrationApproval(
            suggestionID: suggestion.id,
            source: suggestion.source,
            currentDuration: suggestion.currentDuration,
            suggestedDuration: suggestion.suggestedDuration,
            reviewRevision: suggestion.reviewRevision,
            basedOnPlanningRevision: suggestion.basedOnPlanningRevision,
            evidenceFingerprint: suggestion.evidenceFingerprint,
            sourceValueFingerprint: suggestion.sourceValueFingerprint,
            approvedAt: now()
        )
        let owner = nextSerial()
        state = .applyingCalibration(selection, presentation, snapshot, suggestion.id.rawValue)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await dataSource.apply(suggestion, approval)
                guard owns(owner) else { return }
                switch result {
                case .applied:
                    load(selection)
                case .unchanged, .stale:
                    state = .stale(selection)
                }
            } catch {
                guard owns(owner) else { return }
                state = .failed(selection)
            }
        }
    }

    func cancel() {
        serial += 1
        task?.cancel()
        task = nil
        periodsSerial += 1
        periodsTask?.cancel()
        periodsTask = nil
    }

    func waitForCurrentOperation() async {
        await task?.value
        await periodsTask?.value
    }

    /// Reads which periods before the current one have area time, for every unit, for the
    /// stepper. A read that fails leaves no earlier period, so the arrows stay off.
    private func loadPeriods() {
        guard stepsThroughPeriods else { return }
        periodsSerial += 1
        let owner = periodsSerial
        periodsTask?.cancel()
        let asOf = now()
        periodsTask = Task { [weak self] in
            guard let self else { return }
            let periods = (try? await dataSource.periodsWithAreaTime(asOf)) ?? [:]
            guard !Task.isCancelled, periodsSerial == owner else { return }
            areaTimePeriods = periods
        }
    }

    private func load(_ selection: ReviewPeriodSelection) {
        let owner = nextSerial()
        let asOf = now()
        referenceNow = asOf
        state = .loading(selection)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await dataSource.load(selection, asOf)
                guard owns(owner) else { return }
                state = .content(selection, mapper.map(snapshot), snapshot)
            } catch {
                guard owns(owner) else { return }
                state = .failed(selection)
            }
        }
    }

    private func nextSerial() -> Int {
        serial += 1
        task?.cancel()
        return serial
    }

    private func owns(_ owner: Int) -> Bool {
        !Task.isCancelled && serial == owner
    }
}
