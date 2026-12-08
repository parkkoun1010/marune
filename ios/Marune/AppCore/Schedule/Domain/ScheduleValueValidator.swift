import Foundation

enum GregorianLocalDateKey {
    static func normalizedAndValidated(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
        guard normalized.count == 10,
              parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            throw ScheduleServiceError.invalidAllDayDateKey(normalized)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        )
        guard let date = calendar.date(from: components) else {
            throw ScheduleServiceError.invalidAllDayDateKey(normalized)
        }
        let resolved = calendar.dateComponents([.year, .month, .day], from: date)
        guard resolved.year == year, resolved.month == month, resolved.day == day else {
            throw ScheduleServiceError.invalidAllDayDateKey(normalized)
        }
        return normalized
    }
}

enum ScheduleValueValidator {
    struct TimingValues: Equatable, Sendable {
        let plannedStart: Date
        let plannedEnd: Date
        let estimatedMinutes: Int?
        let timeSemantics: ScheduleTimeSemantics
        let timeZoneIdentifier: String?
        let allDayStartDateKey: String?
        let allDayEndDateKey: String?
        let deadline: Date?
        let earliestStart: Date?
        let latestEnd: Date?

        var isAllDay: Bool {
            timeSemantics == .allDay
        }
    }

    static func normalizeTitle(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw ScheduleServiceError.scheduleTitleMustNotBeEmpty
        }
        return normalized
    }

    static func normalizeOptionalText(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func normalizeTiming(
        plannedStart: Date,
        plannedEnd: Date,
        estimatedMinutes: Int?,
        timeSemantics: ScheduleTimeSemantics,
        timeZoneIdentifier: String?,
        allDayStartDateKey: String?,
        allDayEndDateKey: String?,
        deadline: Date?,
        earliestStart: Date?,
        latestEnd: Date?
    ) throws -> TimingValues {
        guard plannedStart < plannedEnd else {
            throw ScheduleServiceError.invalidPlannedRange
        }
        if let estimatedMinutes, estimatedMinutes < 0 {
            throw ScheduleServiceError.estimatedMinutesMustNotBeNegative
        }
        if let earliestStart, earliestStart > plannedStart {
            throw ScheduleServiceError.invalidAvailabilityWindow
        }
        if let latestEnd, plannedEnd > latestEnd {
            throw ScheduleServiceError.invalidAvailabilityWindow
        }
        if let earliestStart, let latestEnd, earliestStart >= latestEnd {
            throw ScheduleServiceError.invalidAvailabilityWindow
        }

        let normalizedTimeZone = normalizeOptionalText(timeZoneIdentifier)
        if timeSemantics == .zoned {
            guard let normalizedTimeZone,
                  TimeZone(identifier: normalizedTimeZone) != nil else {
                throw ScheduleServiceError.invalidZonedTimeZone
            }
        }

        let normalizedStartKey = normalizeOptionalText(allDayStartDateKey)
        let normalizedEndKey = normalizeOptionalText(allDayEndDateKey)
        let validatedStartKey: String?
        let validatedEndKey: String?

        if timeSemantics == .allDay {
            guard let normalizedStartKey, let normalizedEndKey else {
                throw ScheduleServiceError.invalidAllDayConfiguration
            }
            let startKey = try GregorianLocalDateKey.normalizedAndValidated(normalizedStartKey)
            let endKey = try GregorianLocalDateKey.normalizedAndValidated(normalizedEndKey)
            guard startKey < endKey else {
                throw ScheduleServiceError.invalidAllDayConfiguration
            }
            validatedStartKey = startKey
            validatedEndKey = endKey
        } else {
            guard normalizedStartKey == nil, normalizedEndKey == nil else {
                throw ScheduleServiceError.invalidAllDayConfiguration
            }
            validatedStartKey = nil
            validatedEndKey = nil
        }

        return TimingValues(
            plannedStart: plannedStart,
            plannedEnd: plannedEnd,
            estimatedMinutes: estimatedMinutes,
            timeSemantics: timeSemantics,
            timeZoneIdentifier: normalizedTimeZone,
            allDayStartDateKey: validatedStartKey,
            allDayEndDateKey: validatedEndKey,
            deadline: deadline,
            earliestStart: earliestStart,
            latestEnd: latestEnd
        )
    }

    static func validateExactDuration(
        start: Date,
        end: Date,
        expectedMinutes: Int,
        mismatch: ScheduleServiceError
    ) throws {
        let actualWholeSeconds = Int(end.timeIntervalSince(start).rounded())
        guard actualWholeSeconds == expectedMinutes * 60 else {
            throw mismatch
        }
    }

    static func defaultBlocksPlanning(
        kind: ScheduledBlockKind,
        timeSemantics: ScheduleTimeSemantics,
        availability: ScheduleAvailability
    ) -> Bool {
        // All-day is a date-display semantic. It neither implies a planning block
        // nor supplies actual execution duration; an explicit future override may
        // change only the planning constraint.
        guard timeSemantics != .allDay, availability != .free else {
            return false
        }
        switch kind {
        case .appleFixed:
            return availability == .busy
        case .maruneFixed,
             .flexibleWork,
             .routineOccurrence,
             .projectStepWork,
             .sleep,
             .meal,
             .transit,
             .lifeMaintenance,
             .recovery,
             .intentionalBuffer:
            return true
        }
    }
}

enum ScheduleDetailValidator {
    static func validate(
        kind: ScheduledBlockKind,
        blockID: UUID,
        hasExternalDetail: Bool,
        externalOwnerID: UUID?,
        hasRoutineDetail: Bool,
        routineOwnerID: UUID?,
        hasProjectDetail: Bool,
        projectOwnerID: UUID?,
        externalDetachedAt: Date? = nil
    ) throws {
        let detailCount = [hasExternalDetail, hasRoutineDetail, hasProjectDetail]
            .count(where: { $0 })
        guard detailCount <= 1 else {
            throw ScheduleServiceError.multipleScheduleDetailsAreNotAllowed(blockID)
        }

        switch kind {
        case .appleFixed:
            guard hasExternalDetail,
                  detailCount == 1,
                  externalDetachedAt == nil else {
                throw ScheduleServiceError.scheduleKindDetailMismatch(blockID)
            }
        case .maruneFixed:
            guard detailCount == 0
                    || (hasExternalDetail
                        && detailCount == 1
                        && externalDetachedAt != nil) else {
                throw ScheduleServiceError.scheduleKindDetailMismatch(blockID)
            }
        case .routineOccurrence:
            guard hasRoutineDetail, detailCount == 1 else {
                throw ScheduleServiceError.scheduleKindDetailMismatch(blockID)
            }
        case .projectStepWork:
            guard hasProjectDetail, detailCount == 1 else {
                throw ScheduleServiceError.scheduleKindDetailMismatch(blockID)
            }
        default:
            guard detailCount == 0 else {
                throw ScheduleServiceError.scheduleKindDetailMismatch(blockID)
            }
        }

        let details = [
            (hasExternalDetail, externalOwnerID),
            (hasRoutineDetail, routineOwnerID),
            (hasProjectDetail, projectOwnerID),
        ]
        for (exists, ownerID) in details where exists && ownerID != blockID {
            throw ScheduleServiceError.scheduleDetailInverseIsCorrupted(blockID)
        }
    }
}
