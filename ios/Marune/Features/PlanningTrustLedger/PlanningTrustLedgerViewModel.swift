import Foundation
import Observation

@MainActor
@Observable
final class PlanningTrustLedgerViewModel {
    private(set) var events: [PlanningTrustEventPresentation] = []
    private(set) var isLoading = false
    private(set) var hasMore = true
    private(set) var loadFailed = false

    @ObservationIgnored private let store: ScheduleStoreActor
    @ObservationIgnored private var nextBeforeOrdinal: Int64?

    init(store: ScheduleStoreActor) {
        self.store = store
    }

    func loadInitial() async {
        guard events.isEmpty, !isLoading else { return }
        await loadMore()
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        isLoading = true
        loadFailed = false
        do {
            let page = try await store.fetchPlanningTrustEvents(
                beforeOrdinal: nextBeforeOrdinal,
                limit: 50
            )
            let sources = Array(Set(page.events.flatMap(PlanningTrustLedgerPresentation.sources)))
            let titles = try await store.fetchPlanningTrustSourceTitles(sources)
            events.append(contentsOf: page.events.map {
                PlanningTrustLedgerPresentation.make(event: $0, titles: titles)
            })
            nextBeforeOrdinal = page.nextBeforeOrdinal
            hasMore = page.nextBeforeOrdinal != nil
        } catch {
            loadFailed = true
        }
        isLoading = false
    }
}
