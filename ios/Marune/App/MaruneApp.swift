import OSLog
import SwiftUI

#if DEBUG && MARUNE_CONTROLLED_VALIDATION
@main
struct MaruneControlledValidationApp: App {
    private let persistenceResult: Result<PersistenceController, Error>

    init() {
        do {
            persistenceResult = .success(try PersistenceController.live())
        } catch {
            AppLogger.persistence.error(
                "Failed to initialize the controlled validation store: \(String(describing: error), privacy: .public)"
            )
            persistenceResult = .failure(error)
        }
    }

    var body: some Scene {
        WindowGroup {
            Phase8CControlledValidationView(persistenceResult: persistenceResult)
                .maruneAppVisualFoundation()
        }
    }
}
#else
@main
struct MaruneApp: App {
    private let persistenceResult: Result<PersistenceController, Error>

    init() {
#if DEBUG // MVP (submission 2026-12-08)
        defer { UsualWeekDemoSeed.runIfAsked(persistenceResult) } // MVP (submission 2026-12-08)
#endif // MVP (submission 2026-12-08)
        ScheduleAlertTaps.listen()
        do {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-planningInteractionSlice1QA") {
                let referenceNow = PlanningInteractionQA.referenceNow
                persistenceResult = .success(try PersistenceController.preview(
                    currentTimeProvider: { referenceNow }
                ))
                return
            }
            if ProcessInfo.processInfo.arguments.contains("-uiTestingInMemoryStore") {
                persistenceResult = .success(try PersistenceController.preview())
                return
            }
#endif
            persistenceResult = .success(try PersistenceController.live())
        } catch {
            AppLogger.persistence.error(
                "Failed to initialize the persistent store: \(String(describing: error), privacy: .public)"
            )
            persistenceResult = .failure(error)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(persistenceResult: persistenceResult)
                .maruneAppVisualFoundation()
        }
    }
}
#endif
