import Observation
import OSLog
import SwiftData

@MainActor
@Observable
final class LifeStructureRootViewModel {
    enum Destination: Equatable {
        case setup
        case management
    }

    private(set) var destination: Destination = .setup
    var alert: LifeStructureAlert?

    @ObservationIgnored private let service: LifeStructureService

    init(context: ModelContext) {
        service = LifeStructureService(context: context)
        refresh()
    }

    @discardableResult
    func refresh() -> Bool {
        do {
            destination = try service.fetchLifeAreas(scope: .all).isEmpty
                ? .setup
                : .management
            return true
        } catch {
            present(error)
            return false
        }
    }

    func clearAlert() {
        alert = nil
    }

    private func present(_ error: Error) {
        if let domainError = error as? DomainValidationError {
            alert = LifeStructureAlert(message: DomainErrorPresentation.message(for: domainError))
        } else {
            AppLogger.lifeStructure.error(
                "Failed to determine Life Structure destination: \(String(describing: error), privacy: .public)"
            )
            alert = LifeStructureAlert(message: DomainErrorPresentation.genericSaveFailure)
        }
    }
}
