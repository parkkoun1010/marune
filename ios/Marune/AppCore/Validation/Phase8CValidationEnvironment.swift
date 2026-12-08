import Foundation

struct Phase8CValidationIsolationReport: Equatable, Sendable {
    let bundleIdentifierIsControlled: Bool
    let bundleIdentifierIsDistinctFromPersonal: Bool
    let applicationSupportRootIsInsideAppContainer: Bool

    var isStronglyIsolated: Bool {
        bundleIdentifierIsControlled
            && bundleIdentifierIsDistinctFromPersonal
            && applicationSupportRootIsInsideAppContainer
    }
}

enum Phase8CValidationEnvironment {
    static let personalBundleIdentifier = "com.parkgeon.Marune"
    static let controlledBundleIdentifier = "com.parkgeon.Marune.validation"
    static let scopeVersion = "phase8c-personal-validation-scope-v1"
    static let firstRunQASessionDefaultsKey = "marune.phase8c.first-run-qa.session"

#if DEBUG
    static func mayExposePlanningInteractionQA(
        bundleIdentifier: String?,
        isDebugBuild: Bool
    ) -> Bool {
        isDebugBuild && bundleIdentifier == controlledBundleIdentifier
    }

    static func activePlanningInteractionQASessionID(
        scenario: PlanningInteractionQAScenario,
        defaults: UserDefaults = .standard
    ) -> String {
        let key = planningInteractionQASessionDefaultsKey(scenario: scenario)
        if let existing = defaults.string(forKey: key),
           UUID(uuidString: existing) != nil {
            return existing
        }
        return rotatePlanningInteractionQASession(
            scenario: scenario,
            defaults: defaults
        )
    }

    @discardableResult
    static func rotatePlanningInteractionQASession(
        scenario: PlanningInteractionQAScenario,
        defaults: UserDefaults = .standard
    ) -> String {
        let identifier = UUID().uuidString.lowercased()
        defaults.set(
            identifier,
            forKey: planningInteractionQASessionDefaultsKey(scenario: scenario)
        )
        return identifier
    }

    static func planningInteractionQAStoreURL(
        applicationSupportRoot: URL,
        scenario: PlanningInteractionQAScenario,
        sessionID: String
    ) throws -> URL {
        guard UUID(uuidString: sessionID) != nil else {
            throw Phase8CValidationEnvironmentError.invalidPlanningInteractionQASessionID
        }
        return applicationSupportRoot
            .appendingPathComponent("MaruneValidation", isDirectory: true)
            .appendingPathComponent("PlanningInteractionSlice1QA", isDirectory: true)
            .appendingPathComponent(scenario.rawValue, isDirectory: true)
            .appendingPathComponent(sessionID.lowercased(), isDirectory: true)
            .appendingPathComponent("Marune.store", isDirectory: false)
    }

    private static func planningInteractionQASessionDefaultsKey(
        scenario: PlanningInteractionQAScenario
    ) -> String {
        "marune.planning-interaction.slice1.qa.\(scenario.rawValue).session"
    }
#endif

    static func mayExposeFirstRunQAReset(
        bundleIdentifier: String?,
        isDebugBuild: Bool
    ) -> Bool {
        isDebugBuild && bundleIdentifier == controlledBundleIdentifier
    }

    static func isolationReport(
        bundleIdentifier: String?,
        applicationSupportRoot: URL,
        homeDirectory: URL
    ) -> Phase8CValidationIsolationReport {
        let standardizedSupport = applicationSupportRoot.standardizedFileURL.path
        let standardizedHome = homeDirectory.standardizedFileURL.path
        let isInsideHome = standardizedSupport == standardizedHome
            || standardizedSupport.hasPrefix(standardizedHome + "/")

        return Phase8CValidationIsolationReport(
            bundleIdentifierIsControlled: bundleIdentifier == controlledBundleIdentifier,
            bundleIdentifierIsDistinctFromPersonal: bundleIdentifier != personalBundleIdentifier,
            applicationSupportRootIsInsideAppContainer: isInsideHome
        )
    }

    static func activeFirstRunQASessionID(
        defaults: UserDefaults = .standard
    ) -> String {
        if let existing = defaults.string(forKey: firstRunQASessionDefaultsKey),
           UUID(uuidString: existing) != nil {
            return existing
        }
        return rotateFirstRunQASession(defaults: defaults)
    }

    @discardableResult
    static func rotateFirstRunQASession(
        defaults: UserDefaults = .standard
    ) -> String {
        let identifier = UUID().uuidString.lowercased()
        defaults.set(identifier, forKey: firstRunQASessionDefaultsKey)
        return identifier
    }

    static func firstRunQAProgressSuiteName(sessionID: String) -> String {
        "com.parkgeon.Marune.validation.first-run.\(sessionID).progress"
    }

    static func firstRunQAStoreURL(
        applicationSupportRoot: URL,
        sessionID: String
    ) throws -> URL {
        guard UUID(uuidString: sessionID) != nil else {
            throw Phase8CValidationEnvironmentError.invalidFirstRunQASessionID
        }
        return applicationSupportRoot
            .appendingPathComponent("MaruneValidation", isDirectory: true)
            .appendingPathComponent("FirstRunQA", isDirectory: true)
            .appendingPathComponent(sessionID.lowercased(), isDirectory: true)
            .appendingPathComponent("Marune.store", isDirectory: false)
    }
}

enum Phase8CValidationEnvironmentError: Error, Equatable {
    case invalidFirstRunQASessionID
    case invalidPlanningInteractionQASessionID
}

#if DEBUG && MARUNE_CONTROLLED_VALIDATION
extension Phase8CValidationEnvironment {
    static func liveIsolationReport() throws -> Phase8CValidationIsolationReport {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return isolationReport(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            applicationSupportRoot: support,
            homeDirectory: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        )
    }
}
#endif
