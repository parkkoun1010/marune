import Foundation

/// Korean dates for the cards and the task detail. They are built from the calendar's components, not
/// a formatter, so the device's locale and its 12-hour setting cannot change them.
enum ReflectDateText {
    /// "11월 18일", or "2027년 1월 5일" when the year is not `referenceYear`.
    static func monthDay(year: Int, month: Int, day: Int, referenceYear: Int) -> String {
        let prefix = year == referenceYear ? "" : "\(year)년 "
        return "\(prefix)\(month)월 \(day)일"
    }

    static func clock(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }

    /// The calendar date of an instant in `calendar`: "11월 30일".
    static func date(_ date: Date, calendar: Calendar, referenceYear: Int) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return monthDay(
            year: parts.year ?? referenceYear, month: parts.month ?? 1, day: parts.day ?? 1,
            referenceYear: referenceYear
        )
    }

    /// An instant in `calendar` with its time on a 24-hour clock: "11월 16일 14:30".
    static func dateTime(_ date: Date, calendar: Calendar, referenceYear: Int) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return "\(Self.date(date, calendar: calendar, referenceYear: referenceYear)) "
            + clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    /// A task's deadline as it reads. A date-only deadline is its own civil date, whatever zone the
    /// device is in now. An exact one is its instant in `calendar`, with the time. Nil without one.
    static func deadline(
        _ deadline: WorkItemDeadline,
        calendar: Calendar,
        referenceYear: Int
    ) -> String? {
        switch deadline.kind {
        case .none:
            return nil
        case .dateOnly:
            guard let key = deadline.localDateKey.flatMap(PlanningLocalDateKey.init(canonicalValue:)) else {
                return nil
            }
            return monthDay(year: key.year, month: key.month, day: key.day, referenceYear: referenceYear)
        case .exactDateTime:
            return deadline.exactDate.map {
                dateTime($0, calendar: calendar, referenceYear: referenceYear)
            }
        }
    }
}

struct ReflectRoutineRowViewData: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    /// "8회 중 5회", "쉬는 중", or "이 기간에 계획이 없어요".
    let amountText: String
    /// "평소 3 · 줄임 1 · 최소 1 · 일부 1회". Empty when there is nothing to add.
    let detailText: String
    /// "운동, 8회 중 5회, 평소 3, 줄임 1, 최소 1, 일부 1회".
    let accessibilityLabel: String
}

struct ReflectProjectRowViewData: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    /// "마감 11월 30일". Nil when the project has no deadline.
    let deadlineText: String?
    /// "할 일 4개 중 2개 끝", or "할 일 없음". Today's state.
    let stepsText: String
    /// The 한 것 time of the period: "1시간 45분", "0분".
    let timeText: String
    /// "지금 보류 · 제외 1개". Nil when there is nothing to add.
    let extraText: String?
    /// "취업 준비, 마감 11월 30일, 지금 할 일 4개 중 2개 끝, 이 기간 1시간 45분, 제외 1개".
    let accessibilityLabel: String
}

/// The rows of a card, all of them. The card shows the first few and, when there are more, a row
/// that opens the whole list.
struct ReflectWorkRowsViewData<Row: Identifiable & Equatable & Sendable>: Equatable, Sendable {
    static var rowLimit: Int { ReviewWorkCardsCalculator.rowLimit }

    let rows: [Row]
    /// Shown instead of the rows when there are none.
    let emptyText: String
    let footnote: String?

    var shown: [Row] { Array(rows.prefix(Self.rowLimit)) }

    /// Set when the card shows only some rows: how many rows 모두 보기 opens.
    var totalWhenCapped: Int? { rows.count > Self.rowLimit ? rows.count : nil }
}

struct ReflectTasksViewData: Equatable, Sendable {
    /// "끝낸 할 일 2개". The period's.
    let doneText: String
    /// "남은 할 일 5개". Today's.
    let leftText: String
    /// "마감 가까운 것 · 발표 자료 11월 17일 15:00". Today's.
    let deadlineText: String
    let doneLabel: String
    let leftLabel: String
    let deadlineLabel: String
    let footnote: String
}

struct ReflectWorkCardsViewData: Equatable, Sendable {
    let routines: ReflectWorkRowsViewData<ReflectRoutineRowViewData>
    let projects: ReflectWorkRowsViewData<ReflectProjectRowViewData>
    let tasks: ReflectTasksViewData
}

/// Turns the counted cards into the texts of the screen. The one format for a length is the
/// mapper's `durationText`, which it passes in.
struct ReviewWorkCardsPresenter: Sendable {
    let calendar: Calendar

    func present(
        _ cards: ReviewWorkCards,
        asOf: Date,
        durationText: (Int) -> String
    ) -> ReflectWorkCardsViewData {
        let referenceYear = calendar.component(.year, from: asOf)
        let projectRows = cards.projects.map {
            projectRow($0, referenceYear: referenceYear, durationText: durationText)
        }
        return ReflectWorkCardsViewData(
            routines: ReflectWorkRowsViewData(
                rows: cards.routines.map(routineRow),
                emptyText: "이 기간에 루틴이 없어요.",
                footnote: nil
            ),
            projects: ReflectWorkRowsViewData(
                rows: projectRows,
                emptyText: "이 기간에 프로젝트가 없어요.",
                footnote: projectRows.isEmpty ? nil : "완료는 계획한 길이로 셈"
            ),
            tasks: tasks(cards.tasks, referenceYear: referenceYear)
        )
    }

    private func routineRow(_ entry: ReviewWorkCards.RoutineEntry) -> ReflectRoutineRowViewData {
        let amount: String
        if entry.planned > 0 {
            amount = "\(entry.planned)회 중 \(entry.completed)회"
        } else if entry.isResting {
            amount = "쉬는 중"
        } else {
            amount = "이 기간에 계획이 없어요"
        }
        // A routine at rest that had occurrences keeps its count, and says it is at rest now.
        var tokens: [String] = []
        if entry.isResting, entry.planned > 0 { tokens.append("지금 쉬는 중") }
        if entry.normal > 0 { tokens.append("평소 \(entry.normal)") }
        if entry.reduced > 0 { tokens.append("줄임 \(entry.reduced)") }
        if entry.minimum > 0 { tokens.append("최소 \(entry.minimum)") }
        if entry.partial > 0 { tokens.append("일부 \(entry.partial)회") }
        return ReflectRoutineRowViewData(
            id: entry.id,
            title: entry.title,
            amountText: amount,
            detailText: tokens.joined(separator: " · "),
            accessibilityLabel: ([entry.title, amount] + tokens).joined(separator: ", ")
        )
    }

    private func projectRow(
        _ entry: ReviewWorkCards.ProjectEntry,
        referenceYear: Int,
        durationText: (Int) -> String
    ) -> ReflectProjectRowViewData {
        let deadline = entry.deadline.map {
            "마감 " + ReflectDateText.date($0, calendar: calendar, referenceYear: referenceYear)
        }
        let steps = entry.stepsCounted == 0
            ? "할 일 없음"
            : "할 일 \(entry.stepsCounted)개 중 \(entry.stepsDone)개 끝"
        let time = durationText(entry.doneMinutes)
        var extras: [String] = []
        if entry.isOnHold { extras.append("지금 보류") }
        if entry.stepsOnHold > 0 { extras.append("보류 \(entry.stepsOnHold)개") }
        let label = [entry.title] + (deadline.map { [$0] } ?? [])
            + ["지금 \(steps)", "이 기간 \(time)"] + extras
        return ReflectProjectRowViewData(
            id: entry.id,
            title: entry.title,
            deadlineText: deadline,
            stepsText: steps,
            timeText: time,
            extraText: extras.isEmpty ? nil : extras.joined(separator: " · "),
            accessibilityLabel: label.joined(separator: ", ")
        )
    }

    private func tasks(_ summary: ReviewWorkCards.TaskSummary, referenceYear: Int) -> ReflectTasksViewData {
        let deadlineText: String
        let deadlineLabel: String
        if let nearest = summary.nearest,
           let date = ReflectDateText.deadline(
               nearest.deadline, calendar: calendar, referenceYear: referenceYear
           ),
           let first = nearest.titles.first {
            let names = nearest.titles.count > 1 ? "\(first) 외 \(nearest.titles.count - 1)개" : first
            deadlineText = "마감 가까운 것 · \(names) \(date)"
            deadlineLabel = "지금 마감 가까운 것, \(names), \(date)"
        } else {
            deadlineText = "마감 가까운 것 · 없음"
            deadlineLabel = "지금 마감 가까운 것, 없음"
        }
        let done = "끝낸 할 일 \(summary.completedInPeriod)개"
        let left = "남은 할 일 \(summary.left)개"
        return ReflectTasksViewData(
            doneText: done,
            leftText: left,
            deadlineText: deadlineText,
            doneLabel: "이 기간 \(done)",
            leftLabel: "지금 \(left)",
            deadlineLabel: deadlineLabel,
            footnote: "상태를 완료로 바꾼 할 일만 셈"
        )
    }
}
