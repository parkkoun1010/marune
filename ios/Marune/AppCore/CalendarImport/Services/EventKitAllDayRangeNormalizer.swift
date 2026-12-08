import Foundation

/// Canonical date boundaries for an EventKit all-day value.
///
/// These boundaries describe which local dates the event belongs to. They do not
/// represent actual work duration or whether the date blocks schedule planning.
struct NormalizedAllDayRange: Equatable, Sendable {
    let canonicalStart: Date
    let canonicalEndExclusive: Date
    let startDateKey: String
    let endDateKeyExclusive: String
    let timeZoneIdentifier: String
}

enum EventKitAllDayRangeNormalizer {
    /// Allows only sub-millisecond precision noise around a local midnight.
    private static let midnightPrecisionTolerance: TimeInterval = 0.001

    /// EventKit providers may express an inclusive end as the final whole second
    /// of the last date. The extra millisecond is only a Date precision allowance.
    private static let inclusiveFinalSecondTolerance: TimeInterval = 1.001

    static func normalize(
        start: Date,
        end: Date,
        timeZone: TimeZone
    ) throws -> NormalizedAllDayRange {
        guard start < end else {
            throw CalendarImportServiceError.invalidAllDayDateKeys
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone

        let startDayStart = calendar.startOfDay(for: start)
        guard abs(start.timeIntervalSince(startDayStart))
                <= midnightPrecisionTolerance else {
            throw CalendarImportServiceError.invalidAllDayDateKeys
        }

        let endDayStart = calendar.startOfDay(for: end)
        guard let dayAfterEndDayStart = calendar.date(
            byAdding: .day,
            value: 1,
            to: endDayStart
        ) else {
            throw CalendarImportServiceError.invalidAllDayDateKeys
        }

        let canonicalEndExclusive: Date
        if abs(end.timeIntervalSince(endDayStart)) <= midnightPrecisionTolerance {
            canonicalEndExclusive = endDayStart
        } else {
            let distanceToNextDay = dayAfterEndDayStart.timeIntervalSince(end)
            guard distanceToNextDay > 0,
                  distanceToNextDay <= inclusiveFinalSecondTolerance else {
                throw CalendarImportServiceError.invalidAllDayDateKeys
            }
            canonicalEndExclusive = dayAfterEndDayStart
        }

        guard startDayStart < canonicalEndExclusive else {
            throw CalendarImportServiceError.invalidAllDayDateKeys
        }

        return NormalizedAllDayRange(
            canonicalStart: startDayStart,
            canonicalEndExclusive: canonicalEndExclusive,
            startDateKey: dateKey(for: startDayStart, calendar: calendar),
            endDateKeyExclusive: dateKey(
                for: canonicalEndExclusive,
                calendar: calendar
            ),
            timeZoneIdentifier: timeZone.identifier
        )
    }

    private static func dateKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(zeroPadded(components.year ?? 0, width: 4))-"
            + "\(zeroPadded(components.month ?? 0, width: 2))-"
            + zeroPadded(components.day ?? 0, width: 2)
    }

    private static func zeroPadded(_ value: Int, width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
}
