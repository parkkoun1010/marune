import CoreGraphics
import Foundation

struct CalendarLayoutInput: Equatable, Sendable {
    let id: UUID
    let start: Date
    let end: Date
}
struct CalendarTimedBlockLayout: Identifiable, Equatable, Sendable {
    let id: UUID
    let startMinute: Double
    let endMinute: Double
    let column: Int
    let columnCount: Int
}

enum CalendarLayoutEngine {
    /// The shortest a block is drawn, before the inset.
    static let minimumHeight: CGFloat = 12
    /// Every block is drawn this far in from the top and from the bottom of its
    /// frame, so blocks that touch in time still show a gap of twice this.
    static let verticalInset: CGFloat = 1

    private struct Assignment {
        let id: UUID
        let startMinute: Double
        let endMinute: Double
        let column: Int
    }

    private struct ActiveColumn {
        let endMinute: Double
        let column: Int
    }

    /// Columns come from what is drawn: a block takes at least `minimumDisplayMinutes` on
    /// screen, so blocks that would collide only because of the minimum height still
    /// take separate columns. Blocks that merely touch share a column.
    static func layout(
        _ inputs: [CalendarLayoutInput],
        dayInterval: DateInterval,
        calendar: Calendar,
        minimumDisplayMinutes: Double = 0
    ) -> [CalendarTimedBlockLayout] {
        let normalized = inputs.compactMap { input -> Assignment? in
            let clippedStart = max(input.start, dayInterval.start)
            let clippedEnd = min(input.end, dayInterval.end)
            guard clippedStart < clippedEnd else { return nil }
            let startMinute = wallClockMinute(
                clippedStart,
                dayInterval: dayInterval,
                calendar: calendar,
                isEnd: false
            )
            let endMinute = max(
                startMinute + 1,
                wallClockMinute(
                    clippedEnd,
                    dayInterval: dayInterval,
                    calendar: calendar,
                    isEnd: true
                )
            )
            return Assignment(
                id: input.id,
                startMinute: startMinute,
                endMinute: min(endMinute, 1_440),
                column: 0
            )
        }
        .sorted {
            if $0.startMinute != $1.startMinute { return $0.startMinute < $1.startMinute }
            if $0.endMinute != $1.endMinute { return $0.endMinute < $1.endMinute }
            return $0.id.uuidString < $1.id.uuidString
        }

        var output: [CalendarTimedBlockLayout] = []
        var group: [Assignment] = []
        var active: [ActiveColumn] = []
        var availableColumns: Set<Int> = []
        var nextColumn = 0
        var groupColumnCount = 0

        func appendGroup() {
            guard !group.isEmpty else { return }
            for assignment in group {
                output.append(
                    CalendarTimedBlockLayout(
                        id: assignment.id,
                        startMinute: assignment.startMinute,
                        endMinute: assignment.endMinute,
                        column: assignment.column,
                        columnCount: max(groupColumnCount, 1)
                    )
                )
            }
        }

        for item in normalized {
            let finished = active.filter { $0.endMinute <= item.startMinute }
            for value in finished { availableColumns.insert(value.column) }
            active.removeAll { $0.endMinute <= item.startMinute }

            if active.isEmpty, !group.isEmpty {
                appendGroup()
                group = []
                availableColumns = []
                nextColumn = 0
                groupColumnCount = 0
            }

            let column: Int
            if let reused = availableColumns.min() {
                column = reused
                availableColumns.remove(reused)
            } else {
                column = nextColumn
                nextColumn += 1
            }
            groupColumnCount = max(groupColumnCount, column + 1)
            let assigned = Assignment(
                id: item.id,
                startMinute: item.startMinute,
                endMinute: item.endMinute,
                column: column
            )
            group.append(assigned)
            active.append(ActiveColumn(
                endMinute: max(item.endMinute, item.startMinute + minimumDisplayMinutes),
                column: column
            ))
        }
        appendGroup()

        return output.sorted {
            if $0.startMinute != $1.startMinute { return $0.startMinute < $1.startMinute }
            if $0.endMinute != $1.endMinute { return $0.endMinute < $1.endMinute }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// The minutes a block of `minimumHeight` points spans at `hourHeight` points per hour:
    /// the least time any block takes on screen.
    static func minimumDisplayMinutes(
        hourHeight: CGFloat,
        minimumHeight: CGFloat = CalendarLayoutEngine.minimumHeight
    ) -> Double {
        Double(minimumHeight / hourHeight) * 60
    }

    static func frame(
        for layout: CalendarTimedBlockLayout,
        contentWidth: CGFloat,
        hourHeight: CGFloat,
        columnSpacing: CGFloat = 3
    ) -> CGRect {
        frame(
            startMinute: layout.startMinute,
            endMinute: layout.endMinute,
            column: layout.column,
            columnCount: layout.columnCount,
            contentWidth: contentWidth,
            hourHeight: hourHeight,
            columnSpacing: columnSpacing
        )
    }

    /// The same frame for anything drawn in side-by-side columns between two wall-clock
    /// minutes of a day.
    static func frame(
        startMinute: Double,
        endMinute: Double,
        column: Int,
        columnCount: Int,
        contentWidth: CGFloat,
        hourHeight: CGFloat,
        columnSpacing: CGFloat = 3,
        minimumHeight: CGFloat = CalendarLayoutEngine.minimumHeight
    ) -> CGRect {
        let count = CGFloat(max(columnCount, 1))
        let totalSpacing = columnSpacing * max(count - 1, 0)
        let columnWidth = max((contentWidth - totalSpacing) / count, 1)
        let x = CGFloat(column) * (columnWidth + columnSpacing)
        let y = CGFloat(startMinute / 60) * hourHeight
        // The minimum height applies first, then the inset.
        let height = max(
            CGFloat((endMinute - startMinute) / 60) * hourHeight,
            minimumHeight
        )
        return CGRect(x: x, y: y, width: columnWidth, height: height)
            .insetBy(dx: 0, dy: verticalInset)
    }

    static func wallClockMinute(
        _ date: Date,
        dayInterval: DateInterval,
        calendar: Calendar,
        isEnd: Bool
    ) -> Double {
        if date <= dayInterval.start { return 0 }
        if date >= dayInterval.end { return 1_440 }
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour = Double(components.hour ?? 0)
        let minute = Double(components.minute ?? 0)
        let second = Double(components.second ?? 0)
        let value = hour * 60 + minute + second / 60
        if isEnd, value == 0 { return 1_440 }
        return min(max(value, 0), 1_440)
    }
}
