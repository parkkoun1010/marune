import Foundation
import Observation

@MainActor
final class FirstRunProgressStore {
    private let defaults: UserDefaults
    private let checkpointKey = "marune.firstRun.v1.checkpoint"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var checkpoint: FirstRunCheckpoint {
        FirstRunCheckpoint(rawValue: defaults.integer(forKey: checkpointKey)) ?? .notStarted
    }

    var isCompleted: Bool { checkpoint == .completed }

    func save(_ checkpoint: FirstRunCheckpoint) {
        guard checkpoint > self.checkpoint else { return }
        defaults.set(checkpoint.rawValue, forKey: checkpointKey)
    }
}

@MainActor
@Observable
final class FirstRunCoordinator {
    private(set) var director: FirstRunConversationDirector
    private(set) var isBusy = false
    private(set) var didComplete = false

    var state: FirstRunConversationState { director.state }

    private let dataSource: FirstRunDataSource
    private let progress: FirstRunProgressStore
    private let now: @Sendable () -> Date

    init(
        knownFacts: FirstRunKnownFacts,
        checkpoint: FirstRunCheckpoint,
        dataSource: FirstRunDataSource,
        progress: FirstRunProgressStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        director = FirstRunConversationDirector(knownFacts: knownFacts, checkpoint: checkpoint)
        self.dataSource = dataSource
        self.progress = progress
        self.now = now
    }

    init(
        state: FirstRunConversationState,
        dataSource: FirstRunDataSource,
        progress: FirstRunProgressStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        director = FirstRunConversationDirector(state: state)
        self.dataSource = dataSource
        self.progress = progress
        self.now = now
    }

    func send(_ input: FirstRunInput) {
        guard !isBusy else { return }
        Task { await process(input) }
    }

    private func process(_ input: FirstRunInput) async {
        do {
            let transition = try director.send(input)
            for effect in transition.effects {
                try await perform(effect)
            }
        } catch {
            _ = try? director.send(.effectFailed(String(describing: error)))
        }
    }

    private func perform(_ effect: FirstRunEffect) async throws {
        switch effect {
        case .requestCalendarPermission:
            try await busy { [dataSource] in
                let value = try await dataSource.requestCalendarAccess()
                await self.process(.calendarPermissionResolved(value))
            }
        case .loadCalendars:
            try await busy { [dataSource] in
                let values = try await dataSource.loadCalendars()
                await self.process(.calendarsLoaded(values))
            }
        case .loadCalendarEvents(let ids, let week):
            try await busy { [dataSource] in
                let values = try await dataSource.loadEvents(ids, week)
                await self.process(.calendarEventsLoaded(values))
            }
        case .confirmReality(let values):
            try await busy { [dataSource, now] in
                let facts = try await dataSource.confirmReality(values, now())
                await self.process(.realityCommitted(facts))
            }
        case .confirmLifeStructure(let draft):
            try await busy { [dataSource, now] in
                let (receipt, facts) = try await dataSource.confirmLifeStructure(draft, now())
                await self.process(.lifeStructureCommitted(receipt, facts))
            }
        case .saveCheckpoint(let checkpoint):
            progress.save(checkpoint)
        case .complete:
            progress.save(.completed)
            didComplete = true
        }
    }

    private func busy(
        _ operation: @escaping @MainActor () async throws -> Void
    ) async throws {
        isBusy = true
        defer { isBusy = false }
        try await operation()
    }
}
