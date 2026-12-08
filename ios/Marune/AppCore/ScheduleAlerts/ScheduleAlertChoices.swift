import Foundation

/// How long before an 일정, a 할 일, or a 루틴 starts its alert comes.
enum ScheduleAlertLead: String, CaseIterable, Sendable {
    case off
    case atStart
    case minutes5
    case minutes10
    case minutes15
    case minutes30
    case hour1

    /// Nil for no alert.
    var minutes: Int? {
        switch self {
        case .off: nil
        case .atStart: 0
        case .minutes5: 5
        case .minutes10: 10
        case .minutes15: 15
        case .minutes30: 30
        case .hour1: 60
        }
    }

    var koreanName: String {
        switch self {
        case .off: "없음"
        case .atStart: "시작할 때"
        case .minutes5: "5분 전"
        case .minutes10: "10분 전"
        case .minutes15: "15분 전"
        case .minutes30: "30분 전"
        case .hour1: "1시간 전"
        }
    }
}

/// When the alert of a 메모, which has no time of its own, comes: at 9 in the morning of its first day
/// or of the day before.
enum ScheduleAlertMemoTime: String, CaseIterable, Sendable {
    case off
    case sameDay
    case dayBefore

    static let hour = 9

    /// Nil for no alert.
    var daysBefore: Int? {
        switch self {
        case .off: nil
        case .sameDay: 0
        case .dayBefore: 1
        }
    }

    var koreanName: String {
        switch self {
        case .off: "없음"
        case .sameDay: "당일 오전 9시"
        case .dayBefore: "하루 전 오전 9시"
        }
    }
}

/// The choices of 관리 › 알림 (2026-12-03), all 없음 until one is picked.
struct ScheduleAlertChoices: Equatable, Sendable {
    /// 일정
    var schedule = ScheduleAlertLead.off
    /// 할 일과 루틴
    var work = ScheduleAlertLead.off
    /// 메모
    var memo = ScheduleAlertMemoTime.off

    var areAllOff: Bool { self == ScheduleAlertChoices() }
}

/// Keeps the choices in UserDefaults, so they belong to this device and no backup carries them.
struct ScheduleAlertChoiceStore {
    static let scheduleKey = "marune.scheduleAlerts.schedule"
    static let workKey = "marune.scheduleAlerts.work"
    static let memoKey = "marune.scheduleAlerts.memo"

    let defaults: UserDefaults

    /// A value this build does not know reads as 없음.
    func load() -> ScheduleAlertChoices {
        ScheduleAlertChoices(
            schedule: defaults.string(forKey: Self.scheduleKey).flatMap(ScheduleAlertLead.init) ?? .off,
            work: defaults.string(forKey: Self.workKey).flatMap(ScheduleAlertLead.init) ?? .off,
            memo: defaults.string(forKey: Self.memoKey).flatMap(ScheduleAlertMemoTime.init) ?? .off
        )
    }

    func save(_ choices: ScheduleAlertChoices) {
        defaults.set(choices.schedule.rawValue, forKey: Self.scheduleKey)
        defaults.set(choices.work.rawValue, forKey: Self.workKey)
        defaults.set(choices.memo.rawValue, forKey: Self.memoKey)
    }
}
