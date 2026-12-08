import Foundation
import Testing
@testable import Marune

/// The one classification of a Project (집중, 유지, 보류, 완료) over the two fields it stores, and
/// what the editor, the list, and the deadline words do with it. All of it is pure.
@Suite("Project classification")
struct ProjectClassificationTests {
    /// All fifteen stored pairs and what each reads as.
    private static let reading: [(ProjectStatus, PaceState, ProjectClassification)] = [
        (.planned, .frontline, .onHold), (.planned, .maintenance, .onHold), (.planned, .dormant, .onHold),
        (.active, .frontline, .focus), (.active, .maintenance, .maintenance), (.active, .dormant, .onHold),
        (.paused, .frontline, .onHold), (.paused, .maintenance, .onHold), (.paused, .dormant, .onHold),
        (.completed, .frontline, .completed), (.completed, .maintenance, .completed),
        (.completed, .dormant, .completed),
        (.cancelled, .frontline, .onHold), (.cancelled, .maintenance, .onHold), (.cancelled, .dormant, .onHold),
    ]

    // MARK: reading

    @Test("every one of the fifteen stored pairs reads as one classification")
    func readsEveryPair() {
        // The table has every status with every pace, once.
        #expect(Self.reading.count == ProjectStatus.allCases.count * PaceState.allCases.count)
        let pairs = Set(Self.reading.map { "\($0.0.rawValue)/\($0.1.rawValue)" })
        #expect(pairs.count == Self.reading.count)

        for (status, pace, expected) in Self.reading {
            #expect(
                ProjectClassification(status: status, pace: pace) == expected,
                "\(status) \(pace)"
            )
        }
    }

    @Test("a Project and a planning snapshot read the pair they store")
    func modelsReadTheirPair() {
        for (status, pace, expected) in Self.reading {
            let project = Project(title: "읽기", status: status, paceState: pace)
            #expect(project.classification == expected, "\(status) \(pace)")
            let snapshot = PlanningSnapshotProject(
                id: UUID(), status: status, pace: pace, sortOrder: 0, deadline: nil, lifeAreaID: nil
            )
            #expect(snapshot.classification == expected, "\(status) \(pace)")
        }
    }

    // MARK: writing

    @Test("the four writes: 집중 and 유지 set both fields, 보류 and 완료 keep the pace")
    func writes() {
        for pace in PaceState.allCases {
            let focus = ProjectClassification.focus.stored(keepingPace: pace)
            #expect(focus.status == .active && focus.pace == .frontline, "집중 from \(pace)")
            let maintenance = ProjectClassification.maintenance.stored(keepingPace: pace)
            #expect(maintenance.status == .active && maintenance.pace == .maintenance, "유지 from \(pace)")
            let onHold = ProjectClassification.onHold.stored(keepingPace: pace)
            #expect(onHold.status == .paused && onHold.pace == pace, "보류 from \(pace)")
            let completed = ProjectClassification.completed.stored(keepingPace: pace)
            #expect(completed.status == .completed && completed.pace == pace, "완료 from \(pace)")
        }
    }

    @Test("what is written reads back as the classification that wrote it")
    func writesReadBack() {
        for classification in ProjectClassification.allCases {
            for pace in PaceState.allCases {
                let stored = classification.stored(keepingPace: pace)
                #expect(
                    ProjectClassification(status: stored.status, pace: stored.pace) == classification,
                    "\(classification) from \(pace)"
                )
            }
        }
    }

    // MARK: meaning

    @Test("the weekly plan takes 집중 and 유지, a project is open unless 완료, and a new one is 유지")
    func meaning() {
        #expect(ProjectClassification.allCases == [.focus, .maintenance, .onHold, .completed])
        #expect(ProjectClassification.allCases.map(\.isInWeeklyPlan) == [true, true, false, false])
        #expect(ProjectClassification.allCases.map(\.isOpen) == [true, true, true, false])
        #expect(ProjectClassification.initial == .maintenance)
        #expect(ProjectClassification.initialStored.status == .active)
        #expect(ProjectClassification.initialStored.pace == .maintenance)
    }

    @Test("the words are 집중, 유지, 보류, and 완료, in that order")
    func words() {
        #expect(ProjectClassification.allCases.map(\.koreanName) == ["집중", "유지", "보류", "완료"])
    }

    // MARK: the editor draft

    private func makeDraft(_ status: ProjectStatus, _ pace: PaceState) -> ProjectEditorDraft {
        ProjectEditorDraft(project: Project(title: "초안", status: status, paceState: pace))
    }

    @Test("a new draft is 유지 and stores active and maintenance")
    func newDraft() {
        let draft = ProjectEditorDraft()
        #expect(draft.classification == .maintenance)
        #expect(draft.storedValues.status == .active)
        #expect(draft.storedValues.pace == .maintenance)
    }

    @Test("a draft that picks another classification stores the write of that classification")
    func pickingWrites() {
        for (status, pace, current) in Self.reading {
            for picked in ProjectClassification.allCases where picked != current {
                var draft = makeDraft(status, pace)
                draft.classification = picked
                let stored = draft.storedValues
                let written = picked.stored(keepingPace: pace)
                #expect(stored.status == written.status && stored.pace == written.pace, "\(status) \(pace) to \(picked)")
                #expect(
                    ProjectClassification(status: stored.status, pace: stored.pace) == picked,
                    "\(status) \(pace) to \(picked)"
                )
            }
        }
    }

    @Test("a draft that leaves the classification as it reads keeps the stored pair, an old 예정 included")
    func leavingItKeepsThePair() {
        for (status, pace, current) in Self.reading {
            var draft = makeDraft(status, pace)
            #expect(draft.classification == current)
            #expect(draft.storedValues.status == status && draft.storedValues.pace == pace, "\(status) \(pace)")

            // Picking another one and then going back is the same as never leaving.
            draft.classification = ProjectClassification.allCases.first { $0 != current } ?? current
            draft.classification = current
            #expect(draft.storedValues.status == status && draft.storedValues.pace == pace, "\(status) \(pace)")
        }
    }

    @Test("a draft made for a new project starts from the new pair and writes from it")
    func newDraftWritesFromTheNewPair() {
        for picked in ProjectClassification.allCases {
            let draft = ProjectEditorDraft(classification: picked)
            let written = picked.stored(keepingPace: .maintenance)
            #expect(draft.storedValues.status == written.status && draft.storedValues.pace == written.pace, "\(picked)")
        }
    }

    // MARK: the list's order

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.locale = Locale(identifier: "ko_KR")
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    private func entry(
        _ number: Int,
        _ classification: ProjectClassification,
        deadline: Date? = nil,
        sortOrder: Int = 0,
        createdAt: Int = 0
    ) -> ProjectListEntry {
        ProjectListEntry(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!,
            classification: classification,
            deadline: deadline,
            sortOrder: sortOrder,
            createdAt: Date(timeIntervalSinceReferenceDate: Double(createdAt))
        )
    }

    private func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    @Test("the list opens on 집중 and 유지 together, the nearest deadline first, and the ones with none after")
    func listOrder() {
        let entries = [
            entry(1, .maintenance, deadline: date(2026, 12, 15), sortOrder: 0),
            entry(2, .focus, deadline: date(2026, 12, 1), sortOrder: 0),
            entry(3, .maintenance, sortOrder: 0),
            entry(4, .focus, sortOrder: 1),
            entry(5, .focus, deadline: date(2026, 11, 20), sortOrder: 2),
            entry(6, .focus, sortOrder: 0),
            // 보류 and 완료 are not in this list, whatever their deadline.
            entry(7, .onHold, deadline: date(2026, 11, 1)),
            entry(8, .completed, deadline: date(2026, 11, 2)),
        ]
        // Past deadlines come first too: the nearest day first, whichever side of today.
        #expect(ProjectListLayout.weeklyPlanOrder(entries, calendar: calendar) == [
            id(5), id(2), id(1),
            // No deadline: 집중 before 유지, then sortOrder.
            id(6), id(4), id(3),
        ])
    }

    @Test("two projects due the same day keep 집중 before 유지, and a time of day never decides")
    func sameDayDeadlines() {
        let entries = [
            entry(1, .maintenance, deadline: date(2026, 12, 15, 9, 0), sortOrder: 0),
            entry(2, .focus, deadline: date(2026, 12, 15, 23, 59), sortOrder: 5),
            entry(3, .focus, deadline: date(2026, 12, 15, 1, 0), sortOrder: 2),
            entry(4, .focus, deadline: date(2026, 12, 16, 0, 1), sortOrder: 0),
        ]
        #expect(ProjectListLayout.weeklyPlanOrder(entries, calendar: calendar) == [
            id(3), id(2), id(1), id(4),
        ])
    }

    @Test("the list order is the same whatever order the projects arrive in")
    func listOrderIgnoresInputOrder() {
        let entries = [
            entry(1, .maintenance, deadline: date(2026, 12, 15)),
            entry(2, .focus, deadline: date(2026, 12, 15)),
            entry(3, .maintenance),
            entry(4, .focus),
            entry(5, .focus, deadline: date(2026, 12, 1), sortOrder: 3, createdAt: 9),
            entry(6, .focus, deadline: date(2026, 12, 1), sortOrder: 3, createdAt: 2),
            entry(7, .maintenance, sortOrder: 0, createdAt: 5),
            entry(8, .maintenance, sortOrder: 0, createdAt: 5),
        ]
        let expected = ProjectListLayout.weeklyPlanOrder(entries, calendar: calendar)
        #expect(expected.count == 8)
        for seed in 0..<12 {
            var generator = SeededGenerator(seed: UInt64(seed + 1))
            let shuffled = entries.shuffled(using: &generator)
            #expect(ProjectListLayout.weeklyPlanOrder(shuffled, calendar: calendar) == expected, "seed \(seed)")
        }
        // Made earlier comes first when everything else is equal.
        #expect(expected.firstIndex(of: id(6))! < expected.firstIndex(of: id(5))!)
    }

    @Test("a group of 보류 or 완료 is listed in the order the app keeps")
    func groupOrder() {
        let entries = [
            entry(1, .onHold, sortOrder: 2),
            entry(2, .onHold, sortOrder: 0, createdAt: 7),
            entry(3, .onHold, sortOrder: 0, createdAt: 3),
            entry(4, .completed, sortOrder: 0),
            entry(5, .focus, sortOrder: 0),
        ]
        #expect(ProjectListLayout.keptOrder(of: .onHold, in: entries) == [id(3), id(2), id(1)])
        #expect(ProjectListLayout.keptOrder(of: .completed, in: entries) == [id(4)])
        #expect(ProjectListLayout.keptOrder(of: .focus, in: entries) == [id(5)])
    }

    // MARK: reordering inside a pace

    @Test("a move trades places with the neighbor of the same classification, and the rest of the pace stays put")
    func reorderedPace() {
        // One pace, in its order: 집중, 보류, 집중, 완료, 집중.
        let pace = [
            entry(1, .focus), entry(2, .onHold), entry(3, .focus), entry(4, .completed), entry(5, .focus),
        ]
        // 3 up: it trades with 1, the other two 집중 slots.
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(3), by: -1) == [
            id(3), id(2), id(1), id(4), id(5),
        ])
        // 3 down: it trades with 5.
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(3), by: 1) == [
            id(1), id(2), id(5), id(4), id(3),
        ])
        // The first cannot go up and the last cannot go down.
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(1), by: -1) == nil)
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(5), by: 1) == nil)
        // A project of another classification is the only one of its kind here.
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(2), by: 1) == nil)
        #expect(ProjectListLayout.reorderedPace(pace, moving: id(99), by: 1) == nil)
    }

    @Test("a move keeps every project of the pace exactly once")
    func reorderedPaceKeepsEveryProject() {
        let pace = (1...9).map { entry($0, $0.isMultiple(of: 3) ? .onHold : .maintenance) }
        for mover in pace where mover.classification == .maintenance {
            for offset in [-1, 1] {
                guard let moved = ProjectListLayout.reorderedPace(pace, moving: mover.id, by: offset) else {
                    continue
                }
                #expect(Set(moved) == Set(pace.map(\.id)))
                #expect(moved.count == pace.count)
                // Every 보류 project is where it was.
                for (index, element) in pace.enumerated() where element.classification == .onHold {
                    #expect(moved[index] == element.id)
                }
            }
        }
    }

    // MARK: the deadline words

    private func words(
        _ deadline: Date, now: Date, showsDaysLeft: Bool = true, calendar: Calendar? = nil
    ) -> String {
        ProjectDeadlineText.text(
            deadline: deadline, now: now, calendar: calendar ?? self.calendar, showsDaysLeft: showsDaysLeft
        )
    }

    @Test("a deadline in the future says the date and the days left")
    func futureDeadline() {
        let now = date(2026, 11, 21, 15, 30)
        #expect(words(date(2026, 12, 15), now: now) == "12월 15일까지 · 24일 남음")
        #expect(words(date(2026, 11, 22), now: now) == "11월 22일까지 · 1일 남음")
        #expect(words(date(2026, 12, 31, 23, 59), now: now) == "12월 31일까지 · 40일 남음")
    }

    @Test("a deadline today says 오늘까지, whatever time of day it was stored with")
    func todayDeadline() {
        let now = date(2026, 11, 21, 15, 30)
        #expect(words(date(2026, 11, 21), now: now) == "오늘까지")
        #expect(words(date(2026, 11, 21, 0, 1), now: now) == "오늘까지")
        #expect(words(date(2026, 11, 21, 23, 59), now: now) == "오늘까지")
        // The first minute of the next day is one day left, not today.
        #expect(words(date(2026, 11, 22, 0, 1), now: now) == "11월 22일까지 · 1일 남음")
    }

    @Test("a deadline that has passed says the date and the days past")
    func pastDeadline() {
        let now = date(2026, 11, 21, 0, 5)
        #expect(words(date(2026, 12, 1), now: date(2026, 12, 4, 23, 0)) == "12월 1일까지 · 3일 지남")
        #expect(words(date(2026, 11, 20, 23, 59), now: now) == "11월 20일까지 · 1일 지남")
        #expect(words(date(2026, 9, 1), now: now) == "9월 1일까지 · 81일 지남")
    }

    @Test("a year is written only when it is not this year's")
    func yearOfADeadline() {
        let now = date(2026, 11, 21, 12)
        #expect(words(date(2027, 1, 5), now: now) == "2027년 1월 5일까지 · 45일 남음")
        #expect(words(date(2025, 12, 31), now: now) == "2025년 12월 31일까지 · 325일 지남")
    }

    @Test("a deadline with no count is the date and 까지 alone, so nothing on hold or done is counted")
    func deadlineWithoutACount() {
        let now = date(2026, 12, 4, 12)
        #expect(words(date(2026, 12, 1), now: now, showsDaysLeft: false) == "12월 1일까지")
        #expect(words(date(2026, 12, 4), now: now, showsDaysLeft: false) == "12월 4일까지")
        #expect(words(date(2027, 3, 1), now: now, showsDaysLeft: false) == "2027년 3월 1일까지")
    }

    @Test("the days are whole calendar days in the calendar given")
    func deadlineDaysFollowTheCalendar() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        // 23:30 on 11-30 in Seoul is 09:30 on 11-30 in New York, and 11-21 15:30 Seoul is 01:30 11-21
        // in New York: nine days in both.
        let now = date(2026, 11, 21, 15, 30)
        let deadline = date(2026, 11, 30, 23, 30)
        #expect(words(deadline, now: now) == "11월 30일까지 · 9일 남음")
        #expect(words(deadline, now: now, calendar: newYork) == "11월 30일까지 · 9일 남음")
        // Across a daylight saving change the count is still whole days (New York ends it 11-1).
        let before = newYork.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 12))!
        let after = newYork.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 12))!
        #expect(words(after, now: before, calendar: newYork) == "11월 3일까지 · 4일 남음")
    }

    // MARK: an item's time

    @Test("an 일정 reads its date and time on a 24-hour clock")
    func itemTime() {
        let now = date(2026, 11, 21, 9)
        let same = DateInterval(start: date(2026, 11, 25, 14), end: date(2026, 11, 25, 15))
        #expect(ProjectItemPresentation.timeText(same, now: now, calendar: calendar) == "11월 25일 14:00–15:00")
        let morning = DateInterval(start: date(2026, 11, 25, 9, 5), end: date(2026, 11, 25, 9, 45))
        #expect(ProjectItemPresentation.timeText(morning, now: now, calendar: calendar) == "11월 25일 09:05–09:45")
        // An end on another day repeats its date.
        let overnight = DateInterval(start: date(2026, 11, 25, 23), end: date(2026, 11, 26, 1))
        #expect(
            ProjectItemPresentation.timeText(overnight, now: now, calendar: calendar)
                == "11월 25일 23:00–11월 26일 01:00"
        )
        // A year that is not this year's is written.
        let later = DateInterval(start: date(2027, 1, 5, 10), end: date(2027, 1, 5, 11))
        #expect(
            ProjectItemPresentation.timeText(later, now: now, calendar: calendar)
                == "2027년 1월 5일 10:00–11:00"
        )
    }

    @Test("an item is an 일정 or a 할 일, and says so")
    func itemKindNames() {
        #expect(ProjectItemPresentation(kind: .scheduleEntry, timeText: nil).kindName == "일정")
        #expect(ProjectItemPresentation(kind: .task, timeText: nil).kindName == "할 일")
    }

    @Test("a finished item's status reads its date and 완료, and no other status reads a date")
    func itemStatusText() {
        let finished = ProjectItemPresentation(kind: .task, timeText: nil, completedDateText: "11월 21일")
        #expect(finished.statusText(for: .completed) == "11월 21일 완료")
        for status in WorkItemStatus.allCases where status != .completed {
            #expect(finished.statusText(for: status) == status.koreanName, "\(status)")
        }
        // A finished item with no date says only 완료.
        #expect(ProjectItemPresentation(kind: .task, timeText: nil).statusText(for: .completed) == "완료")
    }
}

/// A fixed shuffle, so a failing order can be reproduced.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}
