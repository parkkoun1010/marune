#if DEBUG
import Foundation
import SwiftUI

/// A real store at a fixed clock for the weekly list's screenshots and journeys (step 1 S5): the
/// app's own screens, store, and planning, on Wednesday 2026-11-25 09:00 in Seoul. The week holds
/// routines at each level and two at rest, a project with a begun task, a due one, one already
/// placed, a later one, and two with no deadline, a project on hold, and three tasks of their own.
enum WeeklyPlanListJourneyFixture {
    static let argument = "-weeklyListJourneyUITestFixture"

    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }()

    /// With this as well, the clock is 09:07 and Wednesday has an 일정 that ends at 16:40, so a plan's
    /// starts show the quarter hours (step 1 S12's screenshots).
    static let offQuarterClockArgument = "-weeklyListJourneyOffQuarterClock"

    static var now: Date {
        ProcessInfo.processInfo.arguments.contains(offQuarterClockArgument)
            ? date(day: 25, hour: 9, minute: 7)
            : date(day: 25, hour: 9)
    }

    @MainActor
    static func makeView() -> some View {
        WeeklyPlanListJourneyHost()
    }

    static func date(month: Int = 11, day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    fileprivate static func seed(_ persistence: PersistenceController) async throws {
        let store = persistence.planningOwner
        let made = date(day: 23, hour: 9)
        func area(_ name: String) async throws -> UUID {
            try await store.createLifeAreaForAssignment(name: name, symbolName: nil, at: made).id
        }
        let study = try await area("학업")
        let health = try await area("운동")
        let living = try await area("생활")

        let everyDay = try RecurringWeekdaySet(bitmask: 0b111_1111)
        let weekdays = try RecurringWeekdaySet(bitmask: 0b011_1110)
        for (label, kind, days, start, length) in [
            ("수면", RecurringTimePatternKind.sleep, everyDay, 23 * 60, 8 * 60),
            ("수업", .fixedCommitment, weekdays, 10 * 60, 2 * 60),
            ("오후 수업", .fixedCommitment, weekdays, 14 * 60, 2 * 60),
        ] {
            _ = try await store.createRecurringTimePattern(
                values: RecurringTimePatternWriteValues(
                    label: label, kind: kind, weekdays: days,
                    timeShape: .fixed(startMinute: start, durationMinutes: length),
                    treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
                    travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
                ),
                at: made
            )
        }

        func project(_ title: String, _ classification: ProjectClassification, deadline: Date?, area: UUID) async throws -> UUID {
            let stored = classification.stored(keepingPace: .maintenance)
            return try await store.createProject(
                values: ProjectWriteValues(
                    title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: deadline,
                    status: stored.status, paceState: stored.pace, lifeAreaID: area, activityCategoryID: nil
                ),
                at: made
            ).id
        }
        let career = try await project("취업 준비", .maintenance, deadline: nil, area: study)
        let club = try await project("동아리", .onHold, deadline: date(month: 12, day: 5), area: living)

        func routine(
            _ title: String, _ pace: PaceState, minutes: Int, times: Int, area: UUID, project: UUID? = nil
        ) async throws -> UUID {
            try await store.createRoutine(
                values: RoutineWriteValues(
                    title: title, notes: nil, paceState: pace, normalMinutes: minutes,
                    reducedMinutes: minutes, minimumMinutes: minutes, targetOccurrencesPerWeek: times,
                    lifeAreaID: area, activityCategoryID: nil, projectID: project
                ),
                at: made
            ).id
        }
        let exercise = try await routine("운동", .maintenance, minutes: 60, times: 3, area: health)
        let english = try await routine("영어 공부", .frontline, minutes: 30, times: 4, area: study)
        _ = try await routine("독서", .maintenance, minutes: 30, times: 2, area: living)
        _ = try await routine("명상", .dormant, minutes: 20, times: 3, area: living)
        _ = try await routine("밴드 연습", .frontline, minutes: 60, times: 1, area: living, project: club)

        func task(
            _ title: String, minutes: Int?, due: Date? = nil, placement: WorkItemPlacement
        ) async throws -> PlanningWriteReceipt {
            try await store.createWorkItem(
                values: WorkItemWriteValues(
                    title: title, notes: nil, status: .notStarted, estimatedMinutes: minutes,
                    isCritical: false,
                    deadline: try due.map { try WorkItemDeadline.dateOnly(on: $0, calendar: calendar) } ?? .none,
                    placement: placement
                ),
                at: made
            )
        }
        let inCareer = WorkItemPlacement.project(projectID: career)
        let portfolio = try await task("포트폴리오 정리", minutes: 180, placement: inCareer)
        _ = try await task("자기소개서", minutes: 60, due: date(day: 28), placement: inCareer)
        _ = try await task("면접 준비", minutes: 90, due: date(month: 12, day: 10), placement: inCareer)
        let review = try await task("이력서 검토", minutes: 60, placement: inCareer)
        _ = try await task("회사 조사", minutes: 90, placement: inCareer)
        _ = try await task("추천서 부탁", minutes: nil, placement: inCareer)
        _ = try await task("발표 준비", minutes: 60, due: date(day: 29), placement: .project(projectID: club))
        _ = try await task("과제 제출", minutes: 120, due: date(day: 26), placement: .standalone(lifeAreaID: study))
        _ = try await task("은행 서류", minutes: 30, due: date(month: 12, day: 20), placement: .standalone(lifeAreaID: living))
        _ = try await task("정리하기", minutes: 45, placement: .standalone(lifeAreaID: living))

        // 포트폴리오 정리 is 진행 중 with an hour done on Monday, so its 남은 시간 starts at 2시간.
        _ = try await store.setWorkItemStatus(
            id: portfolio.id, expectedUpdatedAt: portfolio.updatedAt, status: .inProgress, at: made
        )
        let blockMade = date(day: 24, hour: 9)
        let worked = try await store.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: portfolio.id, allocatedMinutes: 60,
                plannedStart: date(day: 23, hour: 17), plannedEnd: date(day: 23, hour: 18)
            ),
            at: blockMade
        )
        _ = try await store.logManualExecution(
            draft: ManualExecutionDraft(blockID: worked.id, durationSeconds: 3_600, state: .partial),
            expectedBlockUpdatedAt: worked.updatedAt,
            at: now
        )
        // 이력서 검토 is already placed on Thursday.
        _ = try await store.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: review.id, allocatedMinutes: 60,
                plannedStart: date(day: 26, hour: 17), plannedEnd: date(day: 26, hour: 18)
            ),
            at: blockMade
        )
        if ProcessInfo.processInfo.arguments.contains(offQuarterClockArgument) {
            _ = try await store.createMaruneFixedBlock(
                ScheduleBlockDraft(
                    title: "동아리 회의",
                    plannedStart: date(day: 25, hour: 16),
                    plannedEnd: date(day: 25, hour: 16, minute: 40)
                ),
                at: made
            )
        }
        // 운동 was done on Monday, and 영어 공부 is placed on Friday morning.
        let monday = try await store.createRoutineOccurrenceBlock(
            RoutineOccurrenceBlockDraft(
                routineID: exercise, durationVariant: .normal,
                plannedStart: date(day: 23, hour: 18), plannedEnd: date(day: 23, hour: 19)
            ),
            at: blockMade
        )
        _ = try await store.logManualExecution(
            draft: ManualExecutionDraft(blockID: monday.id, durationSeconds: 3_600, state: .completed),
            expectedBlockUpdatedAt: monday.updatedAt,
            at: now
        )
        _ = try await store.createRoutineOccurrenceBlock(
            RoutineOccurrenceBlockDraft(
                routineID: english, durationVariant: .normal,
                plannedStart: date(day: 27, hour: 8), plannedEnd: date(day: 27, hour: 8, minute: 30)
            ),
            at: blockMade
        )
    }
}

@MainActor
private struct WeeklyPlanListJourneyHost: View {
    @State private var persistence: PersistenceController?
    @State private var failure: String?

    var body: some View {
        if let persistence {
            let now: @Sendable () -> Date = { WeeklyPlanListJourneyFixture.now }
            let calendar = WeeklyPlanListJourneyFixture.calendar
            PlanningInteractionCoreHost(
                persistence: persistence,
                planningDataSource: PlanningCommandDataSource(
                    store: persistence.planningOwner,
                    calendar: calendar,
                    currentTimeProvider: now
                ),
                calendar: calendar,
                now: now
            )
            .modelContainer(persistence.container)
            .environment(\.calendar, calendar)
        } else if let failure {
            ContentUnavailableView(
                "주간 목록 픽스처 준비 실패",
                systemImage: "exclamationmark.triangle",
                description: Text(failure)
            )
        } else {
            ProgressView("주간 목록 픽스처 준비 중…")
                .task { await prepare() }
        }
    }

    private func prepare() async {
        do {
            let value = try PersistenceController.preview(
                currentTimeProvider: { WeeklyPlanListJourneyFixture.now }
            )
            try await WeeklyPlanListJourneyFixture.seed(value)
            persistence = value
        } catch {
            failure = String(describing: error)
        }
    }
}
#endif
