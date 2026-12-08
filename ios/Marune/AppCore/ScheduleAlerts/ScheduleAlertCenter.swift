import Foundation
import UserNotifications

/// Whether iOS lets Marune alert.
enum ScheduleAlertPermission: Equatable, Sendable {
    case notAsked
    case allowed
    case denied
}

/// What alerts need of iOS, so that a test can stand in for it. It decides nothing.
@MainActor
protocol ScheduleAlertCenter {
    func permission() async -> ScheduleAlertPermission
    /// Asks the user, which iOS does once, and gives the answer.
    func askPermission() async -> ScheduleAlertPermission
    /// Every request iOS holds for the app, whoever made it.
    func pendingAlerts() async -> [ScheduleAlert]
    /// Adds a request, in place of one with the same identifier.
    func add(_ alert: ScheduleAlert) async throws
    func removePending(_ identifiers: [String])
    /// Every alert of the app that Notification Center still shows.
    func deliveredIdentifiers() async -> [String]
    func removeDelivered(_ identifiers: [String])
}
