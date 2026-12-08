#if DEBUG
import Foundation
import SwiftUI

enum ScheduleCalendarFixture {
    static let now = fixtureDate(day: 9, hour: 11, minute: 15)

    @MainActor
    static func makeView() -> some View {
        let arguments = ProcessInfo.processInfo.arguments
        let isEmpty = arguments.contains("-scheduleCalendarFixtureEmpty")
        let mode: ScheduleCalendarMode = if arguments.contains("-scheduleCalendarFixtureMonth") {
            .month
        } else if arguments.contains("-scheduleCalendarFixtureWeek") {
            .week
        } else {
            .day
        }
        let colorScheme: ColorScheme = arguments.contains("Dark") ? .dark : .light
        let initialDate = arguments.contains("-scheduleCalendarFixtureSelectedAugust19")
            ? fixtureDate(day: 19, hour: 11, minute: 15)
            : now
        let blocks: [ScheduleBlockSnapshot] = if isEmpty {
            []
        } else if arguments.contains("-scheduleCalendarFixtureDayGrid") {
            fixtureBlocks().filter {
                $0.id == id(1) || $0.id == id(5)
            }
        } else if arguments.contains("-scheduleCalendarFixtureScale500") {
            monthScaleBlocks()
        } else if arguments.contains("-scheduleCalendarFixtureMemos") {
            fixtureBlocks() + memoBlocks()
        } else {
            fixtureBlocks()
        }
        let executions = isEmpty ? [] : fixtureExecutions(blocks: blocks)
        let dataSource = ScheduleCalendarDataSource(
            fetchDay: { query in
                makeWindow(query: query, blocks: blocks, executions: executions)
            },
            fetchWeek: { query in
                makeWindow(query: query, blocks: blocks, executions: executions)
            }
        )
        return NavigationStack {
            ScheduleCalendarView(
                dataSource: dataSource,
                initialDate: initialDate,
                initialMode: mode,
                calendar: calendar,
                now: { now }
            )
        }
        .preferredColorScheme(colorScheme)
    }

    static func makeWindow(
        query: ScheduleQuery,
        blocks: [ScheduleBlockSnapshot],
        executions: [ScheduleExecutionOverlaySnapshot]
    ) -> ScheduleWindowSnapshot {
        let matching = blocks.filter {
            $0.plannedStart < query.end && $0.plannedEnd > query.start
        }
        let ids = Set(matching.map(\.id))
        let dateSemantic = matching.filter(
            ScheduleDateSemanticClassifier.isDateSemantic
        )
        return ScheduleWindowSnapshot(
            rangeStart: query.start,
            rangeEnd: query.end,
            timedBlocks: matching.filter {
                !ScheduleDateSemanticClassifier.isDateSemantic($0)
            },
            allDayBlocks: dateSemantic,
            planningBlocks: matching.filter(\.blocksPlanning),
            executionOverlays: executions.filter { ids.contains($0.blockID) }
        )
    }

    static func fixtureBlocks() -> [ScheduleBlockSnapshot] {
        [
            block(
                suffix: 1,
                title: "발매 준비 주간",
                day: 9,
                startHour: 0,
                durationMinutes: 1_440,
                kind: .maruneFixed,
                isAllDay: true,
                allDayStartDateKey: "2026-08-09",
                allDayEndDateKey: "2026-08-10",
                blocksPlanning: false
            ),
            block(
                suffix: 2,
                title: "레이블 정기 미팅",
                day: 9,
                startHour: 9,
                durationMinutes: 120,
                kind: .appleFixed,
                approvalSource: .calendarImport,
                constraint: .hard,
                location: "성수 스튜디오",
                externalCalendarTitle: "가상 업무 캘린더"
            ),
            block(
                suffix: 3,
                title: "아침 연습 Routine",
                day: 9,
                startHour: 9,
                startMinute: 30,
                durationMinutes: 45,
                kind: .routineOccurrence,
                constraint: .protected,
                routineTitle: "매일 악기 연습"
            ),
            block(
                suffix: 4,
                title: "싱글 믹스 피드백",
                day: 9,
                startHour: 10,
                durationMinutes: 120,
                kind: .projectStepWork,
                projectTitle: "새 싱글 발매",
                stepTitle: "믹스 검수"
            ),
            block(
                suffix: 5,
                title: "점심과 산책",
                day: 9,
                startHour: 12,
                durationMinutes: 60,
                kind: .meal,
                constraint: .protected
            ),
            block(
                suffix: 6,
                title: "빠른 체크",
                day: 9,
                startHour: 14,
                durationMinutes: 1,
                kind: .flexibleWork
            ),
            block(
                suffix: 7,
                title: "집중 작곡",
                day: 9,
                startHour: 15,
                durationMinutes: 120,
                kind: .flexibleWork,
                lifeAreaName: "음악",
                categoryName: "창작"
            ),
            block(
                suffix: 8,
                title: "메일 정리",
                day: 9,
                startHour: 18,
                durationMinutes: 50,
                kind: .lifeMaintenance
            ),
            block(
                suffix: 9,
                title: "회복 시간",
                day: 9,
                startHour: 20,
                durationMinutes: 60,
                kind: .recovery
            ),
            block(
                suffix: 10,
                title: "심야 이동",
                day: 9,
                startHour: 23,
                startMinute: 30,
                durationMinutes: 90,
                kind: .transit
            ),
            block(suffix: 11, title: "주간 기획", day: 10, startHour: 8, durationMinutes: 90, kind: .projectStepWork),
            block(suffix: 12, title: "독서 레슨", day: 11, startHour: 11, durationMinutes: 120, kind: .maruneFixed),
            block(suffix: 13, title: "의도적 여유", day: 12, startHour: 13, durationMinutes: 60, kind: .intentionalBuffer),
            block(suffix: 14, title: "수면", day: 13, startHour: 0, durationMinutes: 420, kind: .sleep),
            block(suffix: 15, title: "생활 정비", day: 14, startHour: 17, durationMinutes: 90, kind: .lifeMaintenance),
            block(suffix: 16, title: "공연", day: 15, startHour: 19, durationMinutes: 180, kind: .appleFixed, approvalSource: .calendarImport)
        ]
    }

    /// 메모 over several days, for the bars (2026-11-20). They come on top of `fixtureBlocks()`, which
    /// has a one-day 메모 on August 9, a Sunday. So that Sunday holds three, and the bars show an
    /// overlap, the count of the one that does not fit in two rows, and two 메모 that cross a Monday.
    /// Only `-scheduleCalendarFixtureMemos` adds them, so the other fixtures keep their counts.
    static func memoBlocks() -> [ScheduleBlockSnapshot] {
        [
            memo(suffix: 31, title: "부산 무아", firstDay: 9, lastDay: 10),
            memo(suffix: 32, title: "연극 준비", firstDay: 9, lastDay: 11),
            memo(suffix: 33, title: "팀 워크숍", firstDay: 12, lastDay: 14),
            memo(suffix: 34, title: "여름 휴가", firstDay: 14, lastDay: 18),
        ]
    }

    /// A 메모 as Marune keeps one (2026-12-01): its own, from `firstDay` through `lastDay`, whose end
    /// key is the day after.
    private static func memo(
        suffix: Int,
        title: String,
        firstDay: Int,
        lastDay: Int
    ) -> ScheduleBlockSnapshot {
        block(
            suffix: suffix,
            title: title,
            day: firstDay,
            startHour: 0,
            durationMinutes: (lastDay - firstDay + 1) * 1_440,
            kind: .maruneFixed,
            constraint: .hard,
            availability: .free,
            isAllDay: true,
            allDayStartDateKey: String(format: "2026-08-%02d", firstDay),
            allDayEndDateKey: String(format: "2026-08-%02d", lastDay + 1),
            blocksPlanning: false
        )
    }

    static func fixtureExecutions(
        blocks: [ScheduleBlockSnapshot]
    ) -> [ScheduleExecutionOverlaySnapshot] {
        let states: [(Int, ExecutionState, Double?)] = [
            (3, .inProgress, nil),
            (7, .completed, 1),
            (8, .partial, 0.5),
            (9, .notDone, 0),
        ]
        return states.compactMap { suffix, state, percentage in
            guard let block = blocks.first(where: { $0.id == id(suffix) }) else { return nil }
            return ScheduleExecutionOverlaySnapshot(
                blockID: block.id,
                record: execution(block: block, state: state, percentage: percentage)
            )
        }
    }

    static func monthScaleBlocks() -> [ScheduleBlockSnapshot] {
        let timed = (0 ..< 500).map { index in
            block(
                suffix: 20_000 + index,
                title: "월간 검증 시간 일정 \(index + 1)",
                day: 1 + index % 31,
                startHour: index % 24,
                startMinute: index % 60,
                durationMinutes: 1,
                kind: index.isMultiple(of: 5) ? .appleFixed : .flexibleWork,
                approvalSource: index.isMultiple(of: 5) ? .calendarImport : .directUser
            )
        }
        let dateSemantic = [5, 9, 15, 22, 29].enumerated().map { index, day in
            block(
                suffix: 21_000 + index,
                title: "월간 날짜 일정 \(index + 1)",
                day: day,
                startHour: 0,
                durationMinutes: 1_440,
                kind: .maruneFixed,
                isAllDay: true,
                allDayStartDateKey: String(format: "2026-08-%02d", day),
                allDayEndDateKey: String(format: "2026-08-%02d", day + 1),
                blocksPlanning: false
            )
        }
        return timed + dateSemantic
    }

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        value.firstWeekday = 2
        return value
    }

    static func fixtureDate(day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: 2026,
                month: 8,
                day: day,
                hour: hour,
                minute: minute
            )
        )!
    }

    static func id(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "A4000000-0000-0000-0000-%012X", suffix))!
    }

    static func block(
        suffix: Int,
        title: String,
        day: Int,
        startHour: Int,
        startMinute: Int = 0,
        durationMinutes: Int,
        kind: ScheduledBlockKind,
        approvalSource: ScheduleApprovalSource = .directUser,
        constraint: ScheduleConstraint = .flexible,
        availability: ScheduleAvailability = .busy,
        location: String? = nil,
        externalCalendarTitle: String? = nil,
        isAllDay: Bool = false,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        blocksPlanning: Bool = true,
        lifeAreaName: String? = nil,
        categoryName: String? = nil,
        routineTitle: String? = nil,
        projectTitle: String? = nil,
        stepTitle: String? = nil,
        planState: ScheduledPlanState = .planned
    ) -> ScheduleBlockSnapshot {
        let start = fixtureDate(day: day, hour: startHour, minute: startMinute)
        let blockID = id(suffix)
        return ScheduleBlockSnapshot(
            id: blockID,
            title: title,
            notes: nil,
            location: location,
            kind: kind,
            planState: planState,
            constraint: constraint,
            timeSemantics: isAllDay ? .allDay : .zoned,
            availability: availability,
            approvalSource: approvalSource,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(durationMinutes * 60)),
            estimatedMinutes: durationMinutes,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isAllDay: isAllDay,
            allDayStartDateKey: allDayStartDateKey,
            allDayEndDateKey: allDayEndDateKey,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: false,
            blocksPlanning: blocksPlanning,
            approvedAt: start.addingTimeInterval(-3_600),
            cancelledAt: nil,
            supersededAt: nil,
            supersededByBlockID: nil,
            lifeAreaID: lifeAreaName == nil ? nil : id(800 + suffix),
            lifeAreaName: lifeAreaName,
            activityCategoryID: categoryName == nil ? nil : id(900 + suffix),
            activityCategoryName: categoryName,
            routineOccurrence: routineTitle.map {
                RoutineOccurrenceSnapshot(
                    id: id(100 + suffix),
                    routineIDSnapshot: id(200 + suffix),
                    titleSnapshot: $0,
                    durationVariant: .normal,
                    plannedMinutesSnapshot: durationMinutes,
                    generationKey: nil,
                    createdAt: start
                )
            },
            projectWorkBlock: stepTitle.map {
                ProjectWorkBlockSnapshot(
                    id: id(300 + suffix),
                    projectIDSnapshot: id(400 + suffix),
                    projectStepIDSnapshot: id(500 + suffix),
                    projectTitleSnapshot: projectTitle,
                    stepTitleSnapshot: $0,
                    allocatedMinutesSnapshot: durationMinutes,
                    createdAt: start
                )
            },
            hasExternalEventLink: approvalSource == .calendarImport,
            externalCalendarTitle: externalCalendarTitleFor(
                approvalSource: approvalSource,
                explicit: externalCalendarTitle
            ),
            externalSourceTitle: approvalSource == .calendarImport ? title : nil,
            executionRecordCount: 0,
            createdAt: start.addingTimeInterval(-7_200),
            updatedAt: start.addingTimeInterval(-3_600)
        )
    }

    /// `block` in the 카테고리 `id` named `name`, for fixtures that share one 카테고리 across blocks.
    static func withLifeArea(_ block: ScheduleBlockSnapshot, id: UUID, name: String) -> ScheduleBlockSnapshot {
        ScheduleBlockSnapshot(
            id: block.id,
            title: block.title,
            notes: block.notes,
            location: block.location,
            kind: block.kind,
            planState: block.planState,
            constraint: block.constraint,
            timeSemantics: block.timeSemantics,
            availability: block.availability,
            approvalSource: block.approvalSource,
            plannedStart: block.plannedStart,
            plannedEnd: block.plannedEnd,
            estimatedMinutes: block.estimatedMinutes,
            timeZoneIdentifier: block.timeZoneIdentifier,
            isAllDay: block.isAllDay,
            allDayStartDateKey: block.allDayStartDateKey,
            allDayEndDateKey: block.allDayEndDateKey,
            deadline: block.deadline,
            earliestStart: block.earliestStart,
            latestEnd: block.latestEnd,
            isUserLocked: block.isUserLocked,
            blocksPlanning: block.blocksPlanning,
            approvedAt: block.approvedAt,
            cancelledAt: block.cancelledAt,
            supersededAt: block.supersededAt,
            supersededByBlockID: block.supersededByBlockID,
            lifeAreaID: id,
            lifeAreaName: name,
            activityCategoryID: block.activityCategoryID,
            activityCategoryName: block.activityCategoryName,
            routineOccurrence: block.routineOccurrence,
            projectWorkBlock: block.projectWorkBlock,
            hasExternalEventLink: block.hasExternalEventLink,
            externalCalendarTitle: block.externalCalendarTitle,
            externalSourceTitle: block.externalSourceTitle,
            executionRecordCount: block.executionRecordCount,
            createdAt: block.createdAt,
            updatedAt: block.updatedAt
        )
    }

    private static func externalCalendarTitleFor(
        approvalSource: ScheduleApprovalSource,
        explicit: String?
    ) -> String? {
        if let explicit { return explicit }
        return approvalSource == .calendarImport ? "가상 Apple 캘린더" : nil
    }

    private static func execution(
        block: ScheduleBlockSnapshot,
        state: ExecutionState,
        percentage: Double?
    ) -> ExecutionRecordSnapshot {
        ExecutionRecordSnapshot(
            id: id(600 + Int(block.id.uuidString.suffix(2), radix: 16)!),
            executionState: state,
            source: .plannedPercentageEstimate,
            scheduledBlockID: block.id,
            scheduledBlockIDSnapshot: block.id,
            actualStart: block.plannedStart,
            actualEnd: state == .inProgress ? nil : block.plannedEnd,
            actualDurationSeconds: state == .notDone ? 0 : block.estimatedMinutes.map { $0 * 60 },
            plannedPercentage: percentage,
            titleSnapshot: block.title,
            originKind: block.kind,
            routineIDSnapshot: block.routineOccurrence?.routineIDSnapshot,
            projectStepIDSnapshot: block.projectWorkBlock?.projectStepIDSnapshot,
            lifeAreaIDSnapshot: block.lifeAreaID,
            categoryIDSnapshot: block.activityCategoryID,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            durationVariant: block.routineOccurrence?.durationVariant,
            finalizedAt: state == .inProgress ? nil : block.plannedEnd,
            voidedAt: nil,
            supersedesRecordID: nil,
            sessions: [],
            createdAt: block.plannedStart,
            updatedAt: block.plannedEnd
        )
    }
}
#endif
