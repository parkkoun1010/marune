import Foundation
import Testing
@testable import Marune

enum PlanningTestSupport {
    static let referenceNow = Date(timeIntervalSince1970: 1_800_100_000)
    static let blockID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    static let projectID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
    static let stepID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
    static let routineID = UUID(uuidString: "40000000-0000-0000-0000-000000000001")!
    static let lifeAreaID = UUID(uuidString: "60000000-0000-0000-0000-000000000001")!

    static func calendar(_ identifier: String = "Asia/Seoul") -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "en_US_POSIX")
        value.timeZone = TimeZone(identifier: identifier)!
        return value
    }

    static func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        timeZone: String = "Asia/Seoul"
    ) -> Date {
        calendar(timeZone).date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    static func step(
        id: UUID = stepID,
        title: String = "PRIVATE STEP TITLE",
        status: WorkItemStatus = .notStarted,
        minutes: Int? = 90,
        deadline: WorkItemDeadline = .none,
        sortOrder: Int = 0,
        updatedAt: Date = referenceNow
    ) -> PlanningProjectStepSnapshot {
        PlanningProjectStepSnapshot(
            id: id,
            displayTitle: title,
            status: status,
            estimatedMinutes: minutes,
            deadline: deadline,
            sortOrder: sortOrder,
            updatedAt: updatedAt
        )
    }

    static func project(
        id: UUID = projectID,
        title: String = "PRIVATE PROJECT TITLE",
        pace: PaceState = .frontline,
        sortOrder: Int = 0,
        deadline: Date? = referenceNow.addingTimeInterval(86_400),
        steps: [PlanningProjectStepSnapshot] = [step()],
        lifeAreaID: UUID? = lifeAreaID,
        updatedAt: Date = referenceNow
    ) -> PlanningProjectSnapshot {
        PlanningProjectSnapshot(
            id: id,
            displayTitle: title,
            status: .active,
            pace: pace,
            sortOrder: sortOrder,
            deadline: deadline,
            lifeAreaID: lifeAreaID,
            steps: steps,
            updatedAt: updatedAt
        )
    }

    static func routine(
        id: UUID = routineID,
        title: String = "PRIVATE ROUTINE TITLE",
        pace: PaceState = .maintenance,
        normal: Int = 30,
        reduced: Int = 20,
        minimum: Int = 10,
        target: Int = 3,
        sortOrder: Int = 0,
        createdAt: Date = Date(timeIntervalSince1970: 1_600_000_000),
        lifeAreaID: UUID? = lifeAreaID,
        updatedAt: Date? = nil
    ) -> PlanningRoutineSnapshot {
        PlanningRoutineSnapshot(
            id: id,
            displayTitle: title,
            pace: pace,
            normalMinutes: normal,
            reducedMinutes: reduced,
            minimumMinutes: minimum,
            targetOccurrencesPerWeek: target,
            sortOrder: sortOrder,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil,
            createdAt: createdAt,
            updatedAt: updatedAt ?? createdAt
        )
    }
}
