import Foundation
import SwiftData

extension MaruneSchemaV11 {
    @Model
    final class ExternalEventLink {
        var id: UUID = UUID()
        var providerRaw: String = ExternalEventProvider.fallback.rawValue
        var externalIdentifier: String?
        var seriesKey: String?
        var originalOccurrenceDate: Date?
        var originalOccurrenceLocalDateKey: String?
        var isDetachedOccurrence: Bool = false
        var acceptedContentHash: String = ""
        var sourceFingerprint: String?
        var calendarFingerprint: String?
        var calendarTitleSnapshot: String?
        var sourceTitleSnapshot: String?
        var lastSeenAt: Date?
        var sourceMissingAt: Date?
        var detachedAt: Date?
        var ignoredRemovalHash: String?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var scheduledBlock: ScheduledBlock?

        var provider: ExternalEventProvider {
            get { ExternalEventProvider(rawValue: providerRaw) ?? .fallback }
            set { providerRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            provider: ExternalEventProvider = .appleCalendar,
            externalIdentifier: String? = nil,
            seriesKey: String? = nil,
            originalOccurrenceDate: Date? = nil,
            originalOccurrenceLocalDateKey: String? = nil,
            isDetachedOccurrence: Bool = false,
            acceptedContentHash: String = "",
            sourceFingerprint: String? = nil,
            calendarFingerprint: String? = nil,
            calendarTitleSnapshot: String? = nil,
            sourceTitleSnapshot: String? = nil,
            lastSeenAt: Date? = nil,
            sourceMissingAt: Date? = nil,
            detachedAt: Date? = nil,
            ignoredRemovalHash: String? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.providerRaw = provider.rawValue
            self.externalIdentifier = externalIdentifier
            self.seriesKey = seriesKey
            self.originalOccurrenceDate = originalOccurrenceDate
            self.originalOccurrenceLocalDateKey = originalOccurrenceLocalDateKey
            self.isDetachedOccurrence = isDetachedOccurrence
            self.acceptedContentHash = acceptedContentHash
            self.sourceFingerprint = sourceFingerprint
            self.calendarFingerprint = calendarFingerprint
            self.calendarTitleSnapshot = calendarTitleSnapshot
            self.sourceTitleSnapshot = sourceTitleSnapshot
            self.lastSeenAt = lastSeenAt
            self.sourceMissingAt = sourceMissingAt
            self.detachedAt = detachedAt
            self.ignoredRemovalHash = ignoredRemovalHash
            self.scheduledBlock = scheduledBlock
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
