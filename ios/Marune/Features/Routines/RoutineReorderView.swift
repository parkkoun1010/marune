import SwiftUI

struct RoutineReorderView: View {
    let viewModel: RoutineListViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(PaceState.allCases, id: \.self) { paceState in
                    let routines = viewModel.routines(in: paceState)
                    if !routines.isEmpty {
                        Section(paceState.routineKoreanName) {
                            ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                                HStack {
                                    Text(routine.title)
                                    Spacer()
                                    Button("위로", systemImage: "chevron.up") {
                                        Task { @MainActor in
                                            await viewModel.moveRoutine(routine, in: paceState, by: -1)
                                        }
                                    }
                                    .labelStyle(.iconOnly)
                                    .disabled(index == 0)
                                    .accessibilityLabel("\(routine.title) 위로 이동")
                                    .accessibilityIdentifier("routineReorder.\(routine.id.uuidString).up")

                                    Button("아래로", systemImage: "chevron.down") {
                                        Task { @MainActor in
                                            await viewModel.moveRoutine(routine, in: paceState, by: 1)
                                        }
                                    }
                                    .labelStyle(.iconOnly)
                                    .disabled(index == routines.count - 1)
                                    .accessibilityLabel("\(routine.title) 아래로 이동")
                                    .accessibilityIdentifier("routineReorder.\(routine.id.uuidString).down")
                                }
                            }
                        }
                        .maruneListRowSurface()
                    }
                }
            }
            .maruneListCanvas()
            .navigationTitle("루틴 순서")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}
