import SwiftUI

/// The shape the 루틴 and 프로젝트 cards share: a title, the first rows, a row that opens all of
/// them when there are more, and a footnote. The pushed list behind 모두 보기 is the same card with
/// every row and no title.
private struct MaruneReflectWorkCard<Row: Identifiable & Equatable & Sendable, RowContent: View>: View {
    let title: String?
    let identifier: String
    let emptyIdentifier: String
    let allIdentifier: String
    /// What VoiceOver says for the row that opens every row, before the count: "루틴 모두 보기".
    let allLabel: String
    let route: MaruneReflectRoute
    let data: ReflectWorkRowsViewData<Row>
    var showsAllRows = false
    @ViewBuilder let row: (Row) -> RowContent

    var body: some View {
        let rows = showsAllRows ? data.rows : data.shown
        MaruneSurface {
            VStack(alignment: .leading, spacing: 14) {
                if let title {
                    Text(title)
                        .font(.marune(.title3, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                }
                if data.rows.isEmpty {
                    Text(data.emptyText)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier(emptyIdentifier)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { item in
                            row(item)
                            if item.id != rows.last?.id {
                                Divider().overlay(MaruneVisualFoundation.border)
                            }
                        }
                        if !showsAllRows, let total = data.totalWhenCapped {
                            Divider().overlay(MaruneVisualFoundation.border)
                            allRow(total: total)
                        }
                    }
                }
                if let footnote = data.footnote, !data.rows.isEmpty {
                    Text(footnote)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }

    private func allRow(total: Int) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 10) {
                Text("모두 보기")
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                Spacer(minLength: 8)
                Text("\(total)개")
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Image(systemName: "chevron.right")
                    .font(.marune(.callout, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 28)
            .padding(.top, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(allLabel), \(total)개")
        .accessibilityIdentifier(allIdentifier)
    }
}

// MARK: 루틴

/// 루틴: for each routine, how many of its planned occurrences in the period were done, and at which
/// size. A routine at rest reads 쉬는 중 and is not counted as anything missed.
struct MaruneReflectRoutinesCard: View {
    let card: ReflectWorkRowsViewData<ReflectRoutineRowViewData>
    var showsAllRows = false

    var body: some View {
        MaruneReflectWorkCard(
            title: showsAllRows ? nil : "루틴",
            identifier: showsAllRows ? "core.reflect.routines.screen" : "core.reflect.routines",
            emptyIdentifier: "core.reflect.routines.empty",
            allIdentifier: "core.reflect.routines.all",
            allLabel: "루틴 모두 보기",
            route: .routines,
            data: card,
            showsAllRows: showsAllRows
        ) { MaruneReflectRoutineRow(row: $0) }
    }
}

private struct MaruneReflectRoutineRow: View {
    let row: ReflectRoutineRowViewData
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    amount
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    amount
                }
            }
            if !row.detailText.isEmpty {
                Text(row.detailText)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityIdentifier("core.reflect.routine.row")
    }

    private var title: some View {
        Text(row.title)
            .font(.marune(.headline))
            .foregroundStyle(MaruneVisualFoundation.text)
            .lineLimit(2)
    }

    /// 쉬는 중 too is the word alone, with no icon before it (2026-11-22).
    private var amount: some View {
        Text(row.amountText)
            .font(.marune(.callout))
            .foregroundStyle(MaruneVisualFoundation.secondary)
    }
}

// MARK: 프로젝트

/// 프로젝트: for each project, its deadline, the steps done out of all steps now, and the time spent
/// in the period. The two stay side by side and are not mixed into one number.
struct MaruneReflectProjectsCard: View {
    let card: ReflectWorkRowsViewData<ReflectProjectRowViewData>
    var showsAllRows = false

    var body: some View {
        MaruneReflectWorkCard(
            title: showsAllRows ? nil : "프로젝트",
            identifier: showsAllRows ? "core.reflect.projects.screen" : "core.reflect.projects",
            emptyIdentifier: "core.reflect.projects.empty",
            allIdentifier: "core.reflect.projects.all",
            allLabel: "프로젝트 모두 보기",
            route: .projects,
            data: card,
            showsAllRows: showsAllRows
        ) { MaruneReflectProjectRow(row: $0) }
    }
}

private struct MaruneReflectProjectRow: View {
    let row: ReflectProjectRowViewData
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    deadline
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    deadline
                }
            }
            facts
            if let extra = row.extraText {
                Text(extra)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityIdentifier("core.reflect.project.row")
    }

    private var title: some View {
        Text(row.title)
            .font(.marune(.headline))
            .foregroundStyle(MaruneVisualFoundation.text)
            .lineLimit(2)
    }

    @ViewBuilder
    private var deadline: some View {
        if let text = row.deadlineText {
            Text(text)
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

    /// The steps are today's and the time is the period's, and the two tags say so. At the standard
    /// size they share a row; larger text stacks them. It is a switch on the text size and not
    /// `ViewThatFits`, which froze the main thread on this screen at accessibility sizes.
    @ViewBuilder
    private var facts: some View {
        if dynamicTypeSize <= .large {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                fact(tag: "지금", value: row.stepsText)
                Spacer(minLength: 0)
                fact(tag: "이 기간", value: row.timeText)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                fact(tag: "지금", value: row.stepsText)
                fact(tag: "이 기간", value: row.timeText)
            }
        }
    }

    private func fact(tag: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(tag)
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Text(value)
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.text)
        }
    }
}

// MARK: 할 일

/// 할 일: the tasks done in the period, and under 지금 the tasks left and the nearest deadline.
struct MaruneReflectTasksCard: View {
    let tasks: ReflectTasksViewData

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 14) {
                Text("할 일")
                    .font(.marune(.title3, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                group(caption: "이 기간") {
                    line(tasks.doneText, label: tasks.doneLabel, identifier: "core.reflect.tasks.done")
                }
                group(caption: "지금") {
                    line(tasks.leftText, label: tasks.leftLabel, identifier: "core.reflect.tasks.left")
                    line(
                        tasks.deadlineText, label: tasks.deadlineLabel,
                        identifier: "core.reflect.tasks.deadline"
                    )
                }
                Text(tasks.footnote)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("core.reflect.tasks")
        }
    }

    private func group(caption: String, @ViewBuilder lines: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityHidden(true)
            lines()
        }
    }

    private func line(_ text: String, label: String, identifier: String) -> some View {
        Text(text)
            .font(.marune(.body))
            .foregroundStyle(MaruneVisualFoundation.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: 모두 보기

/// The whole list behind a card's 모두 보기, pushed from Reflect. It reads the coordinator's
/// presentation, so it follows the period the tab shows.
struct MaruneReflectWorkListView: View {
    enum Kind {
        case routines
        case projects
    }

    let coordinator: ReviewCoordinator
    let kind: Kind
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let presentation = coordinator.presentation {
                    switch kind {
                    case .routines:
                        MaruneReflectRoutinesCard(card: presentation.routines, showsAllRows: true)
                    case .projects:
                        MaruneReflectProjectsCard(card: presentation.projects, showsAllRows: true)
                    }
                } else {
                    MaruneReflectStateView(coordinator: coordinator)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .background { MaruneBackground() }
        .navigationTitle(kind == .routines ? "루틴" : "프로젝트")
        .navigationBarTitleDisplayMode(.inline)
        .maruneOpaqueNavigationBar()
    }
}
