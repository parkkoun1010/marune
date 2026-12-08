#if DEBUG && MARUNE_CONTROLLED_VALIDATION
import Foundation
import SwiftUI

struct PlanningDesignPreviewView: View {
    private let typography = PlanningDesignTypographyVariant.b

    init() {
        PlanningDesignTypographyRegistrar.register()
    }

    var body: some View {
        ZStack {
            MaruneBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PLANNING · DESIGN STUDY")
                            .font(typography.importantCaption2)
                            .tracking(1.4)
                            .foregroundStyle(MaruneVisualFoundation.lavender)
                        Text("Planning Design Preview")
                            .font(.custom("SUIT-SemiBold", size: 32, relativeTo: .largeTitle))
                            .foregroundStyle(MaruneVisualFoundation.text)
                        Text("시간을 요청하고 제안을 이해하는 두 순간을 살펴봅니다.")
                            .font(typography.bodyCallout)
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }

                    VStack(spacing: 12) {
                        previewLink(
                            title: "Find Time",
                            subtitle: "시간과 기간을 정하는 순간",
                            index: "01",
                            accessibilityIdentifier: "planningDesignPreview.openFindTime"
                        ) {
                            PlanningDesignFindTimePreview(typography: .b)
                        }

                        previewLink(
                            title: "Proposal",
                            subtitle: "제안된 시간을 확인하는 순간",
                            index: "02",
                            accessibilityIdentifier: "planningDesignPreview.openProposal"
                        ) {
                            PlanningDesignProposalPreview(typography: .b)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Design Preview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Design Preview")
                    .font(typography.buttonHeadline)
                    .foregroundStyle(MaruneVisualFoundation.text)
            }
        }
        .preferredColorScheme(.dark)
        .tint(MaruneVisualFoundation.amber)
        .accessibilityIdentifier("planningDesignPreview.hub")
    }

    private func previewLink<Destination: View>(
        title: String,
        subtitle: String,
        index: String,
        accessibilityIdentifier: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 16) {
                Text(index)
                    .font(typography.importantCaption)
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .frame(width: 30, height: 30)
                    .background(MaruneVisualFoundation.lavender.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(typography.uiTitle3)
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Text(subtitle)
                        .font(typography.bodySubheadline)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 17)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(MaruneVisualFoundation.surface.opacity(0.72))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.64), lineWidth: 1)
                    }
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct PlanningDesignFindTimePreview: View {
    @Environment(\.dismiss) private var dismiss

    let typography: PlanningDesignTypographyVariant

    enum AmountMode: String, CaseIterable, Identifiable {
        case completion = "완수형"
        case allocation = "할당형"
        case buffer = "여유형"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .completion:
                return "필요 시간"
            case .allocation:
                return "할당 시간"
            case .buffer:
                return "최대 시간"
            }
        }
    }

    @State private var selectedMode: AmountMode = .completion
    @State private var draftAmountMinutes: Int? // Preview-local, transient amount retained for comparison across modes.
    @State private var showsDirectInput = false
    @State private var directInputHour = 0
    @State private var directInputMinute = 0
    private let directInputWheelHeight: CGFloat = 92
    private let directInputBottomPaddingCollapsed: CGFloat = 120
    private let directInputBottomPaddingExpanded: CGFloat = 220

    private let presets = [
        (minutes: 30, title: "30분"),
        (minutes: 60, title: "1시간"),
        (minutes: 90, title: "1시간 30분"),
        (minutes: 120, title: "2시간")
    ]


    var body: some View {
        ZStack {
            MaruneBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    workIdentity
                    iruContext
                        .padding(.top, 24)
                    durationQuestion
                        .padding(.top, 34)
                    periodQuestion
                        .padding(.top, 34)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, directInputBottomPadding)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("시간 찾아보기")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                previewBackButton(
                    identifier: "planningDesignPreview.findTime.back",
                    dismiss: dismiss
                )
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .principal) {
                Text("시간 찾아보기")
                    .font(typography.buttonHeadline)
                    .foregroundStyle(MaruneVisualFoundation.text)
            }
        }
        .preferredColorScheme(.dark)
        .tint(MaruneVisualFoundation.amber)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomAction(
                title: "시간 제안 보기",
                identifier: "planningDesignPreview.findTime.submit",
                typography: typography,
                disabled: draftAmountMinutes == nil || draftAmountMinutes == 0
            )
        }
        .accessibilityIdentifier("planningDesignPreview.findTime")
    }

    private var workIdentity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("창작")
                .font(typography.importantCaption)
                .foregroundStyle(MaruneVisualFoundation.lavender)
            Text("발표자료 정리")
                .font(typography.displayLarge)
                .foregroundStyle(MaruneVisualFoundation.text)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [MaruneVisualFoundation.lavender.opacity(0.58), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
                .padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningDesignPreview.findTime.workItem")
    }

    private var iruContext: some View {
        HStack(alignment: .top, spacing: 12) {
            MaruneIruAvatar(size: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text("이번에는 시간과 기간만 정하면 돼요. 아직 일정에는 아무것도 들어가지 않아요.")
                    .font(typography.bodySubheadline)
                    .foregroundStyle(MaruneVisualFoundation.text.opacity(0.78))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningDesignPreview.findTime.iruContext")
    }

    private var durationQuestion: some View {
        VStack(alignment: .leading, spacing: 16) {
            questionEyebrow(title: "시간")
            Text("이번에는 얼마나 시간을 써볼까?")
                .font(typography.question)
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            modeSelector
                .padding(.top, 8)

            currentAmountSection
                .padding(.top, 6)

            HStack(spacing: 9) {
                ForEach(presets, id: \.minutes) { preset in
                    Button {
                        draftAmountMinutes = preset.minutes
                        if showsDirectInput {
                            cancelDirectInput()
                        }
                    } label: {
                        Text(preset.title)
                            .font(typography.buttonCallout)
                            .foregroundStyle(
                                draftAmountMinutes == preset.minutes
                                    ? MaruneVisualFoundation.midnight
                                    : MaruneVisualFoundation.secondary
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background {
                                if draftAmountMinutes == preset.minutes {
                                    MaruneVisualFoundation.coreGradient
                                } else {
                                    MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .stroke(
                                        draftAmountMinutes == preset.minutes
                                            ? MaruneVisualFoundation.amber.opacity(0.7)
                                            : MaruneVisualFoundation.border.opacity(0.72),
                                        lineWidth: 1
                                    )
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.title)
                    .accessibilityAddTraits(draftAmountMinutes == preset.minutes ? .isSelected : [])
                    .accessibilityIdentifier(
                        "planningDesignPreview.findTime.preset.\(preset.minutes)"
                    )
                }
            }

            Button {
                toggleDirectInput()
            } label: {
                HStack(spacing: 8) {
                    Text("직접 설정")
                    Spacer()
                    Image(systemName: showsDirectInput ? "chevron.up" : "chevron.down")
                }
                .font(typography.buttonCallout)
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("planningDesignPreview.findTime.directSetting")
            .accessibilityLabel("직접 설정")

            if showsDirectInput {
                directInputPicker
                    .padding(.top, 4)
            }
        }
    }

    private var directInputPicker: some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                let columnWidth = max(0, (proxy.size.width - 12) / 2)

                HStack(spacing: 12) {
                    VStack(spacing: 6) {
                        Text("시간")
                            .font(typography.metadataCaption)
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        Picker("시간", selection: $directInputHour) {
                            ForEach(0...24, id: \.self) { hour in
                                Text("\(hour)시간")
                                    .tag(hour)
                                    .font(typography.bodySubheadline)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(width: columnWidth, height: directInputWheelHeight)
                        .compositingGroup()
                        .clipped()
                        .accessibilityIdentifier("planningDesignPreview.findTime.directSetting.hour")
                    }

                    VStack(spacing: 6) {
                        Text("분")
                            .font(typography.metadataCaption)
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        Picker("분", selection: $directInputMinute) {
                            ForEach(0...59, id: \.self) { minute in
                                Text("\(minute)분")
                                    .tag(minute)
                                    .font(typography.bodySubheadline)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(width: columnWidth, height: directInputWheelHeight)
                        .compositingGroup()
                        .clipped()
                        .accessibilityIdentifier("planningDesignPreview.findTime.directSetting.minute")
                    }
                }
            }
            .frame(height: directInputWheelHeight + 36)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(MaruneVisualFoundation.surface.opacity(0.82))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.6), lineWidth: 1)
                    }
            }
            .padding(.vertical, 2)

            HStack(spacing: 8) {
                Button(action: cancelDirectInput) {
                    Text("취소")
                        .font(typography.metadataSubheadline)
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                        .background(MaruneVisualFoundation.surface.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(MaruneVisualFoundation.lavender.opacity(0.35), lineWidth: 1)
                        }
                }
                .accessibilityIdentifier("planningDesignPreview.findTime.directSetting.cancel")
                .buttonStyle(.plain)

                Button(action: applyDirectInput) {
                    Text("적용")
                        .font(typography.metadataSubheadline)
                        .foregroundStyle(isDirectInputValid ? MaruneVisualFoundation.text : MaruneVisualFoundation.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                        .background(MaruneVisualFoundation.surface.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(
                                    isDirectInputValid
                                        ? MaruneVisualFoundation.amber.opacity(0.9)
                                        : MaruneVisualFoundation.border.opacity(0.35),
                                    lineWidth: 1
                                )
                        }
                }
                .foregroundStyle(isDirectInputValid ? MaruneVisualFoundation.text : MaruneVisualFoundation.secondary)
                .disabled(!isDirectInputValid)
                .opacity(isDirectInputValid ? 1 : 0.45)
                .accessibilityIdentifier("planningDesignPreview.findTime.directSetting.apply")
                .buttonStyle(.plain)
            }
        }
    }

    private var modeSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(AmountMode.allCases) { mode in
                    let isSelected = selectedMode == mode
                    Button {
                        selectedMode = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(typography.metadataSubheadline)
                            .foregroundStyle(
                                isSelected
                                ? MaruneVisualFoundation.midnight
                                : MaruneVisualFoundation.secondary
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isSelected {
                                    MaruneVisualFoundation.coreGradient
                                } else {
                                    MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(MaruneVisualFoundation.amber.opacity(0.75), lineWidth: 1.1)
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(MaruneVisualFoundation.border.opacity(0.72), lineWidth: 1)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("planningDesignPreview.findTime.mode.\(mode.rawValue)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var currentAmountSection: some View {
        HStack(spacing: 10) {
            Text(selectedMode.label)
                .font(typography.metadataSubheadline)
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Text(formattedMinutes(draftAmountMinutes))
                .font(typography.buttonSubheadline)
                .foregroundStyle(MaruneVisualFoundation.text)
                .accessibilityIdentifier("planningDesignPreview.findTime.currentAmount")
            Spacer()
        }
    }



    private var modeDescription: String {
        selectedMode.label
    }

    private var isDirectInputValid: Bool {
        directInputHour >= 0 && directInputMinute >= 0 && directInputHour <= 24 &&
            directInputMinute <= 59 && directInputHour * 60 + directInputMinute > 0
    }

    private var directInputBottomPadding: CGFloat {
        showsDirectInput
            ? directInputBottomPaddingExpanded
            : directInputBottomPaddingCollapsed
    }

    private func toggleDirectInput() {
        if showsDirectInput {
            cancelDirectInput()
        } else {
            seedDirectInputFromDraft()
            showsDirectInput = true
        }
    }

    private func seedDirectInputFromDraft() {
        let seedMinutes = draftAmountMinutes ?? 0
        directInputHour = min(seedMinutes / 60, 24)
        directInputMinute = min(seedMinutes % 60, 59)
    }

    private func applyDirectInput() {
        guard isDirectInputValid else {
            return
        }
        draftAmountMinutes = directInputHour * 60 + directInputMinute
        showsDirectInput = false
    }

    private func cancelDirectInput() {
        showsDirectInput = false
    }

    private var periodQuestion: some View {
        VStack(alignment: .leading, spacing: 16) {
            questionEyebrow(title: "기간")
            Text("언제 안에서 찾을까?")
                .font(typography.question)
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineSpacing(2)

            HStack(spacing: 12) {
                datePoint(monthDay: "9월 9일", weekday: "수", alignment: .leading)

                HStack(spacing: 6) {
                    Rectangle()
                        .fill(MaruneVisualFoundation.lavender.opacity(0.42))
                        .frame(height: 1)
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
                .frame(maxWidth: .infinity)

                datePoint(monthDay: "9월 11일", weekday: "금", alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 17)
            .background(
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(MaruneVisualFoundation.surface.opacity(0.68))
                    .overlay {
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .stroke(MaruneVisualFoundation.lavender.opacity(0.24), lineWidth: 1)
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel("9월 9일 수요일부터 9월 11일 금요일까지")
            .accessibilityIdentifier("planningDesignPreview.findTime.period")

            Text("이 3일 안에서 비어 있는 시간을 살펴봐요.")
                .font(typography.bodyCaption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

    private func questionEyebrow(title: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(typography.importantCaption2)
                .foregroundStyle(MaruneVisualFoundation.lavender)
            Rectangle()
                .fill(MaruneVisualFoundation.lavender.opacity(0.30))
                .frame(width: 28, height: 1)
        }
    }

    private func durationText(_ minutes: Int) -> String {
        formattedMinutes(minutes)
    }

    private func formattedMinutes(_ minutes: Int) -> String {
        let hour = minutes / 60
        let minute = minutes % 60
        if hour > 0, minute == 0 { return "\(hour)시간" }
        if hour > 0 { return "\(hour)시간 \(minute)분" }
        return "\(minute)분"
    }

    private func formattedMinutes(_ minutes: Int?) -> String {
        guard let amount = minutes else {
            return "미선택"
        }
        return formattedMinutes(amount)
    }

    private func datePoint(
        monthDay: String,
        weekday: String,
        alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(monthDay)
                .font(typography.dateHeadline)
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineLimit(1)
                .minimumScaleFactor(0.86)
            Text(weekday + "요일")
                .font(typography.metadataCaption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

}

private struct PlanningDesignProposalPreview: View {
    @Environment(\.dismiss) private var dismiss

    let typography: PlanningDesignTypographyVariant

    var body: some View {
        ZStack {
            MaruneBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    proposalHero
                    PlanningDesignProposalTimeline(typography: typography)
                        .padding(.top, 24)
                    unappliedNotice
                        .padding(.top, 20)
                    iruRationale
                        .padding(.top, 18)
                    adjustmentActions
                        .padding(.top, 18)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("제안")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                previewBackButton(
                    identifier: "planningDesignPreview.proposal.back",
                    dismiss: dismiss
                )
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .principal) {
                Text("제안")
                    .font(typography.buttonHeadline)
                    .foregroundStyle(MaruneVisualFoundation.text)
            }
        }
        .preferredColorScheme(.dark)
        .tint(MaruneVisualFoundation.amber)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomAction(
                title: "이대로 반영",
                identifier: "planningDesignPreview.proposal.apply",
                typography: typography
            )
        }
        .accessibilityIdentifier("planningDesignPreview.proposal")
    }

    private var proposalHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("9월 10일 목요일")
                .font(typography.metadataSubheadline)
                .foregroundStyle(MaruneVisualFoundation.secondary)

            Text("20:00–22:00")
                .font(typography.dateTimeLarge)
                .foregroundStyle(MaruneVisualFoundation.text)
                .minimumScaleFactor(0.82)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline) {
                Text("발표자료 정리")
                    .font(typography.displayTitle3)
                    .foregroundStyle(MaruneVisualFoundation.text)
                Spacer(minLength: 12)
                Text("창작")
                    .font(typography.importantCaption)
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningDesignPreview.proposal.hero")
    }

    private var unappliedNotice: some View {
        HStack(spacing: 9) {
            Image(systemName: "circle.dashed")
                .foregroundStyle(MaruneVisualFoundation.lavender)
            Text("아직 일정에 반영되지 않았어요")
                .font(typography.importantSubheadline)
                .foregroundStyle(MaruneVisualFoundation.text)
        }
        .accessibilityIdentifier("planningDesignPreview.proposal.unappliedNotice")
    }

    private var iruRationale: some View {
        HStack(alignment: .top, spacing: 12) {
            MaruneIruAvatar(size: 40)
            VStack(alignment: .leading, spacing: 5) {
                Text("왜 이 시간인가요?")
                    .font(typography.importantSubheadline)
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                Text("마감 전 여유를 남기면서, 요청한 2시간을 한 번에 쓸 수 있는 구간이에요.")
                    .font(typography.bodySubheadline)
                    .foregroundStyle(MaruneVisualFoundation.text.opacity(0.78))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .top) {
            Rectangle().fill(MaruneVisualFoundation.border.opacity(0.72)).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(MaruneVisualFoundation.border.opacity(0.72)).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningDesignPreview.proposal.rationale")
    }

    private var adjustmentActions: some View {
        HStack(spacing: 10) {
            adjustmentButton("시간 바꾸기", systemImage: "clock.arrow.circlepath")
                .accessibilityIdentifier("planningDesignPreview.proposal.changeTime")
            adjustmentButton("기간 바꾸기", systemImage: "calendar")
                .accessibilityIdentifier("planningDesignPreview.proposal.changePeriod")
        }
    }

    private func adjustmentButton(_ title: String, systemImage: String) -> some View {
        Button {} label: {
            Label(title, systemImage: systemImage)
                .font(typography.buttonSubheadline)
                .foregroundStyle(MaruneVisualFoundation.lavender.opacity(0.78))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(MaruneVisualFoundation.lavender.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(MaruneVisualFoundation.lavender.opacity(0.18), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }
}

private struct PlanningDesignProposalTimeline: View {
    let typography: PlanningDesignTypographyVariant

    private let startHour = 18
    private let endHour = 23
    private let hourHeight: CGFloat = 42

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(startHour...endHour, id: \.self) { hour in
                    HStack(alignment: .top, spacing: 10) {
                        Text(String(format: "%02d", hour))
                            .font(typography.metadataCaption2)
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .frame(width: 26, alignment: .trailing)
                        Rectangle()
                            .fill(MaruneVisualFoundation.border.opacity(hour == endHour ? 0.34 : 0.72))
                            .frame(height: 1)
                            .padding(.top, 6)
                    }
                    .frame(height: hourHeight, alignment: .top)
                }
            }

            proposalBlock
                .padding(.leading, 46)
                .padding(.trailing, 10)
                .offset(y: hourHeight * 2)
        }
        .frame(height: hourHeight * CGFloat(endHour - startHour + 1))
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(MaruneVisualFoundation.surface.opacity(0.62))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(MaruneVisualFoundation.border.opacity(0.66), lineWidth: 1)
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("9월 10일 목요일 20시부터 22시, 발표자료 정리, 제안 미반영")
        .accessibilityIdentifier("planningDesignPreview.proposal.timeline")
    }

    private var proposalBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("제안 · 미반영", systemImage: "sparkles")
                    .font(typography.importantCaption)
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                Spacer(minLength: 0)
                Text("2시간")
                    .font(typography.importantCaption2)
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
            Text("발표자료 정리")
                .font(typography.importantSubheadline)
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineLimit(1)
            Text("20:00–22:00")
                .font(typography.metadataCaption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: hourHeight * 2, alignment: .topLeading)
        .background(MaruneVisualFoundation.lavender.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(
                    MaruneVisualFoundation.lavender.opacity(0.92),
                    style: StrokeStyle(lineWidth: 1.25, dash: [6, 4])
                )
        }
        .shadow(color: MaruneVisualFoundation.lavender.opacity(0.16), radius: 12)
    }
}

private func bottomAction(
    title: String,
    identifier: String,
    typography: PlanningDesignTypographyVariant,
    disabled: Bool = false
) -> some View {
    Button {} label: {
        Text(title)
            .font(typography.buttonHeadline)
            .frame(maxWidth: .infinity)
    }
    .buttonStyle(MarunePrimaryButtonStyle())
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
    .padding(.horizontal, 20)
    .padding(.top, 12)
    .padding(.bottom, 10)
    .background(MaruneVisualFoundation.midnight.opacity(0.94))
    .overlay(alignment: .top) {
        Rectangle().fill(MaruneVisualFoundation.border.opacity(0.56)).frame(height: 1)
    }
    .accessibilityIdentifier(identifier)
}

@MainActor
private func previewBackButton(identifier: String, dismiss: DismissAction) -> some View {
    Button {
        dismiss()
    } label: {
        Image(systemName: "chevron.left")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(MaruneVisualFoundation.text.opacity(0.76))
            .frame(width: 35, height: 35)
            .background(MaruneVisualFoundation.surfaceRaised.opacity(0.44), in: Circle())
            .overlay {
                Circle()
                    .stroke(MaruneVisualFoundation.border.opacity(0.46), lineWidth: 1)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("이전 화면으로 돌아가기")
    .accessibilityIdentifier(identifier)
}
#endif
