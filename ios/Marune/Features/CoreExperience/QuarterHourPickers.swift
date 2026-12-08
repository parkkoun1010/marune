import SwiftUI

/// The choices of a time of day or a length that a user picks (step 1 S12, 박건 2026-11-25: "모든 시간
/// 단위의 최소를 15분으로 통일하는게 좋을 것 같긴해"): whole quarter hours. A value already stored off
/// them, such as 13:08 or 50 minutes, is offered once more where it falls, so it shows and is saved
/// unchanged until it is changed.
enum QuarterHourChoices {
    static let unitMinutes = PlacementGrid.unitMinutes

    /// The minutes of an hour a wheel offers: 00, 15, 30, and 45, and each of `kept` where it falls
    /// when it is none of them.
    static func minutes(keeping kept: [Int] = []) -> [Int] {
        let quarters = Array(stride(from: 0, to: 60, by: unitMinutes))
        let extra = kept.filter { (0 ..< 60).contains($0) && !quarters.contains($0) }
        return Array(Set(quarters + extra)).sorted()
    }

    /// The quarter hour after `minutes`: 20 goes to 30, and 30 to 45.
    static func up(from minutes: Int) -> Int {
        (minutes / unitMinutes + 1) * unitMinutes
    }

    /// The quarter hour before `minutes`: 20 goes to 15, and 30 to 15.
    static func down(from minutes: Int) -> Int {
        minutes % unitMinutes == 0 ? minutes - unitMinutes : minutes / unitMinutes * unitMinutes
    }
}

/// A time of day on two wheels, the hour and its minutes in quarter hours (step 1 S12), in the look of
/// First Run's clock. The minute it opened with stays on its wheel when it is off the quarter hours,
/// as does one the screen sets, so a stored 13:08 reads 13:08.
struct QuarterHourClockPicker: View {
    let title: String
    @Binding var minute: Int
    let identifier: String
    @State private var openedMinute: Int

    init(title: String, minute: Binding<Int>, identifier: String) {
        self.title = title
        _minute = minute
        self.identifier = identifier
        _openedMinute = State(initialValue: minute.wrappedValue % 60)
    }

    private var hour: Binding<Int> {
        Binding(
            get: { minute / 60 },
            set: { minute = $0 * 60 + minute % 60 }
        )
    }

    private var minutePart: Binding<Int> {
        Binding(
            get: { minute % 60 },
            set: { minute = (minute / 60) * 60 + $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            HStack(spacing: 0) {
                Picker("시", selection: hour) {
                    ForEach(0 ..< 24, id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text(":").font(.marune(.title2, weight: .semibold))
                Picker("분", selection: minutePart) {
                    ForEach(QuarterHourChoices.minutes(keeping: [openedMinute, minute % 60]), id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 92)
            .clipped()
            .foregroundStyle(MaruneVisualFoundation.text)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(String(format: "%02d:%02d", (minute / 60) % 24, minute % 60))
    }
}

/// A length on two wheels, hours and minutes in quarter hours (step 1 S12), in the look of First Run's
/// length wheels. The minutes it opened with stay on the wheel when they are off the quarter hours,
/// as do ones the screen sets, so a stored 50 minutes reads 50분.
struct QuarterHourDurationPicker: View {
    let title: String
    @Binding var minutes: Int
    var allowsZero = true
    var maximumHours = 4
    let identifier: String
    @State private var openedMinute: Int

    init(
        title: String,
        minutes: Binding<Int>,
        allowsZero: Bool = true,
        maximumHours: Int = 4,
        identifier: String
    ) {
        self.title = title
        _minutes = minutes
        self.allowsZero = allowsZero
        self.maximumHours = maximumHours
        self.identifier = identifier
        _openedMinute = State(initialValue: minutes.wrappedValue % 60)
    }

    private var hour: Binding<Int> {
        Binding(
            get: { minutes / 60 },
            set: { minutes = $0 * 60 + minutes % 60 }
        )
    }

    private var minutePart: Binding<Int> {
        Binding(
            get: { minutes % 60 },
            set: { minutes = (minutes / 60) * 60 + $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            HStack(spacing: 4) {
                Picker("시간", selection: hour) {
                    ForEach(0 ... maximumHours, id: \.self) {
                        Text("\($0)")
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text("시간").font(.marune(.caption))
                Picker("분", selection: minutePart) {
                    ForEach(QuarterHourChoices.minutes(keeping: [openedMinute, minutes % 60]), id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text("분").font(.marune(.caption))
            }
            .frame(height: 92)
            .clipped()
            .foregroundStyle(MaruneVisualFoundation.text)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
            )
            if !allowsZero, minutes == 0 {
                Text("시간을 선택해 주세요.")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.danger)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(Self.lengthText(minutes))
    }

    /// "50분", "1시간", or "1시간 15분".
    private static func lengthText(_ minutes: Int) -> String {
        switch (minutes / 60, minutes % 60) {
        case (0, let rest): "\(rest)분"
        case (let hours, 0): "\(hours)시간"
        case (let hours, let rest): "\(hours)시간 \(rest)분"
        }
    }
}
