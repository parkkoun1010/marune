import SwiftUI

/// Plan's 이번 주 card (USUAL_WEEK_PLAN §3.1, §3.3): what an 일정 pushed out with 이번 주 맞춰 보기, what 이대로 바꾸기
/// changed with 되돌리기, or, with nothing to tell, the way into 이번 주 맞추기.
struct WeekBalancePlanCard: View {
    let report: UsualWeekBalanceReport
    let notice: WeekBalanceAppliedNotice?
    let calendar: Calendar
    let open: () -> Void
    let undo: () -> Void

    var body: some View {
        if let notice {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 8) {
                    Text(notice.title)
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .accessibilityIdentifier("weekBalance.card.applied")
                    if let detail = notice.detail {
                        Text(detail)
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    Button(action: undo) { Text("되돌리기").frame(maxWidth: .infinity) }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        .padding(.top, 4)
                        .accessibilityIdentifier("weekBalance.card.undo")
                    if let failure = notice.undoFailure {
                        Text(failure)
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.amber)
                            .accessibilityIdentifier("weekBalance.card.undoFailed")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if !report.pushedOut.isEmpty {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pushedTitle)
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .accessibilityIdentifier("weekBalance.card.pushedOut")
                    Text(fell)
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    Button(action: open) {
                        Text("이번 주 맞춰 보기")
                            .font(.marune(.headline))
                            .foregroundStyle(MaruneVisualFoundation.midnight)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(MaruneVisualFoundation.lavender, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .padding(.top, 4)
                    .accessibilityIdentifier("weekBalance.card.open")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Button(action: open) {
                HStack {
                    Text("이번 주 맞추기")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(MaruneVisualFoundation.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("weekBalance.card.open")
        }
    }

    /// "토요일 일정으로 계획 5개가 빠졌어요", naming the day when one day's 일정 pushed them all.
    private var pushedTitle: String {
        let days = Set(report.pushedOut.compactMap { $0.pusherStart.map { (calendar.component(.weekday, from: $0) + 5) % 7 } })
        let count = report.pushedOut.count
        guard days.count == 1, let day = days.first else { return "일정으로 계획 \(count)개가 빠졌어요" }
        return "\(UsualWeekBalanceReport.dayNames[day]) 일정으로 계획 \(count)개가 빠졌어요"
    }

    /// What fell, per 카테고리: "음악 5시간 30분, 운동 2시간".
    private var fell: String {
        var minutes: [String: Int] = [:]
        for plan in report.pushedOut {
            minutes[plan.categoryKey, default: 0] += Int(plan.end.timeIntervalSince(plan.start) / 60)
        }
        let names = Dictionary(uniqueKeysWithValues: report.bars.map { ($0.id, $0.name) })
        let order = report.bars.map(\.id)
        return minutes.keys
            .sorted { (order.firstIndex(of: $0) ?? .max, $0) < (order.firstIndex(of: $1) ?? .max, $1) }
            .map { "\(names[$0] ?? "카테고리 없음") \(UsualWeekBalanceReport.duration(minutes[$0] ?? 0))" }
            .joined(separator: ", ")
    }
}
