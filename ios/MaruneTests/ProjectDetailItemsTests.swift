import Foundation
import SwiftData
import Testing
@testable import Marune

/// What a project's detail shows of each item: an 일정 that `+` › 일정 made, with its date and time,
/// or a 할 일. The rule is the one Reflect's 할 일 card already uses, so these tests run the same
/// writes that card's tests do, now with the item in a project.
@MainActor
@Suite("Project detail items")
struct ProjectDetailItemsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.locale = Locale(identifier: "ko_KR")
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    private var now: Date { date(11, 21, 9) }

    private func emptySnapshot() -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now, horizon: DateInterval(start: date(11, 16), end: date(11, 30)),
            revision: PlanningRevision(rawValue: "project-detail-items-test"),
            projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
            executions: [], externalEvents: [], intentInputs: []
        )
    }

    private func schedule(_ start: Date, minutes: Int = 60) -> DirectScheduleWriteValues {
        DirectScheduleWriteValues(
            plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private func values(_ title: String, in projectID: UUID) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title, notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
            deadline: .none, placement: .project(projectID: projectID)
        )
    }

    /// A store with one project of the given stored pair.
    private func makeStore(
        status: ProjectStatus = .active, pace: PaceState = .maintenance
    ) async throws -> (persistence: PersistenceController, projectID: UUID) {
        let persistence = try PersistenceController.preview()
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await ProjectService(
            context: persistence.container.mainContext, owner: persistence.planningOwner
        ).createProject(title: "앨범", status: status, paceState: pace, lifeArea: area)
        return (persistence, project.id)
    }

    private func presentations(
        _ persistence: PersistenceController, projectID: UUID
    ) throws -> [String: ProjectItemPresentation] {
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: persistence.planningOwner)
        let project = try service.fetchProject(id: projectID)
        return Dictionary(uniqueKeysWithValues: try service.fetchSteps(in: project).map {
            ($0.title, ProjectItemPresentation(item: $0, now: now, calendar: calendar))
        })
    }

    // MARK: 일정 and 할 일

    @Test("an 일정 shows its date and time and a 할 일 shows as a 할 일")
    func scheduleEntryAndTask() async throws {
        let (persistence, projectID) = try await makeStore()
        let owner = persistence.planningOwner
        _ = try await owner.createDirectScheduledWorkItem(
            workItem: values("녹음실 예약", in: projectID), schedule: schedule(date(11, 25, 14)),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 21, 9)
        )
        _ = try await owner.createWorkItem(values: values("곡 순서 정하기", in: projectID), at: date(11, 21, 9, 5))

        let items = try presentations(persistence, projectID: projectID)
        #expect(items["녹음실 예약"]?.kind == .scheduleEntry)
        #expect(items["녹음실 예약"]?.timeText == "11월 25일 14:00–15:00")
        #expect(items["녹음실 예약"]?.kindName == "일정")
        #expect(items["곡 순서 정하기"]?.kind == .task)
        #expect(items["곡 순서 정하기"]?.timeText == nil)
        #expect(items["곡 순서 정하기"]?.kindName == "할 일")
    }

    @Test("a 할 일 that is given a time later stays a 할 일")
    func taskScheduledLaterStaysATask() async throws {
        let (persistence, projectID) = try await makeStore()
        let owner = persistence.planningOwner
        let made = try await owner.createWorkItem(values: values("가사 쓰기", in: projectID), at: date(11, 21, 9))
        _ = try await owner.scheduleDirectWorkItem(
            id: made.id, schedule: schedule(date(11, 26, 10)), conflictSnapshot: emptySnapshot(),
            calendar: calendar, at: date(11, 21, 9, 30)
        )

        let items = try presentations(persistence, projectID: projectID)
        #expect(items["가사 쓰기"]?.kind == .task)
        #expect(items["가사 쓰기"]?.timeText == nil)
    }

    @Test("an 일정 whose time was changed shows the new time, and one that was cancelled shows none")
    func movedAndCancelledScheduleEntries() async throws {
        let (persistence, projectID) = try await makeStore()
        let owner = persistence.planningOwner
        let moved = try await owner.createDirectScheduledWorkItem(
            workItem: values("녹음실 예약", in: projectID), schedule: schedule(date(11, 25, 14)),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 21, 9)
        )
        let cancelled = try await owner.createDirectScheduledWorkItem(
            workItem: values("공연 리허설", in: projectID), schedule: schedule(date(11, 27, 18)),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 21, 10)
        )

        let context = ModelContext(persistence.container)
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let original = try #require(blocks.first { $0.id == moved.scheduledBlockID })
        let newStart = date(11, 26, 10)
        _ = try await owner.supersedeDerivedBlock(
            id: original.id, expectedUpdatedAt: original.updatedAt,
            replacement: DerivedScheduleBlockEditDraft(
                plannedStart: newStart, plannedEnd: newStart.addingTimeInterval(3_600), constraint: .hard,
                timeZoneIdentifier: calendar.timeZone.identifier, isUserLocked: true
            ),
            at: date(11, 22, 9)
        )
        let toCancel = try #require(blocks.first { $0.id == cancelled.scheduledBlockID })
        _ = try await owner.cancelBlock(
            id: toCancel.id, expectedUpdatedAt: toCancel.updatedAt, at: date(11, 22, 10)
        )

        let items = try presentations(persistence, projectID: projectID)
        // The superseded block keeps its detail, so the 일정 keeps its mark and reads its new time.
        #expect(items["녹음실 예약"]?.kind == .scheduleEntry)
        #expect(items["녹음실 예약"]?.timeText == "11월 26일 10:00–11:00")
        #expect(items["공연 리허설"]?.kind == .scheduleEntry)
        #expect(items["공연 리허설"]?.timeText == nil)
    }

    // MARK: a finished item's words

    @Test("a finished item reads its date and 완료 in Korean, a year only when it is not this year's, and any other item reads its status")
    func finishedItemReadsItsDate() async throws {
        let (persistence, projectID) = try await makeStore()
        let owner = persistence.planningOwner
        @discardableResult
        func make(_ title: String, _ status: WorkItemStatus, at when: Date) async throws -> PlanningWriteReceipt {
            try await owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: title, notes: nil, status: status, estimatedMinutes: nil, isCritical: false,
                    deadline: .none, placement: .project(projectID: projectID)
                ),
                at: when
            )
        }
        // The clock of these tests is 2026-11-21 09:00, so 2026 is this year.
        try await make("오늘 끝냄", .completed, at: date(11, 21, 9))
        try await make("올해 일찍 끝냄", .completed, at: date(1, 5, 23, 59))
        let lastYear = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2025, month: 12, day: 31, hour: 8
        ))!
        try await make("지난해 끝냄", .completed, at: lastYear)
        try await make("시작 전", .notStarted, at: date(11, 20, 9))
        try await make("진행 중", .inProgress, at: date(11, 20, 9))
        try await make("막힘", .blocked, at: date(11, 20, 9))
        try await make("제외", .excluded, at: date(11, 20, 9))
        // Finished and then opened again: the date is cleared with the status, so it reads the status.
        let reopened = try await make("다시 열음", .completed, at: date(11, 19, 9))
        _ = try await owner.setWorkItemStatus(
            id: reopened.id, expectedUpdatedAt: reopened.updatedAt, status: .inProgress, at: date(11, 20, 10)
        )

        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: owner)
        let steps = try service.fetchSteps(in: try service.fetchProject(id: projectID))
        let texts = Dictionary(uniqueKeysWithValues: steps.map {
            ($0.title, ProjectItemPresentation(item: $0, now: now, calendar: calendar).statusText(for: $0.status))
        })
        #expect(texts["오늘 끝냄"] == "11월 21일 완료")
        #expect(texts["올해 일찍 끝냄"] == "1월 5일 완료")
        #expect(texts["지난해 끝냄"] == "2025년 12월 31일 완료")
        #expect(texts["시작 전"] == "시작 전")
        #expect(texts["진행 중"] == "진행 중")
        // 막힘 and 제외 both read 보류 (2026-11-22).
        #expect(texts["막힘"] == "보류")
        #expect(texts["제외"] == "보류")
        #expect(texts["다시 열음"] == "진행 중")
        // No text carries an English month or a clock.
        for text in texts.values {
            #expect(!text.contains(" at ") && !text.contains("AM") && !text.contains("PM"), "\(text)")
        }
    }

    // MARK: a project that is not 집중 or 유지

    @Test(
        "an 일정 and a 할 일 can be given a time in a 보류 project, and not in a 완료 one",
        arguments: StoredProjectPair.onHold + [StoredProjectPair(status: .completed, pace: .maintenance)]
    )
    func schedulingInAProject(pair: StoredProjectPair) async throws {
        let (persistence, projectID) = try await makeStore(status: pair.status, pace: pair.pace)
        let owner = persistence.planningOwner
        let isOpen = ProjectClassification(status: pair.status, pace: pair.pace).isOpen

        if isOpen {
            _ = try await owner.createDirectScheduledWorkItem(
                workItem: values("일정", in: projectID), schedule: schedule(date(11, 25, 14)),
                conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 21, 9)
            )
            let made = try await owner.createWorkItem(values: values("할 일", in: projectID), at: date(11, 21, 9, 5))
            _ = try await owner.scheduleDirectWorkItem(
                id: made.id, schedule: schedule(date(11, 26, 10)), conflictSnapshot: emptySnapshot(),
                calendar: calendar, at: date(11, 21, 9, 10)
            )
            #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
        } else {
            await #expect(throws: ScheduleServiceError.cannotCreateWorkBlockForInactiveProject(.completed)) {
                _ = try await owner.createDirectScheduledWorkItem(
                    workItem: values("일정", in: projectID), schedule: schedule(date(11, 25, 14)),
                    conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 21, 9)
                )
            }
            #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        }
    }
}
