import Foundation
import SwiftData

extension MaruneSchemaV10 {
    @Model
    final class ExecutionSession {
        var id: UUID = UUID()
        var startedAt: Date = Date()
        var endedAt: Date?
        var durationSeconds: Int = 0
        var sourceRaw: String = ExecutionSource.fallback.rawValue
        var deviceID: String?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var record: ExecutionRecord?

        var source: ExecutionSource {
            get { ExecutionSource(rawValue: sourceRaw) ?? .fallback }
            set { sourceRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            startedAt: Date,
            endedAt: Date? = nil,
            durationSeconds: Int = 0,
            source: ExecutionSource = .exactTimer,
            deviceID: String? = nil,
            record: ExecutionRecord? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.durationSeconds = durationSeconds
            self.sourceRaw = source.rawValue
            self.deviceID = deviceID
            self.record = record
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
