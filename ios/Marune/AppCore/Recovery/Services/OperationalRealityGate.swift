import Foundation

final class OperationalRealityGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var activeWrites = 0
    private var snapshotActive = false
    private var maintenanceRequested = false
    private var storedMode: OperationalMode = .normal

    var mode: OperationalMode {
        condition.lock()
        defer { condition.unlock() }
        return storedMode
    }

    func withWriteAccess<T>(_ operation: () throws -> T) throws -> T {
        condition.lock()
        while snapshotActive && !maintenanceRequested {
            condition.wait()
        }
        guard !maintenanceRequested, Self.allowsWrites(storedMode) else {
            condition.unlock()
            throw OperationalRecoveryError.writesBlocked
        }
        activeWrites += 1
        condition.unlock()

        defer {
            condition.lock()
            activeWrites -= 1
            condition.broadcast()
            condition.unlock()
        }
        return try operation()
    }

    func withSnapshotAccess<T>(_ operation: () throws -> T) throws -> T {
        condition.lock()
        while snapshotActive || activeWrites > 0 {
            condition.wait()
        }
        snapshotActive = true
        condition.unlock()

        defer {
            condition.lock()
            snapshotActive = false
            condition.broadcast()
            condition.unlock()
        }
        return try operation()
    }

    func beginMaintenance(summary: PendingRestoreSummary) {
        condition.lock()
        maintenanceRequested = true
        while activeWrites > 0 || snapshotActive {
            condition.wait()
        }
        storedMode = .restorePrepared(summary)
        condition.unlock()
    }

    func cancelMaintenance(restoring mode: OperationalMode) {
        condition.lock()
        storedMode = mode
        maintenanceRequested = false
        condition.broadcast()
        condition.unlock()
    }

    func installIntegrityReport(_ report: OperationalIntegrityReport) {
        condition.lock()
        guard !maintenanceRequested else {
            condition.unlock()
            return
        }
        switch report.level {
        case .healthy: storedMode = .normal
        case .warning: storedMode = .warning(report)
        case .blocking: storedMode = .safeMode(report)
        }
        condition.broadcast()
        condition.unlock()
    }

    func installBootstrapRecovery(_ report: BootstrapIntegrityReport) {
        condition.lock()
        maintenanceRequested = true
        storedMode = .bootstrapRecovery(report)
        condition.broadcast()
        condition.unlock()
    }

    private static func allowsWrites(_ mode: OperationalMode) -> Bool {
        switch mode {
        case .normal, .warning: true
        case .safeMode, .restorePrepared, .bootstrapRecovery: false
        }
    }
}
