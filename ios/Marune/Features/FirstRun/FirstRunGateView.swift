import SwiftUI

struct FirstRunGateView: View {
    let dataSource: FirstRunDataSource
    let progress: FirstRunProgressStore
    let calendar: Calendar
    let content: AnyView
    /// 관리's import for the calendars First Run chose, the step after the life structure.
    let calendarCopy: @MainActor (Set<String>) -> CalendarCopyImportViewModel
    let now: @Sendable () -> Date
    let presentationSeed: FirstRunPresentationSeed

    @State private var coordinator: FirstRunCoordinator?
    @State private var showContent = false
    @State private var loadFailed = false

    init(
        dataSource: FirstRunDataSource,
        progress: FirstRunProgressStore,
        calendar: Calendar,
        content: AnyView,
        calendarCopy: @escaping @MainActor (Set<String>) -> CalendarCopyImportViewModel,
        now: @escaping @Sendable () -> Date = { Date() },
        presentationSeed: FirstRunPresentationSeed = FirstRunPresentationSeed()
    ) {
        self.dataSource = dataSource
        self.progress = progress
        self.calendar = calendar
        self.content = content
        self.calendarCopy = calendarCopy
        self.now = now
        self.presentationSeed = presentationSeed
    }

    private var shouldShowContent: Bool {
#if DEBUG
        showContent || ProcessInfo.processInfo.arguments.contains("-uiTestingInMemoryStore")
#else
        showContent
#endif
    }

    var body: some View {
        Group {
            if shouldShowContent {
                content
            } else if let coordinator {
                FirstRunView(
                    coordinator: coordinator,
                    calendar: calendar,
                    referenceNow: now(),
                    presentationSeed: presentationSeed,
                    calendarCopy: calendarCopy
                )
                    .onChange(of: coordinator.didComplete) { _, completed in
                        if completed { showContent = true }
                    }
            } else if loadFailed {
                ContentUnavailableView("시작 정보를 불러오지 못했어요", systemImage: "arrow.clockwise")
            } else {
                ZStack { MaruneBackground(); ProgressView().tint(MaruneVisualFoundation.amber) }
            }
        }
        .task {
            guard coordinator == nil, !shouldShowContent else { return }
            if progress.isCompleted {
                showContent = true
                return
            }
            do {
                let facts = try await dataSource.loadKnownFacts()
                coordinator = FirstRunCoordinator(
                    knownFacts: facts,
                    checkpoint: progress.checkpoint,
                    dataSource: dataSource,
                    progress: progress,
                    now: now
                )
            } catch {
                loadFailed = true
            }
        }
    }
}
