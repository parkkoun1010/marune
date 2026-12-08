#if DEBUG
import SwiftData
import SwiftUI

/// The whole app over a real in-memory store with the clock frozen at 2026-11-21 09:00, holding
/// what 관리 › 프로젝트 lists: projects of each classification, with deadlines that are past, today,
/// near, far, and none. `-projectListUITestFixture`.
///
/// - 집중: 중간 발표 준비 (11월 18일, 3일 지남), 인공지능종합설계 (12월 15일, 24일 남음, with a
///   일정 and two 할 일), 앨범 데모 (no deadline).
/// - 유지: 포트폴리오 정리 (오늘), 졸업 작품 (2027년 2월 26일, 97일 남음), 독서 목록 만들기
///   (no deadline).
/// - 보류: 해외 교환 지원 (12월 1일, stored paused), 옛 동아리 홈페이지 (no deadline, stored as an old
///   예정 at the pace 집중 had).
/// - 완료: 학회 발표 (11월 10일).
///
/// 학업 has one 세부 카테고리, 논문, and 창작 has none, so the detail's 세부 카테고리 row is there
/// for a 학업 project and gone for a 창작 one.
enum ProjectListFixture {
    @MainActor
    static func makeView() -> some View {
        ProjectListFixtureHost()
    }
}

private struct ProjectListFixtureHost: View {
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
                "프로젝트 픽스처 준비 실패",
                systemImage: "exclamationmark.triangle",
                description: Text(failure)
            )
        } else {
            ProgressView("프로젝트를 준비하는 중…")
                .task { await prepare() }
        }
    }

    @MainActor
    private func prepare() async {
        do {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: "ko_KR")
            calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
            func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
                calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
            }
            let now = date(2026, 11, 21, 9)
            let persistence = try PersistenceController.preview(currentTimeProvider: { now })
            let owner = persistence.planningOwner
            // The 카테고리 first, then everything the planning owner writes, so that no later
            // write of this context can rewrite what the owner wrote.
            let service = LifeStructureService(
                context: persistence.container.mainContext,
                operationalGate: persistence.operationalGate
            )
            let study = try service.createLifeArea(name: "학업", symbolName: "book.closed", at: now)
            let creative = try service.createLifeArea(name: "창작", symbolName: "paintpalette", at: now)
            _ = try service.createActivityCategory(name: "논문", lifeArea: study, at: now)

            func project(
                _ title: String,
                in area: LifeArea,
                _ classification: ProjectClassification,
                pace: PaceState = .maintenance,
                deadline: Date? = nil
            ) async throws -> PlanningWriteReceipt {
                let stored = classification.stored(keepingPace: pace)
                return try await owner.createProject(
                    values: ProjectWriteValues(
                        title: title, notes: nil, outcome: nil, completionCriteria: nil,
                        deadline: deadline, status: stored.status, paceState: stored.pace,
                        lifeAreaID: area.id, activityCategoryID: nil
                    ),
                    at: now
                )
            }
            func item(
                _ title: String,
                in projectID: UUID,
                status: WorkItemStatus = .notStarted,
                minutes: Int? = nil
            ) async throws {
                _ = try await owner.createWorkItem(
                    values: WorkItemWriteValues(
                        title: title, notes: nil, status: status, estimatedMinutes: minutes,
                        isCritical: false, deadline: .none, placement: .project(projectID: projectID)
                    ),
                    at: now
                )
            }

            _ = try await project("중간 발표 준비", in: study, .focus, deadline: date(2026, 11, 18))
            let capstone = try await project("인공지능종합설계", in: study, .focus, deadline: date(2026, 12, 15))
            _ = try await project("앨범 데모", in: creative, .focus)
            _ = try await project("포트폴리오 정리", in: creative, .maintenance, deadline: date(2026, 11, 21))
            _ = try await project("졸업 작품", in: creative, .maintenance, deadline: date(2027, 2, 26))
            _ = try await project("독서 목록 만들기", in: study, .maintenance)
            _ = try await project("해외 교환 지원", in: study, .onHold, deadline: date(2026, 12, 1))
            // An old 예정 project, stored the way the app stored it before 보류 existed.
            _ = try await owner.createProject(
                values: ProjectWriteValues(
                    title: "옛 동아리 홈페이지", notes: nil, outcome: nil, completionCriteria: nil,
                    deadline: nil, status: .planned, paceState: .frontline,
                    lifeAreaID: creative.id, activityCategoryID: nil
                ),
                at: now
            )
            _ = try await project("학회 발표", in: study, .completed, deadline: date(2026, 11, 10))

            // The detail of 인공지능종합설계: two 할 일 and one 일정 that + › 일정 made.
            try await item("중간 보고서 작성", in: capstone.id, status: .inProgress, minutes: 90)
            try await item("데이터셋 정리", in: capstone.id, status: .completed)
            let meeting = date(2026, 11, 26, 14)
            _ = try await owner.createDirectScheduledWorkItem(
                workItem: WorkItemWriteValues(
                    title: "교수님 면담", notes: nil, status: .notStarted, estimatedMinutes: nil,
                    isCritical: false, deadline: .none, placement: .project(projectID: capstone.id)
                ),
                schedule: DirectScheduleWriteValues(
                    plannedStart: meeting, plannedEnd: meeting.addingTimeInterval(3_600),
                    timeZoneIdentifier: calendar.timeZone.identifier
                ),
                conflictSnapshot: PlanningSnapshot(
                    capturedAt: now, horizon: DateInterval(start: now, end: date(2026, 12, 5)),
                    revision: PlanningRevision(rawValue: "project-list-fixture"),
                    projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
                    executions: [], externalEvents: [], intentInputs: []
                ),
                calendar: calendar,
                at: now
            )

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
