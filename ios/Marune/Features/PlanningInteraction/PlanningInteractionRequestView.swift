import SwiftData
import SwiftUI

struct PlanningInteractionRequestView: View {
    @Query private var scheduledBlocks: [ScheduledBlock]

    let session: PlanningInteractionSession
    let calendar: Calendar
    let now: @Sendable () -> Date
    let onProposalReady: @MainActor () -> Void

    @State private var observedNavigationRevision: Int

    init(
        session: PlanningInteractionSession,
        calendar: Calendar? = nil,
        now: (@Sendable () -> Date)? = nil,
        onProposalReady: @escaping @MainActor () -> Void = {}
    ) {
        self.session = session
        self.calendar = calendar ?? session.calendar
        self.now = now ?? session.now
        self.onProposalReady = onProposalReady
        _observedNavigationRevision = State(initialValue: session.navigationRevision)
    }

    var body: some View {
        PlanningInteractionRequestEditorContent(
            session: session,
            scheduledBlocks: scheduledBlocks,
            calendar: calendar,
            now: now
        )
        .navigationTitle("시간 잡기")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, calendar)
        .tint(MaruneVisualFoundation.amber)
        .onAppear {
            session.requestViewDidAppear()
        }
        .onChange(of: session.navigationRevision) { _, revision in
            guard revision != observedNavigationRevision else { return }
            observedNavigationRevision = revision
            onProposalReady()
        }
        .onDisappear {
            session.requestViewDidDisappear()
        }
    }
}

extension PlanningInteractionTarget {
    init?(item: WorkItem) {
        guard let area = item.effectiveLifeArea else { return nil }
        self.init(
            workItemID: item.id,
            projectID: item.project?.id,
            lifeAreaID: area.id,
            title: item.title,
            areaName: area.name,
            estimatedMinutes: item.estimatedMinutes,
            deadline: item.deadline,
            projectDeadline: item.project?.deadline
        )
    }
}
