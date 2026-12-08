import Foundation

struct ReplanCohortPlacement: Equatable, Sendable {
    let blockID: UUID
    let originalInterval: PlanningTimeInterval
    let proposedInterval: PlanningTimeInterval
}

enum ReplanStabilityCostError: Error, Equatable, Sendable {
    case duplicateBlockID(UUID)
}

struct ReplanStabilityCost: Equatable, Comparable, Sendable {
    let movedBlockCount: Int
    let totalAbsoluteStartDisplacementSeconds: TimeInterval
    let relativeOrderInversionCount: Int
    let canonicalMoveSignature: String

    static func calculate(
        cohort: [ReplanCohortPlacement]
    ) throws -> ReplanStabilityCost {
        var seen: Set<UUID> = []
        for placement in cohort where !seen.insert(placement.blockID).inserted {
            throw ReplanStabilityCostError.duplicateBlockID(placement.blockID)
        }
        let moved = cohort.filter { $0.originalInterval != $0.proposedInterval }
        let displacement = moved.reduce(0) {
            $0 + abs($1.proposedInterval.start.timeIntervalSince($1.originalInterval.start))
        }

        let originalOrder = cohort.sorted(by: originalOrdering).map(\.blockID)
        let proposedOrder = cohort.sorted(by: proposedOrdering).map(\.blockID)
        let proposedIndex = Dictionary(uniqueKeysWithValues: proposedOrder.enumerated().map {
            ($0.element, $0.offset)
        })
        var inversions = 0
        for left in originalOrder.indices {
            for right in originalOrder.indices where right > left {
                if let leftIndex = proposedIndex[originalOrder[left]],
                   let rightIndex = proposedIndex[originalOrder[right]],
                   leftIndex > rightIndex {
                    inversions += 1
                }
            }
        }
        let signature = moved.sorted {
            $0.blockID.uuidString < $1.blockID.uuidString
        }.map {
            $0.blockID.uuidString.lowercased()
                + "@\($0.proposedInterval.start.timeIntervalSinceReferenceDate.bitPattern)"
                + "-\($0.proposedInterval.end.timeIntervalSinceReferenceDate.bitPattern)"
        }.joined(separator: "|")

        return ReplanStabilityCost(
            movedBlockCount: moved.count,
            totalAbsoluteStartDisplacementSeconds: displacement,
            relativeOrderInversionCount: inversions,
            canonicalMoveSignature: signature
        )
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.movedBlockCount != rhs.movedBlockCount {
            return lhs.movedBlockCount < rhs.movedBlockCount
        }
        if lhs.totalAbsoluteStartDisplacementSeconds
            != rhs.totalAbsoluteStartDisplacementSeconds {
            return lhs.totalAbsoluteStartDisplacementSeconds
                < rhs.totalAbsoluteStartDisplacementSeconds
        }
        if lhs.relativeOrderInversionCount != rhs.relativeOrderInversionCount {
            return lhs.relativeOrderInversionCount < rhs.relativeOrderInversionCount
        }
        return lhs.canonicalMoveSignature < rhs.canonicalMoveSignature
    }

    private static func originalOrdering(
        _ lhs: ReplanCohortPlacement,
        _ rhs: ReplanCohortPlacement
    ) -> Bool {
        if lhs.originalInterval.start != rhs.originalInterval.start {
            return lhs.originalInterval.start < rhs.originalInterval.start
        }
        if lhs.originalInterval.end != rhs.originalInterval.end {
            return lhs.originalInterval.end < rhs.originalInterval.end
        }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }

    private static func proposedOrdering(
        _ lhs: ReplanCohortPlacement,
        _ rhs: ReplanCohortPlacement
    ) -> Bool {
        if lhs.proposedInterval.start != rhs.proposedInterval.start {
            return lhs.proposedInterval.start < rhs.proposedInterval.start
        }
        if lhs.proposedInterval.end != rhs.proposedInterval.end {
            return lhs.proposedInterval.end < rhs.proposedInterval.end
        }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }
}
