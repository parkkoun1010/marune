import Foundation
import Observation

/// What Today's search shows for the words typed. It reads the blocks when the search opens, and again
/// after a change made from a result, and looks through them in memory.
@MainActor
@Observable
final class ScheduleSearchModel {
    var query = "" {
        didSet {
            if query != oldValue { search() }
        }
    }
    /// Nil while nothing is typed, and until what is typed was looked up.
    private(set) var results: ScheduleSearchResults?
    private(set) var readFailed = false
    private var index: ScheduleSearchIndex?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    @ObservationIgnored private let dataSource: ScheduleCalendarDataSource
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: @Sendable () -> Date

    init(
        dataSource: ScheduleCalendarDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date
    ) {
        self.dataSource = dataSource
        self.calendar = calendar
        self.now = now
    }

    var nothingIsTyped: Bool { query.allSatisfy(\.isWhitespace) }
    var isReading: Bool { index == nil && !readFailed }

    /// Reads every planned block from a year back to a year ahead, and looks again for what is typed.
    func load() async {
        readFailed = false
        do {
            let snapshot = try await dataSource.fetchMonth(window)
            // As on the calendar, these are context: without them a block is still found by its own names.
            let areas = (try? await dataSource.fetchLifeAreaList?()) ?? []
            let projectTitles = (try? await dataSource.fetchProjectTitles?()) ?? [:]
            let calendar = calendar
            index = await Task.detached(priority: .userInitiated) {
                ScheduleSearchIndex(
                    items: ScheduleCalendarProjectionBuilder(context: ScheduleCalendarContext(calendar: calendar))
                        .makeBlocks(
                            snapshot: snapshot,
                            categoryColors: areas.activeColors,
                            categorySymbols: areas.activeSymbols
                        ),
                    categoryNames: Dictionary(areas.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
                    projectTitles: projectTitles,
                    calendar: calendar
                )
            }.value
        } catch {
            index = nil
            readFailed = true
        }
        search()
    }

    func waitForSearch() async {
        await searchTask?.value
    }

    private var window: ScheduleQuery {
        let context = ScheduleCalendarContext(calendar: calendar)
        let today = context.dayInterval(containing: now())
        return ScheduleQuery(
            start: context.adding(.year, value: -1, to: today.start),
            end: context.adding(.day, value: 1, to: context.adding(.year, value: 1, to: today.start))
        )
    }

    private func search() {
        searchTask?.cancel()
        guard let index, !nothingIsTyped else {
            results = nil
            return
        }
        let query = query
        let now = now()
        searchTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                index.results(for: query, now: now)
            }.value
            // A syllable being typed passes through ones that find nothing (횡, on the way from 회 to
            // 회의), so what was found stays a moment.
            if found?.isEmpty == true {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            results = found
        }
    }
}
