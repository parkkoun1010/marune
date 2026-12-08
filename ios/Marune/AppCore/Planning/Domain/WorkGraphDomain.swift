import Foundation

enum WorkItemKind: String, Equatable, Hashable, Sendable {
    case normal
    case unblock
}

enum ExecutionConstraint: Equatable, Hashable, Sendable {
    case unconstrained
    case validWindow(PlanningTimeInterval)
    case validWindows(ExecutionWindowSet)
    case mustFinishBy(Date)
    case mustFinishOnLocalDate(PlanningLocalDateDeadline)
}

/// A date-only deadline remains a local civil-date fact. `exclusiveEnd` is the
/// start of the following local day and is derived only for interval geometry;
/// no 23:59-style wall-clock deadline is invented or persisted.
struct PlanningLocalDateDeadline: Equatable, Hashable, Sendable {
    let localDateKey: PlanningLocalDateKey
    let timeZoneIdentifier: String
    let exclusiveEnd: Date

    init?(
        localDateKey rawDateKey: String,
        timeZoneIdentifier: String
    ) {
        guard let localDateKey = PlanningLocalDateKey(
            canonicalValue: rawDateKey
        ), let timeZone = TimeZone(identifier: timeZoneIdentifier) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        guard let dayStart = localDateKey.start(in: calendar),
              let exclusiveEnd = calendar.date(
                byAdding: .day,
                value: 1,
                to: dayStart
              ) else {
            return nil
        }
        self.localDateKey = localDateKey
        self.timeZoneIdentifier = timeZoneIdentifier
        self.exclusiveEnd = exclusiveEnd
    }
}

/// Canonical hard execution windows for work that has more than one discrete
/// opportunity. The set is finite source evidence, not a preferred-time score.
struct ExecutionWindowSet: Equatable, Hashable, Sendable {
    let intervals: [PlanningTimeInterval]

    init(_ intervals: [PlanningTimeInterval]) throws {
        guard !intervals.isEmpty else {
            throw PlanningError.invalidRequest
        }
        let lower = intervals.map(\.start).min()!
        let upper = intervals.map(\.end).max()!
        let bounds = try PlanningTimeInterval(start: lower, end: upper)
        self.intervals = try PlanningIntervalNormalizer.normalize(
            intervals,
            clippedTo: bounds
        )
    }
}

/// Stable, PII-free evidence for the production fact represented by a work
/// item. Phase 6C consumers use this boundary instead of retaining SwiftData
/// models or parsing `WorkItemID` strings.
enum WorkItemSource: Equatable, Hashable, Sendable {
    case projectStep(projectID: UUID, stepID: UUID)
    case projectStepUnblock(projectID: UUID, stepID: UUID)
    case standaloneWorkItem(workItemID: UUID, lifeAreaID: UUID)
    case routineOccurrence(
        routineID: UUID,
        weekIdentity: RoutineWeekIdentity,
        ordinal: Int
    )
    case explicit(sourceID: UUID)
}

struct PlanningWorkItem: Equatable, Hashable, Sendable {
    let id: WorkItemID
    let commitmentID: CommitmentID
    let source: WorkItemSource
    let kind: WorkItemKind
    let dependencies: Set<WorkItemID>
    let divisibility: WorkDivisibility
    let executionConstraint: ExecutionConstraint
    /// A task's place in its list (`sortOrder`), which orders work of one commitment after its
    /// deadline (step 1).
    var listOrder: Int = 0

    /// The order a commitment's work is taken in: the earliest deadline first, then list order,
    /// then the stable ID (step 1, call 14). It replaced the stored-ID order.
    static func planningOrder(_ lhs: PlanningWorkItem, _ rhs: PlanningWorkItem) -> Bool {
        let left = lhs.executionConstraint.deadlineEnd ?? .distantFuture
        let right = rhs.executionConstraint.deadlineEnd ?? .distantFuture
        if left != right { return left < right }
        if lhs.listOrder != rhs.listOrder { return lhs.listOrder < rhs.listOrder }
        return lhs.id < rhs.id
    }
}

extension ExecutionConstraint {
    /// The instant a deadline closes, when the constraint is one.
    var deadlineEnd: Date? {
        switch self {
        case .mustFinishBy(let date): date
        case .mustFinishOnLocalDate(let deadline): deadline.exclusiveEnd
        case .unconstrained, .validWindow, .validWindows: nil
        }
    }
}

/// Immutable validated graph. Empty graphs are valid; duplicate IDs, missing
/// dependencies, self-cycles, and indirect cycles are invariant failures.
struct WorkGraph: Equatable, Hashable, Sendable {
    let items: [PlanningWorkItem]

    init(items: [PlanningWorkItem]) throws {
        let orderedItems = items.sorted { $0.id < $1.id }
        var seenIDs = Set<WorkItemID>()
        for item in orderedItems where !seenIDs.insert(item.id).inserted {
            throw PlanningError.duplicateWorkItem(item.id)
        }

        let knownIDs = seenIDs
        var indegree = Dictionary(uniqueKeysWithValues: orderedItems.map { ($0.id, 0) })
        var successors: [WorkItemID: [WorkItemID]] = [:]
        for item in orderedItems {
            for dependency in item.dependencies.sorted() {
                guard knownIDs.contains(dependency) else {
                    throw PlanningError.missingWorkItem(dependency)
                }
                successors[dependency, default: []].append(item.id)
                indegree[item.id, default: 0] += 1
            }
        }

        var ready = indegree
            .filter { $0.value == 0 }
            .map(\.key)
            .sorted()
        var visitedCount = 0
        while !ready.isEmpty {
            let id = ready.removeFirst()
            visitedCount += 1
            for successor in successors[id, default: []].sorted() {
                guard let current = indegree[successor] else {
                    throw PlanningError.internalInvariantViolation(
                        "workGraphMissingIndegree"
                    )
                }
                let updated = current - 1
                indegree[successor] = updated
                if updated == 0 {
                    ready.append(successor)
                    ready.sort()
                }
            }
        }

        guard visitedCount == orderedItems.count else {
            let cyclicIDs = indegree
                .filter { $0.value > 0 }
                .map(\.key)
                .sorted()
            throw PlanningError.cyclicWorkGraph(cyclicIDs)
        }
        self.items = orderedItems
    }

    var isEmpty: Bool { items.isEmpty }

    func item(id: WorkItemID) -> PlanningWorkItem? {
        items.first { $0.id == id }
    }
}
