import Combine
import Foundation
import Observation
import SwiftData

/// Marune's alerts (2026-12-03): the choices of 관리 › 알림, whether iOS lets Marune alert, and keeping
/// the requests iOS holds the same as what `ScheduleAlertPlanner` decides.
@MainActor
@Observable
final class ScheduleAlerts {
    private(set) var choices: ScheduleAlertChoices
    /// What iOS said when last asked.
    private(set) var permission: ScheduleAlertPermission?

    /// Whether an alert is chosen that iOS keeps from coming.
    var isBlocked: Bool { permission == .denied && !choices.areAllOff }

    @ObservationIgnored private let center: any ScheduleAlertCenter
    @ObservationIgnored private let choiceStore: ScheduleAlertChoiceStore
    @ObservationIgnored private let readBlocks: @Sendable (Date) async throws -> [ScheduleAlertBlock]
    @ObservationIgnored private let calendar: @Sendable () -> Calendar
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let saveDelay: TimeInterval
    @ObservationIgnored private var lastRun: Task<Void, Never>?
    @ObservationIgnored private var saves: AnyCancellable?

    init(
        center: any ScheduleAlertCenter,
        choiceStore: ScheduleAlertChoiceStore,
        readBlocks: @escaping @Sendable (Date) async throws -> [ScheduleAlertBlock],
        calendar: @escaping @Sendable () -> Calendar = { .current },
        now: @escaping @Sendable () -> Date = { Date() },
        saveDelay: TimeInterval = 1.5
    ) {
        self.center = center
        self.choiceStore = choiceStore
        self.readBlocks = readBlocks
        self.calendar = calendar
        self.now = now
        self.saveDelay = saveDelay
        choices = choiceStore.load()
    }

    func chooseSchedule(_ lead: ScheduleAlertLead) async {
        choices.schedule = lead
        await choicesChanged(asks: lead != .off)
    }

    func chooseWork(_ lead: ScheduleAlertLead) async {
        choices.work = lead
        await choicesChanged(asks: lead != .off)
    }

    func chooseMemo(_ time: ScheduleAlertMemoTime) async {
        choices.memo = time
        await choicesChanged(asks: time != .off)
    }

    /// iOS asks the user only the first time. Whatever the answer, the choice stays.
    private func choicesChanged(asks: Bool) async {
        choiceStore.save(choices)
        if asks, await center.permission() == .notAsked {
            permission = await center.askPermission()
        }
        await setAgain().value
    }

    /// Sets the alerts again, after any run under way, so that the latest has the last word.
    @discardableResult
    func setAgain() -> Task<Void, Never> {
        let previous = lastRun
        let run = Task {
            await previous?.value
            await setOnce()
        }
        lastRun = run
        return run
    }

    /// Sets the alerts again shortly after a save of `container`, by whichever context, and once for a
    /// burst of saves, so that a block moved or cancelled while the app is open loses its old alert.
    func watchSaves(of container: ModelContainer) {
        saves = Self.saves(of: container)
            .debounce(for: .seconds(saveDelay), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.setAgain() }
    }

    /// A save is heard on the thread that made it, which is seldom the main one.
    private nonisolated static func saves(of container: ModelContainer) -> AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: ModelContext.didSave)
            .filter { ($0.object as? ModelContext)?.container === container }
            .map { _ in }
            .eraseToAnyPublisher()
    }

    private func setOnce() async {
        let permission = await center.permission()
        if self.permission != permission { self.permission = permission }
        let choices = choices
        let time = now()
        var blocks: [ScheduleAlertBlock] = []
        if !choices.areAllOff {
            do {
                blocks = try await readBlocks(time)
            } catch {
                // What was set stays until the store can be read.
                AppLogger.schedule.error(
                    "Alerts were not set again errorType=\(String(reflecting: type(of: error)), privacy: .public)"
                )
                return
            }
        }
        let alerts = permission == .allowed
            ? ScheduleAlertPlanner.alerts(for: blocks, choices: choices, now: time, calendar: calendar())
            : []
        let wanted = Set(alerts.map(\.identifier))

        let pending = await center.pendingAlerts().filter { ScheduleAlertPlanner.isMarunes($0.identifier) }
        let stale = pending.map(\.identifier).filter { !wanted.contains($0) }
        if !stale.isEmpty { center.removePending(stale) }
        for alert in alerts where !pending.contains(alert) {
            do {
                try await center.add(alert)
            } catch {
                AppLogger.schedule.error(
                    "An alert was not set errorType=\(String(reflecting: type(of: error)), privacy: .public)"
                )
            }
        }

        // An alert already shown says what no longer holds once its block is cancelled or replaced, or
        // is to alert again.
        let outdated = Set(blocks.compactMap { block -> String? in
            let identifier = ScheduleAlertPlanner.identifier(forBlockID: block.id)
            return block.planState != .planned || wanted.contains(identifier) ? identifier : nil
        })
        let shown = await center.deliveredIdentifiers().filter(outdated.contains)
        if !shown.isEmpty { center.removeDelivered(shown) }
    }
}
