import Observation
import UIKit
import UserNotifications

/// Shows an alert that comes while the app is open as a banner, as any other, and counts the taps on
/// alerts: each opens Today.
@MainActor
@Observable
final class ScheduleAlertTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ScheduleAlertTaps()

    private(set) var count = 0

    /// Called before the app has finished launching, or iOS would not tell it of the tap that launched it.
    static func listen() {
        UNUserNotificationCenter.current().delegate = shared
    }

    /// Whether a sheet is open, which may hold what the user typed.
    static var hasOpenSheet: Bool {
        UIApplication.shared.connectedScenes.contains {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in self.count += 1 }
        // On the thread iOS called on, which is the one it wants the answer on.
        completionHandler()
    }
}
