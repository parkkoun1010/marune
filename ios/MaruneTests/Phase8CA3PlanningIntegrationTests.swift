import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 8C-A.3 candidate-time planning integration")
struct Phase8CA3PlanningIntegrationTests {
    @Test("explicit user planning produces a Proposal without explicit allocatable facts")
    func userRequestedPlanningResolvesOriginalBlocker() async throws {
        let fixture = try Phase6GStoreFixture()
        let builder = PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let outcome = try await PlanningOrchestrator(contextBuilder: builder)
            .plan(request: request(fixture, authority: .userRequestedCandidateTime))

        guard case .proposals(let ranked) = outcome else {
            Issue.record("Candidate time should make the explicit request feasible")
            return
        }
        #expect(ranked.primary != nil)
        #expect(try fixture.scheduledBlocks().isEmpty)
    }

    @Test("the same Reality has no ambient candidate authority")
    func noUserRequestPreservesExplicitFactsOnly() async throws {
        let fixture = try Phase6GStoreFixture()
        let builder = PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let outcome = try await PlanningOrchestrator(contextBuilder: builder)
            .plan(request: request(fixture, authority: .explicitFactsOnly))

        guard case .resolutionRequired = outcome else {
            Issue.record("An ambient read must not gain derived candidate capacity")
            return
        }
        #expect(try fixture.scheduledBlocks().isEmpty)
    }

    @Test("Proposal remains write-zero until exact approval, then applies only its delta")
    func proposalIsNotApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let builder = PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let beforeTrust = try fixture.freshContext().fetchCount(
            FetchDescriptor<PlanningTrustEvent>()
        )
        let outcome = try await PlanningOrchestrator(contextBuilder: builder)
            .plan(request: request(fixture, authority: .userRequestedCandidateTime))
        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary else {
            Issue.record("Expected candidate-derived proposal")
            return
        }

        #expect(try fixture.scheduledBlocks().isEmpty)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<PlanningTrustEvent>()
        ) == beforeTrust)

        let result = try await PlanningApplyService(
            contextBuilder: builder,
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Exact approval should use the existing atomic apply authority")
            return
        }
        #expect(success.createdBlockIDs.count == proposal.scheduleCandidates.count)
        #expect(try fixture.scheduledBlocks().count == proposal.scheduleCandidates.count)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<PlanningTrustEvent>()
        ) == beforeTrust + 1)
    }

    @Test("planning-Reality change stales a candidate Proposal with zero additional writes")
    func staleRealityRejectsApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let builder = PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let outcome = try await PlanningOrchestrator(contextBuilder: builder)
            .plan(request: request(fixture, authority: .userRequestedCandidateTime))
        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary else {
            Issue.record("Expected candidate-derived proposal")
            return
        }
        _ = try await fixture.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "Synthetic fixed Reality",
                plannedStart: fixture.now.addingTimeInterval(20 * 3_600),
                plannedEnd: fixture.now.addingTimeInterval(21 * 3_600)
            ),
            at: fixture.now.addingTimeInterval(30)
        )
        let beforeApply = try fixture.scheduledBlocks().count

        await #expect(throws: PlanningApplyError.self) {
            try await PlanningApplyService(
                contextBuilder: builder,
                writer: fixture.owner
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
        }
        #expect(try fixture.scheduledBlocks().count == beforeApply)
    }

    @Test("candidate derivation preserves flexible protection for exact placement")
    func flexibleProtectionRemainsCanonical() throws {
        let horizon = try PlanningTimeInterval(
            start: Phase6BTestSupport.now,
            end: Phase6BTestSupport.now.addingTimeInterval(90 * 60)
        )
        let protected = FlexibleProtectedCapacity(
            patternID: UUID(uuidString: "00000000-0000-0000-0000-000000008cf1")!,
            occurrenceDateKey: "2026-08-12",
            window: horizon,
            requiredMinutes: 60
        )
        let derived = try CandidateTimeCapacityDeriver().derive(
            from: ResourceModel(
                horizon: horizon,
                windows: [],
                existingBlocks: [],
                flexibleProtectedCapacities: [protected]
            ),
            authority: .userRequestedCandidateTime
        )

        #expect(derived.windows.filter { $0.kind == .allocatable }
            .reduce(0) { $0 + $1.interval.durationMinutes } == 90)
        #expect(derived.flexibleProtectedCapacities == [protected])
        #expect(derived.windows.allSatisfy { $0.source == .derivedCandidateTime })
    }

    @Test("moderate bounded derivation is deterministic without persistence")
    func boundedScaleIsDeterministic() throws {
        let horizon = try PlanningTimeInterval(
            start: Phase6BTestSupport.now,
            end: Phase6BTestSupport.now.addingTimeInterval(21 * 86_400)
        )
        let patterns = try (0 ..< 24).map { index in
            try RecurringTimePatternValue(
                id: UUID(uuidString: String(
                    format: "00000000-0000-0000-0000-%012x",
                    index + 1
                ))!,
                label: "Synthetic recurring fact \(index)",
                kind: .fixedCommitment,
                weekdays: RecurringWeekdaySet(bitmask: 0x7f),
                timeShape: .fixed(startMinute: index * 60, durationMinutes: 10),
                treatment: .unavailable,
                origin: .manual,
                createdAt: horizon.start
            )
        }
        let projected = try RecurringTimePatternProjector().project(
            patterns,
            within: horizon,
            calendar: Phase6BTestSupport.calendar()
        )
        #expect(projected.count >= 500)
        var facts = projected.map {
            ResourceWindowFact(interval: $0.interval, kind: .unavailable)
        }
        // Three synthetic included-Calendar events and one applied schedule.
        for offset in [90, 150, 210, 270] {
            facts.append(ResourceWindowFact(
                interval: try PlanningTimeInterval(
                    start: horizon.start.addingTimeInterval(Double(offset * 60)),
                    end: horizon.start.addingTimeInterval(Double((offset + 20) * 60))
                ),
                kind: .unavailable
            ))
        }
        let appliedInterval = try PlanningTimeInterval(
            start: horizon.start.addingTimeInterval(300 * 60),
            end: horizon.start.addingTimeInterval(360 * 60)
        )
        let windows = try ResourceWindowNormalizer.normalize(facts, within: horizon)
        let model = ResourceModel(
            horizon: horizon,
            windows: windows,
            existingBlocks: [ExistingBlockResource(
                blockID: UUID(uuidString: "00000000-0000-0000-0000-000000008ca3")!,
                interval: appliedInterval,
                policy: .immutable,
                occupiesCapacity: true
            )]
        )
        let first = try CandidateTimeCapacityDeriver().derive(
            from: model,
            authority: .userRequestedCandidateTime
        )
        let second = try CandidateTimeCapacityDeriver().derive(
            from: ResourceModel(
                horizon: horizon,
                windows: Array(windows.reversed()),
                existingBlocks: model.existingBlocks
            ),
            authority: .userRequestedCandidateTime
        )
        #expect(first == second)
        #expect(first.existingBlocks == model.existingBlocks)
        #expect(first.windows.allSatisfy {
            $0.interval.start >= horizon.start && $0.interval.end <= horizon.end
        })
    }

    @Test("planning built as the app builds it reads the store alone, an earlier import as its stored block")
    func appPlanningSourceReadsOnlyTheStore() async throws {
        let fixture = try Phase6GStoreFixture()
        let imported = ScheduledBlock(
            title: "Synthetic imported event",
            kind: .appleFixed,
            constraint: .hard,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: fixture.now.addingTimeInterval(5 * 3_600),
            plannedEnd: fixture.now.addingTimeInterval(6 * 3_600),
            approvedAt: fixture.now,
            createdAt: fixture.now
        )
        let link = ExternalEventLink(
            externalIdentifier: "phase8ca3-imported-event",
            acceptedContentHash: "hash",
            calendarFingerprint: "phase8ca3-calendar",
            scheduledBlock: imported,
            createdAt: fixture.now
        )
        let context = fixture.persistence.container.mainContext
        context.insert(imported)
        context.insert(link)
        try context.save()
        let now = fixture.now

        // Built as RootView builds it: the store, the calendar, and a clock. It has no Calendar
        // input, so nothing in a load can fetch from EventKit.
        let loaded = try await PlanningCommandDataSource(
            store: fixture.owner,
            calendar: fixture.calendar,
            currentTimeProvider: { now }
        ).load(request(fixture, authority: .userRequestedCandidateTime))
        let stored = try await PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        ).makeSnapshot(scope: loaded.build.scope)

        #expect(loaded.build.snapshot == stored)
        #expect(loaded.build.snapshot.scheduledBlocks.map(\.id) == [imported.id])
        #expect(loaded.build.snapshot.externalEvents.map(\.id) == [link.id])
    }

    @Test("exact approval binds candidate-time initiation authority")
    func proposalFingerprintBindsCapacityAuthority() async throws {
        let fixture = try Phase6GStoreFixture()
        let builder = PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let outcome = try await PlanningOrchestrator(contextBuilder: builder)
            .plan(request: request(fixture, authority: .userRequestedCandidateTime))
        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary,
              let scope = proposal.revisionScope else {
            Issue.record("Expected candidate-time proposal with a revision scope")
            return
        }
        let tamperedScope = try PlanningRevisionScope(
            referenceNow: scope.referenceNow,
            horizon: scope.horizon,
            evidenceStart: scope.evidenceStart,
            entityLimit: scope.entityLimit,
            canonicalizationVersion: scope.canonicalizationVersion,
            capacityAuthority: .explicitFactsOnly,
            confirmedIntents: scope.confirmedIntents
        )
        let tampered = PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: tamperedScope
        )

        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            try await PlanningApplyService(
                contextBuilder: builder,
                writer: Phase6GWriterSpy()
            ).apply(
                proposal: tampered,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
        }
    }

    private func request(
        _ fixture: Phase6GStoreFixture,
        authority: PlanningCapacityAuthority
    ) -> PlanningRequest {
        PlanningRequest(
            now: fixture.now,
            horizon: fixture.horizon,
            intentEvidence: [try! Phase6GTestSupport.requiredProjectIntent(
                projectID: fixture.projectID
            )],
            capacityAuthority: authority
        )
    }
}
