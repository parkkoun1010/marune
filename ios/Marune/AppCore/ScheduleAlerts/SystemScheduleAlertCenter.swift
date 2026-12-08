import Foundation
import UserNotifications

/// iOS's own notification center.
struct SystemScheduleAlertCenter: ScheduleAlertCenter {
    private var center: UNUserNotificationCenter { .current() }

    func permission() async -> ScheduleAlertPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        @unknown default: .denied
        }
    }

    func askPermission() async -> ScheduleAlertPermission {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await permission()
    }

    func pendingAlerts() async -> [ScheduleAlert] {
        await center.pendingNotificationRequests().map { request in
            ScheduleAlert(
                identifier: request.identifier,
                // A request that has no time left, or whose time is not one date, is not one of these.
                fireDate: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantPast,
                title: request.content.title,
                body: request.content.body
            )
        }
    }

    func add(_ alert: ScheduleAlert) async throws {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        try await center.add(UNNotificationRequest(
            identifier: alert.identifier,
            content: content,
            trigger: Self.trigger(at: alert.fireDate)
        ))
    }

    func removePending(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func deliveredIdentifiers() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func removeDelivered(_ identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    /// One instant, spelled out in a calendar and a zone of its own, so that the device's calendar and
    /// the zone the user travels to do not move it.
    static func trigger(at date: Date) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return UNCalendarNotificationTrigger(
            dateMatching: calendar.dateComponents(
                [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
                from: date
            ),
            repeats: false
        )
    }
}

/// In iOS's place where Marune must not reach it: a store in memory, and the unit tests. It asks
/// nobody and sets nothing.
struct SilentScheduleAlertCenter: ScheduleAlertCenter {
    var answer = ScheduleAlertPermission.allowed

    func permission() async -> ScheduleAlertPermission { answer }
    func askPermission() async -> ScheduleAlertPermission { answer }
    func pendingAlerts() async -> [ScheduleAlert] { [] }
    func add(_ alert: ScheduleAlert) async throws {}
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() async -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
}
