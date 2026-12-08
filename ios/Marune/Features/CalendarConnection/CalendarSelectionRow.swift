import SwiftUI

struct CalendarSelectionRow: View {
    let calendar: CalendarDescriptor
    let isSelected: Bool
    let isDisabled: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.marune(.title3))
                    .foregroundStyle(isSelected ? MaruneVisualFoundation.amber : MaruneVisualFoundation.secondary)
                    .accessibilityHidden(true)

                Text(calendar.title)
                    .font(.marune(.body))
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityIdentifier("calendarConnection.calendar.\(calendar.calendarIdentifier)")
        .accessibilityLabel("\(calendar.title) 캘린더")
        .accessibilityValue(isSelected ? "선택됨" : "선택 안 됨")
        .accessibilityHint("두 번 탭하면 가져올 캘린더 선택이 바뀌어요.")
    }
}
