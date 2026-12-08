import SwiftUI

struct FirstRunLifeStructureView: View {
    let model: FirstRunLifeMapModel
    var title = "내 삶"
    var expanded = false
    var onSelectArea: ((FirstRunLifeMapArea) -> Void)?
    var onSelectProject: ((FirstRunLifeMapLeaf) -> Void)?
    var onSelectRoutine: ((FirstRunLifeMapLeaf) -> Void)?

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.marune(.headline))

                if model.areas.isEmpty,
                   model.unassignedProjects.isEmpty,
                   model.unassignedRoutines.isEmpty {
                    Text("아직 비어 있어요.")
                        .font(.marune(.callout))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .padding(.vertical, expanded ? 26 : 12)
                } else {
                    ForEach(model.areas) { area in
                        VStack(alignment: .leading, spacing: 7) {
                            selectableArea(area)
                            ForEach(area.projects) { project in
                                selectableLeaf(
                                    project, icon: "target", prefix: "목표", action: onSelectProject
                                )
                            }
                            ForEach(area.routines) { routine in
                                selectableLeaf(
                                    routine, icon: "repeat", prefix: "루틴", action: onSelectRoutine
                                )
                            }
                        }
                        .padding(.leading, 2)
                    }
                    if !model.unassignedProjects.isEmpty || !model.unassignedRoutines.isEmpty {
                        Divider().overlay(MaruneVisualFoundation.border)
                        Text("아직 카테고리를 정하지 않은 것")
                            .font(.marune(.caption, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        ForEach(model.unassignedProjects) {
                            selectableLeaf(
                                $0, icon: "target", prefix: "목표", action: onSelectProject
                            )
                        }
                        ForEach(model.unassignedRoutines) {
                            selectableLeaf(
                                $0, icon: "repeat", prefix: "루틴", action: onSelectRoutine
                            )
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstRun.lifeStructure")
    }

    @ViewBuilder
    private func selectableArea(_ area: FirstRunLifeMapArea) -> some View {
        if let onSelectArea, area.draft != nil {
            areaRow(area)
                .onTapGesture { onSelectArea(area) }
                .accessibilityAddTraits(.isButton)
        } else {
            areaRow(area)
        }
    }

    private func areaRow(_ area: FirstRunLifeMapArea) -> some View {
        HStack(spacing: 8) {
            Label(area.name, systemImage: "square.grid.2x2")
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
            Spacer()
            if onSelectArea != nil, area.draft != nil {
                Image(systemName: "chevron.right")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("카테고리, \(area.name)")
        .accessibilityIdentifier("firstRun.lifeStructure.영역.\(area.id)")
    }

    @ViewBuilder
    private func selectableLeaf(
        _ value: FirstRunLifeMapLeaf,
        icon: String,
        prefix: String,
        action: ((FirstRunLifeMapLeaf) -> Void)?
    ) -> some View {
        if let action, value.draft != nil {
            leaf(value, icon: icon, prefix: prefix, showsChevron: true)
                .contentShape(Rectangle())
                .onTapGesture { action(value) }
                .accessibilityAddTraits(.isButton)
        } else {
            leaf(value, icon: icon, prefix: prefix, showsChevron: false)
        }
    }

    private func leaf(
        _ value: FirstRunLifeMapLeaf,
        icon: String,
        prefix: String,
        showsChevron: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.marune(.caption2))
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(value.title).font(.marune(.callout))
                if let detail = value.detail {
                    Text(detail)
                        .font(.marune(.caption2))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .padding(.leading, 18)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(spokenName(prefix)), \(value.title)"
                + (value.detail.map { ", \($0)" } ?? "")
        )
        .accessibilityIdentifier("firstRun.lifeStructure.\(prefix).\(value.id)")
    }

    /// The identifier keeps its "목표" segment, so only the spoken name says 프로젝트.
    private func spokenName(_ prefix: String) -> String {
        prefix == "목표" ? "프로젝트" : prefix
    }
}
