import SwiftUI

struct ProjectStepEditorView: View {
    let viewModel: ProjectDetailViewModel
    let step: ProjectStep?
    let planningSession: PlanningInteractionSession?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProjectStepEditorDraft
    @State private var createdStep: ProjectStep?
    @State private var showsPlanningRequest = false
    @State private var isSubmitting = false

    init(
        viewModel: ProjectDetailViewModel,
        step: ProjectStep?,
        planningSession: PlanningInteractionSession? = nil
    ) {
        self.viewModel = viewModel
        self.step = step
        self.planningSession = planningSession
        _draft = State(
            initialValue: step.map(ProjectStepEditorDraft.init) ?? ProjectStepEditorDraft()
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if let createdStep, planningSession != nil {
                    createdChoice(createdStep)
                } else {
                    editorForm
                }
            }
            .navigationDestination(isPresented: $showsPlanningRequest) {
                if let planningSession {
                    PlanningInteractionRequestView(
                        session: planningSession,
                        onProposalReady: { dismiss() }
                    )
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
    }

    private var editorForm: some View {
        Form {
                Section("할 일 정보") {
                    TextField("할 일 제목", text: $draft.title)
                        .accessibilityIdentifier("stepEditor.title")
                    TextField("메모", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("stepEditor.notes")
                    TextField(
                        "예상 시간(분)",
                        value: $draft.estimatedMinutes,
                        format: .number
                    )
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("stepEditor.estimatedMinutes")
                    Toggle("핵심 할 일", isOn: $draft.isCritical)
                        .accessibilityIdentifier("stepEditor.critical")
                }
                .maruneListRowSurface()
        }
        .maruneListCanvas()
        .navigationTitle(step == nil ? "할 일 추가" : "할 일 편집")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            let succeeded: Bool
                            if let step {
                                succeeded = await viewModel.updateStep(step, from: draft)
                            } else {
                                let created = await viewModel.createStep(from: draft)
                                if let created, planningSession != nil {
                                    createdStep = created
                                    return
                                }
                                succeeded = created != nil
                            }
                            if succeeded { dismiss() }
                        }
                    }
                    .disabled(
                        isSubmitting
                            || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .accessibilityIdentifier("stepEditor.save")
                }
        }
    }

    private func createdChoice(_ created: ProjectStep) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(MaruneVisualFoundation.success)
            Text("할 일을 추가했어요")
                .font(.marune(.title3, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .accessibilityIdentifier("stepEditor.success")
            Text("\(created.title) · \(created.effectiveLifeArea?.name ?? "미지정")")
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Button("시간 잡기") {
                guard let target = PlanningInteractionTarget(item: created),
                      let planningSession else { return }
                planningSession.begin(target: target)
                showsPlanningRequest = true
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .accessibilityIdentifier("stepEditor.success.findTime")
            Button("나중에") { dismiss() }
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .accessibilityIdentifier("stepEditor.success.later")
            Spacer()
        }
        .padding(24)
        .background(MaruneBackground())
        .navigationTitle("할 일 추가")
        .navigationBarTitleDisplayMode(.inline)
    }
}
