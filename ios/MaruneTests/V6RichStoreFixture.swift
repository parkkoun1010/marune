import Foundation
import SwiftData
@testable import Marune

/// A V6 store written with the frozen `MaruneSchemaV6` types: both WorkItem shapes, blocks in every
/// plan state, execution, Trust, an intent, and a recurring pattern. The golden V6 records in
/// `V6GoldenSnapshot` were captured from it with the V6 build, and the V7 migration tests write it
/// to disk as the store they migrate.
enum V6RichStoreFixture {
    static let now = Date(timeIntervalSince1970: 1_794_960_000)

    struct IDs {
        let studyAreaID: UUID
        let healthAreaID: UUID
        let archivedAreaID: UUID
        let readingCategoryID: UUID
        let archivedCategoryID: UUID
        let exerciseCategoryID: UUID
        let projectID: UUID
        let finishedProjectID: UUID
        let stepID: UUID
        let completedStepID: UUID
        let finishedProjectStepID: UUID
        let taskID: UUID
        let excludedTaskID: UUID
        let completedTaskID: UUID
        let routineID: UUID
        let stepBlockID: UUID
        let supersededStepBlockID: UUID
        let taskBlockID: UUID
        let routineBlockID: UUID
        let cancelledRoutineBlockID: UUID
        let fixedBlockID: UUID
        let appleBlockID: UUID
        let openTimerBlockID: UUID?
        let deletedRoutineBlockID: UUID?
    }

    static func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }

    /// `includeOpenTimer` adds a running timer, which a portable backup refuses.
    /// `includeDeletedRoutineOccurrence` adds an occurrence whose routine was permanently deleted:
    /// the app produces that state, and the integrity check calls it blocking.
    @discardableResult
    static func seed(
        into context: ModelContext,
        includeOpenTimer: Bool = false,
        includeDeletedRoutineOccurrence: Bool = false
    ) throws -> IDs {
        let later = now.addingTimeInterval(3_600)
        let tomorrow = now.addingTimeInterval(86_400)
        let lastWeek = now.addingTimeInterval(-6 * 86_400)

        let study = MaruneSchemaV6.LifeArea(
            id: uuid(1), name: "학업", sortOrder: 0, symbolName: "graduationcap", createdAt: now
        )
        let health = MaruneSchemaV6.LifeArea(
            id: uuid(2), name: "건강", sortOrder: 1, symbolName: "heart", createdAt: now
        )
        let archivedArea = MaruneSchemaV6.LifeArea(
            id: uuid(3), name: "예전 카테고리", sortOrder: 0, createdAt: now,
            updatedAt: later, archivedAt: later
        )
        let reading = MaruneSchemaV6.ActivityCategory(
            id: uuid(11), name: "독서", sortOrder: 0, lifeArea: study, createdAt: now
        )
        let archivedCategory = MaruneSchemaV6.ActivityCategory(
            id: uuid(12), name: "발표 준비", sortOrder: 1, lifeArea: study, createdAt: now,
            updatedAt: later, archivedAt: later
        )
        let exercise = MaruneSchemaV6.ActivityCategory(
            id: uuid(13), name: "운동", sortOrder: 0, lifeArea: health, createdAt: now
        )

        let project = MaruneSchemaV6.Project(
            id: uuid(21), title: "졸업 프로젝트", notes: "메모", outcome: "발표",
            completionCriteria: "제출", deadline: now.addingTimeInterval(30 * 86_400),
            status: .active, paceState: .frontline, sortOrder: 0, lifeArea: study, createdAt: now
        )
        let finishedProject = MaruneSchemaV6.Project(
            id: uuid(22), title: "끝난 프로젝트", status: .completed, paceState: .maintenance,
            sortOrder: 0, lifeArea: study, createdAt: now, updatedAt: later
        )
        let step = MaruneSchemaV6.WorkItem(
            id: uuid(31), title: "발표 자료", notes: "슬라이드", status: .inProgress,
            estimatedMinutes: 90, isCritical: true, sortOrder: 0,
            deadline: try .dateOnly(localDateKey: "2026-12-01", timeZoneIdentifier: "Asia/Seoul"),
            project: project, createdAt: now
        )
        let completedStep = MaruneSchemaV6.WorkItem(
            id: uuid(32), title: "초안", status: .completed, estimatedMinutes: 60, sortOrder: 1,
            completedAt: later, project: project, createdAt: now, updatedAt: later
        )
        let finishedProjectStep = MaruneSchemaV6.WorkItem(
            id: uuid(33), title: "정리", status: .completed, sortOrder: 0, completedAt: later,
            project: finishedProject, createdAt: now, updatedAt: later
        )
        let task = MaruneSchemaV6.WorkItem(
            id: uuid(41), title: "검진 예약", status: .notStarted, estimatedMinutes: 30, sortOrder: 0,
            deadline: .exactDateTime(now.addingTimeInterval(7 * 86_400)),
            standaloneLifeArea: health, createdAt: now
        )
        let excludedTask = MaruneSchemaV6.WorkItem(
            id: uuid(42), title: "지원서", status: .excluded, sortOrder: 0,
            standaloneLifeArea: study, createdAt: now, updatedAt: later
        )
        let completedTask = MaruneSchemaV6.WorkItem(
            id: uuid(43), title: "책 반납", status: .completed, sortOrder: 1, completedAt: later,
            standaloneLifeArea: study, createdAt: now, updatedAt: later
        )
        let routine = MaruneSchemaV6.Routine(
            id: uuid(51), title: "아침 운동", paceState: .maintenance, normalMinutes: 30,
            reducedMinutes: 20, minimumMinutes: 10, targetOccurrencesPerWeek: 3, sortOrder: 0,
            lifeArea: health, activityCategory: exercise, createdAt: now
        )

        func block(
            _ id: Int,
            _ title: String,
            kind: ScheduledBlockKind,
            planState: ScheduledPlanState = .planned,
            constraint: ScheduleConstraint = .flexible,
            approvalSource: ScheduleApprovalSource = .planningProposal,
            start: Date,
            minutes: Int,
            locked: Bool = false,
            lifeArea: MaruneSchemaV6.LifeArea?,
            category: MaruneSchemaV6.ActivityCategory? = nil,
            cancelledAt: Date? = nil,
            supersededAt: Date? = nil,
            supersededBy: UUID? = nil
        ) -> MaruneSchemaV6.ScheduledBlock {
            MaruneSchemaV6.ScheduledBlock(
                id: uuid(id), title: title, kind: kind, planState: planState,
                constraint: constraint, timeSemantics: .absolute, availability: .busy,
                approvalSource: approvalSource, plannedStart: start,
                plannedEnd: start.addingTimeInterval(Double(minutes) * 60),
                estimatedMinutes: minutes, timeZoneIdentifier: "Asia/Seoul",
                isUserLocked: locked, approvedAt: now, cancelledAt: cancelledAt,
                supersededAt: supersededAt, supersededByBlockID: supersededBy,
                lifeArea: lifeArea, activityCategory: category, createdAt: now,
                updatedAt: cancelledAt ?? supersededAt ?? now
            )
        }

        let stepBlock = block(61, "발표 자료", kind: .projectStepWork, start: tomorrow, minutes: 90,
                              lifeArea: study)
        let supersededStepBlock = block(
            62, "발표 자료", kind: .projectStepWork, planState: .superseded,
            start: tomorrow.addingTimeInterval(-7_200), minutes: 90, lifeArea: study,
            supersededAt: later, supersededBy: stepBlock.id
        )
        let taskBlock = block(
            63, "검진 예약", kind: .projectStepWork, constraint: .hard, approvalSource: .directUser,
            start: tomorrow.addingTimeInterval(10_800), minutes: 30, locked: true, lifeArea: health
        )
        let routineBlock = block(64, "아침 운동", kind: .routineOccurrence, start: lastWeek, minutes: 30,
                                 lifeArea: health, category: exercise)
        let cancelledRoutineBlock = block(
            65, "아침 운동", kind: .routineOccurrence, planState: .cancelled,
            start: tomorrow.addingTimeInterval(-3_600), minutes: 30, lifeArea: health,
            category: exercise, cancelledAt: later
        )
        let fixedBlock = block(
            66, "수업", kind: .maruneFixed, constraint: .hard, approvalSource: .directUser,
            start: tomorrow.addingTimeInterval(21_600), minutes: 75, locked: true, lifeArea: study,
            category: reading
        )
        let appleBlock = block(
            67, "치과", kind: .appleFixed, constraint: .hard, approvalSource: .calendarImport,
            start: tomorrow.addingTimeInterval(28_800), minutes: 60, locked: true, lifeArea: nil
        )

        let models: [any PersistentModel] = [
            study, health, archivedArea, reading, archivedCategory, exercise,
            project, finishedProject, step, completedStep, finishedProjectStep,
            task, excludedTask, completedTask, routine,
            stepBlock, supersededStepBlock, taskBlock, routineBlock, cancelledRoutineBlock,
            fixedBlock, appleBlock,
            MaruneSchemaV6.ProjectWorkBlock(
                id: uuid(71), projectIDSnapshot: project.id, workItemIDSnapshot: step.id,
                projectTitleSnapshot: project.title, workItemTitleSnapshot: step.title,
                estimatedMinutesSnapshot: 90, workItem: step, scheduledBlock: stepBlock,
                createdAt: now
            ),
            MaruneSchemaV6.ProjectWorkBlock(
                id: uuid(72), projectIDSnapshot: project.id, workItemIDSnapshot: step.id,
                projectTitleSnapshot: project.title, workItemTitleSnapshot: step.title,
                estimatedMinutesSnapshot: 90, workItem: step,
                scheduledBlock: supersededStepBlock, createdAt: now
            ),
            MaruneSchemaV6.ProjectWorkBlock(
                id: uuid(73), projectIDSnapshot: nil, workItemIDSnapshot: task.id,
                projectTitleSnapshot: nil, workItemTitleSnapshot: task.title,
                estimatedMinutesSnapshot: 30, workItem: task, scheduledBlock: taskBlock,
                createdAt: now
            ),
            MaruneSchemaV6.RoutineOccurrence(
                id: uuid(81), routineIDSnapshot: routine.id, titleSnapshot: routine.title,
                durationVariant: .normal, plannedMinutesSnapshot: 30, generationKey: "fixture",
                routine: routine, scheduledBlock: routineBlock, createdAt: now
            ),
            MaruneSchemaV6.RoutineOccurrence(
                id: uuid(82), routineIDSnapshot: routine.id, titleSnapshot: routine.title,
                durationVariant: .reduced, plannedMinutesSnapshot: 20,
                routine: routine, scheduledBlock: cancelledRoutineBlock, createdAt: now
            ),
            MaruneSchemaV6.ExternalEventLink(
                id: uuid(91), provider: .appleCalendar, externalIdentifier: "fixture-event",
                acceptedContentHash: "content-hash", sourceFingerprint: "source-hash",
                calendarFingerprint: "calendar-hash", calendarTitleSnapshot: "개인",
                sourceTitleSnapshot: "치과", lastSeenAt: now, scheduledBlock: appleBlock,
                createdAt: now
            ),
        ]
        for model in models { context.insert(model) }

        let record = MaruneSchemaV6.ExecutionRecord(
            id: uuid(101), executionState: .completed, source: .manualDuration,
            scheduledBlockIDSnapshot: routineBlock.id, actualStart: lastWeek,
            actualEnd: lastWeek.addingTimeInterval(1_800), actualDurationSeconds: 1_800,
            titleSnapshot: routine.title, originKind: .routineOccurrence,
            routineIDSnapshot: routine.id, lifeAreaIDSnapshot: health.id,
            categoryIDSnapshot: exercise.id, plannedStartSnapshot: routineBlock.plannedStart,
            plannedEndSnapshot: routineBlock.plannedEnd, durationVariant: .normal,
            finalizedAt: lastWeek.addingTimeInterval(1_800), scheduledBlock: routineBlock,
            createdAt: lastWeek
        )
        context.insert(record)
        context.insert(MaruneSchemaV6.ExecutionSession(
            id: uuid(102), startedAt: lastWeek, endedAt: lastWeek.addingTimeInterval(1_800),
            durationSeconds: 1_800, source: .manualDuration, record: record, createdAt: lastWeek
        ))

        var openTimerBlockID: UUID?
        if includeOpenTimer {
            let timerBlock = block(68, "발표 자료", kind: .projectStepWork,
                                   start: now.addingTimeInterval(-1_800), minutes: 90,
                                   lifeArea: study)
            context.insert(timerBlock)
            context.insert(MaruneSchemaV6.ProjectWorkBlock(
                id: uuid(78), projectIDSnapshot: project.id, workItemIDSnapshot: step.id,
                projectTitleSnapshot: project.title, workItemTitleSnapshot: step.title,
                estimatedMinutesSnapshot: 90, workItem: step, scheduledBlock: timerBlock,
                createdAt: now
            ))
            let running = MaruneSchemaV6.ExecutionRecord(
                id: uuid(103), executionState: .inProgress, source: .exactTimer,
                scheduledBlockIDSnapshot: timerBlock.id,
                actualStart: now.addingTimeInterval(-1_200), titleSnapshot: step.title,
                originKind: .projectStepWork, projectStepIDSnapshot: step.id,
                lifeAreaIDSnapshot: study.id, plannedStartSnapshot: timerBlock.plannedStart,
                plannedEndSnapshot: timerBlock.plannedEnd, scheduledBlock: timerBlock,
                createdAt: now.addingTimeInterval(-1_200)
            )
            context.insert(running)
            context.insert(MaruneSchemaV6.ExecutionSession(
                id: uuid(104), startedAt: now.addingTimeInterval(-1_200), source: .exactTimer,
                deviceID: "fixture-device", record: running,
                createdAt: now.addingTimeInterval(-1_200)
            ))
            openTimerBlockID = timerBlock.id
        }

        var deletedRoutineBlockID: UUID?
        if includeDeletedRoutineOccurrence {
            let orphanBlock = block(69, "저녁 산책", kind: .routineOccurrence,
                                    start: lastWeek.addingTimeInterval(43_200), minutes: 20,
                                    lifeArea: health)
            context.insert(orphanBlock)
            context.insert(MaruneSchemaV6.RoutineOccurrence(
                id: uuid(89), routineIDSnapshot: uuid(59), titleSnapshot: "저녁 산책",
                durationVariant: .normal, plannedMinutesSnapshot: 20, routine: nil,
                scheduledBlock: orphanBlock, createdAt: lastWeek
            ))
            deletedRoutineBlockID = orphanBlock.id
        }

        context.insert(MaruneSchemaV6.ConfirmedPlanningIntent(
            id: uuid(111),
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.workItem.rawValue,
            sourceStableID: step.id,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            strengthRaw: "intended",
            roleRaw: "focus",
            targetModeRaw: ConfirmedPlanningIntentTargetMode.none.rawValue,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: now,
            createdAt: now
        ))
        let encodedTrust = try PlanningTrustCodec.encode(.intentBatch(
            PlanningTrustIntentBatchPayload(
                originRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                batchFingerprint: "v6-rich-fixture",
                mutations: []
            )
        ))
        context.insert(MaruneSchemaV6.PlanningTrustEvent(
            id: uuid(121),
            ledgerEpochID: uuid(129),
            localOrdinal: 1,
            eventKindRaw: PlanningTrustEventKind.confirmedIntentBatchApplied.rawValue,
            consentBoundaryRaw: PlanningTrustConsentBoundary.intentConfirmation.rawValue,
            occurredAt: now,
            revisionScopeVersion: nil,
            revisionScopeData: nil,
            beforePlanningRevision: "before",
            afterPlanningRevision: "after",
            correlationKindRaw: PlanningTrustCorrelationKind.intentBatch.rawValue,
            correlationIDRaw: uuid(111).uuidString,
            payloadVersion: encodedTrust.version,
            payloadData: encodedTrust.data,
            payloadFingerprint: encodedTrust.fingerprint,
            createdAt: now
        ))
        context.insert(MaruneSchemaV6.RecurringTimePattern(
            try RecurringTimePatternValue(
                id: uuid(131),
                label: "수면",
                kind: .sleep,
                weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 480),
                treatment: .unavailable,
                origin: .manual,
                createdAt: now,
                updatedAt: now
            )
        ))
        try context.save()

        return IDs(
            studyAreaID: study.id,
            healthAreaID: health.id,
            archivedAreaID: archivedArea.id,
            readingCategoryID: reading.id,
            archivedCategoryID: archivedCategory.id,
            exerciseCategoryID: exercise.id,
            projectID: project.id,
            finishedProjectID: finishedProject.id,
            stepID: step.id,
            completedStepID: completedStep.id,
            finishedProjectStepID: finishedProjectStep.id,
            taskID: task.id,
            excludedTaskID: excludedTask.id,
            completedTaskID: completedTask.id,
            routineID: routine.id,
            stepBlockID: stepBlock.id,
            supersededStepBlockID: supersededStepBlock.id,
            taskBlockID: taskBlock.id,
            routineBlockID: routineBlock.id,
            cancelledRoutineBlockID: cancelledRoutineBlock.id,
            fixedBlockID: fixedBlock.id,
            appleBlockID: appleBlock.id,
            openTimerBlockID: openTimerBlockID,
            deletedRoutineBlockID: deletedRoutineBlockID
        )
    }
}
