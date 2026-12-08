import Foundation
import Testing
@testable import Marune

/// What 계획 세우기 stores from the weekly list (step 1 S4, plan §1.3): a value for Monday to next
/// Monday only where something differs from the default, and a clear where it is set back.
@Suite("Weekly list changes")
struct WeeklyPlanListChangesTests {
    private typealias Fixture = WeeklyPlanListFixture

    private func key(_ source: CommitmentSource, period: DateInterval = Fixture.week) -> PlanningIntentLogicalKey {
        PlanningIntentLogicalKey(source: source, scope: .bounded(start: period.start, end: period.end))
    }

    @Test("Nothing touched changes nothing, a value stored earlier included")
    func nothingTouched() throws {
        let exercise = Fixture.routine("운동", target: 3)
        let capstone = Fixture.project("캡스톤", .maintenance)
        // An older build stored a 목표 수정 for Thursday and seven days.
        let olderPeriod = DateInterval(
            start: PersonalMVPJourney.date(day: 5, hour: 0),
            end: PersonalMVPJourney.date(day: 12, hour: 0)
        )
        let list = try Fixture.build(Fixture.source(
            routines: [exercise],
            projects: [capstone],
            tasks: [
                try Fixture.task("보고서", of: capstone, dueDay: 7),
                try Fixture.task("자료 정리", of: capstone, begun: true),
            ],
            intents: [try Fixture.weekValue(
                .routine(routineID: exercise.id), role: .focus,
                target: .desired(try .occurrences(4)), period: olderPeriod
            )]
        ))

        #expect(list.changes.isEmpty)
        #expect(list.changes.upserts.isEmpty)
        #expect(list.changes.clears.isEmpty)
    }

    @Test("A level picked in the list is one value for Monday to next Monday")
    func aLevelIsOneWeekValue() throws {
        let exercise = Fixture.routine("운동", target: 3)
        let source = Fixture.source(routines: [exercise])
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.focus, of: try #require(try Fixture.build(source).row("운동")))

        let changes = try Fixture.build(source, draft: draft).changes

        #expect(changes.upserts == [try Fixture.weekValue(
            .routine(routineID: exercise.id), role: .focus, target: .desired(try .occurrences(3))
        )])
        #expect(changes.clears.isEmpty)
    }

    @Test("Back to the default clears this week's value")
    func backToTheDefaultClears() throws {
        let exercise = Fixture.routine("운동", target: 3)
        let reading = Fixture.routine("독서", target: 2, order: 1)
        let source = Fixture.source(
            routines: [exercise, reading],
            intents: [
                try Fixture.weekValue(.routine(routineID: exercise.id), role: .focus, target: .desired(try .occurrences(2))),
                try Fixture.weekValue(.routine(routineID: reading.id), role: .unspecified, target: .desired(try .occurrences(1))),
            ]
        )
        let list = try Fixture.build(source)
        var draft = WeeklyPlanListDraft()
        draft.resetToDefault(try #require(list.row("운동")))
        // The same by hand: the count back to the routine's own weekly target.
        draft.setCount(2, of: try #require(list.row("독서")))

        let changed = try Fixture.build(source, draft: draft)

        #expect(changed.changes.upserts.isEmpty)
        #expect(Set(changed.changes.clears) == [key(.routine(routineID: exercise.id)), key(.routine(routineID: reading.id))])
        #expect(changed.row("운동")?.level == .maintain)
        #expect(changed.row("운동")?.amount == 3)
        #expect(changed.row("운동")?.isThisWeekOnly == false)
    }

    @Test("A begun task's 남은 시간 left as it was filled in is stored with no level of its own")
    func anUntouchedPrefillIsStored() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let report = try Fixture.task("보고서", of: capstone, minutes: 180, begun: true, recorded: 60)
        let list = try Fixture.build(Fixture.source(projects: [capstone], tasks: [report]))

        #expect(list.changes.upserts == [try Fixture.weekValue(
            .workItem(workItemID: report.id), role: .unspecified,
            target: .desired(.duration(try PlanningDuration(minutes: 120)))
        )])
        #expect(list.changes.clears.isEmpty)
        // The 남은 시간 is this week's alone; it is no change of level.
        #expect(list.row("보고서")?.isThisWeekOnly == false)
    }

    @Test("A routine's count alone is a count with no level")
    func aCountAloneHasNoLevel() throws {
        let exercise = Fixture.routine("운동", pace: .frontline, target: 3)
        let source = Fixture.source(routines: [exercise])
        var draft = WeeklyPlanListDraft()
        draft.setCount(2, of: try #require(try Fixture.build(source).row("운동")))

        let list = try Fixture.build(source, draft: draft)

        #expect(list.changes.upserts == [try Fixture.weekValue(
            .routine(routineID: exercise.id), role: .unspecified, target: .desired(try .occurrences(2))
        )])
        #expect(list.row("운동")?.level == .focus)
        #expect(list.row("운동")?.amount == 2)
    }

    @Test("Another 최소 this week is a band with no level, and taking the 최소 off needs the level")
    func aMinimumThisWeek() throws {
        let exercise = Fixture.routine("운동", target: 3)
        let source = Fixture.source(
            routines: [exercise],
            intents: [try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: exercise.id),
                policy: CommitmentPolicy(
                    strength: .intended, role: .unspecified, horizon: .weekly,
                    allocationTarget: .band(try AllocationTargetBand(minimum: .occurrences(1), desired: .occurrences(3)))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )]
        )
        let row = try #require(try Fixture.build(source).row("운동"))
        #expect(row.minimum == 1)
        var raised = WeeklyPlanListDraft()
        raised.setMinimum(2, of: row)
        var removed = WeeklyPlanListDraft()
        removed.setMinimum(nil, of: row)

        let withTwo = try Fixture.build(source, draft: raised)
        let withNone = try Fixture.build(source, draft: removed)

        #expect(withTwo.changes.upserts == [try Fixture.weekValue(
            .routine(routineID: exercise.id), role: .unspecified,
            target: .band(try AllocationTargetBand(minimum: .occurrences(2), desired: .occurrences(3)))
        )])
        #expect(withTwo.row("운동")?.minimum == 2)
        #expect(withNone.changes.upserts == [try Fixture.weekValue(
            .routine(routineID: exercise.id), role: .maintain, target: .desired(try .occurrences(3))
        )])
        #expect(withNone.row("운동")?.minimum == nil)
        #expect(withNone.row("운동")?.level == .maintain)
    }

    @Test("쉼 for a project or a task stores 0 for the week, and picking a task stores its level")
    func restAndPick() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let club = Fixture.project("동아리", .focus, order: 1)
        let report = try Fixture.task("보고서", of: capstone, dueDay: 7)
        let talk = try Fixture.task("발표", of: capstone, dueDay: 26, order: 1)
        let source = Fixture.source(projects: [capstone, club], tasks: [report, talk])
        let list = try Fixture.build(source)
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.rest, of: try #require(list.row("보고서")))
        draft.setLevel(.maintain, of: try #require(list.row("발표")))
        draft.setLevel(.rest, of: try #require(list.row("동아리")))

        let changed = try Fixture.build(source, draft: draft)

        let zero = AllocationTargetIntent.desired(.duration(.zero))
        #expect(Set(changed.changes.upserts) == [
            try Fixture.weekValue(.workItem(workItemID: report.id), role: .maintain, target: zero),
            try Fixture.weekValue(.workItem(workItemID: talk.id), role: .maintain, target: .none),
            try Fixture.weekValue(.project(projectID: club.id), role: .maintain, target: zero),
        ])
        #expect(changed.row("발표")?.level == .maintain)
        #expect(changed.row("보고서")?.level == .rest)
    }

    // MARK: - Waking a 쉼 item for this week (S8)

    @Test("Waking a routine at 쉼 by default stores its level with its count, or its band; at 쉼 it stores nothing, and back to 쉼 clears")
    func wakingARestingRoutine() throws {
        let reading = Fixture.routine("독서", pace: .dormant, target: 3)
        let source = Fixture.source(routines: [reading])
        let row = try #require(try Fixture.build(source).row("독서"))
        var woken = WeeklyPlanListDraft()
        woken.setLevel(.maintain, of: row)
        var banded = woken
        banded.setMinimum(1, of: row)
        // A count at 쉼 plans nothing, so it is no change.
        var counted = WeeklyPlanListDraft()
        counted.setCount(5, of: row)

        #expect(try Fixture.build(source, draft: woken).changes.upserts == [try Fixture.weekValue(
            .routine(routineID: reading.id), role: .maintain, target: .desired(try .occurrences(3))
        )])
        #expect(try Fixture.build(source, draft: banded).changes.upserts == [try Fixture.weekValue(
            .routine(routineID: reading.id), role: .maintain,
            target: .band(try AllocationTargetBand(minimum: .occurrences(1), desired: .occurrences(3)))
        )])
        let atRest = try Fixture.build(source, draft: counted)
        #expect(atRest.changes.isEmpty)
        #expect(atRest.row("독서")?.isThisWeekOnly == false)

        // With its value stored, 기본으로, 쉼, or a count of 0 clears it.
        let stored = Fixture.source(routines: [reading], intents: [try Fixture.weekValue(
            .routine(routineID: reading.id), role: .maintain, target: .desired(try .occurrences(2))
        )])
        let storedRow = try #require(try Fixture.build(stored).row("독서"))
        #expect(storedRow.level == .maintain)
        #expect(storedRow.amount == 2)
        var reset = WeeklyPlanListDraft()
        reset.resetToDefault(storedRow)
        var rested = WeeklyPlanListDraft()
        rested.setLevel(.rest, of: storedRow)
        var zero = WeeklyPlanListDraft()
        zero.setCount(0, of: storedRow)
        let key = PlanningIntentLogicalKey(
            source: .routine(routineID: reading.id),
            scope: .bounded(start: Fixture.week.start, end: Fixture.week.end)
        )
        for draft in [reset, rested, zero] {
            let list = try Fixture.build(stored, draft: draft)
            #expect(list.changes.upserts.isEmpty)
            #expect(list.changes.clears == [key])
            #expect(list.row("독서")?.level == .rest)
        }
    }

    @Test("Waking a 보류 project stores its level, a task picked under it stores the same level, and 기본으로 clears the project's value")
    func wakingAnOnHoldProject() throws {
        let club = Fixture.project("동아리", .onHold)
        let talk = try Fixture.task("발표 준비", of: club, dueDay: 7)
        let notes = try Fixture.task("회의록", of: club, order: 1)
        let source = Fixture.source(projects: [club], tasks: [talk, notes])
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.maintain, of: try #require(try Fixture.build(source).row("동아리")))

        // The due task joins with the project and stores nothing of its own.
        #expect(try Fixture.build(source, draft: draft).changes.upserts == [try Fixture.weekValue(
            .project(projectID: club.id), role: .maintain, target: .none
        )])

        draft.setLevel(.maintain, of: try #require(try Fixture.build(source, draft: draft).row("회의록")))
        let picked = try Fixture.build(source, draft: draft)

        #expect(Set(picked.changes.upserts) == [
            try Fixture.weekValue(.project(projectID: club.id), role: .maintain, target: .none),
            try Fixture.weekValue(.workItem(workItemID: notes.id), role: .maintain, target: .none),
        ])
        #expect(picked.row("회의록")?.level == .maintain)

        let stored = Fixture.source(projects: [club], tasks: [talk, notes], intents: [
            try Fixture.weekValue(.project(projectID: club.id), role: .maintain, target: .none),
        ])
        var reset = WeeklyPlanListDraft()
        reset.resetToDefault(try #require(try Fixture.build(stored).row("동아리")))
        let back = try Fixture.build(stored, draft: reset)

        #expect(back.changes.upserts.isEmpty)
        #expect(back.changes.clears == [PlanningIntentLogicalKey(
            source: .project(projectID: club.id),
            scope: .bounded(start: Fixture.week.start, end: Fixture.week.end)
        )])
        // Its tasks rest with it at once.
        #expect(back.row("발표 준비")?.level == .rest)
        #expect(back.row("회의록")?.canChange == false)
    }
}
