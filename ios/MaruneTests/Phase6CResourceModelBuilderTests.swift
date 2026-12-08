import Foundation
import Testing
@testable import Marune

struct Phase6CResourceModelBuilderTests {
    @Test("Empty Calendar evidence does not fabricate 24-hour allocatable capacity")
    func emptyDoesNotBecomeAllocatable() throws {
        let model = try build(blocks: [])
        #expect(model.windows.isEmpty)
        #expect(model.existingBlocks.isEmpty)
    }

    @Test("Explicit allocatable facts remain allocatable")
    func explicitAllocatable() throws {
        let horizon = try interval(0, 8)
        let value = try ResourceWindowNormalizer.normalize(
            [.init(interval: interval(1, 3), kind: .allocatable)],
            within: horizon
        )
        #expect(value == [ResourceWindow(
            interval: try interval(1, 3),
            kind: .allocatable
        )])
    }

    @Test("Fixed and locked capacity is unavailable")
    func fixedUnavailable() throws {
        let block = Phase6BTestSupport.block(
            kind: .appleFixed,
            constraint: .hard,
            approvalSource: .calendarImport,
            routineID: nil
        )
        let model = try build(blocks: [block])
        #expect(model.windows.map(\.kind) == [.unavailable])
        #expect(model.existingBlocks[0].policy == .immutable)
    }

    @Test("Protected Recovery remains protected rather than allocatable or unavailable")
    func protectedRecovery() throws {
        let block = Phase6BTestSupport.block(
            kind: .recovery,
            constraint: .protected,
            routineID: nil
        )
        let model = try build(blocks: [block])
        #expect(model.windows.map(\.kind) == [.protected])
        #expect(model.windows[0].kind != .allocatable)
        #expect(model.existingBlocks[0].policy == .immutable)
    }

    @Test("Unavailable wins over protected and allocatable on overlap")
    func restrictionPrecedence() throws {
        let horizon = try interval(0, 8)
        let values = try ResourceWindowNormalizer.normalize([
            .init(interval: interval(1, 7), kind: .allocatable),
            .init(interval: interval(2, 6), kind: .protected),
            .init(interval: interval(3, 5), kind: .unavailable),
        ], within: horizon)

        #expect(values.map(\.kind) == [
            .allocatable,
            .protected,
            .unavailable,
            .protected,
            .allocatable,
        ])
        #expect(values.map(\.interval) == [
            try interval(1, 2),
            try interval(2, 3),
            try interval(3, 5),
            try interval(5, 6),
            try interval(6, 7),
        ])
    }

    @Test("Equivalent overlapping and adjacent windows normalize canonically")
    func overlapNormalization() throws {
        let horizon = try interval(0, 8)
        let values = try ResourceWindowNormalizer.normalize([
            .init(interval: interval(4, 7), kind: .unavailable),
            .init(interval: interval(1, 4), kind: .unavailable),
            .init(interval: interval(2, 5), kind: .unavailable),
        ], within: horizon)
        #expect(values == [ResourceWindow(
            interval: try interval(1, 7),
            kind: .unavailable
        )])
    }

    @Test("Resource facts clip exactly to the snapshot horizon")
    func horizonClipping() throws {
        let horizon = try interval(2, 6)
        let values = try ResourceWindowNormalizer.normalize([
            .init(interval: interval(0, 4), kind: .protected),
            .init(interval: interval(5, 8), kind: .unavailable),
        ], within: horizon)
        #expect(values.map(\.interval) == [
            try interval(2, 4),
            try interval(5, 6),
        ])
    }

    @Test("Direct-user flexibility is userAdjustable, never systemMovable")
    func userAdjustableNotPromoted() throws {
        let block = Phase6BTestSupport.block(
            kind: .flexibleWork,
            approvalSource: .directUser,
            routineID: nil
        )
        let resource = try build(blocks: [block]).existingBlocks[0]
        #expect(resource.policy == .userAdjustable)
        #expect(resource.policy != .systemMovable(cost: .low))
    }

    @Test("System proposal origin preserves qualitative movement cost")
    func systemMovementCost() throws {
        let low = Phase6BTestSupport.block(
            id: Phase6BTestSupport.id("00000000-0000-0000-0000-000000000611"),
            kind: .projectStepWork,
            routineID: nil
        )
        let medium = Phase6BTestSupport.block(
            id: Phase6BTestSupport.id("00000000-0000-0000-0000-000000000612"),
            kind: .maruneFixed,
            start: Phase6BTestSupport.now.addingTimeInterval(7_200),
            routineID: nil
        )
        let resources = try build(blocks: [medium, low]).existingBlocks
        #expect(resources.map(\.policy) == [
            .systemMovable(cost: .low),
            .systemMovable(cost: .medium),
        ])
    }

    @Test("Nonblocking context creates no capacity window and no move authority")
    func nonblockingContext() throws {
        let block = Phase6BTestSupport.block(
            kind: .maruneFixed,
            blocksPlanning: false,
            routineID: nil
        )
        let model = try build(blocks: [block])
        #expect(model.windows.isEmpty)
        #expect(model.existingBlocks[0].occupiesCapacity == false)
        #expect(model.existingBlocks[0].policy == .immutable)
    }

    @Test("Fetch order does not affect normalized ResourceModel")
    func deterministicPermutation() throws {
        let first = Phase6BTestSupport.block(
            id: Phase6BTestSupport.id("00000000-0000-0000-0000-000000000613"),
            kind: .recovery,
            constraint: .protected,
            routineID: nil
        )
        let second = Phase6BTestSupport.block(
            id: Phase6BTestSupport.id("00000000-0000-0000-0000-000000000614"),
            kind: .appleFixed,
            constraint: .hard,
            approvalSource: .calendarImport,
            start: Phase6BTestSupport.now.addingTimeInterval(5_400),
            routineID: nil
        )
        #expect(try build(blocks: [first, second]) == build(blocks: [second, first]))
    }

    private func build(
        blocks: [PlanningSnapshotScheduledBlock]
    ) throws -> ResourceModel {
        try ResourceModelBuilder().build(from: Phase6BTestSupport.snapshot(
            source: .init(
                projects: [],
                projectSteps: [],
                routines: [],
                scheduledBlocks: blocks,
                executions: [],
                externalEvents: []
            )
        ))
    }

    private func interval(_ startHour: Int, _ endHour: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(start: date(startHour), end: date(endHour))
    }

    private func date(_ hour: Int) -> Date {
        Phase6BTestSupport.now.addingTimeInterval(Double(hour * 3_600))
    }
}
