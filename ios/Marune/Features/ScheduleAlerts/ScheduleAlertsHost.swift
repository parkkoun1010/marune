import SwiftData
import SwiftUI
import UIKit

extension View {
    /// Keeps the alerts of `persistence`'s plan set while this view is the app, and gives 관리 › 알림
    /// what it shows.
    func scheduleAlerts(of persistence: PersistenceController) -> some View {
        modifier(ScheduleAlertsHost(persistence: persistence))
    }
}

/// Sets the alerts again when the app comes forward, launch included, when it goes to the background,
/// and shortly after a save. A choice of 관리 › 알림 sets them itself.
private struct ScheduleAlertsHost: ViewModifier {
    private let container: ModelContainer
    @State private var alerts: ScheduleAlerts
    @Environment(\.scenePhase) private var scenePhase

    init(persistence: PersistenceController) {
        container = persistence.container
        _alerts = State(initialValue: .app(persistence))
    }

    func body(content: Content) -> some View {
        content
            .environment(alerts)
            .task { alerts.watchSaves(of: container) }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: alerts.setAgain()
                case .background: setBeforeSuspension()
                default: break
                }
            }
    }

    /// iOS lets the app finish this before it is suspended.
    private func setBeforeSuspension() {
        let application = UIApplication.shared
        var time = UIBackgroundTaskIdentifier.invalid
        time = application.beginBackgroundTask(withName: "scheduleAlerts") {
            application.endBackgroundTask(time)
            time = .invalid
        }
        Task {
            await alerts.setAgain().value
            application.endBackgroundTask(time)
            time = .invalid
        }
    }
}

extension ScheduleAlerts {
    /// A launch argument of DEBUG builds, with which a test lets a store in memory reach iOS.
    nonisolated static let reachIOSArgument = "-scheduleAlertsReachIOS"
    /// A launch argument of DEBUG builds, with which a store in memory reads as if iOS had said no.
    nonisolated static let deniedArgument = "-scheduleAlertsDenied"

    static func app(_ persistence: PersistenceController) -> ScheduleAlerts {
        let owner = persistence.planningOwner
        // Only the app's own store has a generation.
        let hasOwnStore = persistence.activeGeneration != nil
        let process = ProcessInfo.processInfo
        let reachesIOS = reachesIOS(
            hasOwnStore: hasOwnStore,
            arguments: process.arguments,
            environment: process.environment
        )
        return ScheduleAlerts(
            center: reachesIOS
                ? SystemScheduleAlertCenter()
                : SilentScheduleAlertCenter(answer: process.arguments.contains(deniedArgument) ? .denied : .allowed),
            choiceStore: ScheduleAlertChoiceStore(defaults: hasOwnStore ? .standard : inMemoryDefaults),
            readBlocks: { try await owner.fetchScheduleAlertBlocks(now: $0) }
        )
    }

    /// A store in memory never reaches iOS, unless a launch argument says so, and the unit tests, which
    /// run inside the app, never do.
    nonisolated static func reachesIOS(
        hasOwnStore: Bool,
        arguments: [String],
        environment: [String: String]
    ) -> Bool {
#if DEBUG
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        if arguments.contains(reachIOSArgument) { return true }
#endif
        return hasOwnStore
    }

    /// The choices of a store in memory: all 없음 at each launch, and apart from the user's.
    private static let inMemoryDefaults: UserDefaults = {
        let name = "ScheduleAlertsInMemory"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()
}
