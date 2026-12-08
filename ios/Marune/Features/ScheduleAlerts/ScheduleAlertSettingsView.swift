import SwiftUI
import UIKit

/// 관리 › 알림 (2026-12-03): when the alert of an 일정, of a 할 일 or a 루틴, and of a 메모 comes.
struct ScheduleAlertSettingsView: View {
    let alerts: ScheduleAlerts
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                row("일정", alerts.choices.schedule, identifier: "scheduleAlerts.schedule", name: \.koreanName) {
                    await alerts.chooseSchedule($0)
                }
                row("할 일과 루틴", alerts.choices.work, identifier: "scheduleAlerts.work", name: \.koreanName) {
                    await alerts.chooseWork($0)
                }
                row("메모", alerts.choices.memo, identifier: "scheduleAlerts.memo", name: \.koreanName) {
                    await alerts.chooseMemo($0)
                }
            }
            .maruneListRowSurface()

            if alerts.isBlocked {
                Section {
                    Text("iPhone 설정에서 알림이 꺼져 있어요.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("scheduleAlerts.blocked")
                    Button("설정 열기") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("scheduleAlerts.openSettings")
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("알림")
        .maruneAddToolbar()
        .accessibilityIdentifier("scheduleAlerts.screen")
    }

    /// A choice drawn as the rows of a project's detail are, saved as soon as it is picked.
    private func row<Choice: CaseIterable & Hashable & Sendable>(
        _ title: String,
        _ value: Choice,
        identifier: String,
        name: KeyPath<Choice, String>,
        choose: @escaping (Choice) async -> Void
    ) -> some View where Choice.AllCases: RandomAccessCollection {
        ProjectMenuRow(title: title, spokenValue: value[keyPath: name], identifier: identifier) {
            Text(value[keyPath: name])
        } items: {
            Picker(title, selection: Binding(
                get: { value },
                set: { choice in Task { await choose(choice) } }
            )) {
                ForEach(Choice.allCases, id: \.self) { choice in
                    Text(choice[keyPath: name]).tag(choice)
                }
            }
        }
    }
}
