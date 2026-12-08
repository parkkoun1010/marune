import Foundation
import SwiftData

/// What a new 일정 does to the plans under it once the user has a usual week (USUAL_WEEK_PLAN §2.2).
struct UsualWeekScheduleOverlap: Equatable, Sendable {
    /// Flexible Marune plans that have not started and have no record: pushed out in the same save.
    let pushOut: [UUID]
    /// Plans the user pinned or placed: asked about, 빼기 or 그대로 두기 (§6 Q5).
    let pinned: [UUID]
}

enum UsualWeekScheduleSubmission: Equatable, Sendable {
    case saved(DirectAddScheduleReceipt, pushedOut: [UUID])
    /// A question first: the 보호 일정 the 일정 stands over, the pinned plans, or both.
    case review(lifeFrames: DirectScheduleConflictReview?, overlap: UsualWeekScheduleOverlap)
}

// MVP (submission 2026-12-08): only + 일정's save takes this path. A drag, a resize, a duplicate, a time typed in a
// block's detail, and an Apple copy keep today's rules until U2.
extension ScheduleStoreActor {
    /// Whether the user has a usual week, in any period: + 일정 then pushes out the plans it covers.
    func hasUsualWeek() throws -> Bool {
        try !usualWeekSlots().isEmpty
    }

    /// The plans an 일정 at `schedule` covers, sorted by time. A started plan or one with a record stays beside it; an
    /// 일정, an Apple copy, or a life block under it refuses it, as before.
    func usualWeekScheduleOverlap(_ schedule: DirectScheduleWriteValues, at date: Date) throws -> UsualWeekScheduleOverlap {
        let start = schedule.plannedStart, end = schedule.plannedEnd
        let blocks = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.plannedStart < end && $0.plannedEnd > start }
        ))
        .filter { $0.planState == .planned && !$0.isAllDay && $0.blocksPlanning }
        .sorted { ($0.plannedStart, $0.id.uuidString) < ($1.plannedStart, $1.id.uuidString) }
        var pushOut: [UUID] = [], pinned: [UUID] = []
        for block in blocks {
            let isPlan = [.routineOccurrence, .projectStepWork, .flexibleWork].contains(block.kind) && !Self.isEvent(block)
            guard isPlan else { throw DirectAddMutationError.scheduleConflict(.exactReality) }
            if block.plannedStart < date || !(block.executionRecords ?? []).isEmpty { continue }
            if block.approvalSource == .planningProposal, block.constraint == .flexible, !block.isUserLocked {
                pushOut.append(block.id)
            } else {
                pinned.append(block.id)
            }
        }
        return UsualWeekScheduleOverlap(pushOut: pushOut, pinned: pinned)
    }

    /// + 일정 with a usual week: saved at once, pushing out the flexible plans it covers, unless a 보호 일정 or a pinned
    /// plan asks first.
    func submitDirectScheduleOverUsualWeek(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> UsualWeekScheduleSubmission {
        let lifeFrames = try directScheduleReview(
            schedule, conflictContext: conflictContext, calendar: calendar, overlapRule: .allow
        )
        let overlap = try usualWeekScheduleOverlap(schedule, at: date)
        if lifeFrames != nil || !overlap.pinned.isEmpty {
            return .review(lifeFrames: lifeFrames, overlap: overlap)
        }
        let receipt = try createDirectScheduledWorkItemAfterValidation(
            workItem: values, schedule: schedule, pushingOut: overlap.pushOut, at: date
        )
        return .saved(receipt, pushedOut: overlap.pushOut)
    }

    /// The answer to that question: the 일정 is saved and the flexible plans pushed out, with the pinned ones too
    /// when the user chose 빼기. Anything that changed since the question refuses it.
    func confirmDirectScheduleOverUsualWeek(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        lifeFrames: DirectScheduleConflictReview?,
        overlap: UsualWeekScheduleOverlap,
        removesPinned: Bool,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> (receipt: DirectAddScheduleReceipt, pushedOut: [UUID]) {
        if let lifeFrames {
            try validateRealityConfirmation(
                schedule, review: lifeFrames, conflictContext: conflictContext, calendar: calendar, overlapRule: .allow
            )
        } else {
            guard try directSchedulePersistenceSnapshot(scope: conflictContext.revisionScope).revision
                    == conflictContext.persistenceRevision else {
                throw DirectAddMutationError.staleRealityReview
            }
        }
        guard try usualWeekScheduleOverlap(schedule, at: date) == overlap else {
            throw DirectAddMutationError.staleRealityReview
        }
        let pushing = overlap.pushOut + (removesPinned ? overlap.pinned : [])
        let receipt = try createDirectScheduledWorkItemAfterValidation(
            workItem: values, schedule: schedule, pushingOut: pushing, at: date
        )
        return (receipt, pushing)
    }

    /// Marks `ids` pushed out by the block `pusher`, inside the save that makes it.
    func pushOutPlans(_ ids: [UUID], by pusher: UUID, at date: Date) throws -> [ScheduledBlock] {
        try ids.map { id in
            guard let block = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
                predicate: #Predicate<ScheduledBlock> { $0.id == id }
            )).first, block.planState == .planned else {
                throw DirectAddMutationError.staleRealityReview
            }
            cancel(block, .pushedOut, at: date)
            block.pushedOutByBlockID = pusher
            return block
        }
    }

    /// The 6-second 되돌리기 after + 일정: the 일정 goes as a delete takes it, and the plans it pushed out come back.
    func undoDirectSchedule(blockID: UUID, at date: Date) throws {
        let block = try fetchBlock(id: blockID)
        _ = try cancelBlock(id: blockID, expectedUpdatedAt: block.updatedAt, at: date)
    }

    /// Plans an 일정 pushed out come back when it is deleted before they start (§1.5), unless something else now stands
    /// at their time. The calendar's delete and + 일정's 되돌리기 reach this; a move off them does not yet.
    func restorePlansPushedOut(by pusher: ScheduledBlock, at date: Date) throws -> [PlanningTrustManualScheduleMutation] {
        let pusherID = pusher.id
        let pushed = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.pushedOutByBlockID == pusherID }
        ))
        .filter {
            $0.planState == .cancelled && $0.plannedStart > date
                && $0.cancellationReasonRaw == ScheduledBlockCancellationReason.pushedOut.rawValue
        }
        .sorted { ($0.plannedStart, $0.id.uuidString) < ($1.plannedStart, $1.id.uuidString) }
        var mutations: [PlanningTrustManualScheduleMutation] = []
        for block in pushed {
            let start = block.plannedStart, end = block.plannedEnd, id = block.id
            let standing = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
                predicate: #Predicate<ScheduledBlock> { $0.plannedStart < end && $0.plannedEnd > start }
            )).contains {
                $0.id != id && $0.id != pusherID && $0.planState == .planned && !$0.isAllDay && $0.blocksPlanning
            }
            guard !standing else { continue }
            restore(block, at: date)
            mutations.append(usualWeekMutation(.restore, block, before: nil, after: PlanningTrustInterval(start: start, end: end)))
        }
        return mutations
    }
}
