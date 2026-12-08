import Foundation

/// One event of a calendar outside Marune, as the copy reads it (DECISIONS 2026-12-01,
/// `docs/APPLE_COPY_ONCE_PLAN.md`). Only `source` says which platform it came from, so an import from
/// another platform fills it the same way.
struct OutsideCalendarEvent: Equatable, Sendable {
    enum Time: Equatable, Sendable {
        case timed(start: Date, end: Date)
        /// Whole days from `firstDateKey` through `lastDateKey`, both included, as "yyyy-MM-dd" in the
        /// event's time zone.
        case allDay(firstDateKey: String, lastDateKey: String)
    }

    /// The platform the event came from, as its origin key and a 보호 일정's provenance name it.
    let source: String
    /// The source's identifier of the event, the same at every read.
    let identifier: String
    /// The original occurrence's date, as "yyyy-MM-dd" in the event's time zone, for an occurrence of a
    /// repeat or a detached one only: it tells apart the copies of one repeat.
    let occurrenceDateKey: String?
    /// The identifier a 보호 일정 made from the event keeps in its provenance.
    let provenanceIdentifier: String
    let calendarKey: String
    let calendarTitle: String
    let title: String
    let time: Time
    /// The zone the event's time and dates are read in: its own, or the device's when it has none.
    let timeZone: TimeZone
    let location: String?
    let availability: ScheduleAvailability
    let isCancelled: Bool

    /// The key an import keeps for the event in `ImportOrigin`, so a later import skips it.
    var originKey: String {
        Self.originKey(source: source, identifier: identifier, occurrenceDateKey: occurrenceDateKey)
    }

    /// Hashed with the key's fields, so keys made another way later never equal these.
    static let originKeyVersion = "1"

    /// SHA-256, in hex, of the version, the source, the event's identifier, and, for a repeat or a
    /// detached occurrence only, the original occurrence's date key. Each field is written after its
    /// length in UTF-8 bytes, so two different lists of fields never hash the same text.
    static func originKey(source: String, identifier: String, occurrenceDateKey: String?) -> String {
        let fields = [originKeyVersion, source, identifier] + [occurrenceDateKey].compactMap { $0 }
        let text = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return CanonicalCalendarHash.sha256(Data(text.utf8))
    }
}
