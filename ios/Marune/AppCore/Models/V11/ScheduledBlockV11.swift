import Foundation
import SwiftData

extension MaruneSchemaV11 {
    @Model
    final class ScheduledBlock {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var location: String?
        var kindRaw: String = ScheduledBlockKind.fallback.rawValue
        var planStateRaw: String = ScheduledPlanState.fallback.rawValue
        var constraintRaw: String = ScheduleConstraint.fallback.rawValue
        var timeSemanticsRaw: String = ScheduleTimeSemantics.fallback.rawValue
        var availabilityRaw: String = ScheduleAvailability.fallback.rawValue
        var approvalSourceRaw: String = ScheduleApprovalSource.fallback.rawValue
        var plannedStart: Date = Date()
        var plannedEnd: Date = Date()
        var estimatedMinutes: Int?
        var timeZoneIdentifier: String?
        var isAllDay: Bool = false
        var allDayStartDateKey: String?
        var allDayEndDateKey: String?
        var deadline: Date?
        var earliestStart: Date?
        var latestEnd: Date?
        var isUserLocked: Bool = false
        var blocksPlanning: Bool = true
        var approvedAt: Date?
        var cancelledAt: Date?
        var supersededAt: Date?
        var supersededByBlockID: UUID?
        /// A `ScheduledBlockCancellationReason` raw value, or nil (U1, 2026-12-05).
        var cancellationReasonRaw: String?
        /// The block that pushed this one out, by ID, as `supersededByBlockID` names its successor.
        var pushedOutByBlockID: UUID?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var lifeArea: LifeArea?
        var activityCategory: ActivityCategory?

        @Relationship(deleteRule: .cascade, inverse: \ExternalEventLink.scheduledBlock)
        var externalEventLink: ExternalEventLink?

        @Relationship(deleteRule: .cascade, inverse: \RoutineOccurrence.scheduledBlock)
        var routineOccurrence: RoutineOccurrence?

        @Relationship(deleteRule: .cascade, inverse: \ProjectWorkBlock.scheduledBlock)
        var projectWorkBlock: ProjectWorkBlock?

        @Relationship(deleteRule: .nullify, inverse: \ExecutionRecord.scheduledBlock)
        var executionRecords: [ExecutionRecord]?

        var kind: ScheduledBlockKind {
            get { ScheduledBlockKind(rawValue: kindRaw) ?? .fallback }
            set { kindRaw = newValue.rawValue }
        }

        var planState: ScheduledPlanState {
            get { ScheduledPlanState(rawValue: planStateRaw) ?? .fallback }
            set { planStateRaw = newValue.rawValue }
        }

        var constraint: ScheduleConstraint {
            get { ScheduleConstraint(rawValue: constraintRaw) ?? .fallback }
            set { constraintRaw = newValue.rawValue }
        }

        var timeSemantics: ScheduleTimeSemantics {
            get { ScheduleTimeSemantics(rawValue: timeSemanticsRaw) ?? .fallback }
            set { timeSemanticsRaw = newValue.rawValue }
        }

        var availability: ScheduleAvailability {
            get { ScheduleAvailability(rawValue: availabilityRaw) ?? .fallback }
            set { availabilityRaw = newValue.rawValue }
        }

        var approvalSource: ScheduleApprovalSource {
            get { ScheduleApprovalSource(rawValue: approvalSourceRaw) ?? .fallback }
            set { approvalSourceRaw = newValue.rawValue }
        }

        /// Historical source snapshots on `ProjectWorkBlock` are audit evidence,
        /// except the name, which follows a rename (2026-11-27). Live planning and
        /// execution, however, must follow the WorkItem's current owner after a reparent.
        var semanticLifeArea: LifeArea? {
            if kind == .projectStepWork,
               let workItem = projectWorkBlock?.workItem {
                return workItem.effectiveLifeArea
            }
            return lifeArea
        }

        var semanticProjectID: UUID? {
            if kind == .projectStepWork,
               let workItem = projectWorkBlock?.workItem {
                return workItem.project?.id
            }
            return projectWorkBlock?.projectIDSnapshot
        }

        var semanticWorkItemID: UUID? {
            projectWorkBlock?.workItem?.id
                ?? projectWorkBlock?.workItemIDSnapshot
        }

        init(
            id: UUID = UUID(),
            title: String,
            notes: String? = nil,
            location: String? = nil,
            kind: ScheduledBlockKind = .maruneFixed,
            planState: ScheduledPlanState = .planned,
            constraint: ScheduleConstraint = .flexible,
            timeSemantics: ScheduleTimeSemantics = .absolute,
            availability: ScheduleAvailability = .unknown,
            approvalSource: ScheduleApprovalSource = .directUser,
            plannedStart: Date,
            plannedEnd: Date,
            estimatedMinutes: Int? = nil,
            timeZoneIdentifier: String? = nil,
            isAllDay: Bool = false,
            allDayStartDateKey: String? = nil,
            allDayEndDateKey: String? = nil,
            deadline: Date? = nil,
            earliestStart: Date? = nil,
            latestEnd: Date? = nil,
            isUserLocked: Bool = false,
            blocksPlanning: Bool = true,
            approvedAt: Date? = nil,
            cancelledAt: Date? = nil,
            supersededAt: Date? = nil,
            supersededByBlockID: UUID? = nil,
            lifeArea: LifeArea? = nil,
            activityCategory: ActivityCategory? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.title = title
            self.notes = notes
            self.location = location
            self.kindRaw = kind.rawValue
            self.planStateRaw = planState.rawValue
            self.constraintRaw = constraint.rawValue
            self.timeSemanticsRaw = timeSemantics.rawValue
            self.availabilityRaw = availability.rawValue
            self.approvalSourceRaw = approvalSource.rawValue
            self.plannedStart = plannedStart
            self.plannedEnd = plannedEnd
            self.estimatedMinutes = estimatedMinutes
            self.timeZoneIdentifier = timeZoneIdentifier
            self.isAllDay = isAllDay
            self.allDayStartDateKey = allDayStartDateKey
            self.allDayEndDateKey = allDayEndDateKey
            self.deadline = deadline
            self.earliestStart = earliestStart
            self.latestEnd = latestEnd
            self.isUserLocked = isUserLocked
            self.blocksPlanning = blocksPlanning
            self.approvedAt = approvedAt
            self.cancelledAt = cancelledAt
            self.supersededAt = supersededAt
            self.supersededByBlockID = supersededByBlockID
            self.lifeArea = lifeArea
            self.activityCategory = activityCategory
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
