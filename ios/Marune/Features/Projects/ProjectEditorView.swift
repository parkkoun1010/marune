import SwiftUI

struct ProjectEditorView: View {
    let viewModel: ProjectListViewModel
    let project: Project?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProjectEditorDraft
    @State private var showsNewArea = false

    init(
        viewModel: ProjectListViewModel,
        project: Project?,
        onSaved: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.project = project
        self.onSaved = onSaved
        _draft = State(
            initialValue: project.map(viewModel.draft(for:)) ?? ProjectEditorDraft()
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("기본 정보") {
                    TextField("프로젝트 제목", text: $draft.title)
                        .accessibilityIdentifier("projectEditor.title")
                    TextField("메모", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("projectEditor.notes")
                }
                .maruneListRowSurface()

                Section("분류") {
                    RequiredLifeAreaPicker(
                        areas: viewModel.lifeAreaOptions,
                        selection: lifeAreaSelection,
                        onCreate: { showsNewArea = true },
                        identifierPrefix: "projectEditor.lifeArea"
                    )

                    if !categoryChoices.isEmpty || archivedCurrentCategory != nil {
                        Picker("세부 카테고리", selection: $draft.activityCategoryID) {
                            Text("없음").tag(UUID?.none)
                            ForEach(categoryChoices, id: \.id) { category in
                                Text(category.name).tag(Optional(category.id))
                            }
                            if let archived = archivedCurrentCategory {
                                Text("\(archived.name) · 보관됨").tag(Optional(archived.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("projectEditor.category")
                    }

                    // The six of the detail's 분류 menu (step 1 S6), so a project reads the same in both.
                    Picker("프로젝트 분류", selection: $draft.level) {
                        ForEach(ProjectLevel.allCases, id: \.self) { level in
                            Text(level.koreanName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("projectEditor.classification")
                }
                .maruneListRowSurface()

                Section("마감") {
                    Toggle("마감 사용", isOn: $draft.usesDeadline)
                        .accessibilityIdentifier("projectEditor.usesDeadline")
                    if draft.usesDeadline {
                        DatePicker(
                            "마감일",
                            selection: $draft.deadline,
                            displayedComponents: .date
                        )
                        .accessibilityIdentifier("projectEditor.deadline")
                    }
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle(project == nil ? "프로젝트 추가" : "프로젝트 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        Task { @MainActor in
                            let succeeded: Bool
                            if let project {
                                succeeded = await viewModel.updateProject(project, from: draft)
                            } else {
                                succeeded = await viewModel.createProject(from: draft)
                            }
                            if succeeded {
                                onSaved()
                                dismiss()
                            }
                        }
                    }
                    .disabled(
                        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || draft.lifeAreaID == nil
                    )
                    .accessibilityIdentifier("projectEditor.save")
                }
            }
            .sheet(isPresented: $showsNewArea) {
                NewLifeAreaSheet(
                    color: LifeAreaColor.firstUnusedPreset(
                        activeColorHexes: viewModel.activeLifeAreas.map(\.colorHex)
                    )
                ) { name, symbolName in
                    guard let id = await viewModel.createLifeArea(
                        name: name,
                        symbolName: symbolName
                    ) else { return false }
                    viewModel.updateLifeAreaSelection(id, in: &draft)
                    return true
                }
            }
        }
        .preferredColorScheme(.dark)
        // The 마감일 picker names its months in Korean, as the pickers of + and the first run do.
        .environment(\.locale, Locale(identifier: "ko_KR"))
    }

    private var lifeAreaSelection: Binding<UUID?> {
        Binding(
            get: { draft.lifeAreaID },
            set: { viewModel.updateLifeAreaSelection($0, in: &draft) }
        )
    }

    private var categoryChoices: [ActivityCategory] {
        viewModel.categories(in: draft.lifeAreaID)
    }

    /// The project's own 세부 카테고리 when it was archived since. It stays selectable as it is, and
    /// choosing anything else replaces it.
    private var archivedCurrentCategory: ActivityCategory? {
        guard let current = project?.activityCategory,
              current.archivedAt != nil,
              current.lifeArea?.id == draft.lifeAreaID else { return nil }
        return current
    }
}
