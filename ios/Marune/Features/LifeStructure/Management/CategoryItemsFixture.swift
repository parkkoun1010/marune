#if DEBUG
import SwiftData
import SwiftUI

/// The whole app over a real in-memory store with the clock frozen at 2026-09-05 09:00, holding
/// what 관리 › 카테고리 lists: three 카테고리 with projects, tasks, and routines in them, finished
/// ones among them, and 세부 카테고리 with a routine under it. `-categoryItemsUITestFixture`.
///
/// - 창작: 세부 카테고리 작곡 with the routine 요가 연습 under it. The project 새 앨범 데모 (2 steps
///   and 1 excluded), the task 가사 쓰기, and the routine 리듬 연습. Finished: the project 옛 앨범
///   (완료), the task 악보 정리 (완료), and the routine 옛 루틴 (보관됨).
/// - 건강: only a finished project, 건강 검진 (완료).
/// - 관계: nothing.
///
/// The three take the first three presets, blue, orange, and green, as new 카테고리 do. With
/// `-categoryItemsColorBlock` 리듬 연습 also has a block at 10:00–10:30, for the color test.
enum CategoryItemsFixture {
    @MainActor
    static func makeView() -> some View {
        CategoryItemsFixtureHost()
    }
}

private struct CategoryItemsFixtureHost: View {
    private struct Ready {
        let persistence: PersistenceController
        let dataSource: PlanningCommandDataSource
        let calendar: Calendar
        let now: Date
    }

    @State private var ready: Ready?
    @State private var failure: String?

    var body: some View {
        if let ready {
            PlanningInteractionCoreHost(
                persistence: ready.persistence,
                planningDataSource: ready.dataSource,
                calendar: ready.calendar,
                now: { ready.now }
            )
            .modelContainer(ready.persistence.container)
            .environment(\.calendar, ready.calendar)
        } else if let failure {
            ContentUnavailableView(
                "카테고리 항목 픽스처 준비 실패",
                systemImage: "exclamationmark.triangle",
                description: Text(failure)
            )
        } else {
            ProgressView("카테고리 항목을 준비하는 중…")
                .task { await prepare() }
        }
    }

    @MainActor
    private func prepare() async {
        do {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: "ko_KR")
            calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
            let now = calendar.date(from: DateComponents(
                year: 2026, month: 9, day: 5, hour: 9
            ))!
            let persistence = try PersistenceController.preview(currentTimeProvider: { now })
            let owner = persistence.planningOwner
            // The 카테고리 and 세부 카테고리 first, then everything the planning owner writes, so
            // that no later write of this context can rewrite what the owner wrote.
            let service = LifeStructureService(
                context: persistence.container.mainContext,
                operationalGate: persistence.operationalGate
            )
            let creative = try service.createLifeArea(name: "창작", symbolName: "paintpalette", at: now)
            let health = try service.createLifeArea(name: "건강", symbolName: "heart", at: now)
            _ = try service.createLifeArea(name: "관계", symbolName: "person.2", at: now)
            let composing = try service.createActivityCategory(name: "작곡", lifeArea: creative, at: now)

            func project(
                _ title: String, in area: LifeArea, status: ProjectStatus
            ) async throws -> PlanningWriteReceipt {
                try await owner.createProject(
                    values: ProjectWriteValues(
                        title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                        status: status, paceState: .frontline, lifeAreaID: area.id,
                        activityCategoryID: nil
                    ),
                    at: now
                )
            }
            func workItem(
                _ title: String, status: WorkItemStatus = .notStarted, placement: WorkItemPlacement
            ) async throws {
                _ = try await owner.createWorkItem(
                    values: WorkItemWriteValues(
                        title: title, notes: nil, status: status, estimatedMinutes: nil,
                        isCritical: false, deadline: .none, placement: placement
                    ),
                    at: now
                )
            }
            func routine(
                _ title: String, perWeek: Int, minutes: Int, area: LifeArea,
                category: ActivityCategory? = nil
            ) async throws -> PlanningWriteReceipt {
                try await owner.createRoutine(
                    values: RoutineWriteValues(
                        title: title, notes: nil, paceState: .maintenance, normalMinutes: minutes,
                        reducedMinutes: minutes / 2, minimumMinutes: 5, targetOccurrencesPerWeek: perWeek,
                        lifeAreaID: area.id, activityCategoryID: category?.id
                    ),
                    at: now
                )
            }

            let album = try await project("새 앨범 데모", in: creative, status: .active)
            try await workItem("곡 순서 정하기", placement: .project(projectID: album.id))
            try await workItem("녹음 일정 잡기", placement: .project(projectID: album.id))
            try await workItem("믹싱 맡기기", status: .excluded, placement: .project(projectID: album.id))
            _ = try await project("옛 앨범", in: creative, status: .completed)
            try await workItem("가사 쓰기", placement: .standalone(lifeAreaID: creative.id))
            try await workItem("악보 정리", status: .completed, placement: .standalone(lifeAreaID: creative.id))
            _ = try await routine("요가 연습", perWeek: 3, minutes: 45, area: creative, category: composing)
            let rhythm = try await routine("리듬 연습", perWeek: 2, minutes: 30, area: creative)
            let retired = try await routine("옛 루틴", perWeek: 1, minutes: 20, area: creative)
            _ = try await owner.archiveRoutine(id: retired.id, at: now)
            _ = try await project("건강 검진", in: health, status: .completed)
            // Two items that + › 일정 › 새 일정 saves, one alone and one in the project: 일정 that no
            // list of 할 일 shows (2026-11-23).
            if ProcessInfo.processInfo.arguments.contains("-categoryItemsScheduleEntries") {
                func scheduleEntry(
                    _ title: String, placement: WorkItemPlacement, start: Date
                ) async throws {
                    _ = try await owner.createDirectScheduledWorkItem(
                        workItem: WorkItemWriteValues(
                            title: title, notes: nil, status: .notStarted, estimatedMinutes: nil,
                            isCritical: false, deadline: .none, placement: placement
                        ),
                        schedule: DirectScheduleWriteValues(
                            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600),
                            timeZoneIdentifier: calendar.timeZone.identifier
                        ),
                        conflictSnapshot: PlanningSnapshot(
                            capturedAt: now,
                            horizon: DateInterval(start: now, duration: 7 * 86_400),
                            revision: PlanningRevision(rawValue: "category-items-fixture"),
                            projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
                            executions: [], externalEvents: [], intentInputs: []
                        ),
                        calendar: calendar,
                        at: now
                    )
                }
                try await scheduleEntry(
                    "작곡 레슨", placement: .standalone(lifeAreaID: creative.id),
                    start: now.addingTimeInterval(29 * 3_600)
                )
                try await scheduleEntry(
                    "녹음실 예약", placement: .project(projectID: album.id),
                    start: now.addingTimeInterval(49 * 3_600)
                )
            }
            if ProcessInfo.processInfo.arguments.contains("-categoryItemsColorBlock") {
                _ = try await owner.createRoutineOccurrenceBlock(
                    RoutineOccurrenceBlockDraft(
                        routineID: rhythm.id,
                        durationVariant: .normal,
                        plannedStart: now.addingTimeInterval(3_600),
                        plannedEnd: now.addingTimeInterval(5_400)
                    ),
                    at: now
                )
            }

            ready = Ready(
                persistence: persistence,
                dataSource: PlanningCommandDataSource(
                    store: owner,
                    calendar: calendar,
                    currentTimeProvider: { now }
                ),
                calendar: calendar,
                now: now
            )
        } catch {
            failure = String(describing: error)
        }
    }
}
#endif
