import SwiftUI

struct ArchiveView: View {
    let viewModel: LifeStructureViewModel
    @State private var categoryDeletionTarget: ActivityCategory?
    @State private var lifeAreaDeletionReview: LifeAreaDeletionImpact?
    @State private var isLoadingDeletionImpact = false

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            Section("카테고리") {
                if viewModel.archivedLifeAreas.isEmpty {
                    Text("보관된 카테고리가 없어요.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.archivedLifeAreas, id: \.id) { lifeArea in
                        ArchivedLifeAreaRow(
                            lifeArea: lifeArea,
                            impact: viewModel.deletionImpact(for: lifeArea),
                            onRestore: { viewModel.restoreLifeArea(lifeArea) },
                            onDelete: { prepareLifeAreaDeletion(lifeArea) }
                        )
                    }
                }
            }
            .maruneListRowSurface()

            Section("세부 카테고리") {
                if viewModel.archivedCategories.isEmpty {
                    Text("보관된 세부 카테고리가 없어요.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.archivedCategories, id: \.id) { category in
                        ArchivedCategoryRow(
                            category: category,
                            impact: viewModel.deletionImpact(for: category),
                            onRestore: { viewModel.restoreActivityCategory(category) },
                            onDelete: { categoryDeletionTarget = category }
                        )
                    }
                }
            }
            .maruneListRowSurface()
        }
        .maruneListCanvas()
        .navigationTitle("보관함")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoadingDeletionImpact {
                ProgressView("연결된 항목을 불러오는 중…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .confirmationDialog(
            deletionTitle,
            isPresented: Binding(
                get: { categoryDeletionTarget != nil },
                set: { if !$0 { categoryDeletionTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("영구 삭제", role: .destructive) {
                performPermanentDeletion()
            }
            Button("취소", role: .cancel) {
                categoryDeletionTarget = nil
            }
        } message: {
            Text(deletionMessage)
        }
        .sheet(
            isPresented: Binding(
                get: { lifeAreaDeletionReview != nil },
                set: { if !$0 { lifeAreaDeletionReview = nil } }
            )
        ) {
            if let impact = lifeAreaDeletionReview {
                LifeAreaDeletionReviewView(
                    impact: impact,
                    onCancel: { lifeAreaDeletionReview = nil },
                    onConfirm: { targetID in
                        let succeeded = await viewModel.confirmPermanentDeletion(
                            impact: impact,
                            targetLifeAreaID: targetID
                        )
                        if succeeded { lifeAreaDeletionReview = nil }
                        return succeeded
                    }
                )
            }
        }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: { viewModel.alert != nil },
                set: { if !$0 { viewModel.clearAlert() } }
            )
        ) {
            Button("확인", role: .cancel) {
                viewModel.clearAlert()
            }
        } message: {
            Text(viewModel.alert?.message ?? "")
        }
        .accessibilityIdentifier("archive.list")
    }

    private var deletionTitle: String {
        switch categoryDeletionTarget {
        case .some(let category):
            "‘\(category.name)’ 세부 카테고리를 영구 삭제할까요?"
        case nil:
            "영구 삭제할까요?"
        }
    }

    private var deletionMessage: String {
        switch categoryDeletionTarget {
        case .some(let category):
            let impact = viewModel.deletionImpact(for: category)
            return "연결된 프로젝트 \(impact.projects)개, 할 일 \(impact.tasks)개, 루틴 \(impact.routines)개는 삭제되지 않아요. 세부 카테고리만 ‘없음’으로 바뀌어요. 되돌릴 수 없어요."
        case nil:
            return "되돌릴 수 없어요."
        }
    }

    private func performPermanentDeletion() {
        switch categoryDeletionTarget {
        case .some(let category):
            _ = viewModel.permanentlyDeleteActivityCategory(category)
        case nil:
            break
        }
        categoryDeletionTarget = nil
    }

    private func prepareLifeAreaDeletion(_ lifeArea: LifeArea) {
        guard !isLoadingDeletionImpact else { return }
        isLoadingDeletionImpact = true
        Task {
            lifeAreaDeletionReview = await viewModel.preparePermanentDeletion(of: lifeArea)
            isLoadingDeletionImpact = false
        }
    }
}

private struct ArchivedLifeAreaRow: View {
    let lifeArea: LifeArea
    let impact: LifeAreaDeletionCounts
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                lifeArea.name,
                systemImage: lifeArea.symbolName ?? "circle"
            )
            .font(.marune(.headline))

            Text(
                "세부 카테고리 \(impact.categories) · 프로젝트 \(impact.projects) · 루틴 \(impact.routines) · 할 일 \(impact.standaloneWorkItems)"
            )
                .font(.marune(.caption))
                .foregroundStyle(.secondary)

            HStack {
                Button("복원", systemImage: "arrow.uturn.backward", action: onRestore)
                    .buttonStyle(.bordered)
                    .tint(.accentColor)
                    .accessibilityIdentifier("archivedLifeArea.restore.\(lifeArea.id.uuidString)")
                Spacer()
                Button("영구 삭제", systemImage: "trash", role: .destructive, action: onDelete)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("archivedLifeArea.delete.\(lifeArea.id.uuidString)")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ArchivedCategoryRow: View {
    let category: ActivityCategory
    let impact: ActivityCategoryDeletionImpact
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(category.name, systemImage: "tag")
                .font(.marune(.headline))
            Text(impact.projects == 0 && impact.tasks == 0
                ? "연결 루틴 \(impact.routines)"
                : "연결 프로젝트 \(impact.projects) · 할 일 \(impact.tasks) · 루틴 \(impact.routines)")
                .font(.marune(.caption))
                .foregroundStyle(.secondary)

            HStack {
                Button("복원", systemImage: "arrow.uturn.backward", action: onRestore)
                    .buttonStyle(.bordered)
                    .tint(.accentColor)
                    .accessibilityIdentifier("archivedCategory.restore.\(category.id.uuidString)")
                Spacer()
                Button("영구 삭제", systemImage: "trash", role: .destructive, action: onDelete)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("archivedCategory.delete.\(category.id.uuidString)")
            }
        }
        .padding(.vertical, 4)
    }
}

struct LifeAreaDeletionReviewView: View {
    let impact: LifeAreaDeletionImpact
    let onCancel: () -> Void
    let onConfirm: (UUID?) async -> Bool

    @State private var targetLifeAreaID: UUID?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("‘\(impact.lifeAreaName)’ 카테고리를 삭제할까요?")
                }
                .maruneListRowSurface()

                if impact.hasMovableDependents {
                    Section("다른 카테고리로 옮길 항목") {
                        ForEach(impact.projectsToMove) { item in
                            deletionItemRow(item, icon: "target", kind: "프로젝트")
                        }
                        ForEach(impact.routinesToMove) { item in
                            deletionItemRow(
                                item,
                                icon: "arrow.triangle.2.circlepath",
                                kind: "루틴"
                            )
                        }
                        ForEach(impact.standaloneWorkItemsToMove) { item in
                            deletionItemRow(item, icon: "checkmark.circle", kind: "할 일")
                        }
                    }
                    .maruneListRowSurface()
                }

                if impact.hasMovableDependents {
                    Section("옮길 카테고리") {
                        Picker("활성 카테고리 선택", selection: $targetLifeAreaID) {
                            Text("선택해 주세요").tag(UUID?.none)
                            ForEach(impact.targetAreas) { area in
                                Text(area.name).tag(Optional(area.id))
                            }
                        }
                        .accessibilityIdentifier("lifeAreaDeletion.targetPicker")
                        if impact.targetAreas.isEmpty {
                            Text("먼저 남겨둘 활성 카테고리를 하나 만들어야 삭제할 수 있어요.")
                                .foregroundStyle(.red)
                        }
                    }
                    .maruneListRowSurface()
                }

                if !impact.categoriesToDetach.isEmpty {
                    Section("해제되는 세부 카테고리 연결") {
                        ForEach(impact.categoriesToDetach) { category in
                            VStack(alignment: .leading, spacing: 5) {
                                Label(category.name, systemImage: "tag.slash")
                                    .font(.marune(.headline))
                                Text("이 세부 카테고리는 어느 카테고리에도 속하지 않게 돼요.")
                                if let users = Self.categoryUsers(category) {
                                    Text("이 세부 카테고리를 쓰던 \(users)에서도 세부 카테고리 연결이 해제돼요.")
                                        .foregroundStyle(.orange)
                                }
                            }
                            .accessibilityIdentifier("lifeAreaDeletion.categoryImpact.\(category.id)")
                        }
                    }
                    .maruneListRowSurface()
                }

                if !impact.scheduledBlockIDsToDetach.isEmpty || impact.sourceIntentCount > 0 {
                    Section("함께 정리되는 연결") {
                        if !impact.scheduledBlockIDsToDetach.isEmpty {
                            Label(
                                "일정 \(impact.scheduledBlockIDsToDetach.count)개의 카테고리 연결 해제",
                                systemImage: "calendar.badge.minus"
                            )
                        }
                        if impact.sourceIntentCount > 0 {
                            Label(
                                "이 카테고리에 지정한 목표 \(impact.sourceIntentCount)개 삭제",
                                systemImage: "scope"
                            )
                        }
                    }
                    .maruneListRowSurface()
                }

                Section {
                    Button(role: .destructive) {
                        guard !isSaving else { return }
                        isSaving = true
                        Task {
                            _ = await onConfirm(targetLifeAreaID)
                            isSaving = false
                        }
                    } label: {
                        if isSaving {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text(impact.hasMovableDependents
                                 ? "옮기고 카테고리 삭제"
                                 : (impact.hasAnyDependency
                                    ? "연결을 정리하고 카테고리 삭제"
                                    : "카테고리 영구 삭제"))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(
                        isSaving
                            || (impact.hasMovableDependents && targetLifeAreaID == nil)
                            || (impact.hasMovableDependents && impact.targetAreas.isEmpty)
                    )
                    .accessibilityIdentifier("lifeAreaDeletion.confirm")
                } footer: {
                    // The only place this flow says the deletion cannot be undone (the button above
                    // deletes at once), so it stays, as the `secondary` caption every footer is.
                    Text("카테고리 삭제는 되돌릴 수 없어요. 위의 이동과 연결 해제도 함께 적용돼요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle("삭제 전 확인")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", action: onCancel)
                }
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("lifeAreaDeletion.review")
    }

    private func deletionItemRow(
        _ item: LifeAreaDeletionItem,
        icon: String,
        kind: String
    ) -> some View {
        HStack {
            Label(item.title, systemImage: icon)
            Spacer()
            Text(item.isArchived ? "보관됨" : kind)
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
        }
    }

    /// "프로젝트 1개, 루틴 2개": the items that use the 세부 카테고리, kinds without any left out.
    static func categoryUsers(_ category: LifeAreaDeletionCategoryImpact) -> String? {
        let parts = [
            ("프로젝트", category.detachedProjectIDs.count),
            ("할 일", category.detachedWorkItemIDs.count),
            ("루틴", category.detachedRoutineIDs.count),
        ].filter { $0.1 > 0 }.map { "\($0.0) \($0.1)개" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
