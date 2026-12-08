#if DEBUG && MARUNE_CONTROLLED_VALIDATION
import SwiftUI

struct Phase8CControlledValidationView: View {
    let persistenceResult: Result<PersistenceController, Error>

    private var isolationReport: Phase8CValidationIsolationReport? {
        try? Phase8CValidationEnvironment.liveIsolationReport()
    }

    var body: some View {
        NavigationStack {
            List {
                Section("격리 상태") {
                    Label(
                        isolationReport?.isStronglyIsolated == true
                            ? "별도 앱 sandbox 확인됨"
                            : "sandbox 확인 필요",
                        systemImage: isolationReport?.isStronglyIsolated == true
                            ? "checkmark.shield.fill"
                            : "exclamationmark.shield.fill"
                    )
                    .accessibilityIdentifier("phase8c.isolationStatus")

                    LabeledContent("데이터 모드", value: "Synthetic only")
                    LabeledContent("EventKit 쓰기", value: "지원하지 않음")
                    Text("개인 Marune 저장소와 개인 Calendar를 사용하지 않는 controlled validation 전용 앱입니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Controlled 검증") {
                    NavigationLink("Planning Design Preview") {
                        PlanningDesignPreviewView()
                    }
                    .accessibilityIdentifier("phase8c.openPlanningDesignPreview")

                    NavigationLink("Planning Interaction Slice 1 QA") {
                        Phase8CPlanningInteractionQAView()
                    }
                    .accessibilityIdentifier("phase8c.openPlanningInteractionSlice1QA")

                    NavigationLink("Core Loop Build 2 QA") {
                        CoreLoopBuild2ControlledValidationView()
                    }
                    .accessibilityIdentifier("phase8c.openCoreLoopBuild2QA")

                    NavigationLink("First Run UX v2 QA") {
                        Phase8CFirstRunQAView()
                    }
                    .accessibilityIdentifier("phase8c.openFirstRunQA")

                    NavigationLink("격리된 제품 화면") {
                        RootView(persistenceResult: persistenceResult)
                    }
                    .accessibilityIdentifier("phase8c.openIsolatedProduct")

                    NavigationLink("Data Safety 상태 화면") {
                        Phase8BDataSafetyFixture.makeView()
                    }
                    .accessibilityIdentifier("phase8c.openDataSafety")

                    NavigationLink("Bootstrap Recovery 화면") {
                        Phase8BDataSafetyFixture.makeBootstrapRecoveryView()
                    }
                    .accessibilityIdentifier("phase8c.openBootstrapRecovery")

                    NavigationLink("Trust Ledger synthetic 화면") {
                        Phase8ATrustLedgerFixture.makeView()
                    }
                    .accessibilityIdentifier("phase8c.openTrustLedger")
                }

                Section("안전 경계") {
                    Label("복구·corruption 검증은 이 sandbox에서만", systemImage: "externaldrive.badge.checkmark")
                    Label("개인 데이터 screenshot 저장 금지", systemImage: "eye.slash")
                    Label("개인 검증은 별도 명시적 동의 필요", systemImage: "person.badge.key")
                }
            }
            .navigationTitle("Phase 8C Validation")
            .accessibilityIdentifier("phase8c.controlledValidationRoot")
        }
    }
}

private struct Phase8CPlanningInteractionQAView: View {
    @State private var selectedScenario: PlanningInteractionQAScenario?

    var body: some View {
        List(PlanningInteractionQAScenario.allCases) { scenario in
            Button(scenario.title) {
                selectedScenario = scenario
            }
            .accessibilityIdentifier(
                "planningInteractionQA.openScenario.\(scenario.rawValue)"
            )
        }
        .navigationTitle("Planning Interaction Slice 1 QA")
        .accessibilityIdentifier("planningInteractionQA.scenarioList")
        .fullScreenCover(item: $selectedScenario) { scenario in
            Phase8CPlanningInteractionQAScenarioView(
                scenario: scenario,
                onExit: { selectedScenario = nil }
            )
        }
    }
}

private struct Phase8CPlanningInteractionQAScenarioView: View {
    let scenario: PlanningInteractionQAScenario
    let onExit: () -> Void

    @State private var sessionID: String

    init(
        scenario: PlanningInteractionQAScenario,
        onExit: @escaping () -> Void
    ) {
        self.scenario = scenario
        self.onExit = onExit
        _sessionID = State(initialValue: Phase8CValidationEnvironment
            .activePlanningInteractionQASessionID(scenario: scenario))
    }

    var body: some View {
        PlanningInteractionQA.makeControlledPersistentView(
            scenario: scenario,
            sessionID: sessionID,
            onExit: onExit,
            onReset: {
                sessionID = Phase8CValidationEnvironment
                    .rotatePlanningInteractionQASession(scenario: scenario)
            }
        )
        .id(sessionID)
        .navigationTitle(scenario.title)
    }
}

private struct Phase8CFirstRunQAView: View {
    @State private var sessionID = Phase8CValidationEnvironment
        .activeFirstRunQASessionID()

    var body: some View {
        Phase8CA2FirstRunFixture.makeControlledPersistentView(sessionID: sessionID)
            .id(sessionID)
            .navigationTitle("First Run QA")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("QA 초기화") {
                        sessionID = Phase8CValidationEnvironment
                            .rotateFirstRunQASession()
                    }
                        .accessibilityIdentifier("phase8c.firstRunQA.reset")
                }
            }
    }
}
#endif
