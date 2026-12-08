import Foundation

struct PlanningDuration: Comparable, Hashable, Sendable {
    let minutes: Int

    init(minutes: Int) throws {
        guard minutes >= 0 else {
            throw PlanningError.invalidDuration(minutes)
        }
        self.minutes = minutes
    }

    private init(validatedMinutes: Int) {
        minutes = validatedMinutes
    }

    static let zero = PlanningDuration(validatedMinutes: 0)

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.minutes < rhs.minutes
    }
}

/// Integer-only occurrence quantity. This keeps atomic occurrence work from ever
/// acquiring fractional semantics.
struct PlanningOccurrenceCount: Comparable, Hashable, Sendable {
    let value: Int

    init(_ value: Int) throws {
        guard value >= 0 else {
            throw TargetValidationError.negativeValue
        }
        self.value = value
    }

    private init(validatedValue: Int) {
        value = validatedValue
    }

    static let zero = PlanningOccurrenceCount(validatedValue: 0)

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.value < rhs.value
    }
}

/// Signed minutes. A negative value means that demand exceeds capacity.
struct TimeSlack: Comparable, Hashable, Sendable {
    let minutes: Int

    init(minutes: Int) {
        self.minutes = minutes
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.minutes < rhs.minutes
    }
}

struct PlanningRevision: RawRepresentable, Hashable, Comparable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(fingerprint: String) {
        rawValue = fingerprint
    }

    var fingerprint: String { rawValue }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct CommitmentID: RawRepresentable, Hashable, Comparable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct WorkItemID: RawRepresentable, Hashable, Comparable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct PlanningProposalID: RawRepresentable, Hashable, Comparable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
