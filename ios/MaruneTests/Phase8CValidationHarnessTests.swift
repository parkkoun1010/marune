import Foundation
import Testing
@testable import Marune

@Suite("Phase 8C physical-device validation harness")
struct Phase8CValidationHarnessTests {
    @Test("Personal and controlled bundle identities are distinct")
    func distinctBundleIdentifiers() {
        #expect(Phase8CValidationEnvironment.personalBundleIdentifier == "com.parkgeon.Marune")
        #expect(Phase8CValidationEnvironment.controlledBundleIdentifier == "com.parkgeon.Marune.validation")
        #expect(
            Phase8CValidationEnvironment.personalBundleIdentifier
                != Phase8CValidationEnvironment.controlledBundleIdentifier
        )
        #expect(Phase8CValidationEnvironment.mayExposeFirstRunQAReset(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            isDebugBuild: true
        ))
        #expect(!Phase8CValidationEnvironment.mayExposeFirstRunQAReset(
            bundleIdentifier: Phase8CValidationEnvironment.personalBundleIdentifier,
            isDebugBuild: true
        ))
        #expect(!Phase8CValidationEnvironment.mayExposeFirstRunQAReset(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            isDebugBuild: false
        ))
    }

    @Test("Strong isolation requires controlled bundle and container-local support root")
    func strongIsolationPolicy() {
        let home = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/CONTROLLED")
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let report = Phase8CValidationEnvironment.isolationReport(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            applicationSupportRoot: support,
            homeDirectory: home
        )
        #expect(report.isStronglyIsolated)

        let personal = Phase8CValidationEnvironment.isolationReport(
            bundleIdentifier: Phase8CValidationEnvironment.personalBundleIdentifier,
            applicationSupportRoot: support,
            homeDirectory: home
        )
        #expect(!personal.isStronglyIsolated)

        let escaped = Phase8CValidationEnvironment.isolationReport(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            applicationSupportRoot: URL(fileURLWithPath: "/private/var/mobile/shared"),
            homeDirectory: home
        )
        #expect(!escaped.isStronglyIsolated)
    }

    @Test("First Run QA reset rotates isolated store and checkpoint identities")
    func firstRunQASessionRotation() throws {
        let suiteName = "Phase8CValidationHarnessTests.sessionRotation"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let support = URL(fileURLWithPath: "/tmp/marune-validation-container")

        let first = Phase8CValidationEnvironment.activeFirstRunQASessionID(
            defaults: defaults
        )
        let firstStore = try Phase8CValidationEnvironment.firstRunQAStoreURL(
            applicationSupportRoot: support,
            sessionID: first
        )
        let firstProgress = Phase8CValidationEnvironment.firstRunQAProgressSuiteName(
            sessionID: first
        )

        let second = Phase8CValidationEnvironment.rotateFirstRunQASession(
            defaults: defaults
        )
        let secondStore = try Phase8CValidationEnvironment.firstRunQAStoreURL(
            applicationSupportRoot: support,
            sessionID: second
        )

        #expect(first != second)
        #expect(firstStore != secondStore)
        #expect(firstProgress != Phase8CValidationEnvironment.firstRunQAProgressSuiteName(
            sessionID: second
        ))
        #expect(Phase8CValidationEnvironment.activeFirstRunQASessionID(
            defaults: defaults
        ) == second)
    }

    @Test("Planning Interaction QA scenarios retain one store until their own reset")
    func planningInteractionQAScenarioStoreContinuity() throws {
        let suiteName = "Phase8CValidationHarnessTests.planningInteractionRotation"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let support = URL(fileURLWithPath: "/tmp/marune-validation-container")

        let firstA = Phase8CValidationEnvironment.activePlanningInteractionQASessionID(
            scenario: .a,
            defaults: defaults
        )
        let relaunchedA = Phase8CValidationEnvironment.activePlanningInteractionQASessionID(
            scenario: .a,
            defaults: defaults
        )
        let firstB = Phase8CValidationEnvironment.activePlanningInteractionQASessionID(
            scenario: .b,
            defaults: defaults
        )
        let firstURL = try Phase8CValidationEnvironment.planningInteractionQAStoreURL(
            applicationSupportRoot: support,
            scenario: .a,
            sessionID: firstA
        )
        let resetA = Phase8CValidationEnvironment.rotatePlanningInteractionQASession(
            scenario: .a,
            defaults: defaults
        )
        let resetURL = try Phase8CValidationEnvironment.planningInteractionQAStoreURL(
            applicationSupportRoot: support,
            scenario: .a,
            sessionID: resetA
        )

        #expect(firstA == relaunchedA)
        #expect(firstA != resetA)
        #expect(firstA != firstB)
        #expect(firstURL != resetURL)
        #expect(Phase8CValidationEnvironment.activePlanningInteractionQASessionID(
            scenario: .b,
            defaults: defaults
        ) == firstB)
        #expect(firstURL.path.contains("PlanningInteractionSlice1QA/a/"))
    }

    @Test("Split review scenario leaves two real one-hour windows around a fixed block")
    func planningInteractionSplitScenarioGeometry() throws {
        let interval = try #require(PlanningInteractionQAScenario.d.blockingIntervals.first)

        #expect(PlanningInteractionQAScenario.d.blockingIntervals.count == 1)
        #expect(interval.start == PlanningInteractionQAScenario.d.referenceNow
            .addingTimeInterval(61 * 60))
        #expect(interval.end == PlanningInteractionQAScenario.d.referenceNow
            .addingTimeInterval(181 * 60))
        #expect(PlanningInteractionQAScenario.d.period.end
            .timeIntervalSince(interval.end) == 60 * 60)
    }

    @Test("Planning Interaction QA entry is controlled Debug only")
    func planningInteractionQAExposurePolicy() {
        #expect(Phase8CValidationEnvironment.mayExposePlanningInteractionQA(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            isDebugBuild: true
        ))
        #expect(!Phase8CValidationEnvironment.mayExposePlanningInteractionQA(
            bundleIdentifier: Phase8CValidationEnvironment.personalBundleIdentifier,
            isDebugBuild: true
        ))
        #expect(!Phase8CValidationEnvironment.mayExposePlanningInteractionQA(
            bundleIdentifier: Phase8CValidationEnvironment.controlledBundleIdentifier,
            isDebugBuild: false
        ))
    }

#if !MARUNE_CONTROLLED_VALIDATION_TESTS
    @Test("Project specification keeps validation controls Debug-only")
    func validationTargetIsDebugOnly() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let project = try String(
            contentsOf: root.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER: com.parkgeon.Marune.validation"))
        #expect(project.contains("PRODUCT_MODULE_NAME: Marune"))
        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER: com.parkgeon.Marune.validationTests"))
        #expect(project.contains("- target: MaruneValidation"))
        #expect(project.contains("SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) DEBUG MARUNE_CONTROLLED_VALIDATION\""))
        #expect(!project.contains("Release:\n          SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) MARUNE_CONTROLLED_VALIDATION\""))
        let qaView = try String(
            contentsOf: root.appendingPathComponent(
                "Marune/Features/DeviceValidation/Phase8CControlledValidationView.swift"
            ),
            encoding: .utf8
        )
        #expect(qaView.hasPrefix("#if DEBUG && MARUNE_CONTROLLED_VALIDATION"))
        #expect(qaView.contains("phase8c.firstRunQA.reset"))
        #expect(qaView.contains("Planning Interaction Slice 1 QA"))
        #expect(qaView.contains("phase8c.openPlanningInteractionSlice1QA"))
        let planningQA = try String(
            contentsOf: root.appendingPathComponent(
                "Marune/Features/PlanningInteraction/PlanningInteractionQA.swift"
            ),
            encoding: .utf8
        )
        #expect(planningQA.hasPrefix("#if DEBUG"))
        #expect(planningQA.contains("#if MARUNE_CONTROLLED_VALIDATION"))
        #expect(planningQA.contains("planningInteractionQA.exitScenario"))
        #expect(planningQA.contains("planningInteractionQA.resetScenario"))
        #expect(planningQA.contains("planningInteractionQA.facts.open"))
        #expect(planningQA.contains("planningInteractionQA.mutateNonTargetReality"))
        #expect(!planningQA.contains("planningInteractionQA.statusBar"))
        #expect(qaView.contains("onExit: { selectedScenario = nil }"))
        #expect(qaView.contains("onReset:"))
    }

    @Test("EventKit production adapter exposes read operations only")
    func eventKitSurfaceIsReadOnly() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent(
                "Marune/AppCore/CalendarImport/Services/EventKitAccessActor.swift"
            ),
            encoding: .utf8
        )
        #expect(source.contains("requestFullAccessToEvents"))
        #expect(source.contains("calendars(for: .event)"))
        #expect(source.contains("events(matching: predicate)"))
        #expect(!source.contains("eventStore.save("))
        #expect(!source.contains("eventStore.remove("))
        #expect(!source.contains("EKEvent(eventStore:"))
    }

    @Test("Stored First Run QA continuity never substitutes the A1 sample fixture")
    func storedFirstRunDoesNotSubstituteSampleCore() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent(
                "Marune/Features/FirstRun/Phase8CA2FirstRunFixture.swift"
            ),
            encoding: .utf8
        )

        #expect(!source.contains("Phase8CA1CoreExperienceFixture"))
        #expect(source.contains("proposalDataSource: nil"))
        #expect(source.contains("Phase8CA2EmptyCalendarAccess()"))
        #expect(source.contains("Phase8CA2PostCompletionRealityView"))
    }

    @Test("Every app and fixture branch inherits the Marune visual foundation")
    func appRootsUseMaruneVisualFoundation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Marune/App/MaruneApp.swift"),
            encoding: .utf8
        )
        let foundationSource = try String(
            contentsOf: root.appendingPathComponent(
                "Marune/Features/CoreExperience/MaruneVisualFoundation.swift"
            ),
            encoding: .utf8
        )

        let appFoundationCount = appSource.components(
            separatedBy: ".maruneAppVisualFoundation()"
        ).count - 1
        #expect(appFoundationCount == 2)
        #expect(foundationSource.contains("func maruneAppVisualFoundation()"))
        #expect(foundationSource.contains(".preferredColorScheme(.dark)"))
        #expect(foundationSource.contains(".tint(MaruneVisualFoundation.amber)"))
        #expect(foundationSource.contains("MaruneBackground()"))
    }
#endif
}
