import Foundation

/// The five words an item's week is set with (DECISIONS 2026-11-24 rule 4): 반드시, 집중, 유지,
/// 여유, and 쉼. A project says 보류 where a routine and a task say 쉼; planning reads both as
/// `.rest` (박건, 2026-11-25). Time is shared out in this order, and 최소 is an amount within
/// 집중 or 유지, not a level of its own (rule 3).
enum PlanningLevel: String, CaseIterable, Equatable, Hashable, Sendable {
    case required
    case focus
    case maintain
    case optional
    case rest

    /// The strength and role the level plans at: the pairs First Run's emphasis and
    /// `ConfirmedIntentSemanticContract` already use. 쉼 plans nothing.
    var commitment: CommitmentLevelPolicy? {
        switch self {
        case .required: CommitmentLevelPolicy(strength: .required, role: .focus)
        case .focus: CommitmentLevelPolicy(strength: .intended, role: .focus)
        case .maintain: CommitmentLevelPolicy(strength: .intended, role: .maintain)
        case .optional: CommitmentLevelPolicy(strength: .optional, role: .maintain)
        case .rest: nil
        }
    }

    /// The level of a stored strength and role. A row with no role sets an amount, not a level.
    init?(strength: CommitmentStrength, role: CommitmentRole) {
        switch (strength, role) {
        case (_, .unspecified): return nil
        case (.required, _): self = .required
        case (.intended, .focus): self = .focus
        case (.intended, .maintain): self = .maintain
        case (.optional, _): self = .optional
        }
    }

    /// A routine's pace as its level: 집중, 유지, and 쉬는 중 as 쉼.
    init(pace: PaceState) {
        switch pace {
        case .frontline: self = .focus
        case .maintenance: self = .maintain
        case .dormant: self = .rest
        }
    }

    /// A project's 분류 as its level. 보류 is 쉼, and so is 완료, which is no part of a week.
    init(classification: ProjectClassification) {
        switch classification {
        case .focus: self = .focus
        case .maintenance: self = .maintain
        case .onHold, .completed: self = .rest
        }
    }

    /// The pace a routine at this level is stored with (plan §1.2), so 관리 › 루틴 keeps its groups:
    /// 반드시 and 집중 `frontline`, 유지 and 여유 `maintenance`, 쉼 `dormant`.
    var routinePace: PaceState {
        switch self {
        case .required, .focus: .frontline
        case .maintain, .optional: .maintenance
        case .rest: .dormant
        }
    }
}

struct CommitmentLevelPolicy: Equatable, Hashable, Sendable {
    let strength: CommitmentStrength
    let role: CommitmentRole
}
