import Foundation

enum LifeAreaInvariantEvaluator {
    static func evaluate(
        _ snapshot: OperationalRealitySnapshot
    ) -> LifeAreaInvariantStatus {
        let lifeAreaIDs = Set(snapshot.records(.lifeArea).compactMap(\.id))
        var activeProjects: [UUID] = []
        var archivedProjects: [UUID] = []
        var activeRoutines: [UUID] = []
        var archivedRoutines: [UUID] = []
        var broken: [LifeAreaInvariantBrokenReference] = []

        evaluate(
            records: snapshot.records(.project),
            kind: .project,
            knownLifeAreaIDs: lifeAreaIDs,
            active: &activeProjects,
            archived: &archivedProjects,
            broken: &broken
        )
        evaluate(
            records: snapshot.records(.routine),
            kind: .routine,
            knownLifeAreaIDs: lifeAreaIDs,
            active: &activeRoutines,
            archived: &archivedRoutines,
            broken: &broken
        )

        return LifeAreaInvariantStatus(
            activeUnresolvedProjectIDs: activeProjects.sorted(by: uuidOrder),
            archivedUnresolvedProjectIDs: archivedProjects.sorted(by: uuidOrder),
            activeUnresolvedRoutineIDs: activeRoutines.sorted(by: uuidOrder),
            archivedUnresolvedRoutineIDs: archivedRoutines.sorted(by: uuidOrder),
            brokenReferences: broken.sorted(by: brokenReferenceOrder)
        )
    }

    private static func evaluate(
        records: [OperationalBackupRecord],
        kind: LifeAreaInvariantSourceKind,
        knownLifeAreaIDs: Set<UUID>,
        active: inout [UUID],
        archived: inout [UUID],
        broken: inout [LifeAreaInvariantBrokenReference]
    ) {
        for record in records {
            guard let sourceID = record.id else { continue }
            let value = record.payload["lifeAreaID"] ?? .null
            if value.isNull {
                let isArchived = !(record.payload["archivedAt"] ?? .null).isNull
                if isArchived {
                    archived.append(sourceID)
                } else {
                    active.append(sourceID)
                }
                continue
            }

            let lifeAreaID = value.uuidValue
            guard let lifeAreaID, knownLifeAreaIDs.contains(lifeAreaID) else {
                broken.append(LifeAreaInvariantBrokenReference(
                    sourceKind: kind,
                    sourceID: sourceID,
                    missingLifeAreaID: lifeAreaID
                ))
                continue
            }
        }
    }

    private static func uuidOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }

    private static func brokenReferenceOrder(
        _ lhs: LifeAreaInvariantBrokenReference,
        _ rhs: LifeAreaInvariantBrokenReference
    ) -> Bool {
        if lhs.sourceKind.rawValue != rhs.sourceKind.rawValue {
            return lhs.sourceKind.rawValue < rhs.sourceKind.rawValue
        }
        if lhs.sourceID != rhs.sourceID {
            return uuidOrder(lhs.sourceID, rhs.sourceID)
        }
        return (lhs.missingLifeAreaID?.uuidString ?? "")
            < (rhs.missingLifeAreaID?.uuidString ?? "")
    }
}
