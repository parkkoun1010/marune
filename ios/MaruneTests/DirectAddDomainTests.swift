import Foundation
import Testing
@testable import Marune

@Suite("Direct Add domain")
struct DirectAddDomainTests {
    private let calendar = PlanningTestSupport.calendar()
    private let day = PlanningTestSupport.date(year: 2026, month: 9, day: 7)

    @Test("A blocking exact schedule rejects an overlapping direct schedule")
    func blockingScheduleConflict() throws {
        let existing = scheduledBlock(
            start: date(hour: 10),
            end: date(hour: 11),
            constraint: .hard,
            blocksPlanning: true
        )
        let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate(startHour: 10, startMinute: 30, endHour: 11, endMinute: 30),
            snapshot: snapshot(blocks: [existing]),
            calendar: calendar
        )

        #expect(conflict == .exactReality)
    }

    @Test("A nonblocking context schedule does not reject a direct schedule")
    func nonblockingContextDoesNotConflict() throws {
        let context = scheduledBlock(
            start: date(hour: 10),
            end: date(hour: 11),
            constraint: .hard,
            blocksPlanning: false
        )
        let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate(startHour: 10, startMinute: 30, endHour: 11, endMinute: 30),
            snapshot: snapshot(blocks: [context]),
            calendar: calendar
        )

        #expect(conflict == nil)
    }

    @Test("A fixed protected recurring pattern rejects an overlapping direct schedule")
    func fixedRecurringConflict() throws {
        let pattern = try RecurringTimePatternValue(
            label: "Synthetic sleep",
            kind: .sleep,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 60),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
        let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate(startHour: 9, startMinute: 30, endHour: 10, endMinute: 30),
            snapshot: snapshot(patterns: [pattern]),
            calendar: calendar
        )

        #expect(conflict == .exactReality)
    }

    @Test("A direct schedule cannot consume the required flexible life duration")
    func flexibleProtectionConflict() throws {
        let dinner = try RecurringTimePatternValue(
            label: "Synthetic dinner",
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60,
                windowLengthMinutes: 120,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
        let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate(startHour: 18, startMinute: 30, endHour: 20, endMinute: 0),
            snapshot: snapshot(patterns: [dinner]),
            calendar: calendar
        )

        #expect(conflict == .flexibleProtectedTime)
    }

    @Test("A direct schedule may share a flexible window when its required duration remains")
    func flexibleProtectionResidualIsPreserved() throws {
        let dinner = try RecurringTimePatternValue(
            label: "Synthetic dinner",
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60,
                windowLengthMinutes: 120,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
        let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate(startHour: 19, startMinute: 0, endHour: 20, endMinute: 0),
            snapshot: snapshot(patterns: [dinner]),
            calendar: calendar
        )

        #expect(conflict == nil)
    }

    @Test("An adjustable-only applied-plan overlap returns an exact transient review")
    func adjustableAppliedPlanReturnsReview() throws {
        let planID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let revision = PlanningRevision(rawValue: "direct-add-adjustable-review")
        let scope = try revisionScope()
        let requested = try candidate(
            startHour: 10,
            startMinute: 30,
            endHour: 11,
            endMinute: 30
        )
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: requested,
            snapshot: snapshot(blocks: [scheduledBlock(
                id: planID,
                start: date(hour: 10),
                end: date(hour: 11),
                constraint: .flexible,
                approvalSource: .planningProposal,
                isUserLocked: false,
                blocksPlanning: true
            )], revision: revision),
            revisionScope: scope,
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .review(DirectScheduleConflictReview(
            candidateInterval: requested.interval,
            conflictingPlannedBlockIDs: [planID],
            basedOnRevision: revision,
            revisionScope: scope
        )))
    }

    @Test("A direct-user overlap remains blocked even when it is flexible and unlocked")
    func directUserFlexibleOverlapRemainsBlocked() throws {
        let revision = PlanningRevision(rawValue: "direct-add-direct-user-block")
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: candidate(startHour: 10, startMinute: 30, endHour: 11, endMinute: 30),
            snapshot: snapshot(blocks: [scheduledBlock(
                start: date(hour: 10),
                end: date(hour: 11),
                constraint: .flexible,
                approvalSource: .directUser,
                isUserLocked: false,
                blocksPlanning: true
            )], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .blocked(.exactReality))
    }

    @Test("A mixed adjustable and unsupported overlap remains blocked")
    func mixedOverlapRemainsBlocked() throws {
        let revision = PlanningRevision(rawValue: "direct-add-mixed-block")
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: candidate(startHour: 10, startMinute: 30, endHour: 11, endMinute: 30),
            snapshot: snapshot(blocks: [
                scheduledBlock(
                    start: date(hour: 10),
                    end: date(hour: 11),
                    constraint: .flexible,
                    approvalSource: .planningProposal,
                    isUserLocked: false,
                    blocksPlanning: true
                ),
                scheduledBlock(
                    start: date(hour: 10, minute: 45),
                    end: date(hour: 11, minute: 15),
                    constraint: .hard,
                    approvalSource: .directUser,
                    isUserLocked: true,
                    blocksPlanning: true
                ),
            ], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .blocked(.exactReality))
    }

    @Test("A non-overlapping applied plan retains ordinary Direct Add save eligibility")
    func nonoverlapRemainsClear() throws {
        let revision = PlanningRevision(rawValue: "direct-add-clear")
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: candidate(startHour: 11, startMinute: 0, endHour: 12, endMinute: 0),
            snapshot: snapshot(blocks: [scheduledBlock(
                start: date(hour: 10),
                end: date(hour: 11),
                constraint: .flexible,
                approvalSource: .planningProposal,
                isUserLocked: false,
                blocksPlanning: true
            )], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .clear)
    }

    @Test("A fixed life frame overlap asks for confirmation instead of blocking")
    func fixedLifeFrameOverlapReturnsReview() throws {
        let revision = PlanningRevision(rawValue: "direct-add-life-frame-review")
        let dinner = try lifeFrame(label: "Synthetic dinner", startHour: 10, startMinute: 30)
        let requested = try candidate(startHour: 10, startMinute: 0, endHour: 11, endMinute: 0)
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: requested,
            snapshot: snapshot(patterns: [dinner], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        guard case .review(let review) = result else {
            Issue.record("A life frame overlap should be reviewable, got \(result)")
            return
        }
        #expect(review.candidateInterval == requested.interval)
        #expect(review.conflictingPlannedBlockIDs.isEmpty)
        #expect(review.overlappedLifeFrames.map(\.patternID) == [dinner.id])
        #expect(review.overlappedLifeFrames.map(\.interval) == [try PlanningTimeInterval(
            start: date(hour: 10, minute: 30),
            end: date(hour: 11)
        )])
        #expect(!review.needsPlanAdjustment)
    }

    @Test("A review names both an adjustable plan and an overlapped life frame")
    func lifeFrameAndAdjustablePlanReturnOneReview() throws {
        let planID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let revision = PlanningRevision(rawValue: "direct-add-life-frame-and-plan")
        let dinner = try lifeFrame(label: "Synthetic dinner", startHour: 10, startMinute: 30)
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: try candidate(startHour: 10, startMinute: 0, endHour: 11, endMinute: 0),
            snapshot: snapshot(
                blocks: [scheduledBlock(
                    id: planID,
                    start: date(hour: 9),
                    end: date(hour: 10, minute: 30),
                    constraint: .flexible,
                    approvalSource: .planningProposal,
                    isUserLocked: false,
                    blocksPlanning: true
                )],
                patterns: [dinner],
                revision: revision
            ),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        guard case .review(let review) = result else {
            Issue.record("A plan and a life frame overlap should be reviewable, got \(result)")
            return
        }
        #expect(review.conflictingPlannedBlockIDs == [planID])
        #expect(review.overlappedLifeFrames.map(\.patternID) == [dinner.id])
        #expect(review.needsPlanAdjustment)
    }

    @Test("An immutable schedule still blocks even when a life frame also overlaps")
    func immutableScheduleBlocksOverLifeFrame() throws {
        let revision = PlanningRevision(rawValue: "direct-add-life-frame-immutable")
        let dinner = try lifeFrame(label: "Synthetic dinner", startHour: 10, startMinute: 30)
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: try candidate(startHour: 10, startMinute: 0, endHour: 11, endMinute: 0),
            snapshot: snapshot(
                blocks: [scheduledBlock(
                    start: date(hour: 10, minute: 45),
                    end: date(hour: 11, minute: 15),
                    constraint: .hard,
                    blocksPlanning: true
                )],
                patterns: [dinner],
                revision: revision
            ),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .blocked(.exactReality))
    }

    @Test("Consuming a flexible life window still blocks the review path")
    func flexibleLifeWindowStillBlocksPreflight() throws {
        let revision = PlanningRevision(rawValue: "direct-add-flexible-window-preflight")
        let dinner = try RecurringTimePatternValue(
            label: "Synthetic flexible dinner",
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60,
                windowLengthMinutes: 120,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: try candidate(startHour: 18, startMinute: 30, endHour: 20, endMinute: 0),
            snapshot: snapshot(patterns: [dinner], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        )

        #expect(result == .blocked(.flexibleProtectedTime))
    }

    // MARK: - A move on the calendar (2026-12-03)

    @Test("With overlaps allowed, fixed blocks and plans neither block nor ask")
    func allowedOverlapsAreClear() throws {
        let revision = PlanningRevision(rawValue: "calendar-move-over-blocks")
        let blocks = [
            scheduledBlock(
                start: date(hour: 10),
                end: date(hour: 11),
                constraint: .flexible,
                approvalSource: .planningProposal,
                isUserLocked: false,
                blocksPlanning: true
            ),
            scheduledBlock(
                start: date(hour: 10, minute: 45),
                end: date(hour: 11, minute: 15),
                constraint: .hard,
                approvalSource: .directUser,
                isUserLocked: true,
                blocksPlanning: true
            ),
        ]
        let requested = try candidate(startHour: 10, startMinute: 30, endHour: 11, endMinute: 30)
        func preflight(_ rule: ScheduleBlockOverlapRule) throws -> DirectScheduleConflictPreflight {
            try DirectScheduleConflictValidator.preflight(
                candidate: requested,
                snapshot: snapshot(blocks: blocks, revision: revision),
                revisionScope: try revisionScope(),
                basedOnRevision: revision,
                overlapRule: rule,
                calendar: calendar
            )
        }

        #expect(try preflight(.allow) == .clear)
        #expect(try preflight(.ask) == .blocked(.exactReality))
    }

    @Test("With overlaps allowed, a life frame still asks, and the review names it alone")
    func allowedOverlapsStillAskOverALifeFrame() throws {
        let revision = PlanningRevision(rawValue: "calendar-move-over-a-life-frame")
        let dinner = try lifeFrame(label: "Synthetic dinner", startHour: 10, startMinute: 30)
        let requested = try candidate(startHour: 10, startMinute: 0, endHour: 11, endMinute: 0)
        let result = try DirectScheduleConflictValidator.preflight(
            candidate: requested,
            snapshot: snapshot(
                blocks: [
                    scheduledBlock(
                        start: date(hour: 9),
                        end: date(hour: 10, minute: 30),
                        constraint: .flexible,
                        approvalSource: .planningProposal,
                        isUserLocked: false,
                        blocksPlanning: true
                    ),
                    scheduledBlock(
                        start: date(hour: 10, minute: 45),
                        end: date(hour: 11, minute: 15),
                        constraint: .hard,
                        blocksPlanning: true
                    ),
                ],
                patterns: [dinner],
                revision: revision
            ),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            overlapRule: .allow,
            calendar: calendar
        )

        guard case .review(let review) = result else {
            Issue.record("A life frame overlap should be reviewable, got \(result)")
            return
        }
        #expect(review.candidateInterval == requested.interval)
        #expect(review.conflictingPlannedBlockIDs.isEmpty)
        #expect(review.overlappedLifeFrames.map(\.patternID) == [dinner.id])
        #expect(!review.needsPlanAdjustment)
    }

    @Test("With overlaps allowed, a flexible window left without its stretch is still refused")
    func allowedOverlapsKeepAFlexibleWindow() throws {
        let revision = PlanningRevision(rawValue: "calendar-move-in-a-flexible-window")
        let dinner = try flexibleDinner()
        // 18:00–18:30 is taken, so 18:30–20:00 is what is left of the window.
        let taken = scheduledBlock(
            start: date(hour: 18),
            end: date(hour: 18, minute: 30),
            constraint: .hard,
            blocksPlanning: true
        )
        func preflight(
            from start: (hour: Int, minute: Int),
            to end: (hour: Int, minute: Int)
        ) throws -> DirectScheduleConflictPreflight {
            try DirectScheduleConflictValidator.preflight(
                candidate: try candidate(
                    startHour: start.hour, startMinute: start.minute,
                    endHour: end.hour, endMinute: end.minute
                ),
                snapshot: snapshot(blocks: [taken], patterns: [dinner], revision: revision),
                revisionScope: try revisionScope(),
                basedOnRevision: revision,
                overlapRule: .allow,
                calendar: calendar
            )
        }

        // Over the block and 15 minutes on, 45 minutes are left; over the block alone, 90 are.
        #expect(try preflight(from: (18, 15), to: (19, 15)) == .blocked(.flexibleProtectedTime))
        #expect(try preflight(from: (17, 30), to: (18, 30)) == .clear)
    }

    @Test("A direct schedule that splits a flexible window below its required stretch is blocked")
    func flexibleWindowSplitBelowItsStretchIsBlocked() throws {
        // 18:40–19:20 leaves 40 + 40 = 80 minutes of the 120-minute window, more than the 60 it
        // keeps, but no single free stretch of 60, which is what the planner requires.
        let dinner = try flexibleDinner()
        let requested = try candidate(startHour: 18, startMinute: 40, endHour: 19, endMinute: 20)
        let revision = PlanningRevision(rawValue: "direct-add-flexible-window-split")

        #expect(try DirectScheduleConflictValidator.evaluate(
            candidate: requested,
            snapshot: snapshot(patterns: [dinner]),
            calendar: calendar
        ) == .flexibleProtectedTime)
        #expect(try DirectScheduleConflictValidator.preflight(
            candidate: requested,
            snapshot: snapshot(patterns: [dinner], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        ) == .blocked(.flexibleProtectedTime))
    }

    @Test("A direct schedule at a flexible window's edge that leaves a long enough stretch is allowed")
    func flexibleWindowEdgeLeavingTheStretchIsAllowed() throws {
        // 17:30–18:45 takes the first 45 minutes of the window and leaves 18:45–20:00 in one piece.
        let dinner = try flexibleDinner()
        let requested = try candidate(startHour: 17, startMinute: 30, endHour: 18, endMinute: 45)
        let revision = PlanningRevision(rawValue: "direct-add-flexible-window-edge")

        #expect(try DirectScheduleConflictValidator.evaluate(
            candidate: requested,
            snapshot: snapshot(patterns: [dinner]),
            calendar: calendar
        ) == nil)
        #expect(try DirectScheduleConflictValidator.preflight(
            candidate: requested,
            snapshot: snapshot(patterns: [dinner], revision: revision),
            revisionScope: try revisionScope(),
            basedOnRevision: revision,
            calendar: calendar
        ) == .clear)
    }

    @Test("A direct schedule on a day with a whole-day flexible item must leave a stretch of its length")
    func wholeDayFlexibleItemKeepsAStretchOfTheDay() throws {
        // A 유동 item without a 시간대 (2026-11-20): keeps 60 minutes free in one stretch anywhere
        // on Monday, which is a flexible window from 00:00 for 1,440 minutes.
        let anyHour = try RecurringTimePatternValue(
            label: "Synthetic hour anywhere",
            kind: .lifeMaintenance,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .flexibleProtected(
                windowStartMinute: 0,
                windowLengthMinutes: 1_440,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
        let revision = PlanningRevision(rawValue: "direct-add-whole-day-flexible-window")

        func check(
            from start: (hour: Int, minute: Int),
            to end: (hour: Int, minute: Int),
            leavesAStretch: Bool,
            _ note: String
        ) throws {
            let requested = try candidate(
                startHour: start.hour, startMinute: start.minute,
                endHour: end.hour, endMinute: end.minute
            )
            let evaluated = try DirectScheduleConflictValidator.evaluate(
                candidate: requested,
                snapshot: snapshot(patterns: [anyHour]),
                calendar: calendar
            )
            let preflight = try DirectScheduleConflictValidator.preflight(
                candidate: requested,
                snapshot: snapshot(patterns: [anyHour], revision: revision),
                revisionScope: try revisionScope(),
                basedOnRevision: revision,
                calendar: calendar
            )
            let expectedEvaluation: DirectScheduleConflict? =
                leavesAStretch ? nil : .flexibleProtectedTime
            let expectedPreflight: DirectScheduleConflictPreflight =
                leavesAStretch ? .clear : .blocked(.flexibleProtectedTime)
            #expect(evaluated == expectedEvaluation, "\(note)")
            #expect(preflight == expectedPreflight, "\(note)")
        }

        // 00:00–09:00 and 20:00–24:00 are left, so the hour can go in either.
        try check(from: (9, 0), to: (20, 0), leavesAStretch: true, "09:00–20:00")
        // Exactly 60 minutes are left, 23:00–24:00.
        try check(from: (0, 0), to: (23, 0), leavesAStretch: true, "00:00–23:00")
        // 59 minutes are left.
        try check(from: (0, 0), to: (23, 1), leavesAStretch: false, "00:00–23:01")
        // 30 minutes at each end.
        try check(from: (0, 30), to: (23, 30), leavesAStretch: false, "00:30–23:30")
        // 80 minutes are left in all, but in two pieces of 40: no stretch of an hour.
        try check(from: (0, 40), to: (23, 20), leavesAStretch: false, "00:40–23:20")
    }

    /// 18:00–20:00 on the test day, keeping 60 minutes free in one stretch.
    private func flexibleDinner() throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            label: "Synthetic flexible dinner",
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60,
                windowLengthMinutes: 120,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
    }

    private func lifeFrame(
        label: String,
        startHour: Int,
        startMinute: Int,
        durationMinutes: Int = 30
    ) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            label: label,
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .fixed(
                startMinute: startHour * 60 + startMinute,
                durationMinutes: durationMinutes
            ),
            treatment: .protected,
            origin: .manual,
            createdAt: day
        )
    }

    private func candidate(
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int
    ) throws -> DirectScheduleCandidate {
        DirectScheduleCandidate(interval: try PlanningTimeInterval(
            start: date(hour: startHour, minute: startMinute),
            end: date(hour: endHour, minute: endMinute)
        ))
    }

    private func snapshot(
        blocks: [PlanningSnapshotScheduledBlock] = [],
        patterns: [RecurringTimePatternValue] = [],
        revision: PlanningRevision = PlanningRevision(rawValue: "direct-add-domain-test")
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: date(hour: 8),
            horizon: DateInterval(start: day, end: date(dayOffset: 1)),
            revision: revision,
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: blocks,
            executions: [],
            externalEvents: [],
            recurringTimePatterns: patterns,
            intentInputs: []
        )
    }

    private func scheduledBlock(
        id: UUID = UUID(),
        start: Date,
        end: Date,
        constraint: ScheduleConstraint,
        approvalSource: ScheduleApprovalSource = .directUser,
        isUserLocked: Bool = true,
        blocksPlanning: Bool
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: id,
            kind: .maruneFixed,
            planState: .planned,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: approvalSource,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: nil,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: nil,
            projectStepID: nil,
            routineID: nil
        )
    }

    private func revisionScope() throws -> PlanningRevisionScope {
        try PlanningRevisionScope(
            referenceNow: date(hour: 8),
            horizon: DateInterval(start: day, end: date(dayOffset: 1)),
            evidenceStart: day,
            entityLimit: 100,
            confirmedIntents: []
        )
    }

    private func date(
        dayOffset: Int = 0,
        hour: Int = 0,
        minute: Int = 0
    ) -> Date {
        let start = calendar.date(byAdding: .day, value: dayOffset, to: day)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
    }
}
