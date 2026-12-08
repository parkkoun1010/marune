import Foundation
import Testing
@testable import Marune

@MainActor
struct EventKitAllDaySemanticsTests {
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("DST-start inclusive all-day values use Gregorian date addition")
    func dstStartInclusiveRange() async throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = localDate(2026, 3, 8, timeZone: zone)
        let exclusiveEnd = localDate(2026, 3, 9, timeZone: zone)
        let normalized = try EventKitAllDayRangeNormalizer.normalize(
            start: start,
            end: exclusiveEnd.addingTimeInterval(-1),
            timeZone: zone
        )

        #expect(exclusiveEnd.timeIntervalSince(start) == 23 * 3_600)
        #expect(normalized.canonicalEndExclusive == exclusiveEnd)
        #expect(normalized.startDateKey == "2026-03-08")
        #expect(normalized.endDateKeyExclusive == "2026-03-09")
    }

    @Test("DST-end inclusive all-day values use Gregorian date addition")
    func dstEndInclusiveRange() async throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = localDate(2026, 11, 1, timeZone: zone)
        let exclusiveEnd = localDate(2026, 11, 2, timeZone: zone)
        let normalized = try EventKitAllDayRangeNormalizer.normalize(
            start: start,
            end: exclusiveEnd.addingTimeInterval(-1),
            timeZone: zone
        )

        #expect(exclusiveEnd.timeIntervalSince(start) == 25 * 3_600)
        #expect(normalized.canonicalEndExclusive == exclusiveEnd)
        #expect(normalized.startDateKey == "2026-11-01")
        #expect(normalized.endDateKeyExclusive == "2026-11-02")
    }

    @Test("A non-midnight all-day start is rejected without repair")
    func nonMidnightStartIsRejected() {
        let start = localDate(2026, 7, 24, timeZone: seoul)
        expectInvalidAllDayRange {
            _ = try EventKitAllDayRangeNormalizer.normalize(
                start: start.addingTimeInterval(60),
                end: localDate(2026, 7, 25, timeZone: seoul),
                timeZone: seoul
            )
        }
    }

    @Test("A same-day 00:01 all-day end is rejected")
    func sameDayMinuteEndIsRejected() {
        expectRejectedEnd(hour: 0, minute: 1, second: 0)
    }

    @Test("A same-day noon all-day end is rejected")
    func sameDayNoonEndIsRejected() {
        expectRejectedEnd(hour: 12, minute: 0, second: 0)
    }

    @Test("A same-day 23:59 all-day end is rejected")
    func sameDay235900EndIsRejected() {
        expectRejectedEnd(hour: 23, minute: 59, second: 0)
    }

    @Test("A next-day noon all-day end is rejected")
    func nextDayNoonEndIsRejected() {
        let start = localDate(2026, 7, 24, timeZone: seoul)
        expectInvalidAllDayRange {
            _ = try EventKitAllDayRangeNormalizer.normalize(
                start: start,
                end: localDate(
                    2026,
                    7,
                    25,
                    hour: 12,
                    timeZone: seoul
                ),
                timeZone: seoul
            )
        }
    }

    @Test("An all-day end equal to or before start is rejected")
    func nonIncreasingRangeIsRejected() {
        let start = localDate(2026, 7, 24, timeZone: seoul)
        for end in [start, localDate(2026, 7, 23, timeZone: seoul)] {
            expectInvalidAllDayRange {
                _ = try EventKitAllDayRangeNormalizer.normalize(
                    start: start,
                    end: end,
                    timeZone: seoul
                )
            }
        }
    }

    private func expectRejectedEnd(hour: Int, minute: Int, second: Int) {
        let start = localDate(2026, 7, 24, timeZone: seoul)
        expectInvalidAllDayRange {
            _ = try EventKitAllDayRangeNormalizer.normalize(
                start: start,
                end: localDate(
                    2026,
                    7,
                    24,
                    hour: hour,
                    minute: minute,
                    second: second,
                    timeZone: seoul
                ),
                timeZone: seoul
            )
        }
    }

    private func expectInvalidAllDayRange(_ operation: () throws -> Void) {
        expectCalendarImportErrorSync(.invalidAllDayDateKeys, operation)
    }

    private func localDate(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Int = 0,
        timeZone: TimeZone
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar.date(
            from: DateComponents(
                calendar: calendar,
                timeZone: timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                second: second
            )
        )!
    }
}
