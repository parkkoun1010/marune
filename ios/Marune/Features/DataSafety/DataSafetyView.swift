import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let maruneBackup = UTType(
        exportedAs: "com.parkgeon.marune.backup",
        conformingTo: .package
    )
}

struct DataSafetyView: View {
    @State private var viewModel: DataSafetyViewModel
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var exportDocument: MaruneBackupDocument?
    @State private var showsStatus = false

    init(
        store: ScheduleStoreActor,
        gate: OperationalRealityGate,
        bootstrap: StoreGenerationBootstrap?,
        activeGeneration: StoreGenerationDescriptor?,
        restoreActivationNotice: RestoreActivationNotice? = nil,
        initialRestoreCandidate: RestoreCandidate? = nil,
        initialMessage: String? = nil
    ) {
        _viewModel = State(initialValue: DataSafetyViewModel(
            store: store,
            gate: gate,
            bootstrap: bootstrap,
            activeGeneration: activeGeneration,
            restoreActivationNotice: restoreActivationNotice,
            initialRestoreCandidate: initialRestoreCandidate,
            initialMessage: initialMessage
        ))
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        List {
            restoreActivationSection
            statusSection
            backupSection
            restoreSection
            if let artifact = viewModel.exportedBackup {
                Section("최근 만든 파일") {
                    ShareLink(item: artifact.packageURL) {
                        Label("백업 파일 공유", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("data-safety.share")
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("백업")
        .maruneAddToolbar()
        .accessibilityIdentifier("data-safety.screen")
        .overlay {
            if viewModel.isBusy {
                ProgressView("처리하는 중…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityIdentifier("data-safety.progress")
            }
        }
        .task {
            if viewModel.report == nil { await viewModel.refreshDiagnostics() }
        }
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.maruneBackup],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    Task { await viewModel.importBackup(from: url) }
                }
            case .failure:
                viewModel.userMessage = "백업 파일을 열지 못했어요."
            }
        }
        .fileExporter(
            isPresented: $showsExporter,
            document: exportDocument,
            contentType: .maruneBackup,
            defaultFilename: MaruneBackupExportPackage.defaultFilename(
                backupID: viewModel.exportedBackup?.manifest.backupID
            )
        ) { result in
            if case .failure = result {
                viewModel.userMessage = "백업 파일을 저장하지 못했어요."
            }
            exportDocument = nil
        }
        .sheet(item: Binding(
            get: { viewModel.restoreCandidate.map(RestoreCandidateSheet.init) },
            set: { if $0 == nil { viewModel.dismissCandidate() } }
        )) { item in
            RestoreReviewView(
                candidate: item.candidate,
                isPreparing: viewModel.activity == .preparingRestore,
                onCancel: viewModel.dismissCandidate,
                onPrepare: { Task { await viewModel.prepareRestore() } }
            )
        }
        .sheet(isPresented: $showsStatus) {
            NavigationStack {
                DataIntegrityStatusView(report: viewModel.report)
            }
        }
        .alert(
            "백업",
            isPresented: Binding(
                get: { viewModel.userMessage != nil },
                set: { if !$0 { viewModel.clearMessage() } }
            )
        ) {
            Button("확인", role: .cancel) { viewModel.clearMessage() }
        } message: {
            Text(viewModel.userMessage ?? "")
        }
    }

    @ViewBuilder
    private var restoreActivationSection: some View {
        switch viewModel.restoreActivationNotice {
        case .succeeded(let summary):
            Section("최근 복원") {
                Label("백업 복원이 완료됐어요", systemImage: "checkmark.shield")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("data-safety.restore-success")
                LabeledContent(
                    "백업 생성 시각",
                    value: ExactBackupValue.exactDate(summary.backupCreatedAt)
                        .dateValue?.formatted(date: .abbreviated, time: .shortened)
                        ?? "확인할 수 없음"
                )
                LabeledContent(
                    "복원된 항목",
                    value: "\(summary.modelCounts.reduce(0) { $0 + $1.count })개"
                )
                .accessibilityIdentifier("data-safety.restore-count")
                .accessibilityValue("\(summary.modelCounts.reduce(0) { $0 + $1.count })개")
                LabeledContent(
                    "데이터 상태",
                    value: summary.integrityLevel == .healthy ? "정상" : "확인 필요"
                )
                if summary.previousGenerationRetained {
                    Text("복원 전 데이터는 따로 보관돼 있어요.")
                        .font(.marune(.caption))
                        .foregroundStyle(.secondary)
                }
            }
            .maruneListRowSurface()
        case .rolledBackToPreviousGeneration:
            Section("최근 복원") {
                Label("백업을 적용하지 못했어요", systemImage: "arrow.uturn.backward.circle")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("data-safety.restore-failure")
                Text("기존 데이터는 그대로예요. 다른 백업을 선택하거나 데이터 상태를 확인해 주세요.")
                    .font(.marune(.callout))
                Button("다른 백업 선택") { showsImporter = true }
                    .accessibilityIdentifier("data-safety.restore-after-failure")
            }
            .maruneListRowSurface()
        case nil:
            EmptyView()
        }
    }

    private var statusSection: some View {
        Section("상태") {
            Label(statusTitle, systemImage: statusSymbol)
                .foregroundStyle(statusColor)
                .accessibilityIdentifier("data-safety.status")
            Text(statusExplanation)
                .font(.marune(.callout))
                .foregroundStyle(.secondary)
            Button("데이터 상태 보기") { showsStatus = true }
                .accessibilityIdentifier("data-safety.show-status")
        }
        .maruneListRowSurface()
    }

    private var backupSection: some View {
        Section("보관") {
            Button {
                Task { await viewModel.createInternalCheckpoint() }
            } label: {
                Label("백업 만들기", systemImage: "externaldrive.badge.checkmark")
            }
            .disabled(viewModel.isBusy || isBlocking)
            .accessibilityIdentifier("data-safety.checkpoint")

            Button {
                Task {
                    await viewModel.createPortableBackup()
                    guard let packageURL = viewModel.exportedBackup?.packageURL else { return }
                    do {
                        exportDocument = try MaruneBackupDocument(packageURL: packageURL)
                        showsExporter = true
                    } catch {
                        viewModel.userMessage = "백업 파일을 저장하지 못했어요."
                    }
                }
            } label: {
                Label("파일로 내보내기", systemImage: "square.and.arrow.up")
            }
            .disabled(viewModel.isBusy || isBlocking)
            .accessibilityIdentifier("data-safety.export")

            if isBlocking {
                Button {
                    Task { await viewModel.createRecoveryCapture() }
                } label: {
                    Label("복구 보관본 만들기", systemImage: "lifepreserver")
                }
                .disabled(viewModel.isBusy)
                .accessibilityIdentifier("data-safety.recovery-capture")
            }
        }
        .maruneListRowSurface()
    }

    private var restoreSection: some View {
        Section("복원") {
            if viewModel.preparedRestore != nil {
                Label("복원 준비가 완료됐어요", systemImage: "checkmark.shield")
                    .accessibilityIdentifier("data-safety.restore-prepared")
                Text("앱을 완전히 닫았다가 다시 열면 복원돼요. 그때까지는 데이터를 바꿀 수 없어요.")
                    .font(.marune(.callout))
                    .foregroundStyle(.secondary)
                Button("복원 준비 취소", role: .destructive) {
                    viewModel.cancelPreparedRestore()
                }
                .accessibilityIdentifier("data-safety.cancel-restore")
            } else {
                Button {
                    showsImporter = true
                } label: {
                    Label("백업에서 복원", systemImage: "arrow.counterclockwise.icloud")
                }
                .disabled(viewModel.isBusy)
                .accessibilityIdentifier("data-safety.restore")
                Text("복원을 승인하기 전에는 지금 데이터가 바뀌지 않아요.")
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .maruneListRowSurface()
    }

    private var isBlocking: Bool {
        switch viewModel.mode {
        case .safeMode, .bootstrapRecovery: true
        case .normal, .warning, .restorePrepared: false
        }
    }

    private var statusTitle: String {
        switch viewModel.mode {
        case .normal: "정상"
        case .warning: "확인 필요"
        case .safeMode, .bootstrapRecovery: "복구 필요"
        case .restorePrepared: "복원 준비됨"
        }
    }

    private var statusExplanation: String {
        switch viewModel.mode {
        case .normal: "데이터에 문제가 없어요."
        case .warning: "데이터는 쓸 수 있지만 확인할 항목이 있어요."
        case .safeMode: "일부 데이터가 맞지 않아서 지금은 데이터를 바꿀 수 없어요."
        case .bootstrapRecovery: "저장된 데이터를 확인하지 못해서 지금은 데이터를 바꿀 수 없어요."
        case .restorePrepared: "앱을 다시 열면 이 백업으로 복원돼요."
        }
    }

    private var statusSymbol: String {
        switch viewModel.mode {
        case .normal: "checkmark.shield"
        case .warning: "exclamationmark.triangle"
        case .safeMode, .bootstrapRecovery: "lifepreserver"
        case .restorePrepared: "arrow.clockwise.circle"
        }
    }

    private var statusColor: Color {
        switch viewModel.mode {
        case .normal: .green
        case .warning, .restorePrepared: .orange
        case .safeMode, .bootstrapRecovery: .red
        }
    }
}

struct MaruneBackupDocument: @unchecked Sendable, FileDocument {
    static var readableContentTypes: [UTType] { [.maruneBackup] }

    private let wrapper: FileWrapper

    init(packageURL: URL) throws {
        wrapper = try MaruneBackupExportPackage.makeRootWrapper(at: packageURL)
    }

    init(configuration: ReadConfiguration) throws {
        wrapper = configuration.file
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        wrapper
    }
}

enum MaruneBackupExportPackage {
    static func defaultFilename(backupID: UUID?) -> String {
        guard let backupID else { return "Marune Backup" }
        return "Marune Backup \(backupID.uuidString.lowercased())"
    }

    static func makeRootWrapper(at packageURL: URL) throws -> FileWrapper {
        let source = try FileWrapper(url: packageURL, options: .immediate)
        guard source.isDirectory, let children = source.fileWrappers else {
            throw OperationalRecoveryError.unsupportedFormat
        }
        // The exporter owns the destination package name. Reusing the source
        // directory wrapper can preserve its UUID filename and cause some file
        // providers to nest the package contents one level too deep.
        return FileWrapper(directoryWithFileWrappers: children)
    }
}

private struct RestoreCandidateSheet: Identifiable {
    let candidate: RestoreCandidate
    var id: UUID { candidate.candidateID }
}

private struct RestoreReviewView: View {
    let candidate: RestoreCandidate
    let isPreparing: Bool
    let onCancel: () -> Void
    let onPrepare: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("백업") {
                    row("생성 시각", exactDate(candidate.manifest.createdAt))
                    row("형식", candidate.manifest.formatVersion)
                    row("데이터 버전", candidate.manifest.sourceSchemaVersion)
                    row("복원 가능", candidate.restoreEligibility.isEligible ? "가능" : "불가")
                }
                .maruneListRowSurface()
                Section("포함된 항목") {
                    count("프로젝트", .project)
                    count("할 일", .workItem)
                    count("루틴", .routine)
                    count("일정", .scheduledBlock)
                    count("실행 기록", .executionRecord)
                    count("실행 세션", .executionSession)
                    count("목표", .confirmedPlanningIntent)
                    count("변경 기록", .planningTrustEvent)
                }
                .maruneListRowSurface()
                if !candidate.warnings.isEmpty {
                    Section("확인할 항목") {
                        ForEach(candidate.warnings, id: \.self) { _ in
                            Label("백업에 확인할 항목이 있어요.", systemImage: "exclamationmark.triangle")
                        }
                    }
                    .maruneListRowSurface()
                }
                Section("복원 방식") {
                    Text("지금 데이터 전체가 이 백업으로 바뀌어요. 바꾸기 전에 지금 데이터를 따로 보관해요.")
                        .accessibilityIdentifier("data-safety.restore-replace-warning")
                    Text("복원 준비를 마친 뒤 앱을 다시 열어야 적용돼요.")
                        .foregroundStyle(.secondary)
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle("백업 검토")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("이 백업으로 복원 준비", action: onPrepare)
                        .disabled(!candidate.restoreEligibility.isEligible || isPreparing)
                        .accessibilityIdentifier("data-safety.approve-restore")
                }
            }
        }
    }

    private func count(_ title: String, _ kind: BackupModelKind) -> some View {
        row(title, "\(candidate.modelCounts[kind, default: 0])")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func exactDate(_ raw: String) -> String {
        ExactBackupValue.exactDate(raw).dateValue?.formatted(
            date: .abbreviated,
            time: .shortened
        ) ?? "확인할 수 없음"
    }
}

private struct DataIntegrityStatusView: View {
    let report: OperationalIntegrityReport?

    var body: some View {
        List {
            Section("진단 결과") {
                if let report {
                    LabeledContent("상태", value: levelText(report.level))
                    LabeledContent("데이터 종류", value: "\(report.modelCounts.count)")
                    LabeledContent("확인할 항목", value: "\(report.issues.count)")
                } else {
                    Text("아직 진단 결과가 없어요.")
                }
            }
            .maruneListRowSurface()
            if let report, !report.issues.isEmpty {
                Section("항목") {
                    ForEach(report.issues, id: \.self) { issue in
                        Label(
                            issue.severity == .blocking ? "복구가 필요한 데이터" : "확인이 필요한 데이터",
                            systemImage: issue.severity == .blocking
                                ? "xmark.shield"
                                : "exclamationmark.triangle"
                        )
                    }
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("데이터 상태")
    }

    private func levelText(_ level: OperationalIntegrityLevel) -> String {
        switch level {
        case .healthy: "정상"
        case .warning: "확인 필요"
        case .blocking: "복구 필요"
        }
    }
}
