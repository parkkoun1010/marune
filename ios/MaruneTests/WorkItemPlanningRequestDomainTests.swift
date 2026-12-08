import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("WorkItem planning request domain")
struct WorkItemPlanningRequestDomainTests {
    @Test("Stored nil-effort unspecified WorkItem produces one exact requested block proposal")
    func nilEffortStandaloneRequestProducesExactProposal() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: nil)
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(2 * 3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 120, period: period)
        let candidate = try #require(proposal.scheduleCandidates.only)
        #expect(candidate.workItemID == fixture.planningWorkItemID)
        #expect(candidate.interval.durationMinutes == 120)
        #expect(period.start <= candidate.interval.start)
        #expect(candidate.interval.end <= period.end)
        #expect(proposal.existingBlockChanges.isEmpty)
        #expect(proposal.existingBlockCancellations.isEmpty)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(fixture.item.estimatedMinutes == nil)
        let expectedRequest = try fixture.request(
            durationMinutes: 120,
            period: period
        )
        #expect(proposal.revisionScope?.workItemRequest == expectedRequest)
    }

    @Test("Non-nil effort remains unchanged while the exact independent request is planned")
    func nonNilEstimateIsNotRewrittenOrDeducted() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 45)
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 120, period: period)
        #expect(proposal.scheduleCandidates.only?.interval.durationMinutes == 120)
        #expect(fixture.item.estimatedMinutes == 45)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Today period starts after real planning now on the next minute geometry boundary")
    func todayPeriodProducesStrictlyFutureCandidate() async throws {
        let now = Date()
        let fixture = try WorkItemRequestTestFixture(now: now)
        let period = fixture.period(
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let candidate = try #require(proposal.scheduleCandidates.only)
        #expect(candidate.interval.start > now)
        #expect(candidate.interval.start.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: 60) == 0)
        #expect(proposal.revisionScope?.referenceNow == now)
        #expect(proposal.revisionScope?.horizon.start == period.start)
    }

    @Test("Future period retains real now as observation start and constrains target placement")
    func futurePeriodDoesNotFakeNow() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(2 * 86_400),
            end: fixture.now.addingTimeInterval(3 * 86_400)
        )
        let planning = fixture.planningRequest(durationMinutes: 90, period: period)
        let built = try await fixture.builder.build(request: planning)
        #expect(built.scope.referenceNow == fixture.now)
        #expect(built.scope.horizon.start == fixture.now)
        #expect(built.scope.horizon.end == period.end)
        #expect(built.context.workItemRequest == planning.workItemRequest)
        let proposal = try await fixture.proposal(durationMinutes: 90, period: period)
        let candidate = try #require(proposal.scheduleCandidates.only)
        #expect(period.start <= candidate.interval.start)
        #expect(candidate.interval.end <= period.end)
    }

    @Test("Request identity distinguishes Proposal IDs even when the placed slot is identical")
    func requestIdentityBindsProposalID() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let end = fixture.now.addingTimeInterval(8 * 3_600)
        let earlier = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: end
        )
        let later = fixture.period(
            start: fixture.now.addingTimeInterval(2 * 3_600),
            end: end
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: fixture.now,
            end: fixture.now.addingTimeInterval(4 * 3_600),
            isUserLocked: true
        )

        let earlierProposal = try await fixture.proposal(
            durationMinutes: 60,
            period: earlier
        )
        let laterProposal = try await fixture.proposal(
            durationMinutes: 60,
            period: later
        )
        #expect(earlierProposal.revision == laterProposal.revision)
        #expect(earlierProposal.allocationPlanKey == laterProposal.allocationPlanKey)
        #expect(earlierProposal.scheduleCandidates == laterProposal.scheduleCandidates)
        #expect(earlierProposal.id != laterProposal.id)
        #expect(PlanningProposalContentIdentity.make(earlierProposal)
            != PlanningProposalContentIdentity.make(laterProposal))
    }

    @Test("Direct request scope cannot truncate the selected-period observation horizon")
    func requestScopeRequiresExactNormalizedHorizon() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: fixture.now.addingTimeInterval(6 * 3_600),
            end: fixture.now.addingTimeInterval(7 * 3_600),
            blocksPlanning: false
        )
        let request = try fixture.request(durationMinutes: 60, period: period)

        await #expect(throws: PlanningError.self) {
            let truncated = try PlanningRevisionScope(
                referenceNow: fixture.now,
                horizon: DateInterval(
                    start: fixture.now,
                    end: fixture.now.addingTimeInterval(4 * 3_600)
                ),
                evidenceStart: fixture.now.addingTimeInterval(-86_400),
                entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
                capacityAuthority: .userRequestedCandidateTime,
                confirmedIntents: [],
                workItemRequest: request
            )
            _ = try await fixture.builder.build(scope: truncated)
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    /// Until step 1 unknown sustainability withheld the optional request; 여유가 되면 gets the
    /// time left now (Q5), and a running recovery block still holds it.
    @Test("Actual optional direction is retained and is planned while sustainability is unknown")
    func directedOptionalPolicyIsPreserved() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 30)
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        let intent = try fixture.intent(
            strength: .optional,
            role: .maintain,
            target: .desired(.duration(PlanningDuration(minutes: 30)))
        )
        let planning = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(intent)]
        )
        let built = try await fixture.builder.build(request: planning)
        let requestCommitment = try #require(built.context.commitments.first {
            $0.intentSource == .workItemPlanningRequest
        })
        #expect(requestCommitment.policy.strength == .optional)
        #expect(requestCommitment.policy.role == .maintain)
        let outcome = try PlanningFromContextPipeline().plan(
            context: built.context,
            scope: built.scope
        )
        guard case .proposals(let set) = outcome,
              let proposal = set.primary ?? set.alternatives.first else {
            Issue.record("Unknown sustainability lets the optional request have the time left, got \(outcome)")
            return
        }
        #expect(proposal.allocationPlan.grants.contains {
            $0.commitmentID == requestCommitment.id && $0.tier == .optional
        })
        #expect(fixture.item.estimatedMinutes == 30)
    }

    @Test("Neutral request uses requested-desired without promoting requested amount to a stored minimum")
    func neutralAndMinimumTiersRemainDistinct() async throws {
        let neutral = try WorkItemRequestTestFixture()
        let neutralPeriod = neutral.period(
            start: neutral.now.addingTimeInterval(3_600),
            end: neutral.now.addingTimeInterval(8 * 3_600)
        )
        let neutralProposal = try await neutral.proposal(
            durationMinutes: 120,
            period: neutralPeriod
        )
        #expect(neutralProposal.allocationPlan.grants.only?.tier == .requestedDesired)

        let directed = try WorkItemRequestTestFixture(estimatedMinutes: 30)
        let directedPeriod = directed.period(
            start: directed.now.addingTimeInterval(3_600),
            end: directed.now.addingTimeInterval(8 * 3_600)
        )
        let band = try AllocationTargetBand(
            minimum: .duration(PlanningDuration(minutes: 30)),
            desired: .duration(PlanningDuration(minutes: 120))
        )
        let intent = try directed.intent(
            strength: .intended,
            role: .maintain,
            target: .band(band)
        )
        let planning = directed.planningRequest(
            durationMinutes: 120,
            period: directedPeriod,
            intentEvidence: [.confirmed(intent)]
        )
        let built = try await directed.builder.build(request: planning)
        let strained = context(built.context, sustainability: .strained)
        let strainedOutcome = try PlanningFromContextPipeline().plan(
            context: strained,
            scope: built.scope
        )
        guard case .resolutionRequired(let options) = strainedOutcome else {
            Issue.record("Strained Sustainability must withhold the requested desired amount")
            return
        }
        #expect(options.flatMap(\.placementFailures).contains(
            .sustainabilityConflict
        ))

        let stable = context(built.context, sustainability: .stable)
        let stableOutcome = try PlanningFromContextPipeline().plan(
            context: stable,
            scope: built.scope
        )
        guard case .proposals(let ranked) = stableOutcome,
              let stableProposal = ranked.primary else {
            Issue.record("Stable Sustainability must permit the requested desired amount")
            return
        }
        #expect(stableProposal.allocationPlan.grants.only?.tier == .maintainDesired)
        #expect(stableProposal.scheduleCandidates.only?.interval.durationMinutes == 120)
        let requestCommitment = try #require(stable.commitments.first {
            $0.intentSource == .workItemPlanningRequest
        })
        let storedMinimum = try TargetAmount.duration(PlanningDuration(minutes: 30))
        #expect(requestCommitment.policy.allocationTarget.minimum == storedMinimum)
    }

    @Test("A jointly placeable request and required obligation proposes only the request")
    func mixedAllocationUsesNonTargetOnlyAsFeasibilityEvidence() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let otherID = UUID()
        fixture.context.insert(WorkItem(
            id: otherID,
            title: "Required other work",
            estimatedMinutes: 60,
            standaloneLifeArea: fixture.area,
            createdAt: fixture.now.addingTimeInterval(-86_400)
        ))
        try fixture.context.save()
        // Picked at 반드시 for this week: a stored level alone no longer brings a task into the
        // week (step 1).
        let required = try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: otherID),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(fixture.now.addingTimeInterval(8 * 3_600)),
                allocationTarget: .none
            ),
            intentSource: .horizonOverride,
            scope: .horizonOverride(PlanningWeek(calendar: fixture.calendar).overridePeriod(now: fixture.now))
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(required)]
        )
        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary else {
            Issue.record("Jointly feasible mixed demand must produce a Proposal, got \(outcome)")
            return
        }
        #expect(proposal.allocationPlan.grants.count == 2)
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(proposal.scheduleCandidates.first?.workItemID == fixture.planningWorkItemID)
        #expect(proposal.scheduleCandidates.first?.interval.durationMinutes == 120)
        let witness = try #require(proposal.requestFeasibilityWitness)
        #expect(witness.proposalID == proposal.id)
        #expect(witness.placement.scheduleCandidates.count == 2)
        #expect(witness.placement.scheduleCandidates.contains {
            $0.workItemID != fixture.planningWorkItemID
                && $0.interval.durationMinutes == 60
        })
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Required work is protected when only part of a neutral request can fit")
    func mixedRequiredShortageIsConcreteAndNotAChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "필수 제출",
            minutes: 60,
            strength: .required,
            role: .focus
        )
        let period = fixture.period(
            start: fixture.now,
            end: fixture.now.addingTimeInterval(120 * 60)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Required shortage must be a concrete resolution, got \(outcome)")
            return
        }
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
        let hasConcreteShortage = options.flatMap(\.placementFailures).contains(
            .insufficientTime(
                required: try PlanningDuration(minutes: 120),
                available: try PlanningDuration(minutes: 60)
            )
        )
        if !hasConcreteShortage {
            Issue.record("Expected request shortage 120/60, got \(options)")
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Protected occurrence grants subtract their planning duration from request capacity")
    func occurrenceGrantCapacityUsesDemandDuration() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            901,
            role: .maintain,
            minimum: 2,
            desired: 2
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            901,
            commitment: commitment,
            minutes: 45,
            source: .routineOccurrence(
                routineID: Phase6DTestSupport.uuid(901),
                weekIdentity: RoutineWeekIdentity(
                    weekStart: Phase6DTestSupport.now,
                    calendar: Phase6BTestSupport.calendar()
                ),
                ordinal: 0
            )
        )
        let grant = AllocationGrant(
            commitmentID: commitment.id,
            workItemID: item.id,
            tier: .intendedMinimum,
            amount: try .occurrences(2),
            scheduleCandidate: nil,
            reasons: [.restoresMinimum]
        )
        #expect(try WorkItemRequestShortageCalculator.capacityMinutes(
            grant: grant,
            estimates: [estimate]
        ) == 90)
    }

    @Test("An intended minimum deficit blocks request projection before desired arbitration")
    func intendedMinimumDeficitCannotBecomeARequestProposal() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "명시적 최소량",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(121 * 60)
        )
        let planning = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let built = try await fixture.builder.build(request: planning)
        guard case .plans(let plans) = try AllocationPolicyEngine().allocate(
            context: built.context
        ), let targetPlan = plans.first(where: {
            WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: $0,
                request: planning.workItemRequest!
            )
        }) else {
            Issue.record("Expected a request-first allocation plan")
            return
        }
        let protectedPlan = AllocationPlan(
            grants: targetPlan.grants,
            deficits: targetPlan.deficits.map { deficit in
                guard deficit.commitmentID == other.commitmentID else {
                    return deficit
                }
                return AllocationDeficit(
                    commitmentID: deficit.commitmentID,
                    tier: .intendedMinimum,
                    amount: deficit.amount,
                    failure: .allocationCapacityExhausted
                )
            },
            tradeoffs: targetPlan.tradeoffs + [AllocationTradeoff(
                kind: .minimumConflict,
                commitmentIDs: [other.commitmentID],
                reasons: [.preservesHigherTier]
            )]
        )
        let outcome = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(
                outcome: .plans([protectedPlan])
            )
        ).plan(context: built.context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("A protected minimum deficit must prevent a request Proposal")
            return
        }
        #expect(options.flatMap(\.placementFailures).contains(
            .minimumConflict([other.commitmentID])
        ))
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
    }

    @Test("Neutral request and existing desired goal proceed without a choice when both fit")
    func neutralDesiredJointFitNeedsNoChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary else {
            Issue.record("Joint desired demand must produce a request-only Proposal")
            return
        }
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(proposal.requestFeasibilityWitness?.placement.scheduleCandidates.count == 2)
    }

    @Test("Actual neutral desired competition asks once and request-scoped choices recalculate")
    func neutralDesiredCompetitionUsesRequestScopedChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let undecided = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = undecided,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Actual desired competition must ask for an exact choice, got \(undecided)")
            return
        }
        #expect(choice.commitmentIDs == [other.commitmentID])

        let preferred = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        guard case .proposals(let proposals) = preferred,
              let proposal = proposals.primary else {
            Issue.record("Preferring the request must freshly produce a Proposal")
            return
        }
        #expect(proposal.revisionScope?.workItemRequest?.choice
            == .preferRequest(
                over: [other.commitmentID],
                resolutionID: choice.id
            ))
        #expect(proposal.scheduleCandidates.count == 1)

        let preserved = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preserveExistingDesired(
                choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        guard case .resolutionRequired(let preservedOptions) = preserved else {
            Issue.record("Preserving existing desired must be a concrete no-write result")
            return
        }
        #expect(preservedOptions.count == 1)
        #expect(preservedOptions.first?.kind == .preserveExistingDesired)
        #expect(fixture.item.estimatedMinutes == nil)
        #expect(other.item.estimatedMinutes == 60)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("A prior choice token cannot be reused after non-target evidence changes")
    func staleChoiceEvidenceFailsClosed() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let first = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = first,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Expected initial exact choice evidence")
            return
        }
        other.item.sortOrder = 99
        other.item.updatedAt = fixture.now.addingTimeInterval(1)
        try fixture.context.save()

        let stale = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        guard case .resolutionRequired(let staleOptions) = stale else {
            Issue.record("Changed non-target evidence must reject the old choice")
            return
        }
        #expect(staleOptions.flatMap(\.placementFailures).contains(
            .workItemRequestContractViolation(fixture.planningWorkItemID)
        ))
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Context and scope must carry the same exact request choice")
    func mismatchedContextAndScopeChoiceCannotProduceProposal() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let undecidedRequest = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let undecided = try await fixture.builder.build(request: undecidedRequest)
        let first = try PlanningFromContextPipeline().plan(
            context: undecided.context,
            scope: undecided.scope
        )
        guard case .resolutionRequired(let options) = first,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Expected initial request choice")
            return
        }
        let chosenRequest = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        let chosen = try await fixture.builder.build(request: chosenRequest)
        let mismatched = try PlanningFromContextPipeline().plan(
            context: chosen.context,
            scope: undecided.scope
        )

        guard case .resolutionRequired(let mismatchedOptions) = mismatched else {
            Issue.record("Mismatched request scope must not produce a Proposal")
            return
        }
        #expect(mismatchedOptions.flatMap(\.placementFailures).contains(
            .workItemRequestContractViolation(fixture.planningWorkItemID)
        ))
    }

    @Test("Choice evidence binds the exact planning scope fields")
    func choiceEvidenceRejectsScopeFieldTampering() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let first = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = first,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Expected initial request choice")
            return
        }
        let chosenRequest = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        let chosen = try await fixture.builder.build(request: chosenRequest)
        let tamperedScope = try PlanningRevisionScope(
            referenceNow: chosen.scope.referenceNow,
            horizon: chosen.scope.horizon,
            evidenceStart: chosen.scope.evidenceStart,
            entityLimit: chosen.scope.entityLimit - 1,
            canonicalizationVersion: chosen.scope.canonicalizationVersion,
            capacityAuthority: chosen.scope.capacityAuthority,
            confirmedIntents: chosen.scope.confirmedIntents,
            workItemRequest: chosen.scope.workItemRequest
        )
        let outcome = try PlanningFromContextPipeline().plan(
            context: chosen.context,
            scope: tamperedScope
        )

        guard case .resolutionRequired(let stale) = outcome else {
            Issue.record("Scope token tampering must not produce a Proposal")
            return
        }
        #expect(stale.flatMap(\.placementFailures).contains(
            .workItemRequestContractViolation(fixture.planningWorkItemID)
        ))
    }

    @Test("Shared desired geometry asks for a choice through transient policy probes")
    func desiredGeometryCompetitionUsesExistingPlacementPath() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(180 * 60)
        )
        let sharedDeadline = period.start.addingTimeInterval(120 * 60)
        fixture.item.deadline = .exactDateTime(sharedDeadline)
        fixture.item.updatedAt = fixture.now.addingTimeInterval(1)
        other.item.deadline = .exactDateTime(sharedDeadline)
        other.item.updatedAt = fixture.now.addingTimeInterval(1)
        try fixture.context.save()

        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = outcome,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Placeable target-only and existing-only probes require a choice: \(outcome)")
            return
        }
        #expect(choice.commitmentIDs == [other.commitmentID])
        let preferred = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: choice.commitmentIDs,
                resolutionID: choice.id
            )
        )
        guard case .proposals(let proposals) = preferred,
              let proposal = proposals.primary else {
            Issue.record("Request-honor probe must produce a fresh Proposal")
            return
        }
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(proposal.scheduleCandidates.first?.workItemID == fixture.planningWorkItemID)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("A request geometry probe removes only a desired layer and retains its minimum grant")
    func requestProbeRetainsMinimumLayerForSameCommitment() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "최소량이 있는 독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(181 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let built = try await fixture.builder.build(request: request)
        guard case .plans(let plans) = try AllocationPolicyEngine().allocate(
            context: built.context
        ), let joint = plans.first(where: { plan in
            plan.grants.contains { $0.workItemID == fixture.planningWorkItemID }
                && plan.grants.contains { $0.commitmentID == other.commitmentID }
        }), let existingGrant = joint.grants.first(where: {
            $0.commitmentID == other.commitmentID
        }) else {
            Issue.record("Expected a jointly allocated request and desired commitment")
            return
        }
        let minimum = AllocationGrant(
            commitmentID: existingGrant.commitmentID,
            workItemID: existingGrant.workItemID,
            tier: .intendedMinimum,
            amount: .duration(try PlanningDuration(minutes: 30)),
            scheduleCandidate: nil,
            reasons: [.restoresMinimum]
        )
        let desired = AllocationGrant(
            commitmentID: existingGrant.commitmentID,
            workItemID: existingGrant.workItemID,
            tier: existingGrant.tier,
            amount: .duration(try PlanningDuration(minutes: 30)),
            scheduleCandidate: nil,
            reasons: existingGrant.reasons
        )
        let layered = AllocationPlan(
            grants: joint.grants.filter { $0 != existingGrant } + [minimum, desired],
            deficits: joint.deficits,
            tradeoffs: joint.tradeoffs
        )

        let probes = try AllocationPolicyEngine().requestTradeoffProbePlans(
            context: built.context,
            plans: [layered]
        )
        guard let requestHonor = probes.plans.first(where: { plan in
            plan.grants.contains { $0.workItemID == fixture.planningWorkItemID }
                && plan.deficits.contains {
                    $0.commitmentID == other.commitmentID
                        && $0.tier == existingGrant.tier
                }
        }) else {
            Issue.record("Expected a request-honor probe")
            return
        }
        #expect(requestHonor.grants.contains { $0 == minimum })
        #expect(!requestHonor.grants.contains { $0 == desired })
        #expect(!requestHonor.deficits.contains {
            $0.commitmentID == other.commitmentID && $0.tier == .intendedMinimum
        })
    }

    @Test("Request tradeoff probe exhaustion fails closed before selecting a partial frontier")
    func requestTradeoffProbeLimitIsTypedAndFailsClosed() async throws {
        let fixture = try WorkItemRequestTestFixture()
        var others: [(item: WorkItem, commitmentID: CommitmentID)] = []
        var evidence: [PlanningIntentEvidence] = []
        for index in 0..<70 {
            let other = try fixture.insertOtherWork(
                title: "경쟁 목표 \(index)",
                minutes: 1,
                strength: .intended,
                role: .maintain
            )
            others.append((other.item, other.commitmentID))
            evidence.append(.confirmed(other.intent))
        }
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(181 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: evidence
        )
        let built = try await fixture.builder.build(request: request)
        let targetCommitmentID = try #require(built.context.commitments.first {
            $0.intentSource == .workItemPlanningRequest
        }?.id)
        let grants = [AllocationGrant(
            commitmentID: targetCommitmentID,
            workItemID: fixture.planningWorkItemID,
            tier: .requestedDesired,
            amount: .duration(try PlanningDuration(minutes: 120)),
            scheduleCandidate: nil,
            reasons: [.advancesMaintainDesired]
        )] + others.map { other in
            AllocationGrant(
                commitmentID: other.commitmentID,
                workItemID: WorkItemID(
                    rawValue: "work-item:\(other.item.id.uuidString.lowercased())"
                ),
                tier: .maintainDesired,
                amount: .duration(try! PlanningDuration(minutes: 1)),
                scheduleCandidate: nil,
                reasons: [.advancesMaintainDesired]
            )
        }
        let joint = AllocationPlan(grants: grants, deficits: [], tradeoffs: [])
        let placement = Phase6GPlacementSpy(result: PlacementResult(
            candidates: [],
            failures: [.incompleteEvidence],
            searchEvidence: .none
        ))
        let outcome = try PlanningFromContextPipeline(
            allocationEngine: WorkItemRequestFixedProbeAllocationEngine(
                plans: [joint]
            ),
            placementEngine: placement
        ).plan(context: built.context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("A truncated probe frontier must not select a request Proposal")
            return
        }
        #expect(options.contains { option in
            option.kind == .searchLimitReached
                && option.placementFailures.contains {
                    if case .searchLimitReached(let exploredBranches) = $0 {
                        return exploredBranches > 0
                    }
                    return false
                }
        })
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
        #expect(placement.count() <= 65)
    }

    @Test("A request cannot erase unresolved geometry among multiple existing desired goals")
    func unresolvedExistingDesiredGeometryCannotAutoSelectRequest() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let first = try fixture.insertOtherWork(
            title: "기존 목표 A",
            minutes: 80,
            strength: .intended,
            role: .maintain
        )
        let second = try fixture.insertOtherWork(
            title: "기존 목표 B",
            minutes: 80,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(280 * 60)
        )
        let sharedDeadline = period.start.addingTimeInterval(120 * 60)
        fixture.item.deadline = .exactDateTime(sharedDeadline)
        fixture.item.updatedAt = fixture.now.addingTimeInterval(1)
        first.item.deadline = .exactDateTime(sharedDeadline)
        first.item.updatedAt = fixture.now.addingTimeInterval(1)
        second.item.deadline = .exactDateTime(sharedDeadline)
        second.item.updatedAt = fixture.now.addingTimeInterval(1)
        try fixture.context.save()

        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(first.intent), .confirmed(second.intent)]
        )
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Unresolved existing geometry must not auto-select the request")
            return
        }
        #expect(options.contains {
            $0.kind == .resolvePlacementConflict
                && $0.placementFailures.contains(.userDecisionRequired)
        })
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
        #expect(!options.contains { $0.kind == .preserveExistingDesired })
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Neutral arbitration compares against the lawful existing focus frontier")
    func neutralChoiceExcludesPreexistingMaintainDeficit() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let focus = try fixture.insertOtherWork(
            title: "기존 집중 목표",
            minutes: 60,
            strength: .intended,
            role: .focus
        )
        let maintain = try fixture.insertOtherWork(
            title: "기존 유지 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(60 * 60)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 60,
            period: period,
            intentEvidence: [.confirmed(focus.intent), .confirmed(maintain.intent)]
        )

        guard case .resolutionRequired(let options) = outcome,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Neutral request must compare with the lawful focus-first baseline")
            return
        }
        #expect(choice.commitmentIDs == [focus.commitmentID])
        #expect(choice.commitmentImpacts == [ResolutionCommitmentImpact(
            commitmentID: focus.commitmentID,
            unmetDuration: try PlanningDuration(minutes: 60)
        )])
        #expect(!choice.commitmentIDs.contains(maintain.commitmentID))
    }

    @Test("Request conflict impact reports only the positive deficit delta from baseline")
    func requestConflictImpactUsesBaselineDeficitDelta() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "부분 확보 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(121 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 60,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let built = try await fixture.builder.build(request: request)
        let otherItem = try #require(built.context.workGraph.items.first {
            $0.commitmentID == other.commitmentID
        })
        let targetItem = try #require(built.context.workGraph.items.first {
            $0.id == fixture.planningWorkItemID
        })
        let divisibleOther = PlanningWorkItem(
            id: otherItem.id,
            commitmentID: otherItem.commitmentID,
            source: otherItem.source,
            kind: otherItem.kind,
            dependencies: otherItem.dependencies,
            divisibility: .divisible(
                minimumChunk: try PlanningDuration(minutes: 30)
            ),
            executionConstraint: otherItem.executionConstraint
        )
        let context = PlanningContext(
            revision: built.context.revision,
            now: built.context.now,
            horizon: built.context.horizon,
            commitments: built.context.commitments,
            workGraph: try WorkGraph(items: [targetItem, divisibleOther]),
            resources: built.context.resources,
            demandEstimates: built.context.demandEstimates,
            timeState: built.context.timeState,
            routinePeriodTargetEvidence: built.context.routinePeriodTargetEvidence,
            proposalCancellationReadModel: built.context.proposalCancellationReadModel,
            workItemRequest: built.context.workItemRequest
        )
        let targetID = WorkItemPlanningRequestContract.targetCommitmentID(
            request.workItemRequest!
        )
        let targetGrant = AllocationGrant(
            commitmentID: targetID,
            workItemID: targetItem.id,
            tier: .requestedDesired,
            amount: .duration(try PlanningDuration(minutes: 60)),
            scheduleCandidate: nil,
            reasons: [.advancesMaintainDesired]
        )
        let otherGrant = AllocationGrant(
            commitmentID: other.commitmentID,
            workItemID: otherItem.id,
            tier: .maintainDesired,
            amount: .duration(try PlanningDuration(minutes: 30)),
            scheduleCandidate: nil,
            reasons: [.advancesMaintainDesired]
        )
        let targetPlan = AllocationPlan(
            grants: [targetGrant, otherGrant],
            deficits: [AllocationDeficit(
                commitmentID: other.commitmentID,
                tier: .maintainDesired,
                amount: .duration(try PlanningDuration(minutes: 30)),
                failure: .userDecisionRequired
            )],
            tradeoffs: []
        )
        let dominatedTargetPlan = AllocationPlan(
            grants: [targetGrant],
            deficits: [AllocationDeficit(
                commitmentID: other.commitmentID,
                tier: .maintainDesired,
                amount: .duration(try PlanningDuration(minutes: 60)),
                failure: .userDecisionRequired
            )],
            tradeoffs: []
        )
        let fullOtherGrant = AllocationGrant(
            commitmentID: other.commitmentID,
            workItemID: otherItem.id,
            tier: .maintainDesired,
            amount: .duration(try PlanningDuration(minutes: 60)),
            scheduleCandidate: nil,
            reasons: [.advancesMaintainDesired]
        )
        let preservePlan = AllocationPlan(
            grants: [fullOtherGrant],
            deficits: [AllocationDeficit(
                commitmentID: targetID,
                tier: .requestedDesired,
                amount: .duration(try PlanningDuration(minutes: 60)),
                failure: .allocationCapacityExhausted
            )],
            tradeoffs: []
        )
        let plans = [targetPlan, dominatedTargetPlan, preservePlan]
        let placements = Dictionary(uniqueKeysWithValues: try plans.map { plan in
            (
                PlacementIdentity.allocationPlanKey(plan),
                try SchedulePlacementEngine().place(plan: plan, in: context)
            )
        })
        let outcome = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans(plans)),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: placements)
        ).plan(context: context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("A positive baseline delta must produce an exact request choice")
            return
        }
        #expect(choice.commitmentIDs == [other.commitmentID])
        #expect(choice.commitmentImpacts == [ResolutionCommitmentImpact(
            commitmentID: other.commitmentID,
            unmetDuration: try PlanningDuration(minutes: 30)
        )])

        let kindMismatchPreserve = AllocationPlan(
            grants: [fullOtherGrant],
            deficits: [
                AllocationDeficit(
                    commitmentID: other.commitmentID,
                    tier: .maintainDesired,
                    amount: try .occurrences(1),
                    failure: .allocationCapacityExhausted
                ),
                AllocationDeficit(
                    commitmentID: targetID,
                    tier: .requestedDesired,
                    amount: .duration(try PlanningDuration(minutes: 60)),
                    failure: .allocationCapacityExhausted
                ),
            ],
            tradeoffs: []
        )
        let mismatchPlans = [targetPlan, kindMismatchPreserve]
        let mismatchPlacements = Dictionary(uniqueKeysWithValues: try mismatchPlans.map { plan in
            (
                PlacementIdentity.allocationPlanKey(plan),
                try SchedulePlacementEngine().place(plan: plan, in: context)
            )
        })
        let mismatch = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans(mismatchPlans)),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: mismatchPlacements),
            simulator: WorkItemRequestPassThroughSimulator(),
            validator: WorkItemRequestAlwaysValidValidator()
        ).plan(context: context, scope: built.scope)
        guard case .resolutionRequired(let mismatchOptions) = mismatch else {
            Issue.record("Mismatched deficit kinds must fail closed")
            return
        }
        #expect(mismatchOptions.contains {
            $0.kind == .resolvePlacementConflict
                && $0.placementFailures == [.incompleteEvidence]
        })
        #expect(!mismatchOptions.contains {
            $0.kind == .chooseWorkItemRequestTradeoff
        })
    }

    @Test("Incomparable target-honor deficit profiles cannot be hidden behind one union choice")
    func incomparableTargetDeficitProfilesFailClosed() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 60)
        let first = try fixture.insertOtherWork(
            title: "기존 목표 A",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let second = try fixture.insertOtherWork(
            title: "기존 목표 B",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 60,
            period: period,
            intentEvidence: [.confirmed(first.intent), .confirmed(second.intent)]
        )
        let built = try await fixture.builder.build(request: request)
        let targetCommitmentID = WorkItemPlanningRequestContract.targetCommitmentID(
            try #require(request.workItemRequest)
        )
        let targetItem = try #require(built.context.workGraph.items.first {
            $0.id == fixture.planningWorkItemID
        })
        let firstItem = try #require(built.context.workGraph.items.first {
            $0.commitmentID == first.commitmentID
        })
        let secondItem = try #require(built.context.workGraph.items.first {
            $0.commitmentID == second.commitmentID
        })
        func grant(
            _ commitmentID: CommitmentID,
            _ itemID: WorkItemID,
            _ tier: AllocationTier
        ) -> AllocationGrant {
            AllocationGrant(
                commitmentID: commitmentID,
                workItemID: itemID,
                tier: tier,
                amount: .duration(try! PlanningDuration(minutes: 60)),
                scheduleCandidate: nil,
                reasons: [.advancesMaintainDesired]
            )
        }
        func deficit(
            _ commitmentID: CommitmentID,
            _ tier: AllocationTier
        ) -> AllocationDeficit {
            AllocationDeficit(
                commitmentID: commitmentID,
                tier: tier,
                amount: .duration(try! PlanningDuration(minutes: 60)),
                failure: .userDecisionRequired
            )
        }
        let targetGrant = grant(
            targetCommitmentID,
            targetItem.id,
            .requestedDesired
        )
        let firstGrant = grant(first.commitmentID, firstItem.id, .maintainDesired)
        let secondGrant = grant(second.commitmentID, secondItem.id, .maintainDesired)
        let targetAndFirst = AllocationPlan(
            grants: [targetGrant, firstGrant],
            deficits: [deficit(second.commitmentID, .maintainDesired)],
            tradeoffs: []
        )
        let targetAndSecond = AllocationPlan(
            grants: [targetGrant, secondGrant],
            deficits: [deficit(first.commitmentID, .maintainDesired)],
            tradeoffs: []
        )
        let preserveBoth = AllocationPlan(
            grants: [firstGrant, secondGrant],
            deficits: [AllocationDeficit(
                commitmentID: targetCommitmentID,
                tier: .requestedDesired,
                amount: .duration(try PlanningDuration(minutes: 60)),
                failure: .allocationCapacityExhausted
            )],
            tradeoffs: []
        )
        let plans = [targetAndFirst, targetAndSecond, preserveBoth]
        let placements = Dictionary(uniqueKeysWithValues: try plans.map { plan in
            (
                PlacementIdentity.allocationPlanKey(plan),
                try SchedulePlacementEngine().place(plan: plan, in: built.context)
            )
        })
        let outcome = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans(plans)),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: placements)
        ).plan(context: built.context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Incomparable request sacrifices must fail closed")
            return
        }
        #expect(options.contains {
            $0.kind == .resolvePlacementConflict
                && $0.placementFailures == [.userDecisionRequired]
        })
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
    }

    @Test("An unproven preserve-existing family search cannot auto-select the request")
    func searchLimitInCompetingFamilyFailsClosed() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(121 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let built = try await fixture.builder.build(request: request)
        guard case .plans(let plans) = try AllocationPolicyEngine().allocate(
            context: built.context
        ), let targetPlan = plans.first(where: {
            WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: $0,
                request: request.workItemRequest!
            )
        }), plans.contains(where: {
            !$0.grants.contains { $0.workItemID == fixture.planningWorkItemID }
        }) else {
            Issue.record("Expected request-first and preserve-existing families")
            return
        }
        let targetPlacement = try SchedulePlacementEngine().place(
            plan: targetPlan,
            in: built.context
        )
        var placements: [String: PlacementResult] = [:]
        for plan in plans {
            let key = PlacementIdentity.allocationPlanKey(plan)
            placements[key] = plan == targetPlan
                ? targetPlacement
                : PlacementResult(
                    candidates: [],
                    failures: [.searchLimitReached(exploredStates: 20_000)],
                    searchEvidence: PlacementSearchEvidence(
                        exploredStates: 20_000,
                        stateLimit: 20_000,
                        candidateLimit: 64,
                        limitReached: true
                    )
                )
        }
        let outcome = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans(plans)),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: placements)
        ).plan(context: built.context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Search exhaustion must not auto-select the request family")
            return
        }
        #expect(options.contains { $0.kind == .searchLimitReached })
    }

    @Test("An unresolved full plan search blocks a choice between successful probes")
    func fullPlanSearchLimitPrecedesRequestChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(121 * 60)
        )
        let request = fixture.planningRequest(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let built = try await fixture.builder.build(request: request)
        guard case .plans(let allocated) = try AllocationPolicyEngine().allocate(
            context: built.context
        ), let target = allocated.first(where: {
            WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: $0,
                request: request.workItemRequest!
            )
        }), let preserved = allocated.first(where: { plan in
            !plan.grants.contains { $0.workItemID == fixture.planningWorkItemID }
                && plan.grants.contains { $0.commitmentID == other.commitmentID }
        }) else {
            Issue.record("Expected target-honor and preserve-existing allocation families")
            return
        }
        let full = AllocationPlan(
            grants: target.grants.filter { $0.commitmentID != other.commitmentID }
                + preserved.grants.filter { $0.commitmentID == other.commitmentID },
            deficits: [],
            tradeoffs: []
        )
        var placements: [String: PlacementResult] = [:]
        placements[PlacementIdentity.allocationPlanKey(full)] = PlacementResult(
            candidates: [],
            failures: [.searchLimitReached(exploredStates: 20_000)],
            searchEvidence: PlacementSearchEvidence(
                exploredStates: 20_000,
                stateLimit: 20_000,
                candidateLimit: 64,
                limitReached: true
            )
        )
        placements[PlacementIdentity.allocationPlanKey(target)] = try SchedulePlacementEngine()
            .place(plan: target, in: built.context)
        placements[PlacementIdentity.allocationPlanKey(preserved)] = try SchedulePlacementEngine()
            .place(plan: preserved, in: built.context)

        let outcome = try PlanningFromContextPipeline(
            allocationEngine: Phase6GFixedAllocationEngine(
                outcome: .plans([full, target, preserved])
            ),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: placements)
        ).plan(context: built.context, scope: built.scope)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Unresolved full feasibility must block a request choice")
            return
        }
        #expect(options.contains { $0.kind == .searchLimitReached })
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
    }

    @Test("An explicit target focus policy keeps its existing precedence without another choice")
    func explicitTargetPolicyAvoidsRedundantChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "유지 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let targetIntent = try fixture.intent(
            strength: .intended,
            role: .focus,
            target: .desired(.duration(try PlanningDuration(minutes: 120)))
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)).addingTimeInterval(2 * 3_600)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(targetIntent), .confirmed(other.intent)]
        )
        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary else {
            Issue.record("Explicit focus policy must produce its request Proposal")
            return
        }
        #expect(proposal.scheduleCandidates.first?.tier == .focusDesired)
    }

    @Test(
        "A Project aggregate desired or band target keeps only its exact residual",
        arguments: [false, true]
    )
    func projectAggregateDemandUsesStepRequestResidual(
        usesBand: Bool
    ) async throws {
        let fixture = try WorkItemRequestTestFixture(
            projectLinked: true,
            estimatedMinutes: 60
        )
        let project = try #require(fixture.project)
        let projectID = try #require(fixture.projectID)
        let sibling = WorkItem(
            title: "Sibling Step",
            estimatedMinutes: 60,
            project: project,
            createdAt: fixture.now.addingTimeInterval(-86_400)
        )
        fixture.context.insert(sibling)
        try fixture.context.save()
        let desired = TargetAmount.duration(try PlanningDuration(minutes: 120))
        let allocationTarget: AllocationTargetIntent = if usesBand {
            .band(try AllocationTargetBand(
                minimum: .duration(try PlanningDuration(minutes: 60)),
                desired: desired
            ))
        } else {
            .desired(desired)
        }
        let projectIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: projectID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .until(fixture.now.addingTimeInterval(8 * 3_600)),
                allocationTarget: allocationTarget
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(projectIntent)]
        )

        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary,
              let witness = proposal.requestFeasibilityWitness else {
            Issue.record("Step request must satisfy the matching Project aggregate residual")
            return
        }
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(proposal.scheduleCandidates[0].workItemID == fixture.planningWorkItemID)
        #expect(proposal.scheduleCandidates[0].interval.durationMinutes == 120)
        #expect(witness.placement.scheduleCandidates.count == 1)
        #expect(fixture.item.estimatedMinutes == 60)
        #expect(sibling.estimatedMinutes == 60)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("An explicit maintain request preserves an existing focus winner without ambiguity")
    func explicitMaintainRequestPreservesExistingFocus() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "기존 집중 목표",
            minutes: 60,
            strength: .intended,
            role: .focus
        )
        let targetIntent = try fixture.intent(
            strength: .intended,
            role: .maintain,
            target: .desired(.duration(try PlanningDuration(minutes: 120)))
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(121 * 60)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(targetIntent), .confirmed(other.intent)]
        )

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Existing focus policy must produce a no-write resolution")
            return
        }
        #expect(options.contains {
            $0.kind == .preserveExistingDesired
                && $0.commitmentIDs == [other.commitmentID]
        })
        #expect(!options.contains { $0.kind == .chooseWorkItemRequestTradeoff })
        #expect(!options.flatMap(\.placementFailures).contains(
            .workItemRequestContractViolation(fixture.planningWorkItemID)
        ))
    }

    @Test("Explicit focus peers require a request-scoped choice")
    func explicitSameTierCompetitionRequiresChoice() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let other = try fixture.insertOtherWork(
            title: "동급 집중 목표",
            minutes: 60,
            strength: .intended,
            role: .focus
        )
        let targetIntent = try fixture.intent(
            strength: .intended,
            role: .focus,
            target: .desired(.duration(try PlanningDuration(minutes: 120)))
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let outcome = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(targetIntent), .confirmed(other.intent)]
        )

        guard case .resolutionRequired(let options) = outcome,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Same-tier explicit competition must remain ambiguous")
            return
        }
        #expect(choice.commitmentIDs == [other.commitmentID])
        #expect(choice.workItemIDs == [other.item.id].map {
            WorkItemID(rawValue: "work-item:\($0.uuidString.lowercased())")
        })
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Live overlapping target schedule blocks while cancelled history does not")
    func targetScheduleOverlapUsesOnlyLiveAppliedRows() async throws {
        let live = try WorkItemRequestTestFixture()
        let period = live.period(
            start: live.now.addingTimeInterval(3_600),
            end: live.now.addingTimeInterval(8 * 3_600)
        )
        try live.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(3_600),
            blocksPlanning: false
        )
        await #expect(throws: PlanningError.self) {
            _ = try await live.outcome(durationMinutes: 60, period: period)
        }

        let cancelled = try WorkItemRequestTestFixture()
        let cancelledPeriod = cancelled.period(
            start: cancelled.now.addingTimeInterval(3_600),
            end: cancelled.now.addingTimeInterval(8 * 3_600)
        )
        try cancelled.insertLinkedBlock(
            state: .cancelled,
            start: cancelledPeriod.start,
            end: cancelledPeriod.start.addingTimeInterval(3_600),
            blocksPlanning: true
        )
        let proposal = try await cancelled.proposal(
            durationMinutes: 60,
            period: cancelledPeriod
        )
        #expect(proposal.scheduleCandidates.count == 1)
    }

    @Test("Occupied system-movable block cannot be moved for a create-only request")
    func createOnlyTreatsMovableCapacityAsOccupied() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(181 * 60)
        )
        try fixture.insertUnlinkedBlock(
            kind: .flexibleWork,
            constraint: .flexible,
            approvalSource: .planningProposal,
            start: fixture.now.addingTimeInterval(61 * 60),
            end: fixture.now.addingTimeInterval(121 * 60),
            isUserLocked: false
        )
        let outcome = try await fixture.outcome(durationMinutes: 120, period: period)
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Occupied movable capacity must block create-only request")
            return
        }
        let hasAtomicFailure = options.flatMap(\.placementFailures).contains {
            if case .atomicWorkCannotFit(fixture.planningWorkItemID) = $0 {
                return true
            }
            return false
        }
        if !hasAtomicFailure {
            Issue.record("Expected contiguous failure, got \(options)")
        }
    }

    @Test("Protected, fixed, flexible and Calendar occupancy cannot be bypassed")
    func occupiedCapacityKindsAllFailClosed() async throws {
        let cases: [(ScheduledBlockKind, ScheduleConstraint, ScheduleApprovalSource, Bool)] = [
            (.sleep, .protected, .directUser, true),
            (.maruneFixed, .hard, .directUser, true),
            (.flexibleWork, .flexible, .directUser, false),
            (.appleFixed, .hard, .calendarImport, true),
        ]
        for (kind, constraint, source, locked) in cases {
            let fixture = try WorkItemRequestTestFixture()
            let period = fixture.period(
                start: fixture.now.addingTimeInterval(60),
                end: fixture.now.addingTimeInterval(181 * 60)
            )
            try fixture.insertUnlinkedBlock(
                kind: kind,
                constraint: constraint,
                approvalSource: source,
                start: fixture.now.addingTimeInterval(61 * 60),
                end: fixture.now.addingTimeInterval(121 * 60),
                isUserLocked: locked
            )
            let outcome = try await fixture.outcome(
                durationMinutes: 120,
                period: period
            )
            guard case .resolutionRequired = outcome else {
                Issue.record("\(kind) occupancy unexpectedly produced a Proposal")
                continue
            }
            #expect(try fixture.context.fetchCount(
                FetchDescriptor<ScheduledBlock>()
            ) == 1)
        }
    }

    @Test("Historical execution never reduces the explicit requested amount")
    func historicalExecutionDoesNotDeductRequest() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 45)
        fixture.context.insert(ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            actualStart: fixture.now.addingTimeInterval(-2 * 86_400),
            actualEnd: fixture.now.addingTimeInterval(-2 * 86_400 + 5_400),
            actualDurationSeconds: 5_400,
            titleSnapshot: fixture.item.title,
            originKind: .projectStepWork,
            projectStepIDSnapshot: fixture.workItemID,
            lifeAreaIDSnapshot: fixture.areaID,
            finalizedAt: fixture.now.addingTimeInterval(-2 * 86_400 + 5_400),
            createdAt: fixture.now.addingTimeInterval(-2 * 86_400)
        ))
        try fixture.context.save()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period
        )
        #expect(proposal.scheduleCandidates.only?.interval.durationMinutes == 120)
        #expect(fixture.item.estimatedMinutes == 45)
    }

    @Test("Transient request provenance cannot cross confirmed-intent construction")
    func transientAuthorityCannotBecomeConfirmedIntent() throws {
        #expect(throws: PlanningError.self) {
            _ = try ConfirmedCommitmentIntent(
                commitmentSource: .explicit(sourceID: UUID()),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .unspecified,
                    horizon: .daily,
                    allocationTarget: .desired(.duration(
                        PlanningDuration(minutes: 60)
                    ))
                ),
                intentSource: .workItemPlanningRequest,
                scope: .persistent
            )
        }
    }

    @Test("Nil request preserves the caller's ordinary planning horizon")
    func nilRequestRegression() {
        let now = Date()
        let horizon = DateInterval(
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(86_400)
        )
        let request = PlanningRequest(now: now, horizon: horizon)
        #expect(request.workItemRequest == nil)
        #expect(request.horizon == horizon)
    }

    @Test("Repair purpose is distinct from general request identity")
    func repairPurposeParticipatesInRequestFingerprint() throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let scheduledBlockID = UUID()
        let general = try WorkItemPlanningRequest(
            source: fixture.source,
            purpose: .general,
            requestedDuration: PlanningDuration(minutes: 75),
            selectedPeriod: period
        )
        let repair = try WorkItemPlanningRequest(
            source: fixture.source,
            purpose: .repairUnusedScheduledTime(scheduledBlockID: scheduledBlockID),
            requestedDuration: PlanningDuration(minutes: 75),
            selectedPeriod: period
        )

        #expect(general.mode == .completion)
        #expect(repair.mode == .completion)
        #expect(general.conditionCanonicalComponents != repair.conditionCanonicalComponents)
        #expect(repair.conditionCanonicalComponents.contains(
            scheduledBlockID.uuidString.lowercased()
        ))
    }

    @Test("Repair request does not subtract future same-item coverage")
    func repairRequestCoexistsWithFutureSameItemSchedule() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 45)
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        let repairedBlockID = UUID()
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(60 * 60),
            blocksPlanning: true
        )
        let repair = try WorkItemPlanningRequest(
            source: fixture.source,
            purpose: .repairUnusedScheduledTime(scheduledBlockID: repairedBlockID),
            requestedDuration: PlanningDuration(minutes: 75),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(contextBuilder: fixture.builder).plan(
            request: PlanningRequest(
                now: fixture.now,
                horizon: DateInterval(start: fixture.now, end: period.end),
                capacityAuthority: .userRequestedCandidateTime,
                workItemRequest: repair
            )
        )
        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary else {
            Issue.record("Expected a repair proposal alongside existing future coverage: \(outcome)")
            return
        }

        #expect(proposal.scheduleCandidates.only?.interval.durationMinutes == 75)
        #expect(fixture.item.estimatedMinutes == 45)
    }

    private func context(
        _ value: PlanningContext,
        sustainability: SustainabilityLevel
    ) -> PlanningContext {
        PlanningContext(
            revision: value.revision,
            now: value.now,
            horizon: value.horizon,
            commitments: value.commitments,
            workGraph: value.workGraph,
            resources: value.resources,
            demandEstimates: value.demandEstimates,
            timeState: PlanningTimeState(
                temporalPressure: value.timeState.temporalPressure,
                sustainabilityState: SustainabilityState(
                    level: sustainability,
                    evidence: [],
                    confidence: .high
                ),
                allocationAlignment: value.timeState.allocationAlignment
            ),
            routinePeriodTargetEvidence: value.routinePeriodTargetEvidence,
            proposalCancellationReadModel: value.proposalCancellationReadModel,
            workItemRequest: value.workItemRequest
        )
    }
}

private struct WorkItemRequestFixedProbeAllocationEngine: AllocationPolicyEvaluating {
    let plans: [AllocationPlan]

    func allocate(context _: PlanningContext) throws -> AllocationPolicyOutcome {
        .plans(plans)
    }

    func requestTradeoffProbePlans(
        context: PlanningContext,
        plans: [AllocationPlan]
    ) throws -> RequestTradeoffProbeResult {
        try AllocationPolicyEngine().requestTradeoffProbePlans(
            context: context,
            plans: plans
        )
    }
}

private struct WorkItemRequestPassThroughSimulator: ProposalSimulating {
    func simulate(
        candidate: PlacementDraft,
        in context: PlanningContext
    ) throws -> SimulatedScheduleCandidate {
        SimulatedScheduleCandidate(
            placement: candidate,
            basedOnRevision: context.revision,
            projectedCommitments: context.commitments,
            projectedWorkGraph: context.workGraph,
            projectedResources: context.resources,
            projectedDemandEstimates: context.demandEstimates,
            projectedState: context.timeState
        )
    }
}

private struct WorkItemRequestAlwaysValidValidator: ProposalValidating {
    func validate(
        candidate _: SimulatedScheduleCandidate,
        in _: PlanningContext
    ) -> ProposalValidationResult {
        .valid
    }
}

@MainActor
final class WorkItemRequestTestFixture {
    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let builder: PlanningContextBuilder
    let calendar = Phase6BTestSupport.calendar()
    let now: Date
    let areaID: UUID
    let workItemID: UUID
    let projectID: UUID?
    let area: LifeArea
    let project: Project?
    let item: WorkItem
    let context: ModelContext

    init(
        now: Date = Date(),
        projectLinked: Bool = false,
        projectStatus: ProjectStatus = .active,
        projectPace: PaceState = .frontline,
        estimatedMinutes: Int? = nil,
        status: WorkItemStatus = .notStarted,
        deadline: WorkItemDeadline = .none,
        projectDeadline: Date? = nil,
        persistence: PersistenceController? = nil,
        currentTimeProvider: ScheduleStoreActor.CurrentTimeProvider? = nil
    ) throws {
        let persistence = try persistence ?? PersistenceController.preview()
        self.persistence = persistence
        self.now = now
        areaID = UUID()
        workItemID = UUID()
        context = persistence.container.mainContext
        area = LifeArea(
            id: areaID,
            name: "Request Area",
            createdAt: now.addingTimeInterval(-86_400)
        )
        if projectLinked {
            let id = UUID()
            projectID = id
            let value = Project(
                id: id,
                title: "Request Project",
                deadline: projectDeadline,
                status: projectStatus,
                paceState: projectPace,
                lifeArea: area,
                createdAt: now.addingTimeInterval(-86_400)
            )
            project = value
            item = WorkItem(
                id: workItemID,
                title: "Request Step",
                status: status,
                estimatedMinutes: estimatedMinutes,
                deadline: deadline,
                project: value,
                createdAt: now.addingTimeInterval(-86_400)
            )
            context.insert(value)
        } else {
            projectID = nil
            project = nil
            item = WorkItem(
                id: workItemID,
                title: "Request Work",
                status: status,
                estimatedMinutes: estimatedMinutes,
                deadline: deadline,
                standaloneLifeArea: area,
                createdAt: now.addingTimeInterval(-86_400)
            )
        }
        context.insert(area)
        context.insert(item)
        try context.save()
        if let currentTimeProvider {
            owner = ScheduleStoreActor(
                modelContainer: persistence.container,
                operationalGate: persistence.operationalGate,
                currentTimeProvider: currentTimeProvider
            )
        } else {
            owner = persistence.planningOwner
        }
        builder = PlanningContextBuilder(sourceReader: owner, calendar: calendar)
    }

    var source: WorkItemPlanningRequestSource {
        if let projectID {
            .projectStep(
                workItemID: workItemID,
                projectID: projectID,
                lifeAreaID: areaID
            )
        } else {
            .standaloneWorkItem(workItemID: workItemID, lifeAreaID: areaID)
        }
    }

    var planningWorkItemID: WorkItemID {
        switch source {
        case .standaloneWorkItem:
            WorkItemID(rawValue: "work-item:\(workItemID.uuidString.lowercased())")
        case .projectStep:
            WorkItemID(rawValue: "project-step:\(workItemID.uuidString.lowercased())")
        }
    }

    func period(start: Date, end: Date) -> PlanningTimeInterval {
        try! PlanningTimeInterval(start: start, end: end)
    }

    /// The first quarter hour at or after `date`. Since step 1 S12 a block starts on a quarter hour, so
    /// a period that a request must fill exactly starts on one; the fixture's clock is the real one.
    func quarterHour(atOrAfter date: Date) -> Date {
        PlacementGrid.roundedUp(date)
    }

    func request(
        durationMinutes: Int,
        period: PlanningTimeInterval,
        choice: WorkItemPlanningRequestChoice = .undecided
    ) throws -> WorkItemPlanningRequest {
        try WorkItemPlanningRequest(
            source: source,
            requestedDuration: PlanningDuration(minutes: durationMinutes),
            selectedPeriod: period,
            choice: choice
        )
    }

    func planningRequest(
        durationMinutes: Int,
        period: PlanningTimeInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        choice: WorkItemPlanningRequestChoice = .undecided
    ) -> PlanningRequest {
        PlanningRequest(
            now: now,
            horizon: DateInterval(start: min(now, period.start), end: period.end),
            intentEvidence: intentEvidence,
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try! request(
                durationMinutes: durationMinutes,
                period: period,
                choice: choice
            )
        )
    }

    func outcome(
        durationMinutes: Int,
        period: PlanningTimeInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        choice: WorkItemPlanningRequestChoice = .undecided
    ) async throws -> PlanningOutcome {
        try await PlanningOrchestrator(contextBuilder: builder).plan(
            request: planningRequest(
                durationMinutes: durationMinutes,
                period: period,
                intentEvidence: intentEvidence,
                choice: choice
            )
        )
    }

    func insertOtherWork(
        title: String,
        minutes: Int,
        strength: CommitmentStrength,
        role: CommitmentRole,
        minimumMinutes: Int? = nil
    ) throws -> (
        item: WorkItem,
        commitmentID: CommitmentID,
        intent: ConfirmedCommitmentIntent
    ) {
        let id = UUID()
        let item = WorkItem(
            id: id,
            title: title,
            estimatedMinutes: minutes,
            standaloneLifeArea: area,
            createdAt: now.addingTimeInterval(-86_400)
        )
        context.insert(item)
        try context.save()
        let desired = try TargetAmount.duration(PlanningDuration(minutes: minutes))
        let target: AllocationTargetIntent
        if let minimumMinutes {
            target = .band(try AllocationTargetBand(
                minimum: .duration(PlanningDuration(minutes: minimumMinutes)),
                desired: desired
            ))
        } else {
            target = .desired(desired)
        }
        let intent = try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: id),
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: .until(now.addingTimeInterval(8 * 3_600)),
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        return (
            item,
            CommitmentResolver.commitmentID(for: .workItem(workItemID: id)),
            intent
        )
    }

    func proposal(
        durationMinutes: Int,
        period: PlanningTimeInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        choice: WorkItemPlanningRequestChoice = .undecided
    ) async throws -> PlanningProposal {
        let value = try await outcome(
            durationMinutes: durationMinutes,
            period: period,
            intentEvidence: intentEvidence,
            choice: choice
        )
        guard case .proposals(let ranked) = value,
              let proposal = ranked.primary else {
            throw PlanningError.internalInvariantViolation(
                "expected WorkItem request proposal: \(value)"
            )
        }
        return proposal
    }

    func intent(
        strength: CommitmentStrength,
        role: CommitmentRole,
        target: AllocationTargetIntent
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: workItemID),
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: .until(now.addingTimeInterval(8 * 3_600)),
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
    }

    func insertLinkedBlock(
        state: ScheduledPlanState,
        start: Date,
        end: Date,
        blocksPlanning: Bool
    ) throws {
        let block = ScheduledBlock(
            title: "Existing target",
            kind: .projectStepWork,
            planState: state,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: Int(end.timeIntervalSince(start) / 60),
            blocksPlanning: blocksPlanning,
            approvedAt: start.addingTimeInterval(-3_600),
            cancelledAt: state == .cancelled ? start.addingTimeInterval(-600) : nil,
            lifeArea: area,
            createdAt: start.addingTimeInterval(-3_600)
        )
        let source = ProjectWorkBlock(
            projectIDSnapshot: projectID,
            workItemIDSnapshot: workItemID,
            projectTitleSnapshot: project?.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: item.estimatedMinutes ?? 0,
            workItem: item,
            scheduledBlock: block,
            createdAt: start.addingTimeInterval(-3_600)
        )
        block.projectWorkBlock = source
        context.insert(block)
        context.insert(source)
        try context.save()
    }

    func insertUnlinkedBlock(
        kind: ScheduledBlockKind,
        constraint: ScheduleConstraint,
        approvalSource: ScheduleApprovalSource,
        start: Date,
        end: Date,
        isUserLocked: Bool
    ) throws {
        context.insert(ScheduledBlock(
            title: "Occupied",
            kind: kind,
            planState: .planned,
            constraint: constraint,
            availability: .busy,
            approvalSource: approvalSource,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: Int(end.timeIntervalSince(start) / 60),
            isUserLocked: isUserLocked,
            blocksPlanning: true,
            approvedAt: start.addingTimeInterval(-3_600),
            createdAt: start.addingTimeInterval(-3_600)
        ))
        try context.save()
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
