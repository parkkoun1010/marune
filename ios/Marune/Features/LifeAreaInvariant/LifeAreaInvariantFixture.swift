#if DEBUG
import SwiftData
import SwiftUI

@MainActor
enum LifeAreaInvariantFixture {
    static func makeView(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> AnyView {
        if arguments.contains("-lifeAreaInvariantProjectEditorFixture") {
            return makeProjectEditorView()
        }
        if arguments.contains("-lifeAreaInvariantRoutineEditorFixture") {
            return makeRoutineEditorView()
        }
        if arguments.contains("-lifeAreaInvariantDeletionFixture") {
            return makeDeletionReviewView()
        }
        return makeResolutionView()
    }

    private static func makeResolutionView() -> AnyView {
        let persistence = try! PersistenceController.preview()
        let context = persistence.container.mainContext
        let archivedAt = Date(timeIntervalSinceReferenceDate: 810_000_000)

        context.insert(LifeArea(name: "일·커리어", sortOrder: 0, symbolName: "briefcase"))
        context.insert(LifeArea(name: "건강", sortOrder: 1, symbolName: "heart"))
        context.insert(Project(
            title: "활성 목표",
            status: .active,
            paceState: .frontline,
            lifeArea: nil
        ))
        context.insert(Routine(
            title: "활성 루틴",
            paceState: .maintenance,
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 3,
            lifeArea: nil
        ))
        context.insert(Project(
            title: "보관 목표",
            status: .planned,
            paceState: .maintenance,
            lifeArea: nil,
            archivedAt: archivedAt
        ))
        context.insert(Routine(
            title: "보관 루틴",
            paceState: .maintenance,
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 2,
            lifeArea: nil,
            archivedAt: archivedAt
        ))
        try! context.save()

        return AnyView(
            NavigationStack {
                LifeAreaResolutionView(
                    viewModel: LifeAreaResolutionViewModel(owner: persistence.planningOwner)
                )
            }
            .modelContainer(persistence.container)
        )
    }

    private static func makeProjectEditorView() -> AnyView {
        let persistence = try! editorPersistence()
        let context = persistence.container.mainContext
        let viewModel = ProjectListViewModel(
            context: context,
            owner: persistence.planningOwner
        )
        return AnyView(
            ProjectEditorView(viewModel: viewModel, project: nil)
                .modelContainer(persistence.container)
        )
    }

    private static func makeRoutineEditorView() -> AnyView {
        let persistence = try! editorPersistence()
        let context = persistence.container.mainContext
        let viewModel = RoutineListViewModel(
            context: context,
            owner: persistence.planningOwner
        )
        return AnyView(
            RoutineEditorView(viewModel: viewModel, routine: nil)
                .modelContainer(persistence.container)
        )
    }

    private static func editorPersistence() throws -> PersistenceController {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        context.insert(LifeArea(
            name: "일·커리어",
            sortOrder: 0,
            symbolName: "briefcase"
        ))
        context.insert(LifeArea(
            name: "건강",
            sortOrder: 1,
            symbolName: "heart"
        ))
        try context.save()
        return persistence
    }

    private static func makeDeletionReviewView() -> AnyView {
        let persistence = try! PersistenceController.preview()
        let context = persistence.container.mainContext
        let now = Date(timeIntervalSinceReferenceDate: 810_100_000)
        let source = LifeArea(
            name: "학교",
            sortOrder: 1,
            createdAt: now.addingTimeInterval(-100),
            archivedAt: now.addingTimeInterval(-10)
        )
        let target = LifeArea(
            name: "건강",
            sortOrder: 0,
            createdAt: now.addingTimeInterval(-100)
        )
        let category = ActivityCategory(
            name: "학교 분류",
            lifeArea: source,
            createdAt: now.addingTimeInterval(-90)
        )
        let project = Project(
            title: "졸업 프로젝트",
            status: .active,
            paceState: .frontline,
            lifeArea: source,
            createdAt: now.addingTimeInterval(-80)
        )
        let routine = Routine(
            title: "복습 루틴",
            paceState: .maintenance,
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 3,
            lifeArea: source,
            activityCategory: category,
            createdAt: now.addingTimeInterval(-70)
        )
        let block = ScheduledBlock(
            title: "수업 준비",
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .hard,
            plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(5_400),
            lifeArea: source,
            activityCategory: category,
            createdAt: now.addingTimeInterval(-60)
        )
        context.insert(source)
        context.insert(target)
        context.insert(category)
        context.insert(project)
        context.insert(routine)
        context.insert(block)
        try! context.save()

        return AnyView(
            LifeAreaInvariantDeletionFixtureHost(
                persistence: persistence,
                sourceLifeAreaID: source.id
            )
            .modelContainer(persistence.container)
        )
    }
}

private struct LifeAreaInvariantDeletionFixtureHost: View {
    let persistence: PersistenceController
    let sourceLifeAreaID: UUID

    @State private var impact: LifeAreaDeletionImpact?
    @State private var loadFailed = false

    var body: some View {
        Group {
            if let impact {
                LifeAreaDeletionReviewView(
                    impact: impact,
                    onCancel: {},
                    onConfirm: { targetID in
                        guard let targetID else { return false }
                        do {
                            _ = try await persistence.planningOwner
                                .reassignDependentsAndDeleteLifeArea(
                                    sourceLifeAreaID: impact.lifeAreaID,
                                    targetLifeAreaID: targetID,
                                    expectedImpactFingerprint: impact.fingerprint,
                                    at: Date(timeIntervalSinceReferenceDate: 810_100_100)
                                )
                            return true
                        } catch {
                            return false
                        }
                    }
                )
            } else if loadFailed {
                ContentUnavailableView(
                    "연결된 항목을 불러오지 못했어요",
                    systemImage: "exclamationmark.triangle"
                )
            } else {
                ProgressView("연결된 항목을 불러오는 중…")
                    .tint(MaruneVisualFoundation.amber)
            }
        }
        .background(MaruneVisualFoundation.midnight.ignoresSafeArea())
        .task {
            do {
                impact = try await persistence.planningOwner.lifeAreaDeletionImpact(
                    lifeAreaID: sourceLifeAreaID
                )
            } catch {
                loadFailed = true
            }
        }
    }
}
#endif
