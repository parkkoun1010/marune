import Foundation

enum WorkItemDeadlineKind: String, Codable, Sendable {
    case none
    case dateOnly
    case exactDateTime
}

/// A date-only deadline deliberately has no fabricated wall-clock instant.
/// The local date key and time-zone identifier are the complete temporal
/// meaning until a caller evaluates calendar pressure.
struct WorkItemDeadline: Equatable, Sendable {
    let kind: WorkItemDeadlineKind
    let localDateKey: String?
    let timeZoneIdentifier: String?
    let exactDate: Date?

    static let none = WorkItemDeadline(
        kind: .none,
        localDateKey: nil,
        timeZoneIdentifier: nil,
        exactDate: nil
    )

    static func dateOnly(
        localDateKey: String,
        timeZoneIdentifier: String
    ) throws -> WorkItemDeadline {
        let value = WorkItemDeadline(
            kind: .dateOnly,
            localDateKey: localDateKey,
            timeZoneIdentifier: timeZoneIdentifier,
            exactDate: nil
        )
        guard value.isValidShape else { throw WorkItemDomainError.invalidDeadline }
        return value
    }

    /// The date-only deadline on the calendar day of `day`: its date key in `calendar` and the
    /// identifier of the zone that calendar is in.
    static func dateOnly(on day: Date, calendar: Calendar) throws -> WorkItemDeadline {
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        guard let year = components.year,
              let month = components.month,
              let dayOfMonth = components.day else {
            throw WorkItemDomainError.invalidDeadline
        }
        return try .dateOnly(
            localDateKey: String(format: "%04d-%02d-%02d", year, month, dayOfMonth),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    static func exactDateTime(_ date: Date) -> WorkItemDeadline {
        WorkItemDeadline(
            kind: .exactDateTime,
            localDateKey: nil,
            timeZoneIdentifier: nil,
            exactDate: date
        )
    }
}

enum WorkItemDomainError: Error, Equatable {
    case invalidOwnership
    case invalidEstimate
    case invalidCompletion
    case invalidDeadline
    /// A project step holds a 세부 카테고리 of its own; it uses its project's.
    case invalidActivityCategory
}

enum WorkItemUserFacingRole: Equatable, Sendable {
    case step
    case task
}

enum WorkItemOwnership: Equatable, Sendable {
    case projectLinked
    case standalone
}

enum WorkItemCommitmentSemantic: Equatable, Sendable {
    case unspecified
}

/// Finite-work metadata never manufactures an allocation direction. Existing
/// explicit WorkItem intent and effective LifeArea direction are composed by
/// the planning read side; a deadline is only temporal evidence.
enum WorkItemCommitmentSemantics {
    static func resolve(_ item: WorkItem) -> WorkItemCommitmentSemantic {
        _ = item
        return .unspecified
    }
}

enum WorkItemDomainValidator {
    static func validate(_ item: WorkItem) throws -> WorkItemOwnership {
        let hasProject = item.project != nil
        let hasStandaloneArea = item.standaloneLifeArea != nil
        guard hasProject != hasStandaloneArea else {
            throw WorkItemDomainError.invalidOwnership
        }
        guard !hasProject || item.standaloneActivityCategory == nil else {
            throw WorkItemDomainError.invalidActivityCategory
        }
        if let estimatedMinutes = item.estimatedMinutes,
           estimatedMinutes <= 0 {
            throw WorkItemDomainError.invalidEstimate
        }
        guard (item.status == .completed) == (item.completedAt != nil) else {
            throw WorkItemDomainError.invalidCompletion
        }
        guard item.deadline.isValidShape else {
            throw WorkItemDomainError.invalidDeadline
        }
        return hasProject ? .projectLinked : .standalone
    }
}

extension WorkItemDeadline {
    var isValidShape: Bool {
        switch kind {
        case .none:
            return localDateKey == nil && timeZoneIdentifier == nil && exactDate == nil
        case .dateOnly:
            guard let localDateKey,
                  let timeZoneIdentifier,
                  exactDate == nil else {
                return false
            }
            return PlanningLocalDateDeadline(
                localDateKey: localDateKey,
                timeZoneIdentifier: timeZoneIdentifier
            ) != nil
        case .exactDateTime:
            guard localDateKey == nil,
                  timeZoneIdentifier == nil,
                  let exactDate else {
                return false
            }
            return exactDate.timeIntervalSinceReferenceDate.isFinite
        }
    }

    /// Converts typed deadline semantics only at the interval-comparison
    /// boundary. Date-only remains typed on WorkItem; its derived boundary is
    /// the exclusive start of the following local day, never a fabricated
    /// 23:59 timestamp.
    func executionBoundary(projectDeadline: Date?) throws -> Date? {
        guard isValidShape else { throw WorkItemDomainError.invalidDeadline }
        let itemBoundary: Date?
        switch kind {
        case .none:
            itemBoundary = nil
        case .dateOnly:
            guard let localDateKey,
                  let timeZoneIdentifier,
                  let local = PlanningLocalDateDeadline(
                    localDateKey: localDateKey,
                    timeZoneIdentifier: timeZoneIdentifier
                  ) else {
                throw WorkItemDomainError.invalidDeadline
            }
            itemBoundary = local.exclusiveEnd
        case .exactDateTime:
            guard let exactDate else {
                throw WorkItemDomainError.invalidDeadline
            }
            itemBoundary = exactDate
        }
        switch (itemBoundary, projectDeadline) {
        case let (item?, project?): return min(item, project)
        case let (item?, nil): return item
        case let (nil, project?): return project
        case (nil, nil): return nil
        }
    }
}
