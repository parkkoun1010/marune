import Foundation
import Observation

@MainActor
@Observable
final class DataSafetyViewModel {
    enum Activity: Equatable {
        case idle
        case checking
        case creatingBackup
        case importing
        case preparingRestore
    }

    private(set) var activity: Activity = .idle
    private(set) var report: OperationalIntegrityReport?
    private(set) var exportedBackup: MaruneBackupArtifact?
    private(set) var restoreCandidate: RestoreCandidate?
    private(set) var preparedRestore: PendingRestoreSummary?
    private(set) var restoreActivationNotice: RestoreActivationNotice?
    var userMessage: String?

    private let store: ScheduleStoreActor
    private let gate: OperationalRealityGate
    private let bootstrap: StoreGenerationBootstrap?
    private let activeGeneration: StoreGenerationDescriptor?
    private let backupService: MaruneBackupService
    private let integrityEvaluator = OperationalIntegrityEvaluator()

    init(
        store: ScheduleStoreActor,
        gate: OperationalRealityGate,
        bootstrap: StoreGenerationBootstrap?,
        activeGeneration: StoreGenerationDescriptor?,
        restoreActivationNotice: RestoreActivationNotice? = nil,
        initialRestoreCandidate: RestoreCandidate? = nil,
        initialMessage: String? = nil
    ) {
        self.store = store
        self.gate = gate
        self.bootstrap = bootstrap
        self.activeGeneration = activeGeneration
        self.restoreActivationNotice = restoreActivationNotice
        restoreCandidate = initialRestoreCandidate
        userMessage = initialMessage
        backupService = MaruneBackupService(fileManager: bootstrap?.fileManager ?? .default)
        switch gate.mode {
        case .warning(let existingReport), .safeMode(let existingReport):
            report = existingReport
        case .restorePrepared(let summary):
            preparedRestore = summary
        case .normal, .bootstrapRecovery:
            break
        }
    }

    var mode: OperationalMode { gate.mode }
    var isBusy: Bool { activity != .idle }

    func refreshDiagnostics(at date: Date = Date()) async {
        activity = .checking
        defer { activity = .idle }
        do {
            let snapshot = try await store.captureOperationalReality(at: date)
            let evaluated = try integrityEvaluator.evaluate(
                snapshot: snapshot,
                generationID: activeGeneration?.generationID,
                asOf: date
            )
            report = evaluated
            gate.installIntegrityReport(evaluated)
        } catch {
            present(error)
        }
    }

    func createInternalCheckpoint(at date: Date = Date()) async {
        await createBackup(purpose: .internalSafetyCheckpoint, at: date)
    }

    func createPortableBackup(at date: Date = Date()) async {
        await createBackup(purpose: .portableBackup, at: date)
    }

    func createRecoveryCapture(at date: Date = Date()) async {
        await createBackup(purpose: .recoveryCapture, at: date)
    }

    func importBackup(from url: URL, at date: Date = Date()) async {
        guard let bootstrap else {
            userMessage = "이 환경에서는 복원을 준비할 수 없어요."
            return
        }
        activity = .importing
        defer { activity = .idle }
        do {
            restoreCandidate = try await RestoreCandidateService(
                bootstrap: bootstrap
            ).importPortablePackage(from: url, at: date)
        } catch {
            restoreCandidate = nil
            present(error)
        }
    }

    func dismissCandidate() {
        restoreCandidate = nil
    }

    func prepareRestore(at date: Date = Date()) async {
        guard let candidate = restoreCandidate,
              let bootstrap,
              let activeGeneration else {
            userMessage = "복원할 백업을 다시 선택해 주세요."
            return
        }
        activity = .preparingRestore
        defer { activity = .idle }
        do {
            let coordinator = RestorePreparationCoordinator(
                store: store,
                gate: gate,
                bootstrap: bootstrap,
                activeGeneration: activeGeneration
            )
            let current = try await store.captureOperationalReality(at: date)
            let approval = try coordinator.makeApproval(
                candidate: candidate,
                currentSnapshot: current,
                at: date
            )
            preparedRestore = try await coordinator.prepare(
                candidate: candidate,
                approval: approval
            )
            restoreCandidate = nil
        } catch {
            present(error)
        }
    }

    func cancelPreparedRestore() {
        guard let bootstrap, let activeGeneration else { return }
        do {
            try RestorePreparationCoordinator(
                store: store,
                gate: gate,
                bootstrap: bootstrap,
                activeGeneration: activeGeneration
            ).cancelPreparedRestore()
            preparedRestore = nil
        } catch {
            present(error)
        }
    }

    func clearMessage() {
        userMessage = nil
    }

    private func createBackup(purpose: BackupPurpose, at date: Date) async {
        activity = .creatingBackup
        defer { activity = .idle }
        do {
            let snapshot = try await store.captureOperationalReality(at: date)
            let evaluated = try integrityEvaluator.evaluate(
                snapshot: snapshot,
                generationID: activeGeneration?.generationID,
                asOf: date
            )
            report = evaluated
            gate.installIntegrityReport(evaluated)
            let artifact = try backupService.createBackup(
                snapshot: snapshot,
                purpose: purpose,
                integrityReport: evaluated,
                destinationParent: try backupDestination(for: purpose),
                appVersion: Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String ?? "unknown",
                build: Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleVersion"
                ) as? String ?? "unknown"
            )
            exportedBackup = artifact
            switch purpose {
            case .internalSafetyCheckpoint:
                userMessage = "백업을 만들었어요."
            case .portableBackup:
                userMessage = nil
            case .recoveryCapture:
                userMessage = "복구 보관본을 만들었어요. 일반 복원에는 쓸 수 없어요."
            }
        } catch {
            present(error)
        }
    }

    private func backupDestination(for purpose: BackupPurpose) throws -> URL {
        let parent: URL
        if let bootstrap {
            switch purpose {
            case .internalSafetyCheckpoint:
                parent = bootstrap.checkpointsRoot
            case .portableBackup, .recoveryCapture:
                parent = bootstrap.persistenceRoot.appendingPathComponent(
                    "exports",
                    isDirectory: true
                )
            }
        } else {
            parent = FileManager.default.temporaryDirectory.appendingPathComponent(
                "MaruneRecoveryExports",
                isDirectory: true
            )
        }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent
    }

    private func present(_ error: Error) {
        switch error as? OperationalRecoveryError {
        case .ongoingExecution:
            userMessage = "진행 중인 실행을 먼저 마치고 다시 시도해 주세요."
        case .staleApproval:
            userMessage = "백업을 검토한 뒤 데이터가 바뀌었어요. 다시 검토해 주세요."
        case .candidateIneligible, .integrityBlocking:
            userMessage = "이 백업으로는 복원할 수 없어요."
        case .unsupportedFormat, .unsupportedSchema:
            userMessage = "이 앱 버전에서 지원하지 않는 백업이에요."
        case .digestMismatch, .malformedManifest, .malformedRecord, .missingRequiredFile:
            userMessage = "백업 파일을 읽을 수 없어요. 다른 파일을 선택해 주세요."
        case .writesBlocked:
            userMessage = "지금은 데이터를 바꿀 수 없어요."
        default:
            userMessage = "작업을 마치지 못했어요. 다시 시도해 주세요. 데이터는 바뀌지 않았어요."
        }
    }
}
