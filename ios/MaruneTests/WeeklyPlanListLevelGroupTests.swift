import Foundation
import Testing
@testable import Marune

/// The weekly list read by level (B1, 박건 2026-11-27): which group each item is in, and in what
/// order, on the facts of `WeeklyPlanListFixture`.
@Suite("Weekly list by level")
struct WeeklyPlanListLevelGroupTests {
    private typealias Fixture = WeeklyPlanListFixture

    @Test("The groups run 반드시, 집중, 유지, 여유, then 쉼, and a level with nothing in it has no group")
    func groupsRunInLevelOrder() throws {
        let source = Fixture.source(
            routines: [
                Fixture.routine("영어 공부", pace: .frontline, target: 4, order: 0),
                Fixture.routine("운동", target: 3, order: 1),
                Fixture.routine("독서", target: 2, order: 2),
                Fixture.routine("명상", pace: .dormant, target: 3, order: 3),
            ],
            tasks: [try Fixture.task("보고서", minutes: 120, dueDay: 7)]
        )
        let read = try Fixture.build(source)

        #expect(read.levelGroups.map(\.level) == [.focus, .maintain, .rest])

        var draft = WeeklyPlanListDraft()
        draft.setLevel(.required, of: try #require(read.row("보고서")))
        draft.setLevel(.optional, of: try #require(read.row("독서")))
        let groups = try Fixture.build(source, draft: draft).levelGroups

        #expect(groups.map(\.level) == [.required, .focus, .maintain, .optional, .rest])
        #expect(groups.map { $0.entries.map(\.row.title) } == [
            ["보고서"], ["영어 공부"], ["운동"], ["독서"], ["명상"],
        ])
    }

    @Test("In a level, routines come first, then projects, then tasks of their own, each in the list's order")
    func entriesKeepTheListsOrderInALevel() throws {
        let capstone = Fixture.project("캡스톤", order: 0)
        let thesis = Fixture.project("졸업 논문", order: 1)
        let list = try Fixture.build(Fixture.source(
            routines: [
                Fixture.routine("운동", target: 3, order: 0),
                Fixture.routine("영어 공부", pace: .frontline, target: 4, order: 1),
                Fixture.routine("독서", target: 2, order: 2),
            ],
            projects: [thesis, capstone],
            tasks: [
                try Fixture.task("보고서", minutes: 120, dueDay: 7, order: 0),
                try Fixture.task("서류", minutes: 30, dueDay: 6, order: 1),
            ]
        ))

        let maintain = try #require(list.levelGroups.first { $0.level == .maintain })
        #expect(maintain.entries.map(\.row.title) == ["운동", "독서", "캡스톤", "졸업 논문", "서류", "보고서"])
        #expect(maintain.entries.map(\.row.kind) == [.routine, .routine, .project, .project, .task, .task])
        #expect(maintain.otherTasks.isEmpty)
    }

    @Test("쉼 holds the routines and tasks at 쉼 and the 보류 projects with their tasks, and folds the tasks of their own with no deadline")
    func restHoldsWhatPlanningLeavesOut() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let club = Fixture.project("동아리", .onHold)
        let list = try Fixture.build(Fixture.source(
            routines: [
                Fixture.routine("운동", target: 3, order: 0),
                Fixture.routine("명상", pace: .dormant, target: 3, order: 1),
                Fixture.routine("밴드 연습", pace: .frontline, target: 1, order: 2, restsWithProject: true),
            ],
            projects: [capstone, club],
            tasks: [
                try Fixture.task("발표", of: capstone, dueDay: 26),
                try Fixture.task("발표 준비", of: club, dueDay: 7),
                try Fixture.task("보고서", minutes: 120, dueDay: 7, order: 0),
                try Fixture.task("서류", minutes: 30, dueDay: 26, order: 1),
                try Fixture.task("신청서", minutes: 30, dueDay: 2, order: 2),
                try Fixture.task("정리", minutes: 45, order: 3),
            ]
        ))

        let groups = list.levelGroups
        #expect(groups.map(\.level) == [.maintain, .rest])
        let rest = try #require(groups.last)
        #expect(rest.entries.map(\.row.title) == ["명상", "밴드 연습", "동아리", "신청서", "서류"])
        #expect(rest.otherTasks.map(\.title) == ["정리"])
        #expect(rest.count == 6)
        // A 보류 project brings its tasks along; a task at 쉼 in a project of the week stays under it.
        guard case .project(let section)? = rest.entries.first(where: { $0.row.title == "동아리" }) else {
            Issue.record("동아리 is not a project entry of 쉼")
            return
        }
        #expect(section.tasks.map(\.title) == ["발표 준비"])
        #expect(groups.first?.entries.map(\.row.title) == ["운동", "캡스톤", "보고서"])
    }

    @Test("A project sits in its level's group with every task under it, whatever each task's own level")
    func aProjectKeepsItsTasks() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let list = try Fixture.build(Fixture.source(
            projects: [capstone],
            tasks: [
                try Fixture.task("보고서", of: capstone, minutes: 120, dueDay: 7, order: 0),
                try Fixture.task(
                    "설문", of: capstone, order: 1, placedAt: PersonalMVPJourney.date(day: 6, hour: 14)
                ),
                try Fixture.task("발표", of: capstone, dueDay: 26, order: 2),
                try Fixture.task("참고 문헌", of: capstone, order: 3),
            ]
        ))

        let groups = list.levelGroups
        #expect(groups.map(\.level) == [.maintain])
        guard case .project(let section)? = groups.first?.entries.first, groups.first?.entries.count == 1 else {
            Issue.record("Expected 캡스톤 alone in 유지")
            return
        }
        #expect(section.project.title == "캡스톤")
        #expect(section.tasks.map(\.title) == ["보고서", "설문", "발표"])
        #expect(section.tasks.map(\.level) == [.maintain, .rest, .rest])
        #expect(section.otherTasks.map(\.title) == ["참고 문헌"])
    }

    @Test("A row is in its new group as soon as the draft changes its level: into 쉼, out of 쉼, and out of 다른 할 일")
    func aRowMovesWithTheDraft() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let source = Fixture.source(
            routines: [
                Fixture.routine("영어 공부", pace: .frontline, target: 4, order: 0),
                Fixture.routine("운동", target: 3, order: 1),
                Fixture.routine("명상", pace: .dormant, target: 3, order: 2),
            ],
            projects: [capstone],
            tasks: [
                try Fixture.task("보고서", of: capstone, minutes: 120, dueDay: 7),
                try Fixture.task("정리", minutes: 45),
            ]
        )
        let read = try Fixture.build(source)
        #expect(read.levelGroups.map { $0.entries.map(\.row.title) } == [
            ["영어 공부"], ["운동", "캡스톤"], ["명상"],
        ])
        #expect(read.levelGroups.last?.otherTasks.map(\.title) == ["정리"])

        var draft = WeeklyPlanListDraft()
        draft.setLevel(.focus, of: try #require(read.row("운동")))
        draft.setLevel(.rest, of: try #require(read.row("캡스톤")))
        draft.setLevel(.maintain, of: try #require(read.row("명상")))
        draft.setLevel(.optional, of: try #require(read.row("정리")))
        let groups = try Fixture.build(source, draft: draft).levelGroups

        #expect(groups.map(\.level) == [.focus, .maintain, .optional, .rest])
        #expect(groups.map { $0.entries.map(\.row.title) } == [
            ["영어 공부", "운동"], ["명상"], ["정리"], ["캡스톤"],
        ])
        #expect(groups.last?.otherTasks.isEmpty == true)
        guard case .project(let section)? = groups.last?.entries.first else {
            Issue.record("캡스톤 is not a project entry of 쉼")
            return
        }
        #expect(section.tasks.map(\.title) == ["보고서"])
        #expect(section.tasks.first?.level == .rest)
    }

    @Test("A task of its own already placed later this week is in 잡힌 할 일, not in 쉼 or its count; a project's stays under its project")
    func placedTasksOfTheirOwnAreApartFromRest() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let friday = PersonalMVPJourney.date(day: 6, hour: 14)
        let saturday = PersonalMVPJourney.date(day: 7, hour: 10)
        let list = try Fixture.build(Fixture.source(
            routines: [Fixture.routine("명상", pace: .dormant, target: 3)],
            projects: [capstone],
            tasks: [
                try Fixture.task("설문", of: capstone, placedAt: friday),
                try Fixture.task("장보기", minutes: 30, order: 0, placedAt: saturday),
                try Fixture.task("세탁", minutes: 30, order: 1, placedAt: friday),
                try Fixture.task("서류", minutes: 30, dueDay: 6, order: 2),
                // Its pieces hold an hour of two, so it stays in its level (S11).
                try Fixture.task("보고서", minutes: 120, dueDay: 7, order: 3, placedAt: friday, placedMinutes: 60),
                try Fixture.task("정리", minutes: 45, order: 4),
            ]
        ))

        #expect(list.placedTasks.map(\.title) == ["세탁", "장보기"])
        let groups = list.levelGroups
        #expect(groups.map(\.level) == [.maintain, .rest])
        let rest = try #require(groups.last)
        #expect(rest.entries.map(\.row.title) == ["명상"])
        #expect(rest.otherTasks.map(\.title) == ["정리"])
        #expect(rest.count == 2)
        #expect(groups.first?.entries.map(\.row.title) == ["캡스톤", "서류", "보고서"])
        guard case .project(let section)? = groups.first?.entries.first else {
            Issue.record("캡스톤 is not a project entry of 유지")
            return
        }
        #expect(section.tasks.map(\.title) == ["설문"])
    }
}
