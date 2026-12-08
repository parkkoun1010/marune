import Foundation
import SwiftData

extension MaruneSchemaV11 {
    /// Where a copied block came from (2026-12-01, `docs/APPLE_COPY_ONCE_PLAN.md`): the block an import
    /// made from an outside event, so that a later import can skip that event. `originKey` is the
    /// import's key for the event, and nothing here names the app it came from. It holds no
    /// relationship and names the block by ID; a cancelled copy keeps its row, so importing again does
    /// not bring the copy back. No `@Attribute(.unique)`: SwiftData would treat it as an upsert.
    @Model
    final class ImportOrigin {
        var id: UUID = UUID()
        /// The import's key for the outside event.
        var originKey: String = ""
        /// The block the copy became.
        var scheduledBlockID: UUID = UUID()
        var createdAt: Date = Date()

        init(id: UUID = UUID(), originKey: String, scheduledBlockID: UUID, createdAt: Date) {
            self.id = id
            self.originKey = originKey
            self.scheduledBlockID = scheduledBlockID
            self.createdAt = createdAt
        }
    }
}
