import Foundation
import Testing
@testable import Marune

@Suite("Reflect area time share")
struct ReflectAreaShareTests {
    private let calculator = AreaTimeShareCalculator()

    private let career = ReflectShareFixture.area(1, "일·커리어", order: 0)
    private let health = ReflectShareFixture.area(2, "건강", order: 1)
    private let creative = ReflectShareFixture.area(3, "창작", order: 2)
    private let rest = ReflectShareFixture.area(4, "쉼", order: 3)

    @Test("계획 splits the planned minutes of counted blocks by area")
    func plannedSplit() {
        let blocks = [
            ReflectShareFixture.block(career, minutes: 120),
            ReflectShareFixture.block(career, minutes: 60, kind: .routineOccurrence),
            ReflectShareFixture.block(health, minutes: 90, approval: .directUser),
            ReflectShareFixture.block(creative, minutes: 30),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: [career, health, creative, rest])
        let table = calculator.table(for: areaTime, basis: .planned)

        #expect(table.basis == .planned)
        #expect(table.totalMinutes == 300)
        #expect(table.rows.map(\.area.name) == ["일·커리어", "건강", "창작", "쉼"])
        #expect(table.rows.map(\.minutes) == [180, 90, 30, 0])
        #expect(table.rows.map(\.percent) == [60, 30, 10, 0])
    }

    @Test("한 sets completed at its planned length and partial at its entered minutes")
    func doneRules() {
        let blocks = [
            // A completed block counts at the planned length, whatever was observed.
            ReflectShareFixture.block(career, minutes: 60, outcome: .completed, observed: 45),
            ReflectShareFixture.block(career, minutes: 30, outcome: .completed, observed: nil),
            ReflectShareFixture.block(career, minutes: 60, outcome: .partial, observed: 20),
            ReflectShareFixture.block(career, minutes: 60, outcome: .partial, observed: nil),
            ReflectShareFixture.block(career, minutes: 60, outcome: .explicitlyNotDone),
            ReflectShareFixture.block(career, minutes: 60, outcome: .unknown),
            ReflectShareFixture.block(career, minutes: 60, outcome: .conflicting, observed: 60),
            ReflectShareFixture.block(career, minutes: 60, outcome: .ongoing, observed: 15),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: [career])
        let entry = areaTime.entries[0]

        #expect(entry.plannedMinutes == 450)
        #expect(entry.doneMinutes == 60 + 30 + 20)
        let done = calculator.table(for: areaTime, basis: .done)
        #expect(done.totalMinutes == 110)
        #expect(done.rows.map(\.percent) == [100])
    }

    @Test(
        "fixed time and imported events are left out, work with an item is counted",
        arguments: [
            (ScheduledBlockKind.projectStepWork, true),
            (.routineOccurrence, true),
            (.sleep, false),
            (.meal, false),
            (.transit, false),
            (.lifeMaintenance, false),
            (.recovery, false),
            (.intentionalBuffer, false),
            (.appleFixed, false),
            (.maruneFixed, false),
            (.flexibleWork, false),
        ]
    )
    func countedKinds(kind: ScheduledBlockKind, counted: Bool) {
        let block = ReflectShareFixture.block(career, minutes: 60, kind: kind)
        #expect(calculator.countsTowardAreaTime(block) == counted)
    }

    @Test("an added 일정 is a directUser work block and counts like any work")
    func directlyAddedScheduleCounts() {
        let direct = ReflectShareFixture.block(
            health, minutes: 90, kind: .projectStepWork, approval: .directUser
        )
        #expect(calculator.countsTowardAreaTime(direct))
        let areaTime = calculator.areaTime(blocks: [direct], areas: [health])
        #expect(areaTime.entries[0].plannedMinutes == 90)
    }

    @Test("an imported calendar event never counts, even when it carries an area")
    func importedEventsAreLeftOut() {
        let imported = ReflectShareFixture.block(
            career, minutes: 60, kind: .projectStepWork, approval: .calendarImport
        )
        let apple = ReflectShareFixture.block(
            career, minutes: 60, kind: .appleFixed, approval: .calendarImport
        )
        #expect(!calculator.countsTowardAreaTime(imported))
        #expect(!calculator.countsTowardAreaTime(apple))
    }

    @Test("cancelled and superseded blocks are no longer planned time")
    func onlyPlannedBlocksCount() {
        for state in [ScheduledPlanState.cancelled, .superseded] {
            let block = ReflectShareFixture.block(career, minutes: 60, planState: state)
            #expect(!calculator.countsTowardAreaTime(block))
        }
    }

    @Test("a block without an area, or with an unknown area, adds nothing")
    func blocksWithoutAnAreaAreDropped() {
        let stray = ReflectShareFixture.block(
            ReflectShareFixture.area(99, "없는 영역", order: 9), minutes: 60
        )
        let blocks = [
            ReflectShareFixture.block(nil, minutes: 60),
            stray,
            ReflectShareFixture.block(career, minutes: 30),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: [career, health])
        #expect(areaTime.entries.map(\.plannedMinutes) == [30, 0])
        #expect(calculator.table(for: areaTime, basis: .planned).totalMinutes == 30)
    }

    @Test("the counted block IDs are exactly the blocks whose minutes are in the areas")
    func countedBlockIDs() {
        func id(_ value: Int) -> UUID { ReflectShareFixture.id(5_000 + value) }
        let stray = ReflectShareFixture.area(99, "없는 영역", order: 9)
        let counted = [
            ReflectShareFixture.block(career, minutes: 60, blockID: id(1)),
            ReflectShareFixture.block(health, minutes: 30, kind: .routineOccurrence, blockID: id(2)),
            ReflectShareFixture.block(health, minutes: 90, approval: .directUser, blockID: id(3)),
        ]
        let left = [
            ReflectShareFixture.block(career, minutes: 60, kind: .sleep, blockID: id(10)),
            ReflectShareFixture.block(career, minutes: 60, kind: .appleFixed, approval: .calendarImport, blockID: id(11)),
            ReflectShareFixture.block(career, minutes: 60, approval: .calendarImport, blockID: id(12)),
            ReflectShareFixture.block(career, minutes: 60, planState: .superseded, blockID: id(13)),
            ReflectShareFixture.block(career, minutes: 60, planState: .cancelled, blockID: id(14)),
            ReflectShareFixture.block(nil, minutes: 60, blockID: id(15)),
            ReflectShareFixture.block(stray, minutes: 60, blockID: id(16)),
            ReflectShareFixture.block(career, minutes: 60, kind: .flexibleWork, blockID: id(17)),
            ReflectShareFixture.block(career, minutes: 60, kind: .maruneFixed, blockID: id(18)),
        ]
        let areaTime = calculator.areaTime(blocks: left + counted, areas: [career, health])

        #expect(areaTime.countedBlockIDs == Set(counted.map(\.blockID)))
        // The minutes of the areas are the minutes of those blocks and of no others.
        #expect(areaTime.entries.map(\.plannedMinutes).reduce(0, +)
            == counted.map(\.plannedMinutes).reduce(0, +))
    }

    @Test("the counted block IDs do not depend on the order of the blocks")
    func countedBlockIDsPermutationStable() {
        let blocks = (0..<6).map {
            ReflectShareFixture.block(
                $0.isMultiple(of: 2) ? career : nil, minutes: 30,
                blockID: ReflectShareFixture.id(5_100 + $0)
            )
        }
        let forward = calculator.areaTime(blocks: blocks, areas: [career, health])
        let backward = calculator.areaTime(blocks: blocks.reversed(), areas: [health, career])
        #expect(forward.countedBlockIDs.count == 3)
        #expect(forward == backward)
    }

    @Test("the shown integers sum to 100 for any split")
    func percentsSumToHundred() {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0..<500 {
            let count = 1 + next(8)
            let areas = (0..<count).map {
                ReflectShareFixture.area(10 + $0, "영역 \($0)", order: $0)
            }
            let blocks = areas.map { area in
                ReflectShareFixture.block(area, minutes: next(4) == 0 ? 0 : 1 + next(600))
            }
            let areaTime = calculator.areaTime(blocks: blocks, areas: areas)
            let table = calculator.table(for: areaTime, basis: .planned)

            if table.totalMinutes == 0 {
                #expect(table.rows.isEmpty)
                continue
            }
            #expect(table.rows.map(\.percent).reduce(0, +) == 100)
            for row in table.rows {
                let exact = Double(row.minutes) * 100 / Double(table.totalMinutes)
                #expect(abs(Double(row.percent) - exact) < 1)
            }
        }
    }

    @Test("largest remainder: equal remainders go to the larger minutes, then the sort order")
    func stableTieBreaks() {
        // Three equal areas: 100 / 3 leaves one point, which the first sort order takes.
        let thirds = (0..<3).map { ReflectShareFixture.area(20 + $0, "같은 몫 \($0)", order: $0) }
        let equal = calculator.table(
            for: calculator.areaTime(
                blocks: thirds.map { ReflectShareFixture.block($0, minutes: 40) },
                areas: thirds.reversed()
            ),
            basis: .planned
        )
        #expect(equal.rows.map(\.area.name) == ["같은 몫 0", "같은 몫 1", "같은 몫 2"])
        #expect(equal.rows.map(\.percent) == [34, 33, 33])

        // 1, 1 and 4 of 6 minutes: every remainder is equal, two points are left.
        // The 4 minutes take the first one, the earlier sort order of the two 1s the second.
        // The rows are in the stable area order, not the order the points were given in.
        let areas = [
            ReflectShareFixture.area(30, "앞", order: 0),
            ReflectShareFixture.area(31, "뒤", order: 1),
            ReflectShareFixture.area(32, "큰 몫", order: 2),
        ]
        let blocks = [
            ReflectShareFixture.block(areas[0], minutes: 1),
            ReflectShareFixture.block(areas[1], minutes: 1),
            ReflectShareFixture.block(areas[2], minutes: 4),
        ]
        let mixed = calculator.table(
            for: calculator.areaTime(blocks: blocks, areas: areas),
            basis: .planned
        )
        #expect(mixed.rows.map(\.area.name) == ["앞", "뒤", "큰 몫"])
        #expect(mixed.rows.map(\.percent) == [17, 16, 67])
    }

    @Test("the result does not depend on the order of blocks or areas")
    func permutationStable() {
        let areas = [career, health, creative, rest]
        let blocks = [
            ReflectShareFixture.block(career, minutes: 45),
            ReflectShareFixture.block(health, minutes: 45),
            ReflectShareFixture.block(creative, minutes: 45, outcome: .completed),
            ReflectShareFixture.block(health, minutes: 10, outcome: .partial, observed: 5),
        ]
        for basis in AreaTimeBasis.allCases {
            let forward = calculator.table(
                for: calculator.areaTime(blocks: blocks, areas: areas), basis: basis
            )
            let backward = calculator.table(
                for: calculator.areaTime(blocks: blocks.reversed(), areas: areas.reversed()),
                basis: basis
            )
            #expect(forward == backward)
        }
    }

    @Test("with nothing counted the table has no rows and a total of zero")
    func zeroTotal() {
        let areaTime = calculator.areaTime(
            blocks: [ReflectShareFixture.block(career, minutes: 60, kind: .sleep)],
            areas: [career, health]
        )
        for basis in AreaTimeBasis.allCases {
            let table = calculator.table(for: areaTime, basis: basis)
            #expect(table.totalMinutes == 0)
            #expect(table.rows.isEmpty)
        }
    }

    @Test("planned time with nothing done leaves 한 것 empty and 계획 filled")
    func plannedButNothingDone() {
        let areaTime = calculator.areaTime(
            blocks: [ReflectShareFixture.block(career, minutes: 60, outcome: .unknown)],
            areas: [career]
        )
        #expect(calculator.table(for: areaTime, basis: .planned).rows.map(\.percent) == [100])
        #expect(calculator.table(for: areaTime, basis: .done).rows.isEmpty)
    }

    @Test("an archived area is shown only while it has time in the chosen basis")
    func archivedAreaWithTime() {
        let archivedWithTime = ReflectShareFixture.area(40, "옛 영역", order: 4, archived: true)
        let archivedEmpty = ReflectShareFixture.area(41, "빈 옛 영역", order: 5, archived: true)
        let areas = [career, archivedWithTime, archivedEmpty]
        let blocks = [
            ReflectShareFixture.block(career, minutes: 60, outcome: .completed),
            ReflectShareFixture.block(archivedWithTime, minutes: 60, outcome: .unknown),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: areas)

        let planned = calculator.table(for: areaTime, basis: .planned)
        #expect(planned.rows.map(\.area.name) == ["일·커리어", "옛 영역"])
        #expect(planned.rows.map(\.percent) == [50, 50])

        // Its planned time is not done time, so the 한 것 view leaves it out.
        let done = calculator.table(for: areaTime, basis: .done)
        #expect(done.rows.map(\.area.name) == ["일·커리어"])
        #expect(done.rows.map(\.percent) == [100])
    }

    @Test("the rows keep the stable area order, so an area with no time stays where it is")
    func rowsKeepTheStableAreaOrder() {
        let areas = [rest, career, health, creative]
        let blocks = [
            ReflectShareFixture.block(creative, minutes: 30),
            ReflectShareFixture.block(career, minutes: 90),
        ]
        let table = calculator.table(
            for: calculator.areaTime(blocks: blocks, areas: areas),
            basis: .planned
        )
        #expect(table.rows.map(\.area.name) == ["일·커리어", "건강", "창작", "쉼"])
        #expect(table.rows.map(\.minutes) == [90, 0, 30, 0])
        #expect(table.rows.map(\.percent) == [75, 0, 25, 0])
    }

    @Test("active areas come before archived ones, each by sort order, then creation, then id")
    func activeAreasBeforeArchivedOnes() {
        let archivedFirst = ReflectShareFixture.area(40, "옛 영역", order: 0, archived: true)
        let archivedLater = ReflectShareFixture.area(41, "더 옛 영역", order: 2, archived: true)
        let sameOrderLowID = ReflectShareFixture.area(5, "같은 순서 앞", order: 3)
        let sameOrderHighID = ReflectShareFixture.area(6, "같은 순서 뒤", order: 3)
        // The same sort order and the other way round: the one made first has the higher id.
        let madeLaterLowID = ReflectShareFixture.area(
            7, "나중에 만든 낮은 id", order: 4, createdAt: ReflectShareFixture.created.addingTimeInterval(86_400)
        )
        let madeFirstHighID = ReflectShareFixture.area(8, "먼저 만든 높은 id", order: 4)
        let areas = [
            archivedLater, madeLaterLowID, sameOrderHighID, archivedFirst, madeFirstHighID,
            sameOrderLowID, career,
        ]
        let areaTime = calculator.areaTime(blocks: [], areas: areas)

        // The archived area with sort order 0 is still behind every active one.
        #expect(areaTime.entries.map(\.area.name) == [
            "일·커리어", "같은 순서 앞", "같은 순서 뒤", "먼저 만든 높은 id", "나중에 만든 낮은 id",
            "옛 영역", "더 옛 영역",
        ])
        #expect(calculator.areaTime(blocks: [], areas: areas.reversed()).entries == areaTime.entries)
    }

    @Test("both bases list the areas in the same order, not by their minutes")
    func ordering() {
        let areas = [career, health, creative]
        let blocks = [
            // Planned: career 60, health 60, creative 120. Done: career 60, health 30, creative 0.
            ReflectShareFixture.block(career, minutes: 60, outcome: .completed),
            ReflectShareFixture.block(health, minutes: 60, outcome: .partial, observed: 30),
            ReflectShareFixture.block(creative, minutes: 120, outcome: .unknown),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: areas)

        let planned = calculator.table(for: areaTime, basis: .planned)
        #expect(planned.rows.map(\.area.name) == ["일·커리어", "건강", "창작"])
        #expect(planned.rows.map(\.minutes) == [60, 60, 120])
        #expect(planned.rows.map(\.percent) == [25, 25, 50])
        let done = calculator.table(for: areaTime, basis: .done)
        #expect(done.rows.map(\.area.name) == ["일·커리어", "건강", "창작"])
        #expect(done.rows.map(\.minutes) == [60, 30, 0])
        #expect(done.rows.map(\.percent) == [67, 33, 0])
    }
}

/// Builds the review facts the aggregation reads, the way the store would hand them over.
enum ReflectShareFixture {
    static func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }

    /// When an area was created unless a test says otherwise, the same for all of them, so that a tie
    /// of sort order is settled by the id.
    static let created = Date(timeIntervalSince1970: 1_780_000_000)

    static func area(
        _ value: Int,
        _ name: String,
        order: Int,
        archived: Bool = false,
        createdAt: Date = ReflectShareFixture.created,
        color: LifeAreaColor? = nil
    ) -> ReviewLifeAreaMetadata {
        ReviewLifeAreaMetadata(
            id: id(value), name: name, sortOrder: order, isArchived: archived, createdAt: createdAt,
            color: color
        )
    }

    static func block(
        _ area: ReviewLifeAreaMetadata?,
        minutes: Int,
        kind: ScheduledBlockKind = .projectStepWork,
        planState: ScheduledPlanState = .planned,
        approval: ScheduleApprovalSource = .planningProposal,
        outcome: PlanExecutionReviewOutcome = .unknown,
        observed: Int? = nil,
        blockID: UUID = UUID()
    ) -> AreaTimeBlock {
        AreaTimeBlock(
            blockID: blockID,
            kind: kind,
            planState: planState,
            approvalSource: approval,
            lifeAreaID: area?.id,
            plannedMinutes: minutes,
            outcome: outcome,
            observedMinutes: observed
        )
    }
}
