import SwiftUI

struct DayAllDayLane: View {
    let day: ScheduleCalendarDayPresentation
    let calendar: Calendar
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @State private var isExpanded = false

    var body: some View {
        if !day.allDayBlocks.isEmpty {
            HStack(alignment: .top, spacing: 0) {
                Text("메모")
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(
                        width: DayCalendarMetrics.railWidth - 8,
                        alignment: .trailing
                    )
                    .padding(.top, 5)
                    .frame(width: DayCalendarMetrics.railWidth, alignment: .leading)
                    .accessibilityIdentifier("scheduleCalendar.day.allDayRail")

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visibleBlocks) { item in
                        ScheduleBlockCard(item: item, calendar: calendar) {
                            onSelectBlock(item)
                        }
                    }

                    if day.allDayBlocks.count > compactLimit {
                        Button(isExpanded ? "접기" : "+ \(day.allDayBlocks.count - compactLimit)개") {
                            isExpanded.toggle()
                        }
                        .font(.marune(.caption))
                        .accessibilityLabel(
                            isExpanded
                                ? "메모 접기"
                                : "메모 \(day.allDayBlocks.count - compactLimit)개 더 보기"
                        )
                        .accessibilityIdentifier("scheduleCalendar.day.allDayMore")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, DayCalendarMetrics.trailingContentInset)
            }
            .padding(.vertical, 8)
            .background(MaruneVisualFoundation.surface.opacity(0.6))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("scheduleCalendar.day.allDayLane")
            .onChange(of: day.dateKey) {
                isExpanded = false
            }
        }
    }

    private let compactLimit = 3

    private var visibleBlocks: ArraySlice<ScheduleCalendarBlockPresentation> {
        day.allDayBlocks.prefix(isExpanded ? day.allDayBlocks.count : compactLimit)
    }
}
