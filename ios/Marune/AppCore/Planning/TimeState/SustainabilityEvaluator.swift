import Foundation

struct SustainabilityEvaluator: Sendable {
    /// Production evaluation uses only structured evidence already present in
    /// the immutable snapshot. It does not infer fatigue from execution misses,
    /// overruns, blockers, sleep guesses, or an absence of evidence.
    func evaluate(snapshot: PlanningSnapshot) -> SustainabilityState {
        evaluate(observations: observations(from: snapshot))
    }

    /// Pure boundary for already-confirmed user-state evidence. Creating these
    /// observations from natural language or persistence is deferred beyond 6D.
    func evaluate(
        observations: [SustainabilityObservation]
    ) -> SustainabilityState {
        let candidates = observations.map(Candidate.init)
            .sorted(by: Self.candidateOrder)
        guard let selected = candidates.first else {
            return SustainabilityState(
                level: .unknown,
                evidence: [.insufficientEvidence],
                confidence: .low
            )
        }
        return SustainabilityState(
            level: selected.level,
            evidence: candidates.map(\.evidence),
            confidence: selected.confidence
        )
    }

    private func observations(
        from snapshot: PlanningSnapshot
    ) -> [SustainabilityObservation] {
        snapshot.scheduledBlocks.compactMap { block in
            guard block.kind == .recovery,
                  block.planState == .planned,
                  block.plannedStart <= snapshot.capturedAt,
                  snapshot.capturedAt < block.plannedEnd else {
                return nil
            }
            return SustainabilityObservation(
                observedAt: snapshot.capturedAt,
                source: .activeRecoveryBlock(blockID: block.id)
            )
        }
    }

    private static func candidateOrder(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.provenanceRank != rhs.provenanceRank {
            return lhs.provenanceRank > rhs.provenanceRank
        }
        if lhs.observedAt != rhs.observedAt {
            return lhs.observedAt > rhs.observedAt
        }
        if lhs.severityRank != rhs.severityRank {
            return lhs.severityRank > rhs.severityRank
        }
        return lhs.stableID < rhs.stableID
    }
}

private struct Candidate {
    let observedAt: Date
    let level: SustainabilityLevel
    let evidence: SustainabilityEvidence
    let confidence: EstimateConfidence
    let provenanceRank: Int
    let severityRank: Int
    let stableID: String

    init(_ observation: SustainabilityObservation) {
        observedAt = observation.observedAt
        switch observation.source {
        case .explicitUserReport(let reportID, let level):
            self.level = level
            evidence = .explicitUserReport(
                reportID: reportID,
                level: level,
                observedAt: observation.observedAt
            )
            confidence = .high
            provenanceRank = 2
            stableID = "user-report:\(reportID.uuidString.lowercased())"
        case .activeRecoveryBlock(let blockID):
            level = .recoveryNeeded
            evidence = .activeRecoveryBlock(
                blockID: blockID,
                observedAt: observation.observedAt
            )
            confidence = .medium
            provenanceRank = 1
            stableID = "recovery-block:\(blockID.uuidString.lowercased())"
        }
        switch level {
        case .unknown: severityRank = 0
        case .stable: severityRank = 1
        case .strained: severityRank = 2
        case .recoveryNeeded: severityRank = 3
        }
    }
}
