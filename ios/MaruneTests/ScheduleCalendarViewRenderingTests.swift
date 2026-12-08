import CoreText
import SwiftUI
import Testing
import UIKit
@testable import Marune

@MainActor
struct ScheduleCalendarViewRenderingTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("Day 화면은 all-day lane과 timed grid를 렌더한다")
    func rendersDay() async throws {
        let blocks = ScheduleCalendarFixture.fixtureBlocks()
        let presentation = support.presentation(
            timed: blocks.filter { !$0.isAllDay },
            allDay: blocks.filter(\.isAllDay),
            executions: ScheduleCalendarFixture.fixtureExecutions(blocks: blocks)
        )
        let day = try #require(presentation.days.first)
        let data = try await render(
            AnyView(
                DayCalendarView(
                    day: day,
                    context: ScheduleCalendarContext(calendar: support.calendar),
                    now: { support.now },
                    onSelectBlock: { _ in }
                )
            )
        )
        #expect(data.count > 10_000)
    }

    @Test("반복 일정이 보이는 날에는 빈 일정 문구를 띄우지 않는다")
    func emptyTimelineMessageYieldsToRecurringItems() throws {
        let empty = try #require(support.presentation().days.first)
        #expect(empty.showsEmptyTimelineMessage)

        let withRecurring = ScheduleCalendarDayPresentation(
            date: empty.date,
            dateKey: empty.dateKey,
            timedBlocks: [],
            allDayBlocks: [],
            recurringItems: [
                ScheduleCalendarRecurringItem(
                    patternID: UUID(),
                    title: "수면",
                    interval: DateInterval(start: empty.date, duration: 3_600)
                )
            ]
        )
        #expect(!withRecurring.showsEmptyTimelineMessage)
    }

    @Test("빈 Day도 24시간 grid와 empty state를 렌더한다")
    func rendersEmptyDay() async throws {
        let day = try #require(support.presentation().days.first)
        let data = try await render(
            AnyView(
                DayCalendarView(
                    day: day,
                    context: ScheduleCalendarContext(calendar: support.calendar),
                    now: { support.now },
                    onSelectBlock: { _ in }
                )
            )
        )
        #expect(data.count > 5_000)
    }

    @Test("다수 all-day 일정은 compact lane을 렌더한다")
    func rendersCompactAllDayLane() async throws {
        let blocks = (0..<20).map {
            support.block(
                suffix: 1000 + $0,
                isAllDay: true,
                allDayStart: "2026-08-09",
                allDayEnd: "2026-08-10"
            )
        }
        let day = try #require(support.presentation(allDay: blocks).days.first)
        let data = try await render(
            AnyView(
                DayAllDayLane(
                    day: day,
                    calendar: support.calendar,
                    onSelectBlock: { _ in }
                )
            )
        )
        #expect(data.count > 5_000)
    }

    @Test("Day all-day 0/1/3개 fixture는 같은 calendar grid에서 렌더한다", arguments: [0, 1, 3])
    func rendersDayAllDayCounts(_ count: Int) async throws {
        let allDay = (0 ..< count).map { index in
            support.block(
                suffix: 1_100 + index,
                isAllDay: true,
                allDayStart: "2026-08-09",
                allDayEnd: "2026-08-10"
            )
        }
        let day = try #require(support.presentation(
            timed: [support.block(suffix: 1_150, hour: 10)],
            allDay: allDay
        ).days.first)
        let view = DayCalendarView(
            day: day,
            context: ScheduleCalendarContext(calendar: support.calendar),
            now: { support.now },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 5_000)
    }

    @Test("Day all-day lane과 timed timeline은 같은 rail/content metrics를 공유한다")
    func dayUsesOneRailAndContentGrid() throws {
        #expect(DayCalendarMetrics.railWidth == 54)
        #expect(DayCalendarMetrics.trailingContentInset == 8)
        let allDaySource = try source(named: "Day/DayAllDayLane.swift")
        let timelineSource = try source(named: "Day/DayTimelineView.swift")
        #expect(allDaySource.contains("DayCalendarMetrics.railWidth"))
        #expect(allDaySource.contains("DayCalendarMetrics.trailingContentInset"))
        #expect(timelineSource.contains("DayCalendarMetrics.railWidth"))
        #expect(timelineSource.contains("DayCalendarMetrics.trailingContentInset"))
    }

    @Test("Day pager는 Week와 같은 native horizontal scroll-position family를 사용한다")
    func dayUsesNativeInteractivePaging() throws {
        let source = try source(named: "Day/DayTimelineView.swift")
        #expect(source.contains("ScrollView(.horizontal)"))
        #expect(source.contains(".scrollPosition(id: $horizontalAnchor)"))
        #expect(source.contains(".scrollTargetBehavior(.paging)"))
        #expect(source.contains("LazyHStack"))
        #expect(!source.contains("DragGesture"))
        #expect(!source.contains("onEnded"))
    }

    @Test("Day는 fixed rail 밖에 날짜 pager를 두고 하나의 vertical viewport를 공유한다")
    func dayUsesFixedRailAndOneVerticalViewport() throws {
        let source = try source(named: "Day/DayTimelineView.swift")
        #expect(source.components(separatedBy: "ScrollView(.vertical)").count - 1 == 1)
        #expect(source.components(separatedBy: "ScrollView(.horizontal)").count - 1 == 1)
        let rail = try #require(source.range(of: "DayHourRail("))
        let pager = try #require(source.range(of: "ScrollView(.horizontal)"))
        #expect(rail.lowerBound < pager.lowerBound)
        #expect(source.contains("scheduleCalendar.day.hourRail"))
        #expect(source.contains(".id(day.dateKey)"))
        #expect(source.contains("onScrollGeometryChange"))
        #expect(source.contains("@Binding private var verticalOffset: CGFloat?"))
    }

    @Test("Day initial scroll은 첫 진입에만 적용되고 날짜 key 재실행을 사용하지 않는다")
    func dayInitialScrollDoesNotResetForPageChanges() throws {
        let source = try source(named: "Day/DayTimelineView.swift")
        #expect(source.contains("hasInitializedVerticalViewport"))
        #expect(source.contains("verticalOffset ?? DayCalendarInitialScrollPolicy.initialOffset"))
        #expect(source.contains("verticalPosition.scrollTo(y: targetOffset)"))
        #expect(!source.contains(".task(id: day.dateKey)"))
        #expect(!source.contains("proxy.scrollTo(\"hour-"))
    }

    @Test("Day initial-scroll policy는 today, first block, empty fallback을 보존한다")
    func dayInitialScrollPolicy() throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let today = try #require(support.presentation().days.first)
        #expect(DayCalendarInitialScrollPolicy.initialHour(
            for: today,
            context: context,
            referenceNow: support.now
        ) == 9)

        let evening = try #require(support.presentation(
            timed: [support.block(suffix: 8_200, day: 10, hour: 18)],
            dates: [support.date(day: 10)]
        ).days.first)
        #expect(DayCalendarInitialScrollPolicy.initialHour(
            for: evening,
            context: context,
            referenceNow: support.now
        ) == 17)

        let empty = try #require(support.presentation(
            dates: [support.date(day: 10)]
        ).days.first)
        #expect(DayCalendarInitialScrollPolicy.initialHour(
            for: empty,
            context: context,
            referenceNow: support.now
        ) == 8)
    }

    /// The dashed proposal and the bundle chip that Day drew for Plan are gone (박건, 2026-12-02:
    /// "없애자"; the name is from them). Day itself still draws the crowded short blocks.
    @Test("Day는 몰린 짧은 블록과 긴 블록을 함께 렌더한다")
    func rendersPlanDayWithProposalsAndBundles() async throws {
        let blocks = [
            support.block(suffix: 1_500, hour: 14, minute: 0, duration: 10, kind: .flexibleWork),
            support.block(suffix: 1_501, hour: 14, minute: 10, duration: 15, kind: .flexibleWork),
            support.block(suffix: 1_502, hour: 14, minute: 25, duration: 5, kind: .flexibleWork),
            support.block(suffix: 1_503, hour: 9, duration: 120),
        ]
        let day = try #require(support.presentation(timed: blocks).days.first)
        let view = DayCalendarView(
            day: day,
            context: ScheduleCalendarContext(calendar: support.calendar),
            now: { support.now },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    /// The dashed proposal that Week drew for Plan is gone (박건, 2026-12-02: "없애자"; the name is
    /// from it). Week itself still draws its block and today's current-time line.
    @Test("Week는 블록과 지금 선을 함께 렌더한다")
    func rendersPlanWeekWithProposals() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.weekInterval(containing: support.date(day: 9)))
        let view = WeekCalendarView(
            presentation: support.presentation(
                timed: [support.block(suffix: 1_510, hour: 10, duration: 60)],
                dates: dates
            ),
            selectedDateKey: ScheduleCalendarDateKey(date: support.date(day: 9), calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    @Test("전날 밤부터 이어진 일정은 그날 처음 보일 시각을 정하지 않는다")
    func dayInitialScrollPolicySkipsACarriedOverBlock() throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let carried = support.block(suffix: 8_210, day: 9, hour: 23, minute: 30, duration: 90)
        let morning = support.block(suffix: 8_211, day: 10, hour: 8, duration: 90)
        let day = try #require(support.presentation(
            timed: [carried, morning],
            dates: [support.date(day: 10)]
        ).days.first)
        #expect(day.timedBlocks.first?.id == carried.id)
        #expect(DayCalendarInitialScrollPolicy.initialHour(
            for: day,
            context: context,
            referenceNow: support.now
        ) == 7)

        let onlyCarried = try #require(support.presentation(
            timed: [carried],
            dates: [support.date(day: 10)]
        ).days.first)
        #expect(DayCalendarInitialScrollPolicy.initialHour(
            for: onlyCarried,
            context: context,
            referenceNow: support.now
        ) == 8)
    }

    @Test("Week 화면은 충분한 폭의 horizontal day column을 렌더한다")
    func rendersWeek() async throws {
        let blocks = (0..<70).map { index in
            support.block(
                suffix: 1200 + index,
                day: 3 + index % 7,
                hour: index % 24,
                minute: index % 4 * 15,
                duration: 45
            )
        }
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.weekInterval(containing: support.date(day: 9)))
        let presentation = support.presentation(timed: blocks, dates: dates)
        let data = try await render(
            AnyView(
                WeekCalendarView(
                    presentation: presentation,
                    selectedDateKey: ScheduleCalendarDateKey(
                        date: support.date(day: 9),
                        calendar: support.calendar
                    ),
                    context: context,
                    now: { support.now },
                    onSelectDay: { _ in },
                    onSelectBlock: { _ in }
                )
            )
        )
        #expect(data.count > 10_000)
    }

    @Test("Month 화면은 Monday-first grid와 일정 요약을 렌더한다")
    func rendersMonth() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let blocks = (0 ..< 3).map { index in
            support.block(
                suffix: 6_000 + index,
                isAllDay: true,
                allDayStart: "2026-08-09",
                allDayEnd: "2026-08-10"
            )
        }
        let view = MonthCalendarView(
            presentation: support.presentation(allDay: blocks, dates: dates),
            displayedMonth: support.now,
            selectedDateKey: ScheduleCalendarDateKey(date: support.now, calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    @Test("Month pager는 native interactive paging과 accessible arrow fallback을 유지한다")
    func monthUsesNativeInteractivePaging() throws {
        let source = try source(named: "ScheduleCalendarView.swift")
        #expect(source.contains("struct MonthCalendarPagerView"))
        #expect(source.contains(".scrollTargetBehavior(.paging)"))
        #expect(source.contains(".scrollPosition(id: $horizontalAnchor)"))
        #expect(source.contains("scheduleCalendar.previous"))
        #expect(source.contains("scheduleCalendar.next"))
        #expect(!source.contains("DragGesture"))
    }

    @Test("Month cell은 exact date key로 selection identity를 결정한다")
    func monthUsesExactDateSelectionAndIdentity() throws {
        let source = try source(named: "ScheduleCalendarView.swift")
        #expect(source.contains("isSelected: day.dateKey == selectedDateKey"))
        #expect(source.contains("isToday: context.isToday(day.date, now: now())"))
        #expect(source.contains("scheduleCalendar.month.day.\\(day.dateKey.canonicalValue)"))
        #expect(!source.contains("day.dateKey.day == selectedDateKey.day"))
    }

    @Test("Month page projection은 half-open grid end를 제외해 cell identity를 중복하지 않는다")
    func monthPageProjectionUsesHalfOpenGrid() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let interval = context.monthGridInterval(containing: support.now)
        let unionDates = context.dates(in: DateInterval(
            start: context.adding(.day, value: -7, to: interval.start),
            end: context.adding(.day, value: 7, to: interval.end)
        ))
        let presentation = support.presentation(dates: unionDates)
        let page = MonthCalendarPageProjection.make(
            from: presentation,
            interval: interval
        )
        #expect(page.days.count == 42)
        #expect(page.days.last.map { $0.date < interval.end } == true)
        #expect(Set(page.days.map(\.dateKey)).count == page.days.count)
    }

    @Test("Month 500 timed + 5 date fixture는 date title 5개만 렌더한다")
    func rendersMonthFiveHundredWithoutFiveHundredTitles() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let timed = (0 ..< 500).map { index in
            support.block(
                suffix: 7_000 + index,
                day: 1 + index % 31,
                hour: index % 24,
                minute: index % 60,
                duration: 1
            )
        }
        let allDay = [5, 9, 15, 22, 29].enumerated().map { index, day in
            support.block(
                suffix: 7_600 + index,
                day: day,
                isAllDay: true,
                allDayStart: String(format: "2026-08-%02d", day),
                allDayEnd: String(format: "2026-08-%02d", day + 1)
            )
        }
        let presentation = support.presentation(timed: timed, allDay: allDay, dates: dates)
        #expect(presentation.days.reduce(0) {
            $0 + ScheduleMonthDaySummary(day: $1).totalCount
        } == 5)
        let view = MonthCalendarView(
            presentation: presentation,
            displayedMonth: support.now,
            selectedDateKey: ScheduleCalendarDateKey(date: support.now, calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    @Test("Month는 accessibility Dynamic Type에서 count fallback을 렌더한다")
    func rendersMonthAccessibilityDynamicType() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let view = MonthCalendarView(
            presentation: support.presentation(
                allDay: [support.block(
                    suffix: 7_700,
                    isAllDay: true,
                    allDayStart: "2026-08-09",
                    allDayEnd: "2026-08-10"
                )],
                dates: dates
            ),
            displayedMonth: support.now,
            selectedDateKey: ScheduleCalendarDateKey(date: support.now, calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        .environment(\.dynamicTypeSize, .accessibility3)
        #expect(try await render(AnyView(view)).count > 5_000)
    }

    /// The launch argument that the Month UI test passes for large text does not change the text size
    /// on this runtime (its screenshot shows the standard size), so the accessibility-size path is
    /// checked here: bars up to the largest regular size, and the count in words from the first
    /// accessibility size.
    @Test("Month는 접근성 글자 크기에서 막대를 그리지 않고 칸이 메모 개수를 말한다")
    func monthDrawsNoBarsAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            #expect(MonthCalendarMetrics.drawsMemoBars(at: size), "\(size)")
        }
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            #expect(!MonthCalendarMetrics.drawsMemoBars(at: size), "\(size)")
        }
        let source = try source(named: "ScheduleCalendarView.swift")
        #expect(source.components(separatedBy: "MonthCalendarMetrics.drawsMemoBars(at: dynamicTypeSize)").count - 1 == 3)
        #expect(source.contains("Text(\"메모 \\(summary.totalCount)개\")"))
    }

    @Test("Month는 Dark Mode에서 렌더한다")
    func rendersMonthDarkMode() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let view = MonthCalendarView(
            presentation: support.presentation(dates: dates),
            displayedMonth: support.now,
            selectedDateKey: ScheduleCalendarDateKey(date: support.now, calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        .environment(\.colorScheme, .dark)
        #expect(try await render(AnyView(view)).count > 5_000)
    }

    @Test("읽기 전용 detail은 안전한 display snapshot만 렌더한다")
    func rendersDetail() async throws {
        let block = ScheduleCalendarFixture.fixtureBlocks()[1]
        let item = try #require(support.presentation(timed: [block]).days[0].timedBlocks.first)
        let data = try await render(
            AnyView(ScheduleBlockDetailView(item: item, calendar: support.calendar))
        )
        #expect(data.count > 10_000)
    }

    @Test("Marune 계획 취소 action은 내부 planned block에만 노출된다")
    func planCancellationPresentationBoundary() throws {
        let internalBlock = ScheduleCalendarFixture.fixtureBlocks()[3]
        let appleBlock = ScheduleCalendarFixture.fixtureBlocks()[1]
        let cancelledBlock = support.block(suffix: 8_101, planState: .cancelled)
        let activeBlock = support.block(suffix: 8_102)
        let activeExecution = ExecutionRecordSnapshot(
            id: ScheduleCalendarFixture.id(8_103),
            executionState: .inProgress,
            source: .exactTimer,
            scheduledBlockID: activeBlock.id,
            scheduledBlockIDSnapshot: activeBlock.id,
            actualStart: activeBlock.plannedStart,
            actualEnd: nil,
            actualDurationSeconds: nil,
            plannedPercentage: nil,
            titleSnapshot: activeBlock.title,
            originKind: activeBlock.kind,
            routineIDSnapshot: nil,
            projectStepIDSnapshot: nil,
            lifeAreaIDSnapshot: nil,
            categoryIDSnapshot: nil,
            plannedStartSnapshot: activeBlock.plannedStart,
            plannedEndSnapshot: activeBlock.plannedEnd,
            durationVariant: nil,
            finalizedAt: nil,
            voidedAt: nil,
            supersedesRecordID: nil,
            sessions: [],
            createdAt: activeBlock.createdAt,
            updatedAt: activeBlock.updatedAt
        )

        #expect(SchedulePlanCancellationPresentationPolicy.canOffer(for: .init(
            block: internalBlock,
            execution: nil
        )))
        #expect(!SchedulePlanCancellationPresentationPolicy.canOffer(for: .init(
            block: appleBlock,
            execution: nil
        )))
        #expect(!SchedulePlanCancellationPresentationPolicy.canOffer(for: .init(
            block: cancelledBlock,
            execution: nil
        )))
        #expect(!SchedulePlanCancellationPresentationPolicy.canOffer(for: .init(
            block: activeBlock,
            execution: activeExecution
        )))
    }

    @Test("계획 취소 UI는 history-preserving 문구와 owner callback 경계를 유지한다")
    func planCancellationSourceContract() throws {
        let detailSource = try source(named: "Detail/ScheduleBlockDetailView.swift")
        #expect(detailSource.contains("Button(\"계획 취소\", role: .destructive)"))
        #expect(detailSource.contains("실행 기록과 원래 계획은 남아요."))
        #expect(!detailSource.contains("영구 삭제"))
        let dataSource = try source(named: "ScheduleCalendarViewModel.swift")
        #expect(dataSource.contains("scheduleStore.cancelBlock"))
    }

    @Test("Day는 accessibility Dynamic Type에서 렌더한다")
    func rendersAccessibilityDynamicType() async throws {
        let block = support.block(suffix: 1401)
        let day = try #require(support.presentation(timed: [block]).days.first)
        let view = DayCalendarView(
            day: day,
            context: ScheduleCalendarContext(calendar: support.calendar),
            now: { support.now },
            onSelectBlock: { _ in }
        )
        .environment(\.dynamicTypeSize, .accessibility3)
        #expect(try await render(AnyView(view)).count > 5_000)
    }

    @Test("Day는 Dark Mode에서 렌더한다")
    func rendersDarkMode() async throws {
        let block = support.block(suffix: 1402)
        let day = try #require(support.presentation(timed: [block]).days.first)
        let view = DayCalendarView(
            day: day,
            context: ScheduleCalendarContext(calendar: support.calendar),
            now: { support.now },
            onSelectBlock: { _ in }
        )
        .environment(\.colorScheme, .dark)
        #expect(try await render(AnyView(view)).count > 5_000)
    }

    /// 2026-11-20: the timed columns left the LazyHStack. Inside the vertical scroll it drew no
    /// column on screen once the week was reached from 일, so today's current-time line was missing.
    @Test("Week의 날짜 머리 줄은 lazy stack이고, 시간 열은 HStack에 있다")
    func weekBuildsHeadersLazilyAndTimedColumnsEagerly() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        let vertical = try #require(source.range(of: "ScrollView(.vertical)"))
        let lazy = try #require(source.range(of: "LazyHStack("))
        #expect(lazy.lowerBound < vertical.lowerBound)
        #expect(source.components(separatedBy: "LazyHStack(").count - 1 == 1)
        #expect(source[vertical.upperBound...].contains("HStack(alignment: .top, spacing: 0)"))
    }

    @Test("Day 시간 축의 시각은 가장 큰 글자에서도 한 줄로 축에 들어간다")
    func dayRailTimesFitOnOneLine() throws {
        MaruneFontRegistrar.register()
        let daySource = try source(named: "Day/DayTimelineView.swift")
        #expect(daySource.components(
            separatedBy: ".minimumScaleFactor(DayCalendarMetrics.railMinimumScaleFactor)"
        ).count - 1 == 2)
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let size = UIFontMetrics(forTextStyle: .caption2).scaledValue(for: 11, compatibleWith: traits)
        // An hour label in a 46pt frame, and the current time in amber with 4pt of padding.
        let cases: [(String, String, CGFloat)] = [
            ("SUIT-Regular", "00:00", DayCalendarMetrics.railWidth - 8),
            ("SUIT-SemiBold", "00:00", DayCalendarMetrics.railWidth - 4),
        ]
        for (name, text, available) in cases {
            let base = try #require(UIFont(name: name, size: size))
            let monospaced = base.fontDescriptor.addingAttributes([
                .featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]],
            ])
            let font = UIFont(descriptor: monospaced, size: size)
            let width = (text as NSString).size(withAttributes: [.font: font]).width
            #expect(width > available, "\(name) needs no scaling at this size")
            #expect(width * DayCalendarMetrics.railMinimumScaleFactor <= available, "\(name): \(width)")
        }
    }

    @Test("카테고리 색의 블록과 방패를 단 보호 일정 띠, 카테고리 고르기를 렌더한다")
    func rendersCategoryColorsAndShieldBands() async throws {
        let music = UUID()
        let blocks = [
            ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_401, hour: 9, kind: .flexibleWork), id: music, name: "음악"),
            ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_402, hour: 11, kind: .maruneFixed), id: music, name: "음악"),
            support.block(suffix: 9_403, hour: 15, kind: .sleep),
        ]
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let day = try #require(ScheduleCalendarProjectionBuilder(context: context).makePresentation(
            snapshot: support.window(start: support.date(day: 8), end: support.date(day: 16), timed: blocks),
            dates: [support.date(day: 9)],
            recurringItems: [
                ScheduleCalendarRecurringItem(
                    patternID: UUID(), title: "수업",
                    interval: DateInterval(start: support.date(day: 9, hour: 13), end: support.date(day: 9, hour: 14)),
                    lifeAreaID: music
                ),
            ],
            categoryColors: [music: LifeAreaColor.presets[2]]
        ).days.first)
        #expect(day.timedBlocks.allSatisfy {
            $0.categoryColor == ($0.block.lifeAreaID == nil ? nil : LifeAreaColor.presets[2])
        })
        let view = DayCalendarView(
            day: day,
            context: context,
            now: { support.now },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)

        let picker = LifeFrameCategoryPicker(
            options: [
                LifeAreaListEntry(id: UUID(), name: "학업", isArchived: false),
                LifeAreaListEntry(id: music, name: "음악", isArchived: true),
            ],
            selection: .constant(music),
            identifier: "test.category"
        )
        #expect(try await render(AnyView(picker)).count > 5_000)
    }

    @Test("Week header all-day와 timeline은 단 하나의 horizontal scroll을 공유한다")
    func weekUsesOnePhysicalHorizontalScroll() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        #expect(source.components(separatedBy: "ScrollView(.horizontal)").count - 1 == 1)
        #expect(source.contains("scheduleCalendar.week.horizontalScroll"))
        #expect(!source.contains("headerAnchor"))
        #expect(!source.contains("bodyAnchor"))
        #expect(!source.contains("headerScroll"))
        #expect(!source.contains("bodyScroll"))
    }

    @Test("Week의 유일한 vertical scroll owner는 timed timeline이다")
    func weekUsesTimedOnlyVerticalScroll() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        #expect(source.components(separatedBy: "ScrollView(.vertical)").count - 1 == 1)
        #expect(source.contains("scheduleCalendar.week.timedVerticalScroll"))
        #expect(source.contains("scheduleCalendar.week.day"))
        #expect(source.contains("scheduleCalendar.week.allDayLane"))
        #expect(source.contains("onScrollGeometryChange"))
        #expect(source.components(separatedBy: "GeometryReader").count - 1 == 1)
    }

    @Test("Week의 fixed header와 all-day lane은 timed scroll 밖에 있다")
    func weekKeepsDateSemanticsAboveTimedScroll() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        let header = try #require(source.range(of: "WeekDayHeaderColumn("))
        let vertical = try #require(source.range(of: "ScrollView(.vertical)"))
        let timeline = try #require(source.range(of: "WeekDayTimelineColumn("))
        #expect(header.lowerBound < vertical.lowerBound)
        #expect(vertical.lowerBound < timeline.lowerBound)
        #expect(source.contains("verticalPosition.scrollTo(y: verticalOffset)"))
    }

    @Test("Week rolling day stream은 stable date anchor로 viewport를 보고한다")
    func weekUsesStableDateAnchorForRollingWindow() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        #expect(source.contains(".scrollPosition(id: $horizontalAnchor, anchor: .leading)"))
        #expect(source.contains("onVisibleDateChange(newAnchor)"))
        // Since 2026-11-23 the scroll goes to a selected date at once: the view model replaces the loaded
        // days a moment after the arrows, 오늘, or a picked date, and a slide still running then ended
        // on the dates that had moved under its offset.
        #expect(!source.contains("withAnimation(.snappy)"))
        #expect(!source.contains("contentOffset.x"))
    }

    @Test("Week time rail은 regular에서 compact하고 accessibility에서만 넓어진다")
    func weekUsesCompactAdaptiveTimeRail() {
        #expect(WeekCalendarMetrics.regularLabelWidth == 46)
        #expect(WeekCalendarMetrics.regularLabelWidth < DayCalendarMetrics.railWidth)
        #expect(
            WeekCalendarMetrics.labelWidth(for: .accessibility3)
                > WeekCalendarMetrics.labelWidth(for: .large)
        )
        #expect(WeekCalendarMetrics.accessibilityLabelWidth == 76)
    }

    @Test("Week hour rail은 compact label과 전체 VoiceOver 의미를 함께 제공한다")
    func weekHourRailKeepsVoiceOverSemantics() throws {
        let weekSource = try source(named: "Week/WeekCalendarView.swift")
        #expect(weekSource.contains("Text(String(format: \"%02d:00\", hour))"))
        #expect(weekSource.contains(".accessibilityLabel(\"\\(hour)시\")"))
        #expect(weekSource.contains("width: labelWidth"))
        #expect(weekSource.contains(".frame(width: labelWidth)"))

        let daySource = try source(named: "Day/DayTimelineView.swift")
        #expect(daySource.contains("DayCalendarMetrics.railWidth"))
        #expect(daySource.contains("Text(String(format: \"%02d:00\", hour))"))
    }

    /// Since 2026-11-20 a week row draws its 메모 as bars, at most two rows of them, in place of the
    /// two preview lines a cell drew: the bounded set is the layout's drawn bars.
    @Test("Month는 전체 event array가 아니라 주마다 그려질 막대만 순회한다")
    func monthUsesBoundedTitleConstruction() throws {
        let source = try source(named: "ScheduleCalendarView.swift")
        #expect(source.contains("ForEach(run.layout.drawnBars)"))
        #expect(!source.contains("ForEach(run.layout.bars)"))
        #expect(!source.contains("ForEach(day.timedBlocks)"))
        #expect(!source.contains("ForEach(day.allDayBlocks)"))
    }

    /// 박건, 2026-12-02: a 메모 opens from the Month as it does from the Week.
    @Test("Month의 막대를 누르면 메모의 상세가 열리고 막대는 날짜 칸의 버튼 안에 있지 않다")
    func monthBarsOpenTheirMemo() throws {
        let source = try source(named: "ScheduleCalendarView.swift")
        let bars = try #require(source.range(of: "private struct MonthMemoBars: View"))
        let cell = try #require(source.range(of: "struct MonthDayCell: View"))
        let barsSource = source[bars.lowerBound ..< cell.lowerBound]
        #expect(barsSource.contains("action: { onSelectBlock(item) }"))
        #expect(!barsSource.contains(".allowsHitTesting(false)"))
        // The lower row's bars take their own taps where the upper row's touch areas reach over them.
        #expect(barsSource.contains(".zIndex(Double(bar.row))"))
        // A button in the day cell's button would not get its tap, so the cell draws no bar.
        let cellSource = source[cell.lowerBound...]
        #expect(!cellSource.contains("ScheduleMemoBar("))
        #expect(cellSource.components(separatedBy: "Button(").count - 1 == 1)
        // 일, 주, and 월 get the same selection, and 월 hands it down to its pager, its month, and its week.
        #expect(source.components(separatedBy: "onSelectBlock: onSelectBlock").count - 1 == 6)
    }

    @Test("Month 막대의 누르는 자리는 28pt이고 날짜 숫자와 다른 줄과 넘치는 개수를 덮지 않는다")
    func monthBarTouchAreaKeepsClearOfItsNeighbors() {
        typealias Metrics = MonthCalendarMetrics
        let numberBottom = Metrics.cellPadding + Metrics.dayNumberSize
        func barTop(_ row: Int) -> CGFloat {
            numberBottom + Metrics.barGap + CGFloat(row) * (Metrics.memoBarHeight + Metrics.memoBarSpacing)
        }
        func touchArea(row: Int, hasCountBelow: Bool) -> ClosedRange<CGFloat> {
            let outset = Metrics.memoBarTouchOutset(row: row, hasCountBelow: hasCountBelow)
            return barTop(row) - outset.top ... barTop(row) + Metrics.memoBarHeight + outset.bottom
        }
        let countTop = numberBottom + Metrics.barGap * 2 + Metrics.memoLaneHeight(rows: MemoBarLayout.visibleRows)
        let cellBottom = Metrics.minimumContentHeight + 2 * Metrics.cellPadding

        #expect(Metrics.memoBarTouchHeight >= 28)
        for row in 0 ..< MemoBarLayout.visibleRows {
            let area = touchArea(row: row, hasCountBelow: false)
            #expect(area.upperBound - area.lowerBound == Metrics.memoBarTouchHeight, "row \(row)")
            #expect(area.lowerBound >= numberBottom, "row \(row) leaves the day number to the day")
            #expect(area.upperBound <= cellBottom, "row \(row) stays in its week")
            if row > 0 {
                // It starts past the bar above it, so neither takes the other's own taps.
                #expect(area.lowerBound >= barTop(row - 1) + Metrics.memoBarHeight)
            }
            #expect(
                touchArea(row: row, hasCountBelow: true).upperBound <= countTop,
                "row \(row) leaves the +N to the day"
            )
        }
    }

    @Test("Week의 막대 층은 lazy 머리 줄 밖에 있고 날짜 열의 id와 scroll target은 그대로다")
    func weekBarsAreOneLayerOutsideTheLazyHeader() throws {
        let source = try source(named: "Week/WeekCalendarView.swift")
        let target = try #require(source.range(of: ".scrollTargetLayout()"))
        let layer = try #require(source.range(of: "WeekMemoBarLayer("))
        let vertical = try #require(source.range(of: "ScrollView(.vertical)"))
        #expect(target.lowerBound < layer.lowerBound)
        #expect(layer.lowerBound < vertical.lowerBound)
        #expect(source.contains(".id(day.dateKey)"))
        #expect(source.components(separatedBy: ".scrollTargetLayout()").count - 1 == 1)
        #expect(source.contains("scheduleCalendar.week.memoBar."))
    }

    @Test("메모의 상세는 계획 시간과 종일 줄이 없고 날짜는 메모의 날짜다")
    func memoDetailHasNoTimeRows() throws {
        let source = try source(named: "Detail/ScheduleBlockDetailView.swift")
        #expect(!source.contains("LabeledContent(\"종일\""))
        #expect(source.contains("if !item.isMemo"))
        #expect(source.contains("ScheduleCalendarPresentationText.memoDates(item"))
    }

    @Test("메모의 상세를 렌더한다")
    func rendersMemoDetail() async throws {
        let block = support.block(
            suffix: 9_410,
            title: "부산 무아",
            day: 9,
            hour: 0,
            duration: 2_880,
            kind: .appleFixed,
            approvalSource: .calendarImport,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-11"
        )
        let item = try #require(support.presentation(allDay: [block]).days[0].allDayBlocks.first)
        let data = try await render(
            AnyView(ScheduleBlockDetailView(item: item, calendar: support.calendar))
        )
        #expect(data.count > 10_000)
    }

    @Test("Week는 여러 날 메모 막대와 넘치는 개수를 렌더한다")
    func rendersWeekWithMemoBars() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.rollingWeekInterval(containing: support.date(day: 9)))
        let blocks = [
            memoBlock(9_420, "부산 무아", from: 9, through: 10),
            memoBlock(9_421, "연극 준비", from: 9, through: 11),
            memoBlock(9_422, "발매 준비 주간", from: 9, through: 9),
        ]
        let presentation = support.presentation(allDay: blocks, dates: dates)
        let run = ScheduleMemoRun(days: presentation.days, calendar: support.calendar)
        #expect(run.layout.drawnBars.count == 2)
        #expect(run.layout.hiddenCounts.reduce(0, +) == 1)
        let view = WeekCalendarView(
            presentation: presentation,
            selectedDateKey: ScheduleCalendarDateKey(date: support.date(day: 9), calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    @Test("Month는 주마다 막대를 그리고 한 주에 넘치는 메모는 날짜 칸에 개수로 남긴다")
    func rendersMonthWithMemoBars() async throws {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let blocks = [
            memoBlock(9_430, "부산 무아", from: 9, through: 10),
            memoBlock(9_431, "연극 준비", from: 9, through: 11),
            memoBlock(9_432, "발매 준비 주간", from: 9, through: 9),
        ]
        let view = MonthCalendarView(
            presentation: support.presentation(allDay: blocks, dates: dates),
            displayedMonth: support.now,
            selectedDateKey: ScheduleCalendarDateKey(date: support.now, calendar: support.calendar),
            context: context,
            now: { support.now },
            onSelectDay: { _ in },
            onSelectBlock: { _ in }
        )
        #expect(try await render(AnyView(view)).count > 10_000)
    }

    @Test("Schedule Calendar UI는 SwiftData를 import하지 않는다")
    func uiHasNoSwiftDataDependency() throws {
        let featureURL = repositoryRoot
            .appendingPathComponent("Marune/Features/ScheduleCalendar")
        let enumerator = try #require(FileManager.default.enumerator(at: featureURL, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let value = try String(contentsOf: url, encoding: .utf8)
            if value.contains("import SwiftData") { offenders.append(url.lastPathComponent) }
        }
        #expect(offenders.isEmpty)
    }

    @Test("ViewModel은 Phase 4 day/week/month read boundary만 호출한다")
    func viewModelUsesReadBoundaryOnly() throws {
        let source = try source(named: "ScheduleCalendarViewModel.swift")
        #expect(source.contains("fetchDaySchedule"))
        #expect(source.contains("fetchWeekSchedule"))
        #expect(source.contains("fetchMonthSchedule"))
        #expect(!source.contains("createMaruneFixedBlock"))
        #expect(!source.contains("delete"))
    }

    private func memoBlock(
        _ suffix: Int,
        _ title: String,
        from first: Int,
        through last: Int
    ) -> ScheduleBlockSnapshot {
        support.block(
            suffix: suffix,
            title: title,
            day: first,
            hour: 0,
            duration: (last - first + 1) * 1_440,
            isAllDay: true,
            allDayStart: String(format: "2026-08-%02d", first),
            allDayEnd: String(format: "2026-08-%02d", last + 1)
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(named relativePath: String) throws -> String {
        let url = repositoryRoot
            .appendingPathComponent("Marune/Features/ScheduleCalendar")
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func render(_ content: AnyView) async throws -> Data {
        let size = CGSize(width: 393, height: 852)
        let controller = UIHostingController(rootView: content)
        controller.view.frame = CGRect(origin: .zero, size: size)
        let windowScene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: windowScene)
        window.frame = controller.view.frame
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            controller.view.drawHierarchy(
                in: CGRect(origin: .zero, size: size),
                afterScreenUpdates: true
            )
        }
        window.isHidden = true
        return try #require(image.pngData())
    }
}
