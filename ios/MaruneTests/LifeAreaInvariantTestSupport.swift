import Foundation
import SwiftData
@testable import Marune

@MainActor
enum LifeAreaInvariantTestSupport {
    static func insertActiveArea(
        in context: ModelContext,
        name: String = "테스트 영역",
        id: UUID = UUID()
    ) throws -> LifeArea {
        let area = LifeArea(id: id, name: name)
        context.insert(area)
        try context.save()
        return area
    }
}
