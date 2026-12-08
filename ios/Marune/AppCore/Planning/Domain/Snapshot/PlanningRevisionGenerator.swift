import CryptoKit
import Foundation

enum PlanningRevisionGenerator {
    static let version = "planning-snapshot-v4"
    static let supportedVersions: Set<String> = [
        "planning-snapshot-v1",
        "planning-snapshot-v2",
        "planning-snapshot-v3",
        version,
    ]

    static func make(
        capturedAt: Date,
        horizon: DateInterval,
        source: PlanningSnapshotSource,
        intentInputs: [ConfirmedCommitmentIntent]
    ) throws -> PlanningRevision {
        let data = try canonicalPayload(
            capturedAt: capturedAt,
            horizon: horizon,
            source: source,
            intentInputs: intentInputs
        )
        let fingerprint = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
        return PlanningRevision(fingerprint: fingerprint)
    }

    static func canonicalPayload(
        capturedAt: Date,
        horizon: DateInterval,
        source: PlanningSnapshotSource,
        intentInputs: [ConfirmedCommitmentIntent]
    ) throws -> Data {
        let payload = CanonicalSnapshot(
            version: version,
            capturedAt: canonicalDate(capturedAt),
            horizonStart: canonicalDate(horizon.start),
            horizonEnd: canonicalDate(horizon.end),
            lifeAreas: source.lifeAreas.map(CanonicalLifeArea.init).sorted(),
            activityCategories: source.activityCategories
                .map(CanonicalActivityCategory.init)
                .sorted(),
            projects: source.projects.map(CanonicalProject.init).sorted(),
            steps: source.projectSteps.map(CanonicalStep.init).sorted(),
            standaloneWorkItems: source.standaloneWorkItems
                .map(CanonicalStandaloneWorkItem.init)
                .sorted(),
            routines: source.routines.map(CanonicalRoutine.init).sorted(),
            blocks: source.scheduledBlocks.map(CanonicalBlock.init).sorted(),
            executions: source.executions.map(CanonicalExecution.init).sorted(),
            externalEvents: source.externalEvents.map(CanonicalExternalEvent.init).sorted(),
            recurringTimePatterns: source.recurringTimePatterns
                .map(CanonicalRecurringTimePattern.init)
                .sorted(),
            intents: intentInputs.map(CanonicalIntent.init).sorted()
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(payload)
        } catch {
            throw PlanningError.internalInvariantViolation("planningRevisionEncodingFailed")
        }
    }

    private static func canonicalDate(_ date: Date) -> UInt64 {
        date.timeIntervalSinceReferenceDate.bitPattern
    }

    private static func canonicalUUID(_ id: UUID) -> String {
        id.uuidString.lowercased()
    }

    private struct CanonicalSnapshot: Codable {
        let version: String
        let capturedAt: UInt64
        let horizonStart: UInt64
        let horizonEnd: UInt64
        let lifeAreas: [CanonicalLifeArea]
        let activityCategories: [CanonicalActivityCategory]
        let projects: [CanonicalProject]
        let steps: [CanonicalStep]
        let standaloneWorkItems: [CanonicalStandaloneWorkItem]
        let routines: [CanonicalRoutine]
        let blocks: [CanonicalBlock]
        let executions: [CanonicalExecution]
        let externalEvents: [CanonicalExternalEvent]
        let recurringTimePatterns: [CanonicalRecurringTimePattern]
        let intents: [CanonicalIntent]
    }

    private struct CanonicalLifeArea: Codable, Comparable {
        let id: String
        let sortOrder: Int

        init(_ value: PlanningSnapshotLifeArea) {
            id = canonicalUUID(value.id)
            sortOrder = value.sortOrder
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalActivityCategory: Codable, Comparable {
        let id: String
        let lifeAreaID: String

        init(_ value: PlanningSnapshotActivityCategory) {
            id = canonicalUUID(value.id)
            lifeAreaID = canonicalUUID(value.lifeAreaID)
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalProject: Codable, Comparable {
        let id: String
        let status: String
        let pace: String
        let sortOrder: Int
        let deadline: UInt64?
        let lifeAreaID: String?

        init(_ value: PlanningSnapshotProject) {
            id = canonicalUUID(value.id)
            status = value.status.rawValue
            pace = value.pace.rawValue
            sortOrder = value.sortOrder
            deadline = value.deadline.map(canonicalDate)
            lifeAreaID = value.lifeAreaID.map(canonicalUUID)
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalStep: Codable, Comparable {
        let id: String
        let projectID: String
        let status: String
        let estimatedMinutes: Int?
        let isCritical: Bool
        let sortOrder: Int
        let completedAt: UInt64?
        let deadlineKind: String
        let deadlineLocalDateKey: String?
        let deadlineTimeZoneIdentifier: String?
        let deadlineExactDate: UInt64?
        /// Present only on an 일정 that + 일정 made, so the revision of every other item is as it was.
        let isScheduleEntry: Bool?
        /// Present only on a task with a standing 일부 record, so the revision of every other task is
        /// as it was.
        let hasPartialRecord: Bool?
        /// Present only on a task with a piece done (S11), so the revision of every other task is
        /// as it was.
        let hasDonePiece: Bool?
        /// Present only on a task with minutes recorded after its 남은 시간 was confirmed (after
        /// S11), so the revision of every other task is as it was.
        let recordedSinceRemaining: Int?

        init(_ value: PlanningSnapshotProjectStep) {
            id = canonicalUUID(value.id)
            projectID = canonicalUUID(value.projectID)
            status = value.status.rawValue
            estimatedMinutes = value.estimatedMinutes
            isCritical = value.isCritical
            sortOrder = value.sortOrder
            completedAt = value.completedAt.map(canonicalDate)
            deadlineKind = value.deadline.kind.rawValue
            deadlineLocalDateKey = value.deadline.localDateKey
            deadlineTimeZoneIdentifier = value.deadline.timeZoneIdentifier
            deadlineExactDate = value.deadline.exactDate.map(canonicalDate)
            isScheduleEntry = value.isScheduleEntry ? true : nil
            hasPartialRecord = value.hasPartialRecord ? true : nil
            hasDonePiece = value.hasDonePiece ? true : nil
            recordedSinceRemaining = value.recordedSinceRemaining > 0 ? value.recordedSinceRemaining : nil
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalRoutine: Codable, Comparable {
        let id: String
        let pace: String
        let normalMinutes: Int?
        let reducedMinutes: Int?
        let minimumMinutes: Int?
        let targetOccurrencesPerWeek: Int
        let sortOrder: Int
        let lifeAreaID: String?
        let activityCategoryID: String?
        let createdAt: UInt64

        init(_ value: PlanningSnapshotRoutine) {
            id = canonicalUUID(value.id)
            pace = value.pace.rawValue
            normalMinutes = value.normalMinutes
            reducedMinutes = value.reducedMinutes
            minimumMinutes = value.minimumMinutes
            targetOccurrencesPerWeek = value.targetOccurrencesPerWeek
            sortOrder = value.sortOrder
            lifeAreaID = value.lifeAreaID.map(canonicalUUID)
            activityCategoryID = value.activityCategoryID.map(canonicalUUID)
            createdAt = canonicalDate(value.createdAt)
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalStandaloneWorkItem: Codable, Comparable {
        let id: String
        let lifeAreaID: String
        let status: String
        let estimatedMinutes: Int?
        let isCritical: Bool
        let sortOrder: Int
        let completedAt: UInt64?
        let deadlineKind: String
        let deadlineLocalDateKey: String?
        let deadlineTimeZoneIdentifier: String?
        let deadlineExactDate: UInt64?
        /// Present only on an 일정 that + 일정 made, so the revision of every other item is as it was.
        let isScheduleEntry: Bool?
        /// Present only on a task with a standing 일부 record, as on `CanonicalStep`.
        let hasPartialRecord: Bool?
        /// Present only on a task with a piece done, as on `CanonicalStep`.
        let hasDonePiece: Bool?
        /// Present only on a task with minutes recorded after its 남은 시간, as on `CanonicalStep`.
        let recordedSinceRemaining: Int?

        init(_ value: PlanningSnapshotStandaloneWorkItem) {
            id = canonicalUUID(value.id)
            lifeAreaID = canonicalUUID(value.lifeAreaID)
            status = value.status.rawValue
            estimatedMinutes = value.estimatedMinutes
            isCritical = value.isCritical
            sortOrder = value.sortOrder
            completedAt = value.completedAt.map(canonicalDate)
            deadlineKind = value.deadline.kind.rawValue
            deadlineLocalDateKey = value.deadline.localDateKey
            deadlineTimeZoneIdentifier = value.deadline.timeZoneIdentifier
            deadlineExactDate = value.deadline.exactDate.map(canonicalDate)
            isScheduleEntry = value.isScheduleEntry ? true : nil
            hasPartialRecord = value.hasPartialRecord ? true : nil
            hasDonePiece = value.hasDonePiece ? true : nil
            recordedSinceRemaining = value.recordedSinceRemaining > 0 ? value.recordedSinceRemaining : nil
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalBlock: Codable, Comparable {
        let id: String
        let kind: String
        let planState: String
        let constraint: String
        let timeSemantics: String
        let availability: String
        let approvalSource: String
        let plannedStart: UInt64
        let plannedEnd: UInt64
        let estimatedMinutes: Int?
        let timeZoneIdentifier: String?
        let isAllDay: Bool
        let allDayStartDateKey: String?
        let allDayEndDateKey: String?
        let deadline: UInt64?
        let earliestStart: UInt64?
        let latestEnd: UInt64?
        let isUserLocked: Bool
        let blocksPlanning: Bool
        let lifeAreaID: String?
        let activityCategoryID: String?
        let projectID: String?
        let projectStepID: String?
        let routineID: String?

        init(_ value: PlanningSnapshotScheduledBlock) {
            id = canonicalUUID(value.id)
            kind = value.kind.rawValue
            planState = value.planState.rawValue
            constraint = value.constraint.rawValue
            timeSemantics = value.timeSemantics.rawValue
            availability = value.availability.rawValue
            approvalSource = value.approvalSource.rawValue
            plannedStart = canonicalDate(value.plannedStart)
            plannedEnd = canonicalDate(value.plannedEnd)
            estimatedMinutes = value.estimatedMinutes
            timeZoneIdentifier = value.timeZoneIdentifier
            isAllDay = value.isAllDay
            allDayStartDateKey = value.allDayStartDateKey
            allDayEndDateKey = value.allDayEndDateKey
            deadline = value.deadline.map(canonicalDate)
            earliestStart = value.earliestStart.map(canonicalDate)
            latestEnd = value.latestEnd.map(canonicalDate)
            isUserLocked = value.isUserLocked
            blocksPlanning = value.blocksPlanning
            lifeAreaID = value.lifeAreaID.map(canonicalUUID)
            activityCategoryID = value.activityCategoryID.map(canonicalUUID)
            projectID = value.projectID.map(canonicalUUID)
            projectStepID = value.projectStepID.map(canonicalUUID)
            routineID = value.routineID.map(canonicalUUID)
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalExecution: Codable, Comparable {
        let id: String
        let scheduledBlockID: String?
        let state: String
        let source: String
        let routineID: String?
        let projectStepID: String?
        let plannedStart: UInt64?
        let actualStart: UInt64?
        let actualEnd: UInt64?
        let actualDurationSeconds: Int?
        let isFinalized: Bool
        let hasActiveSession: Bool

        init(_ value: PlanningSnapshotExecution) {
            id = canonicalUUID(value.id)
            scheduledBlockID = value.scheduledBlockID.map(canonicalUUID)
            state = value.state.rawValue
            source = value.source.rawValue
            routineID = value.routineID.map(canonicalUUID)
            projectStepID = value.projectStepID.map(canonicalUUID)
            plannedStart = value.plannedStart.map(canonicalDate)
            actualStart = value.actualStart.map(canonicalDate)
            actualEnd = value.actualEnd.map(canonicalDate)
            actualDurationSeconds = value.actualDurationSeconds
            isFinalized = value.isFinalized
            hasActiveSession = value.hasActiveSession
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalExternalEvent: Codable, Comparable {
        let id: String
        let scheduledBlockID: String
        let provider: String
        let acceptedContentHash: String
        let sourceFingerprint: String?
        let calendarFingerprint: String?
        let isDetachedOccurrence: Bool
        let sourceMissingAt: UInt64?
        let detachedAt: UInt64?

        init(_ value: PlanningSnapshotExternalEvent) {
            id = canonicalUUID(value.id)
            scheduledBlockID = canonicalUUID(value.scheduledBlockID)
            provider = value.provider.rawValue
            acceptedContentHash = value.acceptedContentHash
            sourceFingerprint = value.sourceFingerprint
            calendarFingerprint = value.calendarFingerprint
            isDetachedOccurrence = value.isDetachedOccurrence
            sourceMissingAt = value.sourceMissingAt.map(canonicalDate)
            detachedAt = value.detachedAt.map(canonicalDate)
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalRecurringTimePattern: Codable, Comparable {
        let id: String
        let kind: String
        let weekdayMask: Int
        let timeShape: String
        let startMinute: Int
        let durationMinutes: Int?
        let windowLengthMinutes: Int?
        let requiredProtectedMinutes: Int?
        let treatment: String
        let activeStartDateKey: String?
        let activeEndDateKey: String?
        let travelBeforeMinutes: Int
        let travelAfterMinutes: Int
        let origin: String
        let updatedAt: UInt64

        init(_ value: RecurringTimePatternValue) {
            id = canonicalUUID(value.id)
            kind = value.kind.rawValue
            weekdayMask = value.weekdays.bitmask
            treatment = value.treatment.rawValue
            activeStartDateKey = value.activeStartDateKey
            activeEndDateKey = value.activeEndDateKey
            travelBeforeMinutes = value.travelBeforeMinutes
            travelAfterMinutes = value.travelAfterMinutes
            origin = value.origin.rawValue
            updatedAt = canonicalDate(value.updatedAt)
            switch value.timeShape {
            case .fixed(let start, let duration):
                timeShape = RecurringTimeShapeKind.fixed.rawValue
                startMinute = start
                durationMinutes = duration
                windowLengthMinutes = nil
                requiredProtectedMinutes = nil
            case .flexibleProtected(let start, let length, let required):
                timeShape = RecurringTimeShapeKind.flexibleProtected.rawValue
                startMinute = start
                durationMinutes = nil
                windowLengthMinutes = length
                requiredProtectedMinutes = required
            }
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }
    }

    private struct CanonicalIntent: Codable, Comparable {
        let sourceKind: String
        let sourceID: String
        let strength: String
        let role: String
        let horizon: String
        let horizonEnd: UInt64?
        let targetKind: String
        let minimumKind: String?
        let minimumValue: Int?
        let desiredKind: String?
        let desiredValue: Int?
        let intentSource: String
        let scope: String
        let scopeStart: UInt64?
        let scopeEnd: UInt64?

        init(_ value: ConfirmedCommitmentIntent) {
            switch value.commitmentSource {
            case .lifeArea(let id):
                sourceKind = "lifeArea"
                sourceID = canonicalUUID(id)
            case .project(let id):
                sourceKind = "project"
                sourceID = canonicalUUID(id)
            case .projectStep(let id):
                sourceKind = "projectStep"
                sourceID = canonicalUUID(id)
            case .workItem(let id):
                sourceKind = "workItem"
                sourceID = canonicalUUID(id)
            case .routine(let id):
                sourceKind = "routine"
                sourceID = canonicalUUID(id)
            case .explicit(let id):
                sourceKind = "explicit"
                sourceID = canonicalUUID(id)
            }
            strength = value.policy.strength.rawValue
            role = value.policy.role.rawValue
            switch value.policy.horizon {
            case .daily:
                horizon = "daily"
                horizonEnd = nil
            case .weekly:
                horizon = "weekly"
                horizonEnd = nil
            case .until(let date):
                horizon = "until"
                horizonEnd = canonicalDate(date)
            }
            switch value.policy.allocationTarget {
            case .none:
                targetKind = "none"
                minimumKind = nil
                minimumValue = nil
                desiredKind = nil
                desiredValue = nil
            case .desired(let target):
                targetKind = "desired"
                minimumKind = nil
                minimumValue = nil
                (desiredKind, desiredValue) = Self.amount(target)
            case .band(let band):
                targetKind = "band"
                (minimumKind, minimumValue) = Self.amount(band.minimum)
                (desiredKind, desiredValue) = Self.amount(band.desired)
            }
            intentSource = value.intentSource.rawValue
            switch value.scope {
            case .persistent:
                scope = "persistent"
                scopeStart = nil
                scopeEnd = nil
            case .horizonOverride(let interval):
                scope = "horizonOverride"
                scopeStart = canonicalDate(interval.start)
                scopeEnd = canonicalDate(interval.end)
            }
        }

        private static func amount(_ amount: TargetAmount) -> (String, Int) {
            switch amount {
            case .duration(let duration):
                ("duration", duration.minutes)
            case .occurrences(let count):
                ("occurrences", count.value)
            }
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.orderKey < rhs.orderKey
        }

        private var orderKey: String {
            [
                sourceKind,
                sourceID,
                scope,
                Self.optionalKey(scopeStart),
                Self.optionalKey(scopeEnd),
                intentSource,
                strength,
                role,
                horizon,
                Self.optionalKey(horizonEnd),
                targetKind,
                minimumKind ?? "nil",
                Self.optionalKey(minimumValue),
                desiredKind ?? "nil",
                Self.optionalKey(desiredValue)
            ].joined(separator: "|")
        }

        private static func optionalKey<T: CustomStringConvertible>(
            _ value: T?
        ) -> String {
            value.map { "some:\($0)" } ?? "none"
        }
    }
}
