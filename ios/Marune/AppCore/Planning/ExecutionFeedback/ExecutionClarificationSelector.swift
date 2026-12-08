import Foundation

struct ExecutionClarificationSelection: Equatable, Sendable {
    let need: ExecutionClarificationNeed
    let observation: PlanExecutionObservation
    let observationFingerprint: ExecutionObservationFingerprint
    let authoritativeDuration: PlanningDuration?
}

struct ExecutionClarificationSelector: Sendable {
    func select(
        from needs: [ExecutionClarificationNeed],
        evaluation: ExecutionFeedbackEvaluation
    ) throws -> ExecutionClarificationSelection? {
        let commitments = Dictionary(uniqueKeysWithValues:
            evaluation.build.context.commitments.map { ($0.id, $0) }
        )
        let observations = Dictionary(uniqueKeysWithValues:
            evaluation.observations.observations.map { ($0.scheduledBlockID, $0) }
        )
        let selected = needs.sorted { lhs, rhs in
            let left = safetyKey(lhs, commitments: commitments, observations: observations)
            let right = safetyKey(rhs, commitments: commitments, observations: observations)
            return left.lexicographicallyPrecedes(right)
        }.first
        guard let selected else { return nil }
        guard let observation = observations[selected.scheduledBlockID] else {
            throw ExecutionOutcomeConfirmationError.targetObservationMissing(
                selected.scheduledBlockID
            )
        }
        return ExecutionClarificationSelection(
            need: selected,
            observation: observation,
            observationFingerprint: ExecutionObservationFingerprintGenerator.make(
                observation: observation
            ),
            authoritativeDuration: observation.duration?.observed
        )
    }

    private func safetyKey(
        _ need: ExecutionClarificationNeed,
        commitments: [CommitmentID: ResolvedCommitment],
        observations: [UUID: PlanExecutionObservation]
    ) -> [String] {
        let commitment = need.commitmentID.flatMap { commitments[$0] }
        let safety: Int
        if commitment?.policy.strength == .required {
            safety = 0
        } else if commitment?.policy.allocationTarget.minimum != nil {
            safety = 1
        } else {
            safety = 2
        }
        let boundary = observations[need.scheduledBlockID]?.plannedInterval.end
            .timeIntervalSinceReferenceDate ?? .greatestFiniteMagnitude
        return [
            String(safety), String(format: "%020.3f", boundary),
            need.scheduledBlockID.uuidString.lowercased(), need.kind.rawValue,
        ]
    }
}
