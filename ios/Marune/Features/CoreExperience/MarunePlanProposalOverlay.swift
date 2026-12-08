import Foundation

enum MarunePlanProposalOverlayLoadResult: Equatable, Sendable {
    case proposal(ProposalReviewViewData)
    case requiresChoice
    case unavailable
}

struct MarunePlanProposalOverlayDataSource: Sendable {
    let load: @Sendable (PlanningRequest) async throws -> MarunePlanProposalOverlayLoadResult

    init(
        load: @escaping @Sendable (
            PlanningRequest
        ) async throws -> MarunePlanProposalOverlayLoadResult
    ) {
        self.load = load
    }

    init(planningDataSource: PlanningCommandDataSource) {
        load = { request in
            let loaded = try await planningDataSource.load(request)
            let outcome = try await planningDataSource.plan(request)
            guard case .proposals(let ranked) = outcome else { return .unavailable }
            guard let proposal = ranked.primary else { return .requiresChoice }
            guard proposal.validation == .valid,
                  let proposalScope = proposal.revisionScope else {
                return .unavailable
            }

            // Re-read through the existing planning boundary. A proposal is
            // presentationally eligible only while its exact revision/scope is
            // still the current Reality. Apply performs its own authoritative
            // freshness validation later.
            let current = try await planningDataSource.load(request)
            guard current.build.context.revision == proposal.revision,
                  current.build.scope == proposalScope,
                  current.build.context.revision == loaded.build.context.revision,
                  current.build.scope == loaded.build.scope else {
                return .unavailable
            }
            let session = PlanningCommandSession(
                loaded: current,
                confirmedIntents: current.build.snapshot.intentInputs
            )
            return .proposal(
                PlanningCommandPresentationMapper().proposal(
                    proposal,
                    session: session
                )
            )
        }
    }
}
