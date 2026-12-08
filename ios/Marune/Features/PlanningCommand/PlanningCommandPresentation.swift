import Foundation

struct PlanningCommandLoadedContext: Equatable, Sendable {
    let build: PlanningContextBuildResult
    let reality: PlanningRealitySnapshot
}

struct PlanningCommandPlanningCycle: Equatable, Sendable {
    let loaded: PlanningCommandLoadedContext
    let outcome: PlanningOutcome
}

struct PlanningCommandSession: Equatable, Sendable {
    let loaded: PlanningCommandLoadedContext
    let confirmedIntents: [ConfirmedCommitmentIntent]

    var context: PlanningContext { loaded.build.context }
    var horizon: DateInterval { context.horizon }
}

struct PlanningAttentionViewData: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
}

enum DraftCalendarOverlayKind: String, Equatable, Hashable, Sendable {
    case actual
    case draftAdded
    case draftMovedFrom
    case draftMovedTo
    case draftCancelled

    var label: String {
        switch self {
        case .actual: "현재 일정"
        case .draftAdded: "새 계획 제안"
        case .draftMovedFrom: "기존 위치, 이동 예정"
        case .draftMovedTo: "제안 위치"
        case .draftCancelled: "이번 주 쉼"
        }
    }
}

struct DraftCalendarOverlayItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let interval: PlanningTimeInterval
    let kind: DraftCalendarOverlayKind
    let relatedBlockID: UUID?
    /// For the current schedule: it holds its time, as the replanning check counts it. An all-day
    /// note does not, so it is never shown as what a move made room from.
    var blocksPlanning = true
}

/// One row of 계획 제안 (박건 chose it of three drafts, 2026-11-30): a change, or above a plan that
/// leaves its place what stays put and overlapped that place, so why shows without a line saying it.
struct ProposalRow: Identifiable, Equatable {
    let item: DraftCalendarOverlayItem
    /// A move's old place, which only a move has.
    var movedFrom: PlanningTimeInterval?

    var id: String { item.id }

    /// The changes in the overlay's order. A move or a plan left to rest comes after what holds its
    /// time and overlapped the place it leaves, each of those once, where it first comes up. The
    /// rest of the schedule is no row.
    static func rows(in items: [DraftCalendarOverlayItem]) -> [Self] {
        let changedIDs = Set(items.filter { $0.kind != .actual }.compactMap(\.relatedBlockID))
        let staying = items.filter { item in
            item.kind == .actual && item.blocksPlanning
                && !(item.relatedBlockID.map(changedIDs.contains) ?? false)
        }
        var origins: [UUID: PlanningTimeInterval] = [:]
        for item in items where item.kind == .draftMovedFrom {
            if let id = item.relatedBlockID { origins[id] = item.interval }
        }
        var shown: Set<String> = []
        func overlapping(_ place: PlanningTimeInterval?) -> [Self] {
            guard let place else { return [] }
            let found = staying.filter { !shown.contains($0.id) && PlacementIntervalGeometry.overlaps($0.interval, place) }
            shown.formUnion(found.map(\.id))
            return found.map { Self(item: $0) }
        }
        return items.flatMap { item -> [Self] in
            switch item.kind {
            case .actual, .draftMovedFrom:
                return []
            case .draftAdded:
                return [Self(item: item)]
            case .draftCancelled:
                return overlapping(item.interval) + [Self(item: item)]
            case .draftMovedTo:
                let from = item.relatedBlockID.flatMap { origins[$0] }
                return overlapping(from) + [Self(item: item, movedFrom: from)]
            }
        }
    }
}

struct ProposalReviewViewData: Equatable, Sendable {
    let proposal: PlanningProposal
    let title: String
    let summary: String
    let createdCount: Int
    let movedCount: Int
    let unchangedCount: Int
    let reasons: [String]
    let tradeoffs: [String]
    let overlayItems: [DraftCalendarOverlayItem]
    /// The lines of `tradeoffs` that name what the plan leaves out, the only ones the card of a
    /// proposal that changes the schedule keeps (2026-11-30).
    var leftOut: [String] = []

    var hasScheduleChanges: Bool { proposal.changesSchedule }
    var cancelledCount: Int { proposal.existingBlockCancellations.count }

    /// Nil when the timeline has no draft to show, so the Plan tab announces none.
    var planOverlayMessage: String? {
        let count = createdCount + movedCount
        return count > 0 ? "제안 \(count)개는 아직 적용되지 않았어요. 변경 내용을 먼저 확인해 주세요." : nil
    }
}

/// Where a resolution leads. An option offers a control only when the screen behind
/// it can change the outcome; otherwise it explains and offers nothing to press.
enum ResolutionAction: Equatable, Sendable {
    case weeklyDirection
    case calendar
    case projectList
    case routineList
    case lifeArea
    case explanationOnly
}

struct ResolutionViewData: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let action: ResolutionAction
}

struct TradeoffQuestionViewData: Equatable, Sendable {
    let question: String
    let options: [ProposalReviewViewData]
}

/// The 계획 screen's read-only parts. The week's items are the weekly list's (step 1 S5); the
/// catalog is what Iru's text can name.
struct PlanningCommandScreenPresentation: Equatable, Sendable {
    let attention: [PlanningAttentionViewData]
    let intentCatalog: [IruIntentCatalogItem]
}

struct PlanningCommandPresentationMapper: Sendable {
    func command(_ session: PlanningCommandSession) -> PlanningCommandScreenPresentation {
        let titles = TitleIndex(reality: session.loaded.reality)
        return PlanningCommandScreenPresentation(
            attention: attention(session, titles: titles),
            intentCatalog: intentCatalog(session: session, titles: titles)
        )
    }

    /// An active Project without a deadline or confirmed intent is not yet a
    /// resolved commitment, but it must remain selectable so the user can
    /// create that first explicit weekly direction. Resolved policies always
    /// win; this presentation-only fallback never enters planning until the
    /// structured preview is explicitly confirmed.
    private func intentCatalog(
        session: PlanningCommandSession,
        titles: TitleIndex
    ) -> [IruIntentCatalogItem] {
        var itemsByID: [String: IruIntentCatalogItem] = [:]
        for project in session.loaded.reality.projects {
            let source = CommitmentSource.project(projectID: project.id)
            let item = IruIntentCatalogItem(
                source: source,
                title: titles.title(for: source),
                currentPolicy: CommitmentPolicy(
                    strength: .intended,
                    role: project.pace == .frontline ? .focus : .maintain,
                    horizon: .weekly,
                    allocationTarget: .none
                )
            )
            itemsByID[item.id] = item
        }
        for commitment in session.context.commitments {
            let item = IruIntentCatalogItem(
                source: commitment.source,
                title: titles.title(for: commitment.source),
                currentPolicy: commitment.policy
            )
            itemsByID[item.id] = item
        }
        return itemsByID.values.sorted { $0.id < $1.id }
    }

    func proposal(
        _ proposal: PlanningProposal,
        session: PlanningCommandSession,
        index: Int = 0
    ) -> ProposalReviewViewData {
        let titles = TitleIndex(reality: session.loaded.reality)
        let workItems = Dictionary(uniqueKeysWithValues: session.context.workGraph.items.map {
            ($0.id, $0)
        })
        let actual: [DraftCalendarOverlayItem] = session.loaded.reality.scheduledBlocks.compactMap {
            block -> DraftCalendarOverlayItem? in
            guard let interval = try? PlanningTimeInterval(
                start: block.plannedStart,
                end: block.plannedEnd
            ) else { return nil }
            return DraftCalendarOverlayItem(
                id: "actual:\(block.id.uuidString.lowercased())",
                title: block.displayTitle,
                interval: interval,
                kind: .actual,
                relatedBlockID: block.id,
                blocksPlanning: block.planState == .planned && block.blocksPlanning
            )
        }
        let added = proposal.scheduleCandidates.map { candidate in
            DraftCalendarOverlayItem(
                id: "added:\(candidate.workItemID.rawValue):\(candidate.interval.start.timeIntervalSinceReferenceDate)",
                title: titles.title(for: workItems[candidate.workItemID]?.source),
                interval: candidate.interval,
                kind: .draftAdded,
                relatedBlockID: nil
            )
        }
        let moved = proposal.existingBlockChanges.flatMap { change -> [DraftCalendarOverlayItem] in
            let title = titles.blockTitles[change.blockID] ?? "기존 계획"
            return [
                DraftCalendarOverlayItem(
                    id: "moved-from:\(change.blockID.uuidString.lowercased())",
                    title: title,
                    interval: change.before,
                    kind: .draftMovedFrom,
                    relatedBlockID: change.blockID
                ),
                DraftCalendarOverlayItem(
                    id: "moved-to:\(change.blockID.uuidString.lowercased())",
                    title: title,
                    interval: change.after,
                    kind: .draftMovedTo,
                    relatedBlockID: change.blockID
                ),
            ]
        }
        let cancelled = proposal.existingBlockCancellations.map { cancellation in
            DraftCalendarOverlayItem(
                id: "cancelled:\(cancellation.blockID.uuidString.lowercased())",
                title: titles.blockTitles[cancellation.blockID] ?? "기존 계획",
                interval: cancellation.before,
                kind: .draftCancelled,
                relatedBlockID: cancellation.blockID
            )
        }
        let overlay = (actual + moved + cancelled + added).sorted { lhs, rhs in
            if lhs.interval.start != rhs.interval.start { return lhs.interval.start < rhs.interval.start }
            if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.id < rhs.id
        }
        let changedIDs = Set(proposal.existingBlockChanges.map(\.blockID))
            .union(proposal.existingBlockCancellations.map(\.blockID))
        let unchangedCount = max(0, actual.filter { item in
            item.relatedBlockID.map { !changedIDs.contains($0) } ?? false
        }.count)
        let leftOut = leftOutAmounts(proposal)
        // A named amount says more than the generic line it would otherwise repeat,
        // and the line about moves would be false for a proposal that only cancels.
        let otherTradeoffs = proposal.tradeoffs.filter { tradeoff in
            (tradeoff.kind != .leavesDesiredUnmet
                || !Set(tradeoff.commitmentIDs).isSubset(of: leftOut.keys))
                && (tradeoff.kind != .usesSystemMovableBlock
                    || !proposal.existingBlockChanges.isEmpty)
        }
        let moves = proposal.existingBlockChanges.count
        let leftOutLines = amountTexts(leftOut, session: session, titles: titles).map { "\($0) 못 넣음" }
            + tasksWithoutDemand(session: session, titles: titles).map {
                "\($0.title) 못 넣음 · \(missingDemandText($0.reason))."
            }
        let summary: String
        if !proposal.changesSchedule {
            summary = "지금은 더 넣거나 옮길 일정이 없어요."
        } else if cancelled.isEmpty {
            summary = "새 계획 \(added.count)개와 이동 \(moves)개를 검토해 주세요."
        } else {
            summary = "새 계획 \(added.count)개, 이동 \(moves)개, 쉬는 회차 \(cancelled.count)개를 검토해 주세요."
        }
        return ProposalReviewViewData(
            proposal: proposal,
            title: proposal.changesSchedule
                ? (index == 0 ? "계획 제안" : "계획 \(index + 1)")
                : "바꿀 일정 없음",
            summary: summary,
            createdCount: added.count,
            movedCount: moves,
            unchangedCount: unchangedCount,
            reasons: proposal.reasons.map { reasonText($0) },
            tradeoffs: leftOutLines + otherTradeoffs.map { tradeoffText($0) },
            overlayItems: overlay,
            leftOut: leftOutLines
        )
    }

    /// The plan's tasks that have no demand and why, in the work graph's order, or only `ids`.
    /// Planning leaves them out, and only required ones stop it (2026-11-24).
    private func tasksWithoutDemand(
        session: PlanningCommandSession,
        titles: TitleIndex,
        among ids: Set<WorkItemID>? = nil
    ) -> [(title: String, reason: MissingDemandReason)] {
        let snapshot = session.loaded.build.snapshot
        let estimated = Set(session.context.demandEstimates.map(\.workItemID))
        let steps = Dictionary(uniqueKeysWithValues: snapshot.projectSteps.map { ($0.id, $0) })
        let standalone = Dictionary(uniqueKeysWithValues: snapshot.standaloneWorkItems.map {
            ($0.id, $0)
        })
        return session.context.workGraph.items.compactMap { item in
            guard !estimated.contains(item.id), ids?.contains(item.id) ?? true else { return nil }
            let reason: MissingDemandReason?
            switch item.source {
            case .projectStep(_, let id):
                reason = steps[id].flatMap {
                    DemandEstimator.missingDemandReason(
                        workItemID: id, status: $0.status, estimatedMinutes: $0.estimatedMinutes,
                        hasPartialRecord: $0.hasPartialRecord, hasDonePiece: $0.hasDonePiece,
                        executions: snapshot.executions
                    )
                }
            case .standaloneWorkItem(let id, _):
                reason = standalone[id].flatMap {
                    DemandEstimator.missingDemandReason(
                        workItemID: id, status: $0.status, estimatedMinutes: $0.estimatedMinutes,
                        hasPartialRecord: $0.hasPartialRecord, hasDonePiece: $0.hasDonePiece,
                        executions: snapshot.executions
                    )
                }
            case .routineOccurrence, .projectStepUnblock, .explicit:
                reason = nil
            }
            return reason.map { (titles.title(for: item.source), $0) }
        }
    }

    private func missingDemandText(_ reason: MissingDemandReason) -> String {
        switch reason {
        // A task already begun is planned for the 남은 시간 written in the weekly list (step 1).
        case .inProgress, .partlyDone: "남은 시간을 적지 않았어요"
        case .noEstimate: "예상 시간이 없어요"
        }
    }

    /// The tasks a required commitment cannot plan without, each with why, and what changes it.
    private func missingInformationDetail(
        _ option: ResolutionOption,
        session: PlanningCommandSession?
    ) -> String? {
        guard let session else { return nil }
        let tasks = tasksWithoutDemand(
            session: session,
            titles: TitleIndex(reality: session.loaded.reality),
            among: Set(option.workItemIDs)
        )
        guard !tasks.isEmpty else { return nil }
        let lines = tasks.map { "\($0.title) · \(missingDemandText($0.reason))." }
        let next = tasks.allSatisfy { $0.reason == .noEstimate }
            ? "예상 시간을 넣으면 계획을 다시 세울 수 있어요."
            : "반드시 지킬 할 일은 남은 시간을 알아야 계획할 수 있어요."
        return (lines + [next]).joined(separator: "\n")
    }

    /// The largest deficit per commitment, plus each occurrence the proposal cancels,
    /// which the allocator still counted as planned.
    private func leftOutAmounts(_ proposal: PlanningProposal) -> [CommitmentID: TargetAmount] {
        var amounts = largestDeficits(proposal.allocationPlan)
        let cancelled = Dictionary(grouping: proposal.existingBlockCancellations) {
            CommitmentResolver.commitmentID(for: .routine(routineID: $0.routineID))
        }
        for (id, values) in cancelled {
            guard let count = try? TargetAmount.occurrences(PlanningOccurrenceCount(values.count)) else {
                continue
            }
            amounts[id] = amounts[id].map { (try? $0.adding(count)) ?? $0 } ?? count
        }
        return amounts
    }

    /// Each tier's deficit counts what is still open up to that tier, so a desired
    /// deficit already includes what the minimum lacks. Adding them would count it twice.
    private func largestDeficits(_ plan: AllocationPlan) -> [CommitmentID: TargetAmount] {
        var largest: [CommitmentID: TargetAmount] = [:]
        for deficit in plan.deficits {
            if let current = largest[deficit.commitmentID],
               (try? current.isBelow(deficit.amount)) != true {
                continue
            }
            largest[deficit.commitmentID] = deficit.amount
        }
        return largest
    }

    /// "헬스 3회" for each amount, Routines first in the order of the user's list.
    private func amountTexts(
        _ amounts: [CommitmentID: TargetAmount],
        session: PlanningCommandSession,
        titles: TitleIndex
    ) -> [String] {
        let listOrder = session.context.resources.routineLocalDays.listOrder
        typealias Entry = (order: Int, title: String, amount: TargetAmount)
        return session.context.commitments.compactMap { commitment -> Entry? in
            guard let amount = amounts[commitment.id] else { return nil }
            var order = Int.max
            if case .routine(let id) = commitment.source {
                order = listOrder[id] ?? order
            }
            return (order, titles.title(for: commitment.source), amount)
        }.sorted { lhs, rhs in
            lhs.order != rhs.order ? lhs.order < rhs.order : lhs.title < rhs.title
        }.map { "\($0.title) \(amountText($0.amount))" }
    }

    /// With the session, a stop for missing information names its tasks and why.
    func resolutions(
        _ options: [ResolutionOption],
        session: PlanningCommandSession? = nil
    ) -> [ResolutionViewData] {
        // Whatever kept a plan from fitting, asking for less can change the outcome.
        let reduceGoals = ResolutionViewData(
            id: "reduce-goals",
            title: "이번 주 목표 줄이기",
            detail: "일정을 모두 넣을 수 없어요. 목표를 줄이면 계획을 다시 세워요.",
            action: .weeklyDirection
        )
        let rows = options.sorted { $0.id < $1.id }.flatMap { option -> [ResolutionViewData] in
            func row(
                _ title: String,
                _ detail: String,
                _ action: ResolutionAction
            ) -> ResolutionViewData {
                ResolutionViewData(id: option.id, title: title, detail: detail, action: action)
            }
            switch option.kind {
            case .resolvePlacementConflict, .searchLimitReached, .changeScope:
                return [reduceGoals]
            case .allowProtectedTime:
                // Protected time is a hard constraint that no screen can lift for a plan.
                return [
                    row("보호 일정 유지", "시간이 모자라도 보호 일정에는 계획을 넣지 않아요.", .explanationOnly),
                    reduceGoals,
                ]
            case .moveUserAdjustableConstraint:
                return [
                    row("내 일정 직접 조정", "캘린더에서 일정을 취소한 뒤 계획을 다시 세울 수 있어요.", .calendar),
                    reduceGoals,
                ]
            case .preserveProtectedTime:
                return [row("보호 일정 유지", "보호 일정은 그대로 두고 이번 주 목표를 조정해요.", .weeklyDirection)]
            case .provideMissingInformation:
                return [row(
                    "필요한 정보 입력",
                    missingInformationDetail(option, session: session)
                        ?? "프로젝트 할 일에 예상 시간을 넣으면 계획을 다시 세울 수 있어요.",
                    .projectList
                )]
            case .provideRoutineDuration:
                return [row("루틴 시간 입력", "기준 시간이 없는 루틴에 시간을 정하면 계획을 다시 세워요.", .routineList)]
            case .provideLifeArea:
                return [row("카테고리 정리", "카테고리가 없는 프로젝트나 루틴에 카테고리를 정하면 계획을 다시 세워요.", .lifeArea)]
            case .changeDeadline:
                return [row("마감 다시 확인", "프로젝트 마감을 바꾸면 계획을 다시 세울 수 있어요.", .projectList)]
            case .relaxCommitment, .relaxIntendedMinimum:
                return [row("이번 주 목표 조정", "이번 주 목표를 바꾸면 새 계획을 세워요.", .weeklyDirection)]
            case .chooseTradeoff:
                return [row("우선할 목표 선택", "함께 지킬 수 없는 목표 중 하나를 골라야 해요.", .weeklyDirection)]
            case .chooseWorkItemRequestTradeoff:
                return [row("우선할 목표 선택", "함께 지킬 수 없는 목표 중 하나를 골라야 해요.", .explanationOnly)]
            case .preserveExistingDesired:
                return [row("기존 목표 유지", "이번 요청은 넣지 않고 기존 희망 목표를 지켜요.", .explanationOnly)]
            }
        }
        var seen = Set<String>()
        let unique = rows.filter { seen.insert($0.id).inserted }
        return unique.filter { $0.action != .explanationOnly }
            + unique.filter { $0.action == .explanationOnly }
    }

    func tradeoff(
        _ set: RankedProposalSet,
        session: PlanningCommandSession
    ) -> TradeoffQuestionViewData {
        let proposals = set.alternatives.enumerated().map {
            proposal($0.element, session: session, index: $0.offset)
        }
        let commitmentIDs = Set(set.alternatives.flatMap { proposal in
            proposal.tradeoffs.flatMap(\.commitmentIDs)
        })
        let question = commitmentIDs.count > 1
            ? "이번 주에 더 지키고 싶은 목표를 골라 주세요. 고르면 계획을 다시 세워요."
            : "두 계획의 차이를 보고, 다시 세울 계획을 골라 주세요."
        return TradeoffQuestionViewData(question: question, options: proposals)
    }

    /// A desired target is never below its minimum and every scope holds required work, so
    /// `.desiredPlan` holds the full amount.
    private func routineDayShortfalls(_ state: PlanningTimeState) -> [RoutineDayShortfall] {
        state.temporalPressure.profiles.first { $0.scope == .desiredPlan }?
            .routineDayShortfalls ?? []
    }

    private func attention(
        _ session: PlanningCommandSession,
        titles: TitleIndex
    ) -> [PlanningAttentionViewData] {
        let state = session.context.timeState
        var values = state.temporalPressure.bottlenecks.prefix(3).enumerated().map { index, item in
            PlanningAttentionViewData(
                id: "pressure:\(index):\(item.boundary.timeIntervalSinceReferenceDate)",
                title: item.slack.minutes < 0 ? "시간 부족" : "여유가 적은 기한",
                detail: "\(dateText(item.boundary))까지 \(durationText(item.slack.minutes))"
            )
        }
        let shortfalls = routineDayShortfalls(state)
        if !shortfalls.isEmpty {
            let amounts = Dictionary(uniqueKeysWithValues: shortfalls.map {
                ($0.commitmentID, TargetAmount.occurrences($0.occurrences))
            })
            let names = amountTexts(amounts, session: session, titles: titles)
            values.append(PlanningAttentionViewData(
                id: "routine-day-shortfall",
                title: "이번 주에 넣을 날이 모자라요",
                detail: "\(names.joined(separator: ", "))는 넣을 날이 없어요. 루틴은 하루에 한 번, 한 회 시간 그대로만 잡을 수 있어요."
            ))
        }
        if state.temporalPressure.profiles.contains(where: {
            if case .incomplete = $0.completeness { return true }
            return false
        }) {
            values.append(PlanningAttentionViewData(
                id: "incomplete-evidence",
                title: "필요한 정보가 부족해요",
                detail: "예상 시간 같은 정보가 없는 항목이 있어요."
            ))
        }
        return values
    }

    private func amountText(_ amount: TargetAmount) -> String {
        switch amount {
        case .duration(let value): durationText(value.minutes)
        case .occurrences(let value): "\(value.value)회"
        }
    }

    private func durationText(_ minutes: Int) -> String {
        let sign = minutes < 0 ? "부족 " : ""
        let value = abs(minutes)
        if value.isMultiple(of: 60) { return "\(sign)\(value / 60)시간" }
        if value >= 60 { return "\(sign)\(value / 60)시간 \(value % 60)분" }
        return "\(sign)\(value)분"
    }

    private func dateText(_ date: Date) -> String {
        Self.dateText(date)
    }

    // The app ships no Korean localization, so the default locale formats in English.
    private static let korean = Locale(identifier: "ko_KR")

    static func dateText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(korean))
    }

    static func intervalText(_ interval: PlanningTimeInterval) -> String {
        dateText(interval.start) + "–"
            + interval.end.formatted(.dateTime.hour().minute().locale(korean))
    }

    /// A 일정 미리보기 row's time, "(수) 20:00–20:20": the weekday of the start, then 24-hour HH:mm
    /// as Plan writes a proposal. The end carries no weekday, so a block that runs past midnight
    /// reads "(수) 23:30–00:30".
    static func rowTimeText(_ interval: PlanningTimeInterval, calendar: Calendar) -> String {
        var koreanCalendar = calendar
        koreanCalendar.locale = korean
        let weekday = koreanCalendar.shortWeekdaySymbols[
            koreanCalendar.component(.weekday, from: interval.start) - 1
        ]
        let start = ScheduleCalendarPresentationText.time(interval.start, calendar: calendar)
        let end = ScheduleCalendarPresentationText.time(interval.end, calendar: calendar)
        return "(\(weekday)) \(start)–\(end)"
    }

    /// A move's old start and new start, "(월) 09:00" and "10:00", with the new day when it changes.
    static func moveTimeTexts(
        from: PlanningTimeInterval,
        to: PlanningTimeInterval,
        calendar: Calendar
    ) -> (from: String, to: String) {
        var koreanCalendar = calendar
        koreanCalendar.locale = korean
        func weekday(_ date: Date) -> String {
            koreanCalendar.shortWeekdaySymbols[koreanCalendar.component(.weekday, from: date) - 1]
        }
        let start = ScheduleCalendarPresentationText.time(from.start, calendar: calendar)
        let newStart = ScheduleCalendarPresentationText.time(to.start, calendar: calendar)
        let destination = calendar.isDate(from.start, inSameDayAs: to.start)
            ? newStart
            : "(\(weekday(to.start))) \(newStart)"
        return ("(\(weekday(from.start))) \(start)", destination)
    }

    private func reasonText(_ reason: PlanningReason) -> String {
        switch reason {
        case .protectsRequiredCommitment: "반드시 지킬 항목을 먼저 챙겨요."
        case .restoresMinimum: "정한 최소 목표를 채워요."
        case .reducesTemporalPressure: "시간 압박을 줄여요."
        case .protectsRecovery: "회복 시간을 지켜요."
        case .preservesProtectedTime: "보호 일정에는 계획을 넣지 않아요."
        case .usesScarceExecutionWindow: "선택지가 적은 시간대를 먼저 채워요."
        case .reducesScheduleDisruption: "기존 계획은 되도록 덜 바꿔요."
        case .compensatesForLowEstimateConfidence: "예상 시간이 불확실한 작업에는 여유를 둬요."
        case .advancesFocusDesired: "이번 주에 집중하기로 한 목표를 넣어요."
        case .advancesMaintainDesired: "꾸준히 유지하기로 한 목표를 넣어요."
        case .usesRemainingOptionalCapacity: "남는 시간에 여유가 되면 할 목표를 넣어요."
        case .respectsSustainabilityGuard: "컨디션을 고려해 무리하지 않게 짜요."
        case .preservesHigherTier: "더 중요한 약속을 먼저 지켜요."
        case .preservesCriticalWindow: "꼭 필요한 시간대를 비워 둬요."
        case .preservesExistingApprovedBlock: "이미 적용한 계획은 그대로 둬요."
        case .satisfiesDependencyOrder: "작업 순서를 지켜요."
        case .preservesManeuverability: "나중에 조정할 여지를 남겨 둬요."
        }
    }

    private func tradeoffText(_ tradeoff: ProposalTradeoff) -> String {
        switch tradeoff.kind {
        case .leavesDesiredUnmet: "일부 희망 목표가 아직 남아 있어요."
        case .usesSystemMovableBlock: "기존 계획 일부를 옮겨요."
        case .lowManeuverability: "나중에 조정할 수 있는 시간이 적어요."
        case .tightReserve: "일정 사이 여유가 크지 않아요."
        case .requiresEarlyCriticalWork: "시간 선택지가 적은 작업을 일찍 시작해요."
        case .replanRecommendedAfterUnblock: "앞선 작업을 끝낸 뒤 다시 계획하는 편이 좋아요."
        case .lowEstimateConfidence: "예상 시간이 불확실한 작업이 있어요."
        }
    }
}

private extension PlanningProposal {
    var changesSchedule: Bool {
        !scheduleCandidates.isEmpty
            || !existingBlockChanges.isEmpty
            || !existingBlockCancellations.isEmpty
    }
}

struct TitleIndex {
    let projectTitles: [UUID: String]
    let stepTitles: [UUID: String]
    let standaloneTitles: [UUID: String]
    let routineTitles: [UUID: String]
    let blockTitles: [UUID: String]

    init(reality: PlanningRealitySnapshot) {
        projectTitles = Dictionary(uniqueKeysWithValues: reality.projects.map { ($0.id, $0.displayTitle) })
        stepTitles = Dictionary(uniqueKeysWithValues: reality.projects.flatMap { project in
            project.steps.map { ($0.id, $0.displayTitle) }
        })
        standaloneTitles = Dictionary(uniqueKeysWithValues: reality.standaloneWorkItems.map {
            ($0.id, $0.displayTitle)
        })
        routineTitles = Dictionary(uniqueKeysWithValues: reality.routines.map { ($0.id, $0.displayTitle) })
        blockTitles = Dictionary(uniqueKeysWithValues: reality.scheduledBlocks.map { ($0.id, $0.displayTitle) })
    }

    func title(for source: CommitmentSource) -> String {
        switch source {
        case .lifeArea: "카테고리"
        case .project(let id): projectTitles[id] ?? "프로젝트"
        case .projectStep(let id): stepTitles[id] ?? "프로젝트 작업"
        case .workItem(let id): standaloneTitles[id] ?? stepTitles[id] ?? "할 일"
        case .routine(let id): routineTitles[id] ?? "루틴"
        case .explicit: "직접 설정한 목표"
        }
    }

    func title(for source: WorkItemSource?) -> String {
        switch source {
        case .projectStep(_, let stepID), .projectStepUnblock(_, let stepID):
            stepTitles[stepID] ?? "프로젝트 작업"
        case .routineOccurrence(let routineID, _, _):
            routineTitles[routineID] ?? "루틴"
        case .standaloneWorkItem(let workItemID, _):
            standaloneTitles[workItemID] ?? "할 일"
        case .explicit:
            "직접 설정한 작업"
        case nil:
            "새 계획"
        }
    }
}
