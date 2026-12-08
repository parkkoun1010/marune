import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 7E execution confirmation persistence boundary")
struct Phase7EExecutionConfirmationTests {
    @Test("E17-E18 no evidence stays unknown until explicit notDone writes one exact record")
    func explicitNotDone() async throws {
        let fixture = try Phase7EConfirmationFixture()
        let prepared = try await fixture.prepared()
        #expect(try fixture.records().isEmpty)

        let result = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(outcome: .notDone)
        )
        guard case .confirmed(let record, let old, let new) = result else {
            Issue.record("Expected confirmed notDone")
            return
        }
        #expect(record.executionState == .notDone)
        #expect(record.source == .manualDuration)
        #expect(record.actualDurationSeconds == 0)
        #expect(record.scheduledBlockIDSnapshot == fixture.blockID)
        #expect(record.finalizedAt == fixture.now)
        #expect(old == prepared.revision)
        #expect(new != old)
        #expect(try fixture.records().count == 1)
        #expect(try fixture.blockSnapshot() == prepared.blockSnapshot)
    }

    @Test("E20-E22 completed/partial never substitute planned duration")
    func explicitDurationRequired() async throws {
        for outcome in [ConfirmedExecutionOutcome.completed, .partial] {
            let fixture = try Phase7EConfirmationFixture()
            let prepared = try await fixture.prepared()
            await #expect(throws: ExecutionOutcomeConfirmationError.outcomeRequiresPositiveDuration) {
                _ = try await fixture.owner.confirmPhase7EExecutionOutcome(
                    prepared.confirmation(outcome: outcome)
                )
            }
            #expect(try fixture.records().isEmpty)
        }
    }

    @Test("E19 exact timer duration remains authoritative without double counting")
    func authoritativeTimer() async throws {
        let fixture = try Phase7EConfirmationFixture(timerSeconds: 1_860)
        let prepared = try await fixture.prepared()
        let result = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(outcome: .completed)
        )
        guard case .confirmed(let snapshot, _, _) = result else {
            Issue.record("Expected timer confirmation")
            return
        }
        #expect(snapshot.source == .exactTimer)
        #expect(snapshot.actualDurationSeconds == 1_860)
        #expect(snapshot.sessions.count == 1)
        #expect(snapshot.sessions[0].durationSeconds == 1_860)
        #expect(try fixture.records().count == 1)
        #expect(try fixture.sessions().count == 1)
    }

    @Test("E23 conflicting evidence cannot choose a winner or create an override")
    func conflictCorrection() async throws {
        let fixture = try Phase7EConfirmationFixture(conflictingRecords: true)
        let prepared = try await fixture.prepared()
        let before = try fixture.records().map(\.id).sorted { $0.uuidString < $1.uuidString }
        let result = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(outcome: .notDone)
        )
        guard case .correctionRequired(let recordIDs) = result else {
            Issue.record("Expected correction route")
            return
        }
        #expect(recordIDs == before)
        #expect(try fixture.records().map(\.id).sorted { $0.uuidString < $1.uuidString } == before)
    }

    @Test("E26 stale revision/fingerprint is zero-write")
    func staleConfirmation() async throws {
        let fixture = try Phase7EConfirmationFixture()
        let prepared = try await fixture.prepared()
        _ = try await fixture.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "새 현실",
                plannedStart: fixture.now.addingTimeInterval(3_600),
                plannedEnd: fixture.now.addingTimeInterval(7_200)
            ),
            at: fixture.now
        )
        let result = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(outcome: .notDone)
        )
        guard case .stale(let revision) = result else {
            Issue.record("Expected stale")
            return
        }
        #expect(revision != prepared.revision)
        #expect(try fixture.records().isEmpty)
    }

    @Test("E30 successful confirmation changes only the exact execution evidence")
    func exactMutationSurface() async throws {
        let fixture = try Phase7EConfirmationFixture()
        let prepared = try await fixture.prepared()
        let before = try fixture.domainSnapshot()
        _ = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(
                outcome: .partial,
                duration: try PlanningDuration(minutes: 23)
            )
        )
        let after = try fixture.domainSnapshot()
        #expect(after.block == before.block)
        #expect(after.project == before.project)
        #expect(after.step == before.step)
        #expect(after.intentCount == before.intentCount)
        #expect(after.externalCount == before.externalCount)
        #expect(after.recordCount == before.recordCount + 1)
        let record = try #require(try fixture.records().first)
        #expect(record.actualDurationSeconds == 23 * 60)
        #expect(record.plannedPercentage == nil)
    }

    @Test("E30 injected transaction failure rolls back the staged record")
    func atomicRollback() async throws {
        let fixture = try Phase7EConfirmationFixture(
            beforeSave: { throw Phase7EInjectedFailure() }
        )
        let prepared = try await fixture.prepared()
        await #expect(throws: ExecutionOutcomeConfirmationError.atomicWriteFailed) {
            _ = try await fixture.owner.confirmPhase7EExecutionOutcome(
                prepared.confirmation(
                    outcome: .completed,
                    duration: try PlanningDuration(minutes: 17)
                )
            )
        }
        #expect(try fixture.records().isEmpty)
        #expect(try fixture.blockSnapshot() == prepared.blockSnapshot)
    }

    @Test("E28 execution confirmation invalidates a previously built proposal")
    func oldProposalBecomesStale() async throws {
        let fixture = try Phase7EConfirmationFixture()
        let prepared = try await fixture.prepared()
        let proposal = try await fixture.phase6.proposal()
        _ = try await fixture.owner.confirmPhase7EExecutionOutcome(
            prepared.confirmation(outcome: .notDone)
        )
        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.phase6.contextBuilder(),
                writer: fixture.owner
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
        }
        #expect(try fixture.projectWorkBlockCount() == 1)
    }

    @Test("E29 confirmation/apply share one actor CAS and cannot form mixed Reality")
    func applyRace() async throws {
        let fixture = try Phase7EConfirmationFixture()
        let prepared = try await fixture.prepared()
        let proposal = try await fixture.phase6.proposal()
        let approval = Phase6GTestSupport.approval(for: proposal)
        let service = PlanningApplyService(
            contextBuilder: fixture.phase6.contextBuilder(),
            writer: fixture.owner
        )
        async let executionResult = phase7ECapture {
            try await fixture.owner.confirmPhase7EExecutionOutcome(
                prepared.confirmation(outcome: .notDone)
            )
        }
        async let applyResult = phase7ECapture {
            try await service.apply(proposal: proposal, approval: approval)
        }
        let results = await (executionResult, applyResult)
        let executionSucceeded: Bool
        if case .success(.confirmed) = results.0 { executionSucceeded = true }
        else { executionSucceeded = false }
        let applySucceeded: Bool
        if case .success(.applied) = results.1 { applySucceeded = true }
        else { applySucceeded = false }
        #expect(executionSucceeded != applySucceeded)
        #expect(try fixture.records().count <= 1)
        #expect(try fixture.projectWorkBlockCount() <= 2)
    }
}

private struct Phase7EInjectedFailure: Error {}

private func phase7ECapture<Value: Sendable>(
    _ operation: @Sendable () async throws -> Value
) async -> Result<Value, Error> {
    do { return .success(try await operation()) }
    catch { return .failure(error) }
}

@MainActor
private final class Phase7EConfirmationFixture {
    let phase6: Phase6GStoreFixture
    let owner: ScheduleStoreActor
    let now: Date
    let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000007601")!

    init(
        timerSeconds: Int? = nil,
        conflictingRecords: Bool = false,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) throws {
        phase6 = try Phase6GStoreFixture(beforeSave: beforeSave)
        owner = phase6.owner
        now = phase6.now
        let context = phase6.persistence.container.mainContext
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first)
        let step = try #require(try context.fetch(FetchDescriptor<ProjectStep>()).first)
        let block = ScheduledBlock(
            id: blockID,
            title: "Past required work",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(-3_600),
            plannedEnd: now.addingTimeInterval(-1_800),
            estimatedMinutes: 30,
            deadline: project.deadline,
            blocksPlanning: true,
            approvedAt: now.addingTimeInterval(-7_200),
            createdAt: now.addingTimeInterval(-86_400)
        )
        let detail = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 30,
            projectStep: step,
            scheduledBlock: block,
            // A minute after its step, as every path but + 일정 writes it: a detail made at the
            // instant of its item marks an 일정 (`WorkItem.isScheduleEntry`, 2026-11-23).
            createdAt: now.addingTimeInterval(-86_400 + 60)
        )
        context.insert(block)
        context.insert(detail)

        if let timerSeconds {
            let record = ExecutionRecord(
                executionState: .inProgress,
                source: .exactTimer,
                scheduledBlockIDSnapshot: blockID,
                actualStart: now.addingTimeInterval(Double(-timerSeconds)),
                actualEnd: now,
                actualDurationSeconds: timerSeconds,
                titleSnapshot: block.title,
                originKind: block.kind,
                projectStepIDSnapshot: step.id,
                plannedStartSnapshot: block.plannedStart,
                plannedEndSnapshot: block.plannedEnd,
                finalizedAt: nil,
                scheduledBlock: block,
                createdAt: now.addingTimeInterval(-3_600)
            )
            let session = ExecutionSession(
                startedAt: now.addingTimeInterval(Double(-timerSeconds)),
                endedAt: now,
                durationSeconds: timerSeconds,
                source: .exactTimer,
                deviceID: "phase7e-test-device",
                record: record,
                createdAt: now.addingTimeInterval(Double(-timerSeconds))
            )
            context.insert(record)
            context.insert(session)
        } else if conflictingRecords {
            for suffix in 1...2 {
                context.insert(ExecutionRecord(
                    id: UUID(uuidString: String(
                        format: "00000000-0000-0000-0000-%012d",
                        76_100 + suffix
                    ))!,
                    executionState: suffix == 1 ? .completed : .notDone,
                    source: .manualDuration,
                    scheduledBlockIDSnapshot: blockID,
                    actualDurationSeconds: suffix == 1 ? 1_200 : 0,
                    titleSnapshot: block.title,
                    originKind: block.kind,
                    projectStepIDSnapshot: step.id,
                    plannedStartSnapshot: block.plannedStart,
                    plannedEndSnapshot: block.plannedEnd,
                    finalizedAt: now.addingTimeInterval(Double(-suffix)),
                    scheduledBlock: block,
                    createdAt: now.addingTimeInterval(Double(-suffix))
                ))
            }
        }
        try context.save()
    }

    func prepared() async throws -> Phase7EPreparedConfirmation {
        let horizon = DateInterval(
            start: phase6.calendar.startOfDay(for: now),
            end: phase6.horizon.end
        )
        let service = PlanningSnapshotService(
            sourceReader: owner,
            calendar: phase6.calendar
        )
        let scope = try service.makeRevisionScope(
            now: now,
            horizon: horizon,
            intentEvidence: phase6.request.intentEvidence
        )
        let snapshot = try await service.makeSnapshot(scope: scope)
        let observations = try PlanExecutionObserver().observe(
            snapshot: snapshot,
            asOf: scope.referenceNow
        )
        let observation = try #require(observations.observations.first {
            $0.scheduledBlockID == blockID
        })
        return Phase7EPreparedConfirmation(
            revision: snapshot.revision,
            scope: scope,
            observation: observation,
            blockSnapshot: try blockSnapshot(),
            confirmedAt: now
        )
    }

    func freshContext() -> ModelContext {
        let context = ModelContext(phase6.persistence.container)
        context.autosaveEnabled = false
        return context
    }

    func records() throws -> [ExecutionRecord] {
        try freshContext().fetch(FetchDescriptor<ExecutionRecord>())
    }

    func sessions() throws -> [ExecutionSession] {
        try freshContext().fetch(FetchDescriptor<ExecutionSession>())
    }

    func projectWorkBlockCount() throws -> Int {
        try freshContext().fetchCount(FetchDescriptor<ProjectWorkBlock>())
    }

    func blockSnapshot() throws -> Phase7EBlockScalarSnapshot {
        let block = try #require(try freshContext().fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == blockID })
        return Phase7EBlockScalarSnapshot(
            title: block.title,
            start: block.plannedStart,
            end: block.plannedEnd,
            planState: block.planState,
            approvalSource: block.approvalSource,
            updatedAt: block.updatedAt
        )
    }

    func domainSnapshot() throws -> Phase7EDomainMutationSnapshot {
        let context = freshContext()
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first)
        let step = try #require(try context.fetch(FetchDescriptor<ProjectStep>()).first)
        return Phase7EDomainMutationSnapshot(
            block: try blockSnapshot(),
            project: "\(project.title)|\(project.status.rawValue)|\(project.updatedAt.timeIntervalSinceReferenceDate)",
            step: "\(step.title)|\(step.status.rawValue)|\(step.updatedAt.timeIntervalSinceReferenceDate)",
            intentCount: try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()),
            externalCount: try context.fetchCount(FetchDescriptor<ExternalEventLink>()),
            recordCount: try context.fetchCount(FetchDescriptor<ExecutionRecord>())
        )
    }
}

private struct Phase7EPreparedConfirmation {
    let revision: PlanningRevision
    let scope: PlanningRevisionScope
    let observation: PlanExecutionObservation
    let blockSnapshot: Phase7EBlockScalarSnapshot
    let confirmedAt: Date

    func confirmation(
        outcome: ConfirmedExecutionOutcome,
        duration: PlanningDuration? = nil
    ) -> ExecutionOutcomeConfirmation {
        ExecutionOutcomeConfirmation(
            scheduledBlockID: observation.scheduledBlockID,
            basedOnRevision: revision,
            revisionScope: scope,
            observationFingerprint: ExecutionObservationFingerprintGenerator.make(
                observation: observation
            ),
            outcome: outcome,
            confirmedDuration: duration,
            confirmedAt: confirmedAt
        )
    }
}

private struct Phase7EBlockScalarSnapshot: Equatable {
    let title: String
    let start: Date
    let end: Date
    let planState: ScheduledPlanState
    let approvalSource: ScheduleApprovalSource
    let updatedAt: Date
}

private struct Phase7EDomainMutationSnapshot: Equatable {
    let block: Phase7EBlockScalarSnapshot
    let project: String
    let step: String
    let intentCount: Int
    let externalCount: Int
    let recordCount: Int
}
