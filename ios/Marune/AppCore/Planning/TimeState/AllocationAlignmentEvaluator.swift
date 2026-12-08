struct AllocationAlignmentEvaluator: Sendable {
    /// ResolvedCommitment coverage is Phase 6B's source of truth. This evaluator
    /// does not re-read intent, recompute horizons, or manufacture zero coverage.
    func evaluate(
        commitments: [ResolvedCommitment]
    ) throws -> AllocationAlignment {
        try AllocationAlignment(commitments: commitments.map {
            try CommitmentAlignment(resolvedCommitment: $0)
        })
    }
}
