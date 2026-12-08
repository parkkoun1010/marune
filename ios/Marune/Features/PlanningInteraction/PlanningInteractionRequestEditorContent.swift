import SwiftUI

enum PlanningInteractionDirectInputPolicy {
    /// Quarter hours since step 1 S12 (5 minutes before).
    static let minuteStep: Int = QuarterHourChoices.unitMinutes
    static let minuteOptions: [Int] = Array(stride(from: 0, through: 55, by: minuteStep))

    static func minutePickerOptions(requestedMinutes: Int) -> [Int] {
        let directMinute = normalizeMinute(requestedMinutes % 60)
        if isStandardMinute(directMinute) {
            return minuteOptions
        }
        var options = minuteOptions
        options.append(directMinute)
        return options.sorted()
    }

    private static func normalizeMinute(_ minute: Int) -> Int {
        guard minute >= 0 else { return 0 }
        guard minute <= 59 else { return 59 }
        return minute
    }

    private static func isStandardMinute(_ minute: Int) -> Bool {
        minute % minuteStep == 0
    }
}

enum PlanningInteractionExistingScheduleNotice {
    // A repair keeps the full unused amount even when the same work already
    // has time scheduled, so the notice says the new time is added on top.
    static func text(
        purpose: WorkItemPlanningRequestPurpose,
        requestedAmount: String
    ) -> String {
        switch purpose {
        case .general:
            "기존 일정은 그대로 두고 새 시간을 잡아요."
        case .repairUnusedScheduledTime:
            "이미 잡힌 시간과 별개로 \(requestedAmount)을 더 잡아요."
        }
    }
}

private enum MarunePlanningTypography {
    static let display = Font.custom("MaruBuriot-SemiBold", size: 28, relativeTo: .largeTitle)
    static let question = Font.custom("SUIT-SemiBold", size: 22, relativeTo: .title2)
    static let headline = Font.custom("SUIT-SemiBold", size: 17, relativeTo: .headline)
    static let button = Font.custom("SUIT-SemiBold", size: 16, relativeTo: .callout)
    static let body = Font.custom("SUIT-Regular", size: 15, relativeTo: .subheadline)
    static let metadata = Font.custom("SUIT-Medium", size: 15, relativeTo: .subheadline)
    static let caption = Font.custom("SUIT-Regular", size: 12, relativeTo: .caption)
    static let importantCaption = Font.custom("SUIT-SemiBold", size: 11, relativeTo: .caption2)
}

struct PlanningInteractionRequestEditorContent: View {
    let session: PlanningInteractionSession
    let scheduledBlocks: [ScheduledBlock]
    let calendar: Calendar
    let now: @Sendable () -> Date

    @State private var showsDirectInput = false
    @State private var directHour = 0
    @State private var directMinute = 0
    @State private var showsCustomPeriod = false
    @State private var customStart = Date()
    @State private var customEnd = Date()

    private let modes: [WorkItemPlanningRequestMode] = [.completion, .allocation, .buffer]
    private let presets = [
        (minutes: 30, label: "30분"),
        (minutes: 60, label: "1시간"),
        (minutes: 90, label: "1시간 30분"),
        (minutes: 120, label: "2시간")
    ]
    private let wheelHeight: CGFloat = 92

    init(
        session: PlanningInteractionSession,
        scheduledBlocks: [ScheduledBlock],
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
    ) {
        self.session = session
        self.scheduledBlocks = scheduledBlocks
        self.calendar = calendar
        self.now = now
        MaruneFontRegistrar.register()
    }

    var body: some View {
        ZStack {
            MaruneBackground()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        workIdentity
                        amountSection.id("amount").padding(.top, 34)
                        periodSection.id("period").padding(.top, 34)
                        existingScheduleSection.padding(.top, 24)
                        stateSection(proxy: proxy).padding(.top, 18)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, showsDirectInput || showsCustomPeriod ? 210 : 120)
                }
                .scrollIndicators(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        bottomAction
                    }
                }
            }
        }
    }

    private var workIdentity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.target?.areaName ?? "카테고리")
                .font(MarunePlanningTypography.importantCaption)
                .foregroundStyle(MaruneVisualFoundation.lavender)
            Text(session.target?.title ?? "할 일")
                .font(MarunePlanningTypography.display)
                .foregroundStyle(MaruneVisualFoundation.text)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle()
                .fill(LinearGradient(
                    colors: [MaruneVisualFoundation.lavender.opacity(0.58), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                ))
                .frame(height: 1)
                .padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningInteraction.target")
    }

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            eyebrow("시간")
            Text("시간을 얼마나 잡을까요?")
                .font(MarunePlanningTypography.question)
                .foregroundStyle(MaruneVisualFoundation.text)

            if session.input.purpose == .general {
                modeSelector.padding(.top, 8)
            }

            HStack(spacing: 10) {
                Text(amountLabel)
                    .font(MarunePlanningTypography.metadata)
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Text(currentAmountText)
                    .font(MarunePlanningTypography.headline)
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("planningInteraction.currentAmount")
                Spacer()
            }
            .padding(.top, 6)

            if session.input.purpose == .general {
                HStack(spacing: 9) {
                    ForEach(presets, id: \.minutes) { preset in
                        presetButton(minutes: preset.minutes, label: preset.label)
                    }
                }

                Button(action: toggleDirectInput) {
                    HStack(spacing: 8) {
                        Text("직접 설정")
                        Spacer()
                        Image(systemName: showsDirectInput ? "chevron.up" : "chevron.down")
                    }
                    .font(MarunePlanningTypography.button)
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("planningInteraction.directSetting")

                if showsDirectInput {
                    directInputPicker
                        .padding(.top, 4)
                }
            }

            if session.input.amountSource == .storedEstimate {
                Text("저장된 예상 시간을 가져왔어요. 남은 시간과 다를 수 있어요.")
                    .font(MarunePlanningTypography.caption)
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            } else if session.input.purpose == .general {
                Text(modeDescription)
                    .font(MarunePlanningTypography.caption)
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            } else {
                Text("쓰지 않은 예정 시간만 다시 잡아요.")
                    .font(MarunePlanningTypography.caption)
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
    }

    private var modeSelector: some View {
        HStack(spacing: 8) {
            ForEach(modes, id: \.self) { mode in
                let selected = session.input.mode == mode
                Button {
                    session.setMode(mode)
                } label: {
                    Text(modeTitle(mode))
                        .font(MarunePlanningTypography.metadata)
                        .foregroundStyle(selected
                            ? MaruneVisualFoundation.midnight
                            : MaruneVisualFoundation.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if selected {
                                MaruneVisualFoundation.coreGradient
                            } else {
                                MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(selected
                                    ? MaruneVisualFoundation.amber.opacity(0.75)
                                    : MaruneVisualFoundation.border.opacity(0.72), lineWidth: 1)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("planningInteraction.mode.\(modeTitle(mode))")
            }
        }
    }

    private func presetButton(minutes: Int, label: String) -> some View {
        let selected = session.input.hasSelectedAmount
            && session.input.requestedMinutes == minutes
        return Button {
            session.setRequestedMinutes(minutes)
            showsDirectInput = false
        } label: {
            Text(label)
                .font(MarunePlanningTypography.button)
                .foregroundStyle(selected
                    ? MaruneVisualFoundation.midnight
                    : MaruneVisualFoundation.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background {
                    if selected {
                        MaruneVisualFoundation.coreGradient
                    } else {
                        MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(selected
                            ? MaruneVisualFoundation.amber.opacity(0.7)
                            : MaruneVisualFoundation.border.opacity(0.72), lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("planningInteraction.preset.\(minutes)")
    }

    private var directInputPicker: some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                let width = max(0, (proxy.size.width - 12) / 2)
                HStack(spacing: 12) {
                    wheelColumn(
                        title: "시간",
                        width: width,
                        identifier: "planningInteraction.directSetting.hour",
                        picker: AnyView(Picker("시간", selection: $directHour) {
                            ForEach(0...24, id: \.self) { Text("\($0)시간").tag($0) }
                        })
                    )
                    wheelColumn(
                        title: "분",
                        width: width,
                        identifier: "planningInteraction.directSetting.minute",
                        picker: AnyView(Picker("분", selection: $directMinute) {
                            ForEach(PlanningInteractionDirectInputPolicy.minutePickerOptions(
                                requestedMinutes: session.input.requestedMinutes
                            ), id: \.self) {
                                Text("\($0)분").tag($0)
                            }
                        })
                    )
                }
            }
            .frame(height: wheelHeight + 36)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(MaruneVisualFoundation.surface.opacity(0.82))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.6), lineWidth: 1)
                    }
            }

            HStack(spacing: 8) {
                localButton(
                    title: "취소",
                    identifier: "planningInteraction.directSetting.cancel",
                    enabled: true,
                    action: { showsDirectInput = false }
                )
                localButton(
                    title: "완료",
                    identifier: "planningInteraction.directSetting.done",
                    enabled: directAmount > 0,
                    action: {
                        guard directAmount > 0 else { return }
                        session.setRequestedMinutes(directAmount)
                        showsDirectInput = false
                    }
                )
            }
        }
    }

    private func wheelColumn(
        title: String,
        width: CGFloat,
        identifier: String,
        picker: AnyView
    ) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(MarunePlanningTypography.caption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
            picker
                .pickerStyle(.wheel)
                .frame(width: width, height: wheelHeight)
                .compositingGroup()
                .clipped()
                .accessibilityIdentifier(identifier)
        }
    }

    private func localButton(
        title: String,
        identifier: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(MarunePlanningTypography.metadata)
                .foregroundStyle(enabled ? MaruneVisualFoundation.text : MaruneVisualFoundation.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(MaruneVisualFoundation.surface.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(enabled
                            ? MaruneVisualFoundation.lavender.opacity(0.45)
                            : MaruneVisualFoundation.border.opacity(0.35), lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier(identifier)
    }

    private var periodSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            eyebrow("기간")
            Text("언제 안에 잡을까요?")
                .font(MarunePlanningTypography.question)
                .foregroundStyle(MaruneVisualFoundation.text)

            periodPresetButtons
            periodSummary

            if showsCustomPeriod {
                customPeriodEditor
            }

            Text(periodDescription)
                .font(MarunePlanningTypography.caption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

    private var periodPresetButtons: some View {
        HStack(spacing: 8) {
            periodButton(.today, title: "오늘")
            if hasDeadline {
                periodButton(.beforeDeadline, title: "마감 전")
            } else {
                periodButton(.threeDays, title: "3일")
            }
            periodButton(.sevenDays, title: "7일")
            Button(action: toggleCustomPeriod) {
                Text("직접")
                    .font(MarunePlanningTypography.metadata)
                    .foregroundStyle(session.input.periodPreset == .custom
                        ? MaruneVisualFoundation.midnight
                        : MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if session.input.periodPreset == .custom {
                            MaruneVisualFoundation.coreGradient
                        } else {
                            MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("planningInteraction.period.custom")
        }
    }

    private func periodButton(_ preset: PlanningInteractionPeriodPreset, title: String) -> some View {
        let selected = session.input.periodPreset == preset
        return Button {
            showsCustomPeriod = false
            session.selectPeriodPreset(preset)
        } label: {
            Text(title)
                .font(MarunePlanningTypography.metadata)
                .foregroundStyle(selected
                    ? MaruneVisualFoundation.midnight
                    : MaruneVisualFoundation.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background {
                    if selected {
                        MaruneVisualFoundation.coreGradient
                    } else {
                        MaruneVisualFoundation.surfaceRaised.opacity(0.58)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("planningInteraction.period.\(preset.rawValue)")
    }

    private var periodSummary: some View {
        HStack(spacing: 12) {
            datePoint(session.input.selectedStartDate, alignment: .leading)
            HStack(spacing: 6) {
                Rectangle()
                    .fill(MaruneVisualFoundation.lavender.opacity(0.42))
                    .frame(height: 1)
                Image(systemName: "arrow.right")
                    .font(.marune(.caption2, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
            .frame(maxWidth: .infinity)
            datePoint(session.input.selectedEndDate, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 17)
        .background {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(MaruneVisualFoundation.surface.opacity(0.68))
                .overlay {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .stroke(MaruneVisualFoundation.lavender.opacity(0.24), lineWidth: 1)
                }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningInteraction.period.summary")
    }

    private var customPeriodEditor: some View {
        VStack(spacing: 12) {
            DatePicker(
                "시작 날짜",
                selection: $customStart,
                in: calendar.startOfDay(for: now())...,
                displayedComponents: .date
            )
            DatePicker(
                "마지막 날짜 (포함)",
                selection: $customEnd,
                in: calendar.startOfDay(for: customStart)...,
                displayedComponents: .date
            )
            HStack(spacing: 8) {
                localButton(
                    title: "취소",
                    identifier: "planningInteraction.period.custom.cancel",
                    enabled: true,
                    action: { showsCustomPeriod = false }
                )
                localButton(
                    title: "완료",
                    identifier: "planningInteraction.period.custom.done",
                    enabled: customEnd >= calendar.startOfDay(for: customStart),
                    action: {
                        session.setSelectedStartDate(customStart)
                        session.setSelectedEndDate(customEnd)
                        showsCustomPeriod = false
                    }
                )
            }
        }
        .font(MarunePlanningTypography.body)
        .padding(14)
        .background(MaruneVisualFoundation.surface.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var existingScheduleSection: some View {
        if !existingFutureSchedule.isEmpty {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Label("이미 잡힌 시간", systemImage: "calendar.badge.checkmark")
                        .font(MarunePlanningTypography.headline)
                        .foregroundStyle(MaruneVisualFoundation.text)
                    ForEach(existingFutureSchedule, id: \.id) { block in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(block.title)
                                .font(MarunePlanningTypography.metadata)
                            Text(dateTime(block))
                                .font(MarunePlanningTypography.caption.monospacedDigit())
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                    if session.input.mode == .allocation {
                        Text("기존 \(durationText(existingCoverageMinutes)) 포함 · 새로 필요한 시간 \(durationText(additionalAllocationMinutes))")
                            .font(MarunePlanningTypography.body)
                            .foregroundStyle(MaruneVisualFoundation.lavender)
                    } else {
                        let addsOnTop = session.input.purpose != .general
                        Text(PlanningInteractionExistingScheduleNotice.text(
                            purpose: session.input.purpose,
                            requestedAmount: durationText(session.input.requestedMinutes)
                        ))
                            .font(addsOnTop
                                ? MarunePlanningTypography.body
                                : MarunePlanningTypography.caption)
                            .foregroundStyle(addsOnTop
                                ? MaruneVisualFoundation.lavender
                                : MaruneVisualFoundation.secondary)
                    }
                }
            }
            .accessibilityIdentifier("planningInteraction.existingSchedule")
        }
    }

    @ViewBuilder
    private func stateSection(proxy: ScrollViewProxy) -> some View {
        switch session.phase {
        case .generating:
            statusSurface(title: "시간을 잡는 중…", systemImage: "sparkles")
        case .failed(let failure):
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Label("지금 조건으로 제안을 만들지 못했어요", systemImage: "exclamationmark.triangle")
                        .font(MarunePlanningTypography.headline)
                    Text(failureMessage(failure))
                        .font(MarunePlanningTypography.body)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    conditionButtons(proxy: proxy)
                }
            }
        case .choiceRequired:
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Label("희망 목표가 겹쳐요", systemImage: "arrow.triangle.branch")
                        .font(MarunePlanningTypography.headline)
                    Text(choiceImpactMessage)
                        .font(MarunePlanningTypography.body)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    Button("\(session.target?.title ?? "요청한 일") 먼저") {
                        session.selectPreferRequest()
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    Button("\(conflictingTitles) 유지") {
                        session.selectPreserveExisting()
                    }
                    .buttonStyle(.bordered)
                    Text("고른 뒤에도 일정은 바뀌지 않아요. 새 제안이 나오면 따로 적용해 주세요.")
                        .font(MarunePlanningTypography.caption)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
        case .shortage:
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Label("함께 지킬 시간이 부족해요", systemImage: "clock.badge.exclamationmark")
                        .font(MarunePlanningTypography.headline)
                    Text(shortageMessage)
                        .font(MarunePlanningTypography.body)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    if usesSingleBlock {
                        Button("나눠서 가능한 안 보기") {
                            session.requestSplitOptions()
                        }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .accessibilityIdentifier("planningInteraction.splitOptions")
                    }
                    conditionButtons(proxy: proxy)
                }
            }
        case .preservedExisting:
            statusSurface(title: "기존 목표를 유지했어요", systemImage: "checkmark.shield")
        case .noAdditionalTime:
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Label(noAdditionalTitle, systemImage: "checkmark.circle")
                        .font(MarunePlanningTypography.headline)
                    Text(noAdditionalMessage)
                        .font(MarunePlanningTypography.body)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    conditionButtons(proxy: proxy)
                }
            }
        default:
            EmptyView()
        }
    }

    private func statusSurface(title: String, systemImage: String) -> some View {
        MaruneSurface {
            Label(title, systemImage: systemImage)
                .font(MarunePlanningTypography.headline)
                .foregroundStyle(MaruneVisualFoundation.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func conditionButtons(proxy: ScrollViewProxy) -> some View {
        HStack {
            Button("시간 바꾸기") {
                session.resumeEditing()
                withAnimation { proxy.scrollTo("amount", anchor: .top) }
            }
            Button("기간 바꾸기") {
                session.resumeEditing()
                withAnimation { proxy.scrollTo("period", anchor: .top) }
            }
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var bottomAction: some View {
        if showsSubmit {
            Button {
                session.requestProposal()
            } label: {
                if session.isGenerating {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("시간 제안 보기")
                        .font(MarunePlanningTypography.headline)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .disabled(!session.canRequestProposal)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.ultraThinMaterial)
            .accessibilityIdentifier("planningInteraction.submit")
        }
    }

    private func eyebrow(_ title: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(MarunePlanningTypography.importantCaption)
                .foregroundStyle(MaruneVisualFoundation.lavender)
            Rectangle()
                .fill(MaruneVisualFoundation.lavender.opacity(0.30))
                .frame(width: 28, height: 1)
        }
    }

    private func toggleDirectInput() {
        if showsDirectInput {
            showsDirectInput = false
        } else {
            let seed = session.input.hasSelectedAmount
                ? session.input.requestedMinutes
                : 0
            directHour = min(seed / 60, 24)
            directMinute = min(seed % 60, 59)
            showsDirectInput = true
        }
    }

    private func toggleCustomPeriod() {
        if showsCustomPeriod {
            showsCustomPeriod = false
        } else {
            let today = calendar.startOfDay(for: now())
            customStart = session.input.selectedStartDate ?? today
            customEnd = session.input.selectedEndDate ?? customStart
            showsCustomPeriod = true
        }
    }

    private var directAmount: Int { directHour * 60 + directMinute }

    private var hasDeadline: Bool {
        guard let target = session.target else { return false }
        return target.deadline != .none || target.projectDeadline != nil
    }

    private var amountLabel: String {
        switch session.input.mode {
        case .completion: "필요 시간"
        case .allocation: "할당 시간"
        case .buffer: "최대 시간"
        }
    }

    private var modeDescription: String {
        switch session.input.mode {
        case .completion:
            "필요한 시간을 모두 잡아요."
        case .allocation:
            "이미 잡힌 같은 할 일의 시간을 포함한 총 시간이에요."
        case .buffer:
            "정한 시간 안에서 가능한 만큼만 잡아요. 0분일 수도 있어요."
        }
    }

    private func modeTitle(_ mode: WorkItemPlanningRequestMode) -> String {
        switch mode {
        case .completion: "완수형"
        case .allocation: "할당형"
        case .buffer: "여유형"
        }
    }

    private var currentAmountText: String {
        session.input.hasSelectedAmount
            ? durationText(session.input.requestedMinutes)
            : "미선택"
    }

    private var periodDescription: String {
        switch session.input.periodPreset {
        case .today: "오늘은 지금부터 오늘이 끝날 때까지예요."
        case .threeDays: "오늘을 포함한 3일 안에서 살펴봐요."
        case .sevenDays: "오늘을 포함한 7일 안에서 살펴봐요."
        case .beforeDeadline: "날짜 마감은 그날 끝까지, 정확한 마감은 해당 시각까지 살펴봐요."
        case .custom: "선택한 마지막 날짜를 포함해 살펴봐요."
        }
    }

    private func datePoint(_ date: Date?, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(date?.formatted(.dateTime.month(.abbreviated).day()) ?? "미선택")
                .font(MarunePlanningTypography.headline)
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineLimit(1)
            Text(date?.formatted(.dateTime.weekday(.wide)) ?? "")
                .font(MarunePlanningTypography.caption)
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

    private var selectedPeriod: DateInterval? {
        guard let startDate = session.input.selectedStartDate,
              let endDate = session.input.selectedEndDate else { return nil }
        let start = max(calendar.startOfDay(for: startDate), now())
        let end = session.input.selectedPeriodEnd
            ?? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate))
        guard let end, start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    private var existingFutureSchedule: [ScheduledBlock] {
        guard let target = session.target, let period = selectedPeriod else { return [] }
        return scheduledBlocks.filter { block in
            block.planState == .planned
                && block.semanticWorkItemID == target.workItemID
                && block.plannedEnd > period.start
                && block.plannedStart < period.end
        }.sorted { $0.plannedStart < $1.plannedStart }
    }

    private var existingCoverageMinutes: Int {
        guard let period = selectedPeriod else { return 0 }
        let clipped = existingFutureSchedule.map {
            DateInterval(
                start: max($0.plannedStart, period.start),
                end: min($0.plannedEnd, period.end)
            )
        }.sorted { $0.start < $1.start }
        guard var current = clipped.first else { return 0 }
        var total: TimeInterval = 0
        for interval in clipped.dropFirst() {
            if interval.start <= current.end {
                current = DateInterval(start: current.start, end: max(current.end, interval.end))
            } else {
                total += current.duration
                current = interval
            }
        }
        total += current.duration
        return Int(total / 60)
    }

    private var additionalAllocationMinutes: Int {
        guard session.input.hasSelectedAmount else { return 0 }
        return max(session.input.requestedMinutes - existingCoverageMinutes, 0)
    }

    private var usesSingleBlock: Bool {
        if case .singleBlock = session.input.placement { return true }
        return false
    }

    private var showsSubmit: Bool {
        switch session.phase {
        case .editing, .failed: true
        default: false
        }
    }

    private var conflictingTitles: String {
        let titles = session.conflictPresentations.map(\.title)
        return titles.isEmpty ? "기존 희망 목표" : titles.joined(separator: ", ")
    }

    private var choiceImpactMessage: String {
        let impacts = session.conflictPresentations.compactMap { conflict in
            conflict.unmetDuration.map { "\(conflict.title) \(durationText($0.minutes))" }
        }.joined(separator: ", ")
        return "\(session.target?.title ?? "요청한 일")을 잡으면 \(impacts)을 확보하기 어려워요."
    }

    private var shortageMessage: String {
        for failure in session.resolution?.options.flatMap(\.placementFailures) ?? [] {
            switch failure {
            case .insufficientTime(let required, let available):
                return "\(durationText(required.minutes))이 필요하지만 \(durationText(available.minutes))만 사용할 수 있어요."
            case .insufficientContiguousTime(_, let required):
                return "\(durationText(required.minutes))을 한 번에 넣을 수 있는 연속 시간이 없어요."
            case .atomicWorkCannotFit:
                return "요청한 시간을 한 번에 넣을 연속 구간이 없어요."
            case .protectedTimeRequired(let duration):
                return "보호 일정 \(durationText(duration.minutes))을 유지하면 요청한 시간을 넣을 수 없어요."
            default:
                continue
            }
        }
        return "이 기간에는 필수 시간과 요청 조건을 함께 맞출 수 없어요."
    }

    private var noAdditionalTitle: String {
        session.input.mode == .allocation ? "이미 필요한 만큼 잡혀 있어요" : "이번에는 추가할 수 있는 시간이 없어요"
    }

    private var noAdditionalMessage: String {
        session.input.mode == .allocation
            ? "선택한 기간에 이미 할당 시간만큼 일정이 있어요."
            : "최대 시간은 상한이라 0분일 수 있어요."
    }

    private func durationText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0, remainder > 0 { return "\(hours)시간 \(remainder)분" }
        if hours > 0 { return "\(hours)시간" }
        return "\(remainder)분"
    }

    private func dateTime(_ block: ScheduledBlock) -> String {
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: block.plannedStart, to: block.plannedEnd)
    }

    private func failureMessage(_ failure: PlanningInteractionFailure) -> String {
        switch failure {
        case .invalidInput(.periodRequired):
            "시작 날짜와 마지막 날짜를 선택해 주세요."
        case .invalidInput(.invalidDuration):
            "0보다 큰 시간을 선택해 주세요."
        case .invalidInput:
            "요청 시간과 기간을 다시 확인해 주세요."
        case .existingScheduleRequiresAllocation:
            "같은 할 일의 기존 일정이 있어요. 그 시간을 포함한 총량이라면 할당형을 선택해 주세요."
        case .workItemOnHold:
            WorkItemStage.onHoldFindingTimeMessage
        case .stale:
            "일정이나 보호 일정이 달라졌어요. 같은 조건으로 새 제안이 필요해요."
        case .proposalUnavailable:
            "현재 조건과 보호 일정을 함께 지키는 제안을 만들지 못했어요."
        case .approvalRejected:
            "일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요."
        case .operationFailed:
            "일정과 보호 일정을 불러오지 못했어요. 조건은 그대로 두고 다시 시도해 주세요."
        }
    }
}
