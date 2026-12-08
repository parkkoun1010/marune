import Foundation
import Observation

struct PlanningInteractionTarget: Equatable, Sendable {
    let workItemID: UUID
    let projectID: UUID?
    let lifeAreaID: UUID
    let title: String
    let areaName: String
    let estimatedMinutes: Int?
    let deadline: WorkItemDeadline
    let projectDeadline: Date?

    init(
        workItemID: UUID,
        projectID: UUID?,
        lifeAreaID: UUID,
        title: String,
        areaName: String,
        estimatedMinutes: Int? = nil,
        deadline: WorkItemDeadline = .none,
        projectDeadline: Date? = nil
    ) {
        self.workItemID = workItemID
        self.projectID = projectID
        self.lifeAreaID = lifeAreaID
        self.title = title
        self.areaName = areaName
        self.estimatedMinutes = estimatedMinutes
        self.deadline = deadline
        self.projectDeadline = projectDeadline
    }

    var source: WorkItemPlanningRequestSource {
        if let projectID {
            return .projectStep(
                workItemID: workItemID,
                projectID: projectID,
                lifeAreaID: lifeAreaID
            )
        }
        return .standaloneWorkItem(
            workItemID: workItemID,
            lifeAreaID: lifeAreaID
        )
    }
}

enum PlanningInteractionPeriodPreset: String, Equatable, Hashable, Sendable {
    case today
    case threeDays
    case sevenDays
    case beforeDeadline
    case custom
}

enum PlanningInteractionAmountSource: Equatable, Hashable, Sendable {
    case storedEstimate
    case requestDraft
}

enum PlanningInteractionInputError: Error, Equatable, Sendable {
    case invalidDuration
    case periodRequired
    case invalidPeriod
}

struct PlanningInteractionInput: Equatable, Hashable, Sendable {
    var mode: WorkItemPlanningRequestMode = .completion
    var purpose: WorkItemPlanningRequestPurpose = .general
    var requestedMinutes = 60 {
        didSet { hasSelectedAmount = requestedMinutes > 0 }
    }
    var hasSelectedAmount = false
    var amountSource: PlanningInteractionAmountSource?
    var periodPreset: PlanningInteractionPeriodPreset = .today
    var selectedStartDate: Date?
    var selectedEndDate: Date?
    var selectedPeriodEnd: Date?
    var placement: WorkItemPlanningPlacement = .singleBlock

    func makeRequest(
        target: PlanningInteractionTarget,
        now: Date,
        calendar: Calendar,
        choice: WorkItemPlanningRequestChoice = .undecided
    ) throws -> WorkItemPlanningRequest {
        guard hasSelectedAmount, requestedMinutes > 0 else {
            throw PlanningInteractionInputError.invalidDuration
        }
        guard let selectedStartDate, let selectedEndDate else {
            throw PlanningInteractionInputError.periodRequired
        }
        let startDay = calendar.startOfDay(for: selectedStartDate)
        let start = max(startDay, now)
        let inclusiveEnd = calendar.startOfDay(for: selectedEndDate)
        guard startDay <= inclusiveEnd,
              let calendarEnd = calendar.date(byAdding: .day, value: 1, to: inclusiveEnd) else {
            throw PlanningInteractionInputError.invalidPeriod
        }
        let exclusiveEnd = selectedPeriodEnd ?? calendarEnd
        guard start < exclusiveEnd,
              now < exclusiveEnd else {
            throw PlanningInteractionInputError.invalidPeriod
        }
        return try WorkItemPlanningRequest(
            source: target.source,
            mode: mode,
            purpose: purpose,
            requestedDuration: PlanningDuration(minutes: requestedMinutes),
            selectedPeriod: PlanningTimeInterval(start: start, end: exclusiveEnd),
            placement: placement,
            choice: choice
        )
    }
}

struct PlanningInteractionSubmission: Equatable, Sendable {
    let target: PlanningInteractionTarget
    let input: PlanningInteractionInput
    let request: WorkItemPlanningRequest
    let requestedAt: Date
}

struct PlanningInteractionGeneratedProposal: Equatable, Sendable {
    let submission: PlanningInteractionSubmission
    let loaded: PlanningCommandLoadedContext
    let proposalSet: RankedProposalSet
    let review: ProposalReviewViewData

    var proposal: PlanningProposal { review.proposal }
    var request: WorkItemPlanningRequest {
        loaded.build.scope.workItemRequest ?? submission.request
    }
    var requestScheduleCandidates: [ScheduleCandidate] {
        let targetID = WorkItemPlanningRequestContract.targetID(request)
        return proposal.scheduleCandidates.filter {
            $0.workItemID == targetID
        }.sorted { $0.interval.start < $1.interval.start }
    }
    var proposalDate: Date {
        requestScheduleCandidates.first?.interval.start
            ?? review.proposal.scheduleCandidates[0].interval.start
    }
    var proposalDateInterval: PlanningTimeInterval {
        requestScheduleCandidates.first?.interval
            ?? review.proposal.scheduleCandidates[0].interval
    }
}

enum PlanningInteractionConflictSource: Equatable, Hashable, Sendable {
    case workItem(UUID)
    case project(UUID)
    case routine(UUID)
}

struct PlanningInteractionConflictPresentation: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let source: PlanningInteractionConflictSource
    let title: String
    let unmetDuration: PlanningDuration?
}

struct PlanningInteractionConflictPresentationMapper: Sendable {
    func conflicts(
        options: [ResolutionOption],
        loaded: PlanningCommandLoadedContext
    ) -> [PlanningInteractionConflictPresentation] {
        guard let option = options.first(where: {
            $0.kind == .chooseWorkItemRequestTradeoff
                || $0.kind == .preserveExistingDesired
        }), !option.commitmentIDs.isEmpty else { return [] }
        let commitments = Dictionary(uniqueKeysWithValues:
            loaded.build.context.commitments.map { ($0.id, $0) }
        )
        let impacts = Dictionary(uniqueKeysWithValues:
            option.commitmentImpacts.map { ($0.commitmentID, $0.unmetDuration) }
        )
        let values = option.commitmentIDs.compactMap { id -> PlanningInteractionConflictPresentation? in
            guard let commitment = commitments[id],
                  let sourceAndTitle = sourceAndTitle(
                      commitment.source,
                      reality: loaded.reality
                  ) else { return nil }
            return PlanningInteractionConflictPresentation(
                commitmentID: id,
                source: sourceAndTitle.0,
                title: sourceAndTitle.1,
                unmetDuration: impacts[id]
            )
        }
        guard values.count == option.commitmentIDs.count else { return [] }
        return values.sorted { lhs, rhs in
            if lhs.title != rhs.title {
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            return lhs.commitmentID < rhs.commitmentID
        }
    }

    private func sourceAndTitle(
        _ source: CommitmentSource,
        reality: PlanningRealitySnapshot
    ) -> (PlanningInteractionConflictSource, String)? {
        switch source {
        case .workItem(let id):
            let standalone = reality.standaloneWorkItems.filter { $0.id == id }.map(\.displayTitle)
            let steps = reality.projects.flatMap(\.steps).filter { $0.id == id }.map(\.displayTitle)
            let titles = standalone + steps
            guard titles.count == 1 else { return nil }
            return (.workItem(id), titles[0])
        case .projectStep(let id):
            let titles = reality.projects.flatMap(\.steps)
                .filter { $0.id == id }.map(\.displayTitle)
            guard titles.count == 1 else { return nil }
            return (.workItem(id), titles[0])
        case .project(let id):
            let projects = reality.projects.filter { $0.id == id }
            guard projects.count == 1 else { return nil }
            return (.project(id), projects[0].displayTitle)
        case .routine(let id):
            let routines = reality.routines.filter { $0.id == id }
            guard routines.count == 1 else { return nil }
            return (.routine(id), routines[0].displayTitle)
        case .lifeArea, .explicit:
            return nil
        }
    }
}

struct PlanningInteractionGeneratedResolution: Equatable, Sendable {
    let submission: PlanningInteractionSubmission
    let loaded: PlanningCommandLoadedContext
    let options: [ResolutionOption]
    let conflicts: [PlanningInteractionConflictPresentation]

    init(
        submission: PlanningInteractionSubmission,
        loaded: PlanningCommandLoadedContext,
        options: [ResolutionOption],
        conflicts: [PlanningInteractionConflictPresentation]? = nil
    ) {
        self.submission = submission
        self.loaded = loaded
        self.options = options
        self.conflicts = conflicts
            ?? PlanningInteractionConflictPresentationMapper().conflicts(
                options: options,
                loaded: loaded
            )
    }
}

struct PlanningInteractionNoAdditionalTime: Equatable, Sendable {
    let submission: PlanningInteractionSubmission
    let loaded: PlanningCommandLoadedContext
    let result: WorkItemPlanningNoAdditionalTime
}

enum PlanningInteractionGeneration: Equatable, Sendable {
    case proposal(PlanningInteractionGeneratedProposal)
    case resolution(PlanningInteractionGeneratedResolution)
    case noAdditionalTime(PlanningInteractionNoAdditionalTime)
}

struct PlanningInteractionSessionOperations: Sendable {
    let generate: @Sendable (
        PlanningInteractionSubmission
    ) async throws -> PlanningInteractionGeneration
    let apply: @Sendable (
        PlanningInteractionGeneratedProposal,
        PlanningApproval
    ) async throws -> PlanningApplyResult

    init(
        generate: @escaping @Sendable (
            PlanningInteractionSubmission
        ) async throws -> PlanningInteractionGeneratedProposal,
        apply: @escaping @Sendable (
            PlanningInteractionGeneratedProposal,
            PlanningApproval
        ) async throws -> PlanningApplyResult
    ) {
        self.generate = { .proposal(try await generate($0)) }
        self.apply = apply
    }

    init(
        generateResult: @escaping @Sendable (
            PlanningInteractionSubmission
        ) async throws -> PlanningInteractionGeneration,
        apply: @escaping @Sendable (
            PlanningInteractionGeneratedProposal,
            PlanningApproval
        ) async throws -> PlanningApplyResult
    ) {
        generate = generateResult
        self.apply = apply
    }

    init(planningDataSource: PlanningCommandDataSource) {
        generate = { submission in
            let request = PlanningRequest(
                now: submission.requestedAt,
                horizon: DateInterval(
                    start: submission.request.selectedPeriod.start,
                    end: submission.request.selectedPeriod.end
                ),
                capacityAuthority: .userRequestedCandidateTime,
                workItemRequest: submission.request
            )
            let cycle = try await planningDataSource.planningCycle(request)
            let loaded = cycle.loaded
            let outcome = cycle.outcome
            switch outcome {
            case .noAdditionalTime(let result):
                guard result.request == loaded.build.scope.workItemRequest,
                      result.revision == loaded.build.context.revision else {
                    throw PlanningInteractionFailure.proposalUnavailable
                }
                return .noAdditionalTime(PlanningInteractionNoAdditionalTime(
                    submission: submission,
                    loaded: loaded,
                    result: result
                ))
            case .resolutionRequired(let options):
                guard !options.isEmpty else {
                    throw PlanningInteractionFailure.proposalUnavailable
                }
                return .resolution(PlanningInteractionGeneratedResolution(
                    submission: submission,
                    loaded: loaded,
                    options: options
                ))
            case .proposals(let set):
                let proposal: PlanningProposal?
                switch submission.request.placement {
                case .singleBlock:
                    proposal = set.primary
                case .splitOptions:
                    let targetID = WorkItemPlanningRequestContract.targetID(
                        loaded.build.scope.workItemRequest ?? submission.request
                    )
                    proposal = ([set.primary].compactMap { $0 } + set.alternatives)
                        .first {
                            $0.scheduleCandidates.filter { $0.workItemID == targetID }.count > 1
                        }
                }
                guard let proposal,
                      proposal.validation == .valid,
                      let proposalScope = proposal.revisionScope,
                      proposalScope == loaded.build.scope,
                      proposal.revision == loaded.build.context.revision,
                      !proposal.scheduleCandidates.isEmpty else {
                    throw PlanningInteractionFailure.proposalUnavailable
                }
                let planningSession = PlanningCommandSession(
                    loaded: loaded,
                    confirmedIntents: loaded.build.snapshot.intentInputs
                )
                return .proposal(PlanningInteractionGeneratedProposal(
                    submission: submission,
                    loaded: loaded,
                    proposalSet: set,
                    review: PlanningCommandPresentationMapper().proposal(
                        proposal,
                        session: planningSession
                    )
                ))
            }
        }
        apply = { generated, approval in
            try await planningDataSource.apply(generated.proposal, approval)
        }
    }
}

enum PlanningInteractionFailure: Error, Equatable, Sendable {
    case invalidInput(PlanningInteractionInputError)
    case existingScheduleRequiresAllocation
    /// The task is on hold (2026-11-22): 시간 잡기 says so and does not place it.
    case workItemOnHold
    case proposalUnavailable
    case stale
    case approvalRejected
    case operationFailed(String)
}

enum PlanningInteractionPhase: Equatable, Sendable {
    case idle
    case editing
    case generating
    case proposal
    case choiceRequired
    case shortage
    case preservedExisting
    case noAdditionalTime
    case applying
    case applied
    case failed(PlanningInteractionFailure)
}

@MainActor
@Observable
final class PlanningInteractionSession {
    private(set) var target: PlanningInteractionTarget?
    private(set) var input = PlanningInteractionInput()
    private(set) var phase: PlanningInteractionPhase = .idle
    private(set) var generated: PlanningInteractionGeneratedProposal?
    private(set) var resolution: PlanningInteractionGeneratedResolution?
    private(set) var appliedResult: PlanningApplyResult?
    private(set) var selectedProposalDate: Date?
    private(set) var navigationRevision = 0
    private(set) var refreshRevision = 0
    private(set) var isRequestViewActive = false

    @ObservationIgnored private let operations: PlanningInteractionSessionOperations
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private var operationTask: Task<Void, Never>?
    @ObservationIgnored private var operationSerial = 0

    init(
        planningDataSource: PlanningCommandDataSource,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        operations = PlanningInteractionSessionOperations(
            planningDataSource: planningDataSource
        )
        self.calendar = calendar
        self.now = now
    }

    init(
        operations: PlanningInteractionSessionOperations,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.operations = operations
        self.calendar = calendar
        self.now = now
    }

    var review: ProposalReviewViewData? { generated?.review }
    var proposalChoices: [PlanningProposal] {
        guard let generated else { return [] }
        let all = [generated.proposal]
            + [generated.proposalSet.primary].compactMap { $0 }
            + generated.proposalSet.alternatives
        var seenIDs: Set<PlanningProposalID> = []
        var seenStructures: Set<String> = []
        var choices: [PlanningProposal] = []
        let targetID = WorkItemPlanningRequestContract.targetID(
            generated.request
        )
        for proposal in all where proposal.validation == .valid {
            guard seenIDs.insert(proposal.id).inserted,
                  proposal.revision == generated.loaded.build.context.revision,
                  proposal.revisionScope == generated.loaded.build.scope else { continue }
            let candidates = proposal.scheduleCandidates.filter {
                $0.workItemID == targetID
            }.sorted { $0.interval.start < $1.interval.start }
            guard !candidates.isEmpty else { continue }
            let structure = candidates.map {
                "\($0.interval.start.timeIntervalSinceReferenceDate)|\($0.interval.durationMinutes)"
            }.joined(separator: ";")
            guard seenStructures.insert(structure).inserted else { continue }
            choices.append(proposal)
            if choices.count == 2 { break }
        }
        return choices
    }
    var isEditing: Bool { phase == .editing }
    var isGenerating: Bool { phase == .generating }
    var isApplying: Bool { phase == .applying }
    var canRequestProposal: Bool {
        target != nil
            && input.hasSelectedAmount
            && input.requestedMinutes > 0
            && input.selectedStartDate != nil
            && input.selectedEndDate != nil
            && !isGenerating
            && !isApplying
    }

    var failureDebugDescription: String? {
        guard case .failed(let failure) = phase else { return nil }
        guard case .operationFailed(let value) = failure else { return nil }
        return value
    }

    func begin(target: PlanningInteractionTarget) {
        guard !isApplying else { return }
        cancelOperation()
        self.target = target
        input = PlanningInteractionInput()
        let today = calendar.startOfDay(for: now())
        input.selectedStartDate = today
        input.selectedEndDate = today
        if let estimate = target.estimatedMinutes, estimate > 0 {
            input.requestedMinutes = estimate
            input.amountSource = .storedEstimate
        }
        generated = nil
        resolution = nil
        appliedResult = nil
        selectedProposalDate = nil
        phase = .editing
    }

    func beginRepair(
        target: PlanningInteractionTarget,
        scheduledBlockID: UUID,
        unusedDuration: PlanningDuration
    ) {
        guard !isApplying else { return }
        begin(target: target)
        input.mode = .completion
        input.purpose = .repairUnusedScheduledTime(scheduledBlockID: scheduledBlockID)
        input.requestedMinutes = unusedDuration.minutes
        input.hasSelectedAmount = true
        input.amountSource = .requestDraft
    }

    func setRequestedMinutes(_ minutes: Int) {
        guard !isApplying, input.purpose == .general else { return }
        invalidateReview()
        input.requestedMinutes = minutes
        input.amountSource = .requestDraft
    }

    func setMode(_ mode: WorkItemPlanningRequestMode) {
        guard !isApplying, input.purpose == .general else { return }
        invalidateReview()
        input.mode = mode
    }

    func selectPeriodPreset(_ preset: PlanningInteractionPeriodPreset) {
        guard !isApplying else { return }
        invalidateReview()
        let today = calendar.startOfDay(for: now())
        input.periodPreset = preset
        input.selectedPeriodEnd = nil
        switch preset {
        case .today:
            input.selectedStartDate = today
            input.selectedEndDate = today
        case .threeDays:
            input.selectedStartDate = today
            input.selectedEndDate = calendar.date(byAdding: .day, value: 2, to: today)
        case .sevenDays:
            input.selectedStartDate = today
            input.selectedEndDate = calendar.date(byAdding: .day, value: 6, to: today)
        case .beforeDeadline:
            guard let target,
                  let boundary = try? target.deadline.executionBoundary(
                      projectDeadline: target.projectDeadline
                  ),
                  boundary > now() else {
                input.selectedStartDate = nil
                input.selectedEndDate = nil
                return
            }
            input.selectedStartDate = today
            input.selectedEndDate = calendar.startOfDay(
                for: boundary.addingTimeInterval(-1)
            )
            input.selectedPeriodEnd = boundary
        case .custom:
            break
        }
    }

    func setSelectedStartDate(_ date: Date?) {
        guard !isApplying else { return }
        invalidateReview()
        input.periodPreset = .custom
        input.selectedPeriodEnd = nil
        input.selectedStartDate = date
        guard let date,
              let selectedEndDate = input.selectedEndDate else { return }
        let startDay = calendar.startOfDay(for: date)
        if calendar.startOfDay(for: selectedEndDate) < startDay {
            input.selectedEndDate = startDay
        }
    }

    func setSelectedEndDate(_ date: Date?) {
        guard !isApplying else { return }
        invalidateReview()
        input.periodPreset = .custom
        input.selectedPeriodEnd = nil
        input.selectedEndDate = date
    }

    func requestSplitOptions(minimumChunkMinutes: Int = 30) {
        guard minimumChunkMinutes > 0,
              let minimumChunk = try? PlanningDuration(
                  minutes: minimumChunkMinutes
              ) else { return }
        invalidateReview()
        input.placement = .splitOptions(
            minimumChunk: minimumChunk
        )
        requestProposal()
    }

    func requestProposal() {
        guard let target, !isApplying else { return }
        requestProposal(target: target, choice: .undecided)
    }

    func selectPreferRequest() {
        guard let target,
              phase == .choiceRequired,
              let option = choiceOption,
              let requestedAt = resolution?.submission.requestedAt else { return }
        requestProposal(
            target: target,
            choice: .preferRequest(
                over: option.commitmentIDs,
                resolutionID: option.id
            ),
            requestedAt: requestedAt
        )
    }

    func selectPreserveExisting() {
        guard let target,
              phase == .choiceRequired,
              let option = choiceOption,
              let requestedAt = resolution?.submission.requestedAt else { return }
        requestProposal(
            target: target,
            choice: .preserveExistingDesired(
                option.commitmentIDs,
                resolutionID: option.id
            ),
            requestedAt: requestedAt
        )
    }

    func changePeriod() {
        resumeEditing()
    }

    var choiceConflictIDs: [CommitmentID]? {
        choiceOption?.commitmentIDs
    }

    var conflictPresentations: [PlanningInteractionConflictPresentation] {
        resolution?.conflicts ?? []
    }

    private var choiceOption: ResolutionOption? {
        guard phase == .choiceRequired, let resolution else { return nil }
        return presentableChoice(in: resolution)
    }

    private func presentableChoice(
        in resolution: PlanningInteractionGeneratedResolution
    ) -> ResolutionOption? {
        guard let option = resolution.options.first(where: {
            $0.kind == .chooseWorkItemRequestTradeoff
        }), !option.commitmentIDs.isEmpty,
              Set(resolution.conflicts.map(\.commitmentID)) == Set(option.commitmentIDs),
              resolution.conflicts.allSatisfy({ $0.unmetDuration != nil }) else {
            return nil
        }
        return option
    }

    private func requestProposal(
        target: PlanningInteractionTarget,
        choice: WorkItemPlanningRequestChoice,
        requestedAt fixedRequestedAt: Date? = nil
    ) {
        let requestedAt = fixedRequestedAt ?? now()
        let submission: PlanningInteractionSubmission
        do {
            let request = try input.makeRequest(
                target: target,
                now: requestedAt,
                calendar: calendar,
                choice: choice
            )
            submission = PlanningInteractionSubmission(
                target: target,
                input: input,
                request: request,
                requestedAt: requestedAt
            )
        } catch let error as PlanningInteractionInputError {
            phase = .failed(.invalidInput(error))
            return
        } catch {
            phase = .failed(.operationFailed(error.localizedDescription))
            return
        }

        beginOperation(phase: .generating) { serial in
            do {
                let result = try await self.operations.generate(submission)
                guard self.owns(serial),
                      self.target == submission.target,
                      self.input == submission.input else { return }
                switch result {
                case .proposal(let generated):
                    guard generated.submission == submission else { return }
                    self.resolution = nil
                    self.generated = generated
                    self.selectedProposalDate = generated.proposalDate
                    self.phase = .proposal
                    self.navigationRevision += 1
                case .resolution(let resolution):
                    guard resolution.submission == submission else { return }
                    self.generated = nil
                    self.selectedProposalDate = nil
                    self.resolution = resolution
                    if self.presentableChoice(in: resolution) != nil {
                        self.phase = .choiceRequired
                    } else if resolution.options.contains(where: {
                        $0.kind == .preserveExistingDesired
                    }) {
                        self.phase = .preservedExisting
                    } else {
                        self.phase = .shortage
                    }
                case .noAdditionalTime(let result):
                    guard result.submission == submission else { return }
                    self.generated = nil
                    self.resolution = nil
                    self.selectedProposalDate = nil
                    self.phase = .noAdditionalTime
                }
            } catch is CancellationError {
                return
            } catch let failure as PlanningInteractionFailure {
                guard self.owns(serial) else { return }
                self.generated = nil
                self.resolution = nil
                self.phase = .failed(failure)
            } catch PlanningError.existingScheduleRequiresAllocation {
                guard self.owns(serial) else { return }
                self.generated = nil
                self.resolution = nil
                self.phase = .failed(.existingScheduleRequiresAllocation)
            } catch PlanningError.workItemOnHold {
                guard self.owns(serial) else { return }
                self.generated = nil
                self.resolution = nil
                self.phase = .failed(.workItemOnHold)
            } catch {
                guard self.owns(serial) else { return }
                self.generated = nil
                self.resolution = nil
                self.phase = .failed(.operationFailed(error.localizedDescription))
            }
        }
    }

    func approve() {
        guard phase == .proposal, let generated else { return }
        let proposal = generated.proposal
        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: now()
        )
        beginOperation(phase: .applying) { serial in
            do {
                let result = try await self.operations.apply(generated, approval)
                guard self.owns(serial), self.generated == generated else { return }
                self.appliedResult = result
                self.generated = nil
                self.phase = .applied
                self.refreshRevision += 1
            } catch is CancellationError {
                return
            } catch let error as PlanningApplyError {
                guard self.owns(serial) else { return }
                self.generated = nil
                switch error {
                case .staleProposal:
                    self.phase = .failed(.stale)
                default:
                    self.phase = .failed(.approvalRejected)
                }
            } catch {
                guard self.owns(serial) else { return }
                self.generated = nil
                self.phase = .failed(.operationFailed(error.localizedDescription))
            }
        }
    }

    func selectProposal(_ proposalID: PlanningProposalID) {
        guard phase == .proposal,
              let generated,
              let proposal = proposalChoices.first(where: { $0.id == proposalID }),
              proposal.id != generated.proposal.id else { return }
        let planningSession = PlanningCommandSession(
            loaded: generated.loaded,
            confirmedIntents: generated.loaded.build.snapshot.intentInputs
        )
        let updated = PlanningInteractionGeneratedProposal(
            submission: generated.submission,
            loaded: generated.loaded,
            proposalSet: generated.proposalSet,
            review: PlanningCommandPresentationMapper().proposal(
                proposal,
                session: planningSession
            )
        )
        self.generated = updated
        selectedProposalDate = updated.proposalDate
    }

    func cancelCurrentOperation() {
        guard !isApplying else { return }
        cancelOperation()
        generated = nil
        resolution = nil
        selectedProposalDate = nil
        phase = target == nil ? .idle : .editing
    }

    func cancelRequest() {
        guard !isApplying else { return }
        cancelOperation()
        target = nil
        generated = nil
        resolution = nil
        appliedResult = nil
        selectedProposalDate = nil
        phase = .idle
    }

    func resumeEditing() {
        guard !isApplying else { return }
        cancelOperation()
        generated = nil
        resolution = nil
        appliedResult = nil
        selectedProposalDate = nil
        phase = target == nil ? .idle : .editing
    }

    func requestViewDidDisappear() {
        isRequestViewActive = false
        switch phase {
        case .editing, .generating, .choiceRequired, .shortage,
             .preservedExisting, .noAdditionalTime, .failed:
            cancelRequest()
        case .idle, .proposal, .applying, .applied:
            break
        }
    }

    func requestViewDidAppear() {
        isRequestViewActive = true
    }

    func waitForCurrentOperation() async {
        while true {
            let serial = operationSerial
            let task = operationTask
            await task?.value
            if serial == operationSerial { return }
        }
    }

    private func invalidateReview() {
        guard !isApplying else { return }
        guard phase != .idle else { return }
        cancelOperation()
        generated = nil
        resolution = nil
        selectedProposalDate = nil
        phase = .editing
    }

    private func beginOperation(
        phase nextPhase: PlanningInteractionPhase,
        operation: @escaping @MainActor (Int) async -> Void
    ) {
        operationSerial += 1
        let serial = operationSerial
        operationTask?.cancel()
        generated = nextPhase == .generating ? nil : generated
        resolution = nextPhase == .generating ? nil : resolution
        phase = nextPhase
        operationTask = Task { [weak self] in
            guard self != nil else { return }
            await operation(serial)
        }
    }

    private func cancelOperation() {
        operationSerial += 1
        operationTask?.cancel()
        operationTask = nil
    }

    private func owns(_ serial: Int) -> Bool {
        !Task.isCancelled && operationSerial == serial
    }
}
