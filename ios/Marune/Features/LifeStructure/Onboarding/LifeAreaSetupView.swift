import SwiftData
import SwiftUI

struct LifeAreaSetupView: View {
    let onCompleted: () -> Void
    @State private var viewModel: LifeAreaSetupViewModel
    @State private var editMode: EditMode = .inactive
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    init(
        context: ModelContext,
        operationalGate: OperationalRealityGate,
        onCompleted: @escaping () -> Void
    ) {
        self.onCompleted = onCompleted
        _viewModel = State(
            initialValue: LifeAreaSetupViewModel(
                context: context,
                operationalGate: operationalGate
            )
        )
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            Section {
                Text("지금 중요한 카테고리를 골라 주세요. 이름과 아이콘은 나중에 바꿀 수 있어요.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("setup.introduction")
            }
            .maruneListRowSurface()

            Section {
                ForEach($viewModel.drafts) { $draft in
                    LifeAreaSetupRow(draft: $draft, color: viewModel.color(of: draft))
                }
                .onMove(perform: viewModel.move)
            } header: {
                Text("기본 카테고리")
            }
            .maruneListRowSurface()
        }
        .environment(\.editMode, $editMode)
        .maruneListCanvas()
        .navigationTitle("카테고리 정하기")
        .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // EditButton shows "Edit" because the app bundle has no Korean localization.
                    Button(editMode.isEditing ? "완료" : "편집") {
                        editMode = editMode.isEditing ? .inactive : .active
                    }
                }
        }
        .safeAreaInset(edge: .bottom) {
                Button {
                    if viewModel.complete() {
                        onCompleted()
                    }
                } label: {
                    Text("이 설정으로 시작하기")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!viewModel.canComplete)
                .accessibilityIdentifier("setup.complete")
                .padding()
                // Inside the tabs the bottom bar covers the bottom of the screen. Lift the button
                // above it; the bar material runs down to the bar, so no list shows between them.
                .padding(.bottom, bottomChromeHeight)
                .background(.bar)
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
    }
}

/// One draft: the icon tile, which opens the icon picker as in the 카테고리 editor, the name, and the
/// switch that includes it (2026-11-21). The tile has the color the 카테고리 will get once the setup
/// is saved, and the gray of no color while the draft is left out.
private struct LifeAreaSetupRow: View {
    @Binding var draft: LifeAreaSetupDraft
    let color: LifeAreaColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LifeAreaIconField(
                    symbolName: $draft.symbolName,
                    color: color,
                    identifier: "setup.area.\(draft.id.uuidString).icon"
                )
                Toggle(isOn: $draft.isIncluded) {
                    TextField("카테고리 이름", text: $draft.name)
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("카테고리 이름")
                }
                .accessibilityLabel("\(draft.name), 포함")
            }

            Text("현재 순서 \(draft.sortOrder + 1)")
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .opacity(draft.isIncluded ? 1 : 0.55)
        // A container, so the identifier stays on the row and does not replace the ones of the icon
        // tile, which has its own (`setup.area.<id>.icon`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.area.\(draft.id.uuidString)")
    }
}
