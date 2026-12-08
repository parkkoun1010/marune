import Foundation

struct IruIntentCatalogItem: Identifiable, Equatable, Hashable, Sendable {
    let source: CommitmentSource
    let title: String
    let currentPolicy: CommitmentPolicy

    var id: String {
        switch source {
        case .lifeArea(let value): "lifeArea:\(value.uuidString.lowercased())"
        case .project(let value): "project:\(value.uuidString.lowercased())"
        case .projectStep(let value): "projectStep:\(value.uuidString.lowercased())"
        case .workItem(let value): "workItem:\(value.uuidString.lowercased())"
        case .routine(let value): "routine:\(value.uuidString.lowercased())"
        case .explicit(let value): "explicit:\(value.uuidString.lowercased())"
        }
    }
}

struct IruIntentDraftItem: Identifiable, Equatable, Hashable, Sendable {
    let source: CommitmentSource
    let title: String
    let policy: CommitmentPolicy

    var id: String {
        switch source {
        case .lifeArea(let value): "lifeArea:\(value.uuidString.lowercased())"
        case .project(let value): "project:\(value.uuidString.lowercased())"
        case .projectStep(let value): "projectStep:\(value.uuidString.lowercased())"
        case .workItem(let value): "workItem:\(value.uuidString.lowercased())"
        case .routine(let value): "routine:\(value.uuidString.lowercased())"
        case .explicit(let value): "explicit:\(value.uuidString.lowercased())"
        }
    }
}

struct IruIntentDraft: Equatable, Hashable, Sendable {
    let originalText: String
    let items: [IruIntentDraftItem]

    init(originalText: String, items: [IruIntentDraftItem]) throws {
        let ordered = items.sorted { $0.id < $1.id }
        guard !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !ordered.isEmpty,
              Set(ordered.map(\.id)).count == ordered.count else {
            throw PlanningError.invalidRequest
        }
        self.originalText = originalText
        self.items = ordered
    }
}

struct IruClarification: Equatable, Hashable, Sendable {
    let originalText: String
    let question: String
    let candidateSources: [CommitmentSource]
}

enum ProposalAdjustmentStrength: String, Equatable, Hashable, Sendable {
    case preferred
    case required
}

enum ProposalAdjustmentDraft: Equatable, Hashable, Sendable {
    case replanDirection(commitmentSource: CommitmentSource)
    case preferWindow(
        workItemID: WorkItemID,
        interval: PlanningTimeInterval,
        strength: ProposalAdjustmentStrength
    )
    case keepExistingBlock(blockID: UUID)
}

enum IruIntentInterpretation: Equatable, Hashable, Sendable {
    case weeklyDirection(IruIntentDraft)
    case proposalAdjustment(ProposalAdjustmentDraft)
    case planningRequest
    case clarificationNeeded(IruClarification)
}

struct IruIntentInterpretationRequest: Equatable, Hashable, Sendable {
    let text: String
    let catalog: [IruIntentCatalogItem]
    let horizon: DateInterval
}

protocol IruIntentInterpreting: Sendable {
    func interpret(
        _ request: IruIntentInterpretationRequest
    ) async -> IruIntentInterpretation
}

struct IruIntentConfirmation: Sendable {
    func confirm(
        _ draft: IruIntentDraft,
        horizon: DateInterval
    ) throws -> [ConfirmedCommitmentIntent] {
        guard horizon.start < horizon.end else {
            throw PlanningError.invalidSnapshotHorizon
        }
        return try draft.items.map { item in
            try ConfirmedCommitmentIntent(
                commitmentSource: item.source,
                policy: item.policy,
                intentSource: .iruConfirmed,
                scope: .horizonOverride(horizon)
            )
        }.sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
    }
}

struct StructuredIntentDraftBuilder: Sendable {
    func make(
        source: CommitmentSource,
        title: String,
        strength: CommitmentStrength,
        role: CommitmentRole,
        target: AllocationTargetIntent,
        originalText: String = "직접 설정한 이번 주 방향"
    ) throws -> IruIntentDraft {
        try IruIntentDraft(
            originalText: originalText,
            items: [IruIntentDraftItem(
                source: source,
                title: title,
                policy: CommitmentPolicy(
                    strength: strength,
                    role: role,
                    horizon: .weekly,
                    allocationTarget: target
                )
            )]
        )
    }
}
