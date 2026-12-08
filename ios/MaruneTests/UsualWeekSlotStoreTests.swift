import Foundation
import SwiftData
import Testing
@testable import Marune

/// The usual week's slots as the store writes them (`docs/USUAL_WEEK_PLAN.md` §1.1, §1.2): each kind in
/// its own treatment through the pattern validator, a change from 이번 주부터 or 다음 주부터 that keeps
/// the days before it, and an item's 할 수 있는 시간.
@MainActor
@Suite("Usual-week slots are written through the store")
struct UsualWeekSlotStoreTests {
    private let calendar = Phase6BTestSupport.calendar()
    /// Wednesday 2026-08-12 09:00 in Seoul.
    private let wednesday = Phase6BTestSupport.now

    private struct Items {
        let routine: Routine
        let archivedRoutine: Routine
        let project: Project
        let finishedProject: Project
        let task: WorkItem
        let finishedTask: WorkItem
    }

    private func makeItems(in context: ModelContext) throws -> Items {
        let area = LifeArea(name: "취미", createdAt: wednesday)
        func routine(_ title: String, archived: Bool = false) -> Routine {
            Routine(
                title: title, normalMinutes: 60, reducedMinutes: 60, minimumMinutes: 60, targetOccurrencesPerWeek: 5,
                lifeArea: area, createdAt: wednesday, archivedAt: archived ? wednesday : nil
            )
        }
        let project = Project(title: "팀 프로젝트", status: .active, paceState: .frontline, lifeArea: area, createdAt: wednesday)
        let finished = Project(title: "졸업 전시", status: .completed, paceState: .maintenance, lifeArea: area, createdAt: wednesday)
        let items = Items(
            routine: routine("독서"),
            archivedRoutine: routine("드럼", archived: true),
            project: project,
            finishedProject: finished,
            task: WorkItem(title: "API 설계", estimatedMinutes: 150, project: project, createdAt: wednesday),
            finishedTask: WorkItem(
                title: "기획서", status: .completed, estimatedMinutes: 60, completedAt: wednesday,
                project: project, createdAt: wednesday
            )
        )
        context.insert(area)
        for model in [items.routine, items.archivedRoutine] { context.insert(model) }
        for model in [items.project, items.finishedProject] { context.insert(model) }
        for model in [items.task, items.finishedTask] { context.insert(model) }
        try context.save()
        return items
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: wednesday)!
    }

    /// The whole day of `date`.
    private func dayOf(_ date: Date) -> DateInterval {
        let start = calendar.startOfDay(for: date)
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
    }

    /// Calendar weekdays, Sunday 1 to Saturday 7.
    private func shape(
        _ kind: UsualWeekSlotShape.Kind,
        _ weekdays: [Int],
        _ hour: Int,
        _ minute: Int = 0,
        length: Int
    ) throws -> UsualWeekSlotShape {
        UsualWeekSlotShape(
            kind: kind,
            weekdays: try RecurringWeekdaySet(bitmask: weekdays.reduce(0) { $0 | 1 << ($1 - 1) }),
            startMinute: hour * 60 + minute,
            lengthMinutes: length
        )
    }

    private func item(_ target: UsualWeekTarget, shortenable: Bool = false, after: Int = 0) -> UsualWeekSlotShape.Kind {
        .item(target, shortenable: shortenable, travelBeforeMinutes: 0, travelAfterMinutes: after)
    }

    @Test("Each kind saves in its own treatment, and a shape it cannot take is refused with nothing written")
    func eachTreatmentSavesAndRefuses() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let items = try makeItems(in: context)
        let owner = persistence.planningOwner
        let weekdays = [2, 3, 4, 5, 6]
        let saved: [(UsualWeekSlotShape, RecurringTimePatternTreatment)] = [
            (try shape(item(.routine(items.routine.id), after: 30), weekdays, 8, 30, length: 60), .usualFixed),
            (try shape(item(.project(items.project.id), shortenable: true), [2, 4], 14, length: 150), .usualShortenable),
            (try shape(item(.task(items.task.id)), [6], 10, length: 120), .usualFixed),
            (try shape(.free(protectedMinutes: 120), [4], 21, length: 120), .usualFree),
            (try shape(.free(protectedMinutes: 0), weekdays, 19, 30, length: 30), .usualFree),
            (try shape(.buffer, weekdays, 18, 30, length: 60), .usualBuffer),
        ]
        for (slot, _) in saved {
            try await owner.saveUsualWeekSlot(slot, replacing: nil, from: .thisWeek, calendar: calendar, at: wednesday)
        }

        let read = try await owner.usualWeekSlots(inForceDuring: dayOf(wednesday), calendar: calendar)
        #expect(read.count == saved.count)
        let treatments = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<RecurringTimePattern>())
            .map { ($0.id, $0.treatmentRaw) })
        for (slot, treatment) in saved {
            let match = try #require(read.first { $0.shape == slot }, "Missing \(slot)")
            #expect(treatments[match.id] == treatment.rawValue)
            #expect(match.activeStartDateKey == "2026-08-12")
            #expect(match.activeEndDateKey == nil)
        }
        #expect(read.map(\.label).sorted() == ["API 설계", "독서", "완충", "자유", "자유", "팀 프로젝트"])
        // None of them is a 보호 일정.
        #expect(try await owner.fetchRecurringTimePatterns().isEmpty)

        let refused: [(UsualWeekSlotShape, any Error)] = [
            (
                try shape(.item(.routine(items.routine.id), shortenable: false, travelBeforeMinutes: -15, travelAfterMinutes: 0), [7], 9, length: 60),
                RecurringTimePatternValidationError.invalidTravelDuration
            ),
            (try shape(item(.project(items.project.id), shortenable: true), [7], 9, length: 0), RecurringTimePatternValidationError.invalidDuration),
            (try shape(.free(protectedMinutes: 150), [7], 9, length: 120), RecurringTimePatternValidationError.invalidFlexibleWindow),
            (try shape(.buffer, [7], 23, length: 120), UsualWeekSlotError.endsAfterMidnight),
            (try shape(item(.routine(items.archivedRoutine.id)), [7], 9, length: 60), UsualWeekSlotError.targetUnavailable),
            (try shape(item(.project(items.finishedProject.id)), [7], 9, length: 60), UsualWeekSlotError.targetUnavailable),
            (try shape(item(.task(items.finishedTask.id)), [7], 9, length: 60), UsualWeekSlotError.targetUnavailable),
            (try shape(item(.routine(UUID())), [7], 9, length: 60), UsualWeekSlotError.targetUnavailable),
            // 08:00–09:00 on Monday meets 독서's 08:30.
            (try shape(.buffer, [2], 8, length: 60), UsualWeekSlotError.overlapsAnotherSlot),
        ]
        for (slot, expected) in refused {
            do {
                try await owner.saveUsualWeekSlot(slot, replacing: nil, from: .thisWeek, calendar: calendar, at: wednesday)
                Issue.record("Saved \(slot)")
            } catch {
                #expect(String(reflecting: error) == String(reflecting: expected))
            }
        }
        #expect(try await owner.usualWeekSlots(inForceDuring: dayOf(wednesday), calendar: calendar).count == saved.count)

        // The same hour on a weekday no slot takes is free to take.
        try await owner.saveUsualWeekSlot(
            try shape(.buffer, [7], 8, length: 60), replacing: nil, from: .thisWeek, calendar: calendar, at: wednesday
        )
    }

    @Test("A slot in force on past days is ended the day before and a new row takes the change")
    func changeKeepsThePastDays() async throws {
        let persistence = try PersistenceController.preview()
        let items = try makeItems(in: persistence.container.mainContext)
        let owner = persistence.planningOwner
        let weekdays = [2, 3, 4, 5, 6]
        let monday = day(-2)
        let first = try shape(item(.routine(items.routine.id)), weekdays, 8, 30, length: 60)
        let created = try #require(try await owner.saveUsualWeekSlot(
            first, replacing: nil, from: .thisWeek, calendar: calendar, at: monday
        ))
        let original = try #require(created.currentSlotIDs.first)
        #expect(created.previousSlotIDs.isEmpty)

        // On Wednesday, from 이번 주부터: Monday and Tuesday keep the hour, and today on takes 90 minutes.
        let longer = try shape(item(.routine(items.routine.id)), weekdays, 8, 30, length: 90)
        let change = try #require(try await owner.saveUsualWeekSlot(
            longer, replacing: original, from: .thisWeek, calendar: calendar, at: wednesday
        ))
        let replacement = try #require(change.currentSlotIDs.first)
        #expect(change.previousSlotIDs == [original])
        #expect(replacement != original)
        let tuesday = try await owner.usualWeekSlots(inForceDuring: dayOf(day(-1)), calendar: calendar)
        #expect(tuesday.map(\.id) == [original])
        #expect(tuesday.first?.shape == first)
        #expect(tuesday.first?.activeEndDateKey == "2026-08-11")
        let today = try await owner.usualWeekSlots(inForceDuring: dayOf(wednesday), calendar: calendar)
        #expect(today.map(\.id) == [replacement])
        #expect(today.first?.shape == longer)
        let week = try await owner.usualWeekSlots(
            inForceDuring: DateInterval(start: calendar.startOfDay(for: monday), end: calendar.startOfDay(for: day(5))),
            calendar: calendar
        )
        #expect(Set(week.map(\.id)) == [original, replacement])
        for offset in -2 ... 4 {
            let occurring = week.filter { $0.occurs(on: day(offset), calendar: calendar) }.map(\.id)
            let expected: [UUID] = switch offset {
            case -2, -1: [original]
            case 0, 1, 2: [replacement]
            default: []
            }
            #expect(occurring == expected, "Day \(offset)")
        }

        // Changed again the same day: the row that starts today changes in place.
        let later = try shape(item(.routine(items.routine.id)), weekdays, 9, length: 90)
        let again = try #require(try await owner.saveUsualWeekSlot(
            later, replacing: replacement, from: .thisWeek, calendar: calendar, at: wednesday
        ))
        #expect(again == UsualWeekChange(previousSlotIDs: [replacement], currentSlotIDs: [replacement]))

        // From 다음 주부터 this week is left as it is, and next Monday takes the change.
        let shorter = try shape(item(.routine(items.routine.id)), weekdays, 9, length: 45)
        #expect(try await owner.saveUsualWeekSlot(
            shorter, replacing: replacement, from: .nextWeek, calendar: calendar, at: wednesday
        ) == nil)
        #expect(try await owner.usualWeekSlots(inForceDuring: dayOf(wednesday), calendar: calendar).map(\.shape) == [later])
        let sunday = try await owner.usualWeekSlots(inForceDuring: dayOf(day(4)), calendar: calendar)
        #expect(sunday.map(\.activeEndDateKey) == ["2026-08-16"])
        let nextMonday = try await owner.usualWeekSlots(inForceDuring: dayOf(day(5)), calendar: calendar)
        #expect(nextMonday.map(\.shape) == [shorter])
        #expect(nextMonday.map(\.activeStartDateKey) == ["2026-08-17"])

        // A row that ends this Sunday has no next week to change.
        await #expect(throws: UsualWeekSlotError.endsBeforeTheChange) {
            try await owner.saveUsualWeekSlot(first, replacing: replacement, from: .nextWeek, calendar: calendar, at: wednesday)
        }
    }

    @Test("Deleting ends a slot the day before when it was in force before, and removes one that starts then")
    func deleteKeepsThePastDays() async throws {
        let persistence = try PersistenceController.preview()
        let items = try makeItems(in: persistence.container.mainContext)
        let owner = persistence.planningOwner
        func create(_ hour: Int, at date: Date) async throws -> UUID {
            let change = try await owner.saveUsualWeekSlot(
                try shape(item(.routine(items.routine.id)), [2, 3, 4, 5, 6], hour, length: 60),
                replacing: nil, from: .thisWeek, calendar: calendar, at: date
            )
            return try #require(change?.currentSlotIDs.first)
        }
        let fromMonday = try await create(8, at: day(-2))
        let fromToday = try await create(10, at: wednesday)
        let forNextWeek = try await create(12, at: day(-2))

        #expect(try await owner.deleteUsualWeekSlot(id: fromMonday, from: .thisWeek, calendar: calendar, at: wednesday)
            == UsualWeekChange(previousSlotIDs: [fromMonday], currentSlotIDs: []))
        #expect(try await owner.deleteUsualWeekSlot(id: fromToday, from: .thisWeek, calendar: calendar, at: wednesday)
            == UsualWeekChange(previousSlotIDs: [fromToday], currentSlotIDs: []))
        #expect(try await owner.deleteUsualWeekSlot(id: forNextWeek, from: .nextWeek, calendar: calendar, at: wednesday) == nil)

        let week = DateInterval(start: calendar.startOfDay(for: day(-2)), end: calendar.startOfDay(for: day(12)))
        let left = try await owner.usualWeekSlots(inForceDuring: week, calendar: calendar)
        #expect(Set(left.map(\.id)) == [fromMonday, forNextWeek])
        #expect(try await owner.usualWeekSlots(inForceDuring: dayOf(day(-1)), calendar: calendar).map(\.id).sorted {
            $0.uuidString < $1.uuidString
        } == [fromMonday, forNextWeek].sorted { $0.uuidString < $1.uuidString })
        #expect(try await owner.usualWeekSlots(inForceDuring: dayOf(wednesday), calendar: calendar).map(\.id) == [forNextWeek])
        #expect(try await owner.usualWeekSlots(inForceDuring: dayOf(day(5)), calendar: calendar).isEmpty)
    }

    @Test("The editor hands a change from 이번 주부터 to its hook, and none from 다음 주부터")
    func editorHandsThisWeeksChangeToItsHook() async throws {
        @MainActor final class Received { var changes: [UsualWeekChange] = [] }
        let persistence = try PersistenceController.preview()
        _ = try makeItems(in: persistence.container.mainContext)
        let received = Received()
        let wednesday = wednesday
        let model = UsualWeekEditorModel(
            owner: persistence.planningOwner, calendar: calendar, now: { wednesday },
            onAppliedThisWeek: { received.changes.append($0) }
        )
        await model.load()
        var draft = UsualWeekSlotDraft(weekday: 2, startMinute: 8 * 60, lengthMinutes: 60)
        draft.select(.buffer, choices: try #require(model.choices))
        try await model.save(draft, from: .thisWeek)
        let created = try #require(model.current.first)
        #expect(received.changes == [UsualWeekChange(previousSlotIDs: [], currentSlotIDs: [created.id])])

        var longer = UsualWeekSlotDraft(created, choices: try #require(model.choices))
        longer.lengthMinutes = 90
        try await model.save(longer, from: .nextWeek)
        #expect(received.changes.count == 1)
        #expect(model.shown == .next)
        #expect(model.slots.map(\.shape.lengthMinutes) == [90])
        #expect(model.current.map(\.shape.lengthMinutes) == [60])
    }

    @Test("A routine's and a project's 할 수 있는 시간 round-trip: 평소 칸만, 언제든, and windows of their own")
    func availabilityRoundTrips() async throws {
        let persistence = try PersistenceController.preview()
        let items = try makeItems(in: persistence.container.mainContext)
        let owner = persistence.planningOwner
        let routine = UsualWeekAvailabilityOwner.routine(items.routine.id)
        let project = UsualWeekAvailabilityOwner.project(items.project.id)
        func read(_ target: UsualWeekTarget) async throws -> UsualWeekAvailability? {
            try #require(try await owner.usualWeekChoices().item(target)).availability
        }
        #expect(try await read(.routine(items.routine.id)) == nil)

        try await owner.setUsualWeekAvailability(.anytime, of: routine, at: wednesday)
        #expect(try await read(.routine(items.routine.id)) == .anytime)

        let weekdayMornings = UsualWeekAvailability(windows: [
            .init(weekdayMask: 0b011_1110, startMinute: 7 * 60, endMinute: 12 * 60),
            .init(weekdayMask: 0b011_1110, startMinute: 22 * 60, endMinute: 1_440),
        ])
        try await owner.setUsualWeekAvailability(weekdayMornings, of: routine, at: wednesday)
        #expect(try await read(.routine(items.routine.id)) == weekdayMornings)

        try await owner.setUsualWeekAvailability(nil, of: routine, at: wednesday)
        #expect(try await read(.routine(items.routine.id)) == nil)

        try await owner.setUsualWeekAvailability(.anytime, of: project, at: wednesday)
        #expect(try await read(.project(items.project.id)) == .anytime)
        #expect(try await read(.routine(items.routine.id)) == nil)

        await #expect(throws: UsualWeekSlotError.targetUnavailable) {
            try await owner.setUsualWeekAvailability(.anytime, of: .routine(UUID()), at: wednesday)
        }
    }
}
