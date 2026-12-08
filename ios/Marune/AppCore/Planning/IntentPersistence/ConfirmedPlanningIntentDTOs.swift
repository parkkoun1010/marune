import Foundation

enum ConfirmedPlanningIntentSourceKind: String, CaseIterable, Sendable {
    case lifeArea
    case project
    case projectStep
    case workItem
    case routine
}

enum ConfirmedPlanningIntentScopeKind: String, CaseIterable, Sendable {
    case persistent
    case boundedOverride
}

enum ConfirmedPlanningIntentTargetMode: String, CaseIterable, Sendable {
    case none
    case desired
    case band
}

enum ConfirmedPlanningIntentTargetUnit: String, CaseIterable, Sendable {
    case duration
    case occurrences
}

enum ConfirmedPlanningIntentTargetHorizon: String, CaseIterable, Sendable {
    case daily
    case weekly
    case until
}

enum ConfirmedPlanningIntentOrigin: String, CaseIterable, Sendable {
    case structuredUI
    case iruConfirmed
}

enum PlanningIntentScopeKey: Equatable, Hashable, Sendable {
    case persistent
    case bounded(start: Date, end: Date)
}

struct PlanningIntentLogicalKey: Equatable, Hashable, Sendable {
    let source: CommitmentSource
    let scope: PlanningIntentScopeKey

    var canonicalOrderKey: String {
        let sourceKey: String
        switch source {
        case .lifeArea(let id): sourceKey = "lifeArea:\(id.uuidString.lowercased())"
        case .project(let id): sourceKey = "project:\(id.uuidString.lowercased())"
        case .projectStep(let id): sourceKey = "projectStep:\(id.uuidString.lowercased())"
        case .workItem(let id): sourceKey = "workItem:\(id.uuidString.lowercased())"
        case .routine(let id): sourceKey = "routine:\(id.uuidString.lowercased())"
        case .explicit(let id): sourceKey = "explicit:\(id.uuidString.lowercased())"
        }
        switch scope {
        case .persistent:
            return sourceKey + "|persistent"
        case .bounded(let start, let end):
            return [
                sourceKey,
                "boundedOverride",
                String(start.timeIntervalSinceReferenceDate.bitPattern),
                String(end.timeIntervalSinceReferenceDate.bitPattern),
            ].joined(separator: "|")
        }
    }
}

struct ValidatedConfirmedIntent: Equatable, Hashable, Sendable {
    let intent: ConfirmedCommitmentIntent
    let confirmationOrigin: ConfirmedPlanningIntentOrigin
    let confirmedAt: Date

    init(
        intent: ConfirmedCommitmentIntent,
        confirmationOrigin: ConfirmedPlanningIntentOrigin,
        confirmedAt: Date
    ) throws {
        switch intent.commitmentSource {
        case .lifeArea, .project, .projectStep, .workItem, .routine:
            break
        case .explicit:
            throw ConfirmedIntentStoreError.unsupportedSource
        }
        let intentSource: CommitmentIntentSource
        switch intent.scope {
        case .persistent:
            intentSource = .explicitPersistent
        case .horizonOverride:
            intentSource = .horizonOverride
        }
        let canonicalSource: CommitmentSource
        switch intent.commitmentSource {
        case .projectStep(let id):
            canonicalSource = .workItem(workItemID: id)
        default:
            canonicalSource = intent.commitmentSource
        }
        self.intent = try ConfirmedCommitmentIntent(
            commitmentSource: canonicalSource,
            policy: intent.policy,
            intentSource: intentSource,
            scope: intent.scope
        )
        self.confirmationOrigin = confirmationOrigin
        self.confirmedAt = confirmedAt
    }

    var logicalKey: PlanningIntentLogicalKey {
        let scope: PlanningIntentScopeKey
        switch intent.scope {
        case .persistent:
            scope = .persistent
        case .horizonOverride(let interval):
            scope = .bounded(start: interval.start, end: interval.end)
        }
        return PlanningIntentLogicalKey(
            source: intent.commitmentSource,
            scope: scope
        )
    }
}

enum ConfirmedIntentMutation: Equatable, Hashable, Sendable {
    case upsert(ValidatedConfirmedIntent)
    case clear(PlanningIntentLogicalKey)

    var logicalKey: PlanningIntentLogicalKey {
        switch self {
        case .upsert(let value): value.logicalKey
        case .clear(let key): key
        }
    }
}

struct ConfirmedIntentMutationBatch: Equatable, Hashable, Sendable {
    let mutations: [ConfirmedIntentMutation]

    init(mutations: [ConfirmedIntentMutation]) throws {
        guard !mutations.isEmpty else {
            throw ConfirmedIntentStoreError.emptyBatch
        }
        let keys = mutations.map(\.logicalKey)
        guard Set(keys).count == keys.count else {
            throw ConfirmedIntentStoreError.duplicateMutationKey
        }
        self.mutations = mutations.sorted {
            $0.logicalKey.canonicalOrderKey < $1.logicalKey.canonicalOrderKey
        }
    }
}

struct ConfirmedIntentWriteResult: Equatable, Sendable {
    let inserted: Int
    let updated: Int
    let deleted: Int
    let unchanged: Int

    var semanticChangeOccurred: Bool {
        inserted > 0 || updated > 0 || deleted > 0
    }
}

enum ConfirmedIntentStoreError: Error, Equatable, Sendable {
    case emptyBatch
    case duplicateMutationKey
    case unsupportedSource
    case sourceUnavailable(CommitmentSource)
    case invalidPersistedIntent(UUID)
    case duplicatePersistedIntent(PlanningIntentLogicalKey)
    case stale(expected: PlanningRevision, current: PlanningRevision)
    case postconditionFailed
    case atomicWriteFailed
}

protocol ConfirmedPlanningIntentStoring: Sendable {
    func confirm(
        batch: ConfirmedIntentMutationBatch,
        basedOnRevision: PlanningRevision,
        revisionScope: PlanningRevisionScope
    ) async throws -> ConfirmedIntentWriteResult
}

struct ConfirmedIntentConfirmationDraft: Equatable, Sendable {
    let intents: [ConfirmedCommitmentIntent]
    /// Stored rows to remove in the same confirmation, as the weekly list's 기본으로 does (step 1
    /// S4). A draft may hold clears alone.
    let clears: [PlanningIntentLogicalKey]
    let origin: ConfirmedPlanningIntentOrigin
    let confirmedAt: Date
    let basedOnRevision: PlanningRevision
    let revisionScope: PlanningRevisionScope

    init(
        intents: [ConfirmedCommitmentIntent],
        clears: [PlanningIntentLogicalKey] = [],
        origin: ConfirmedPlanningIntentOrigin,
        confirmedAt: Date,
        basedOnRevision: PlanningRevision,
        revisionScope: PlanningRevisionScope
    ) throws {
        guard !intents.isEmpty || !clears.isEmpty else {
            throw ConfirmedIntentStoreError.emptyBatch
        }
        self.intents = intents
        self.clears = clears
        self.origin = origin
        self.confirmedAt = confirmedAt
        self.basedOnRevision = basedOnRevision
        self.revisionScope = revisionScope
    }
}

protocol IntentConfirming: Sendable {
    func confirm(
        draft: ConfirmedIntentConfirmationDraft
    ) async throws -> ConfirmedIntentWriteResult
}

struct IntentConfirmationService: IntentConfirming, Sendable {
    private let store: any ConfirmedPlanningIntentStoring

    init(store: any ConfirmedPlanningIntentStoring) {
        self.store = store
    }

    func confirm(
        draft: ConfirmedIntentConfirmationDraft
    ) async throws -> ConfirmedIntentWriteResult {
        let mutations = try draft.intents.map { intent in
            ConfirmedIntentMutation.upsert(try ValidatedConfirmedIntent(
                intent: intent,
                confirmationOrigin: draft.origin,
                confirmedAt: draft.confirmedAt
            ))
        } + draft.clears.map(ConfirmedIntentMutation.clear)
        return try await store.confirm(
            batch: ConfirmedIntentMutationBatch(mutations: mutations),
            basedOnRevision: draft.basedOnRevision,
            revisionScope: draft.revisionScope
        )
    }
}
