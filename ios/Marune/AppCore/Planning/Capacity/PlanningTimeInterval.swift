import Foundation

struct PlanningTimeInterval: Equatable, Hashable, Sendable {
    let start: Date
    let end: Date

    init(start: Date, end: Date) throws {
        guard start.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite,
              start < end else {
            throw PlanningFoundationError.invalidPlanningInterval
        }
        self.start = start
        self.end = end
    }

    var durationSeconds: TimeInterval {
        end.timeIntervalSince(start)
    }

    var durationMinutes: Int {
        Int(floor(durationSeconds / 60))
    }

    func clipped(to bounds: PlanningTimeInterval) throws -> PlanningTimeInterval? {
        let clippedStart = max(start, bounds.start)
        let clippedEnd = min(end, bounds.end)
        guard clippedStart < clippedEnd else { return nil }
        return try PlanningTimeInterval(start: clippedStart, end: clippedEnd)
    }
}

struct PlanningLocalDateKey: Codable, Equatable, Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year ?? 1970
        month = components.month ?? 1
        day = components.day ?? 1
    }

    init?(canonicalValue: String) {
        let parts = canonicalValue.split(separator: "-", omittingEmptySubsequences: false)
        guard canonicalValue.count == 10,
              parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var validator = Calendar(identifier: .gregorian)
        validator.locale = Locale(identifier: "en_US_POSIX")
        validator.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = validator.date(from: DateComponents(year: year, month: month, day: day)) else {
            return nil
        }
        let resolved = validator.dateComponents([.year, .month, .day], from: date)
        guard resolved.year == year, resolved.month == month, resolved.day == day else {
            return nil
        }
        self.year = year
        self.month = month
        self.day = day
    }

    var canonicalValue: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    func start(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
            .map(calendar.startOfDay(for:))
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }
}
