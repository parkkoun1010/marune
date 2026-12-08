import Foundation
import SwiftData

@MainActor
struct PersistenceController {
    enum Store {
        case live
        case inMemory
        case onDisk(URL)
    }

    let container: ModelContainer
    let planningOwner: PlanningPersistenceOwner
    let operationalGate: OperationalRealityGate
    let activeGeneration: StoreGenerationDescriptor?
    let generationBootstrap: StoreGenerationBootstrap?
    let restoreActivationNotice: RestoreActivationNotice?

    init(
        store: Store,
        currentTimeProvider: @escaping ScheduleStoreActor.CurrentTimeProvider = Date.init
    ) throws {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let operationalGate = OperationalRealityGate()
        let configuration: ModelConfiguration
        let activeGeneration: StoreGenerationDescriptor?
        let generationBootstrap: StoreGenerationBootstrap?
        let restoreActivationNotice: RestoreActivationNotice?

        switch store {
        case .inMemory:
            activeGeneration = nil
            generationBootstrap = nil
            restoreActivationNotice = nil
            configuration = ModelConfiguration(
                "Marune",
                schema: schema,
                isStoredInMemoryOnly: true,
                allowsSave: true,
                groupContainer: .automatic,
                cloudKitDatabase: .none
            )
        case .live:
            let root = try Self.liveRootURL()
            let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
            let outcome = try bootstrap.bootstrap()
            guard case .active(let descriptor, let notice) = outcome else {
                if case .recoveryRequired(let report) = outcome {
                    operationalGate.installBootstrapRecovery(report)
                    throw PersistenceBootstrapFailure(report: report)
                }
                throw OperationalRecoveryError.bootstrapRecoveryRequired
            }
            // The only way a stored generation reaches this stack: older generations become a
            // checked V11 generation first, because this stack would migrate them in place.
            let prepared = try V11StoreGenerationMigrationCoordinator(
                bootstrap: bootstrap
            ).prepareActiveGeneration(descriptor)
            let url = try bootstrap.storeURL(prepared.activeGeneration)
            activeGeneration = prepared.activeGeneration
            generationBootstrap = bootstrap
            restoreActivationNotice = notice
            configuration = ModelConfiguration(
                "Marune",
                schema: schema,
                url: url,
                allowsSave: true,
                cloudKitDatabase: .none
            )
        case .onDisk(let url):
            activeGeneration = nil
            generationBootstrap = nil
            restoreActivationNotice = nil
            try Self.createParentDirectory(for: url)
            configuration = ModelConfiguration(
                "Marune",
                schema: schema,
                url: url,
                allowsSave: true,
                cloudKitDatabase: .none
            )
        }

        let container = try ModelContainer(
            for: schema,
            configurations: [configuration]
        )
        self.container = container
        self.operationalGate = operationalGate
        self.activeGeneration = activeGeneration
        self.generationBootstrap = generationBootstrap
        self.restoreActivationNotice = restoreActivationNotice
        planningOwner = PlanningPersistenceOwner(
            modelContainer: container,
            operationalGate: operationalGate,
            currentTimeProvider: currentTimeProvider
        )
    }

    static func live() throws -> PersistenceController {
        try PersistenceController(store: .live)
    }

    static func preview(
        currentTimeProvider: @escaping ScheduleStoreActor.CurrentTimeProvider = Date.init
    ) throws -> PersistenceController {
        try PersistenceController(
            store: .inMemory,
            currentTimeProvider: currentTimeProvider
        )
    }

    static func temporaryDisk(at url: URL) throws -> PersistenceController {
        try PersistenceController(store: .onDisk(url))
    }

    static func liveStoreURL() throws -> URL {
        try liveRootURL().appendingPathComponent("Marune.store", isDirectory: false)
    }

    static func liveRootURL() throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let storeDirectory = applicationSupport.appendingPathComponent(
            "Marune",
            isDirectory: true
        )

        try FileManager.default.createDirectory(
            at: storeDirectory,
            withIntermediateDirectories: true
        )
        return storeDirectory
    }

    private static func createParentDirectory(for storeURL: URL) throws {
        try FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
    }
}
