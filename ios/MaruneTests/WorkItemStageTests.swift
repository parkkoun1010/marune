import Foundation
import Testing
@testable import Marune

/// A task's 상태 is one of four (2026-11-22): 시작 전, 진행 중, 보류, and 완료. The task still stores one
/// of five statuses, and `WorkItemStage` is the one place that reads them as four, writes four as them,
/// and says what a stage means to planning and the counts.
@Suite("A task's 상태 is one of four")
struct WorkItemStageTests {
    @Test("The five stored statuses read as four stages, and 막힘 and 제외 are both 보류")
    func readingTheStoredStatus() {
        let expected: [WorkItemStatus: WorkItemStage] = [
            .notStarted: .notStarted, .inProgress: .inProgress, .blocked: .onHold,
            .excluded: .onHold, .completed: .completed,
        ]
        #expect(Set(expected.keys) == Set(WorkItemStatus.allCases))
        for status in WorkItemStatus.allCases {
            #expect(WorkItemStage(status: status) == expected[status], "\(status)")
            #expect(status.stage == expected[status], "\(status)")
        }
    }

    @Test("Each stage stores one status, and 보류 stores 막힘 unless the task already reads as 보류")
    func writingAStage() {
        for current in WorkItemStatus.allCases {
            #expect(WorkItemStage.notStarted.stored(replacing: current) == .notStarted, "from \(current)")
            #expect(WorkItemStage.inProgress.stored(replacing: current) == .inProgress, "from \(current)")
            #expect(WorkItemStage.completed.stored(replacing: current) == .completed, "from \(current)")
        }
        for current in [WorkItemStatus.notStarted, .inProgress, .completed] {
            #expect(WorkItemStage.onHold.stored(replacing: current) == .blocked, "from \(current)")
        }
        // A task that is already 보류 keeps the status it has, so picking 보류 again writes nothing.
        #expect(WorkItemStage.onHold.stored(replacing: .blocked) == .blocked)
        #expect(WorkItemStage.onHold.stored(replacing: .excluded) == .excluded)
    }

    @Test("What is written reads back as the stage that was picked")
    func writingAndReadingAgree() {
        for stage in WorkItemStage.allCases {
            for current in WorkItemStatus.allCases {
                #expect(WorkItemStage(status: stage.stored(replacing: current)) == stage, "\(stage) from \(current)")
            }
        }
    }

    @Test("Only 시작 전 and 진행 중 are remaining, and only 완료 is finished")
    func remainingAndFinished() {
        let remaining: [WorkItemStatus: Bool] = [
            .notStarted: true, .inProgress: true, .blocked: false, .excluded: false, .completed: false,
        ]
        let finished: [WorkItemStatus: Bool] = [
            .notStarted: false, .inProgress: false, .blocked: false, .excluded: false, .completed: true,
        ]
        for status in WorkItemStatus.allCases {
            #expect(status.isRemaining == remaining[status], "\(status)")
            #expect(status.stage.isRemaining == remaining[status], "\(status)")
            #expect(status.stage.isFinished == finished[status], "\(status)")
        }
        // 막힘 and 제외 are treated alike by every reader that asks.
        #expect(WorkItemStatus.blocked.isRemaining == WorkItemStatus.excluded.isRemaining)
        #expect(WorkItemStatus.blocked.stage.isFinished == WorkItemStatus.excluded.stage.isFinished)
    }

    @Test("The four stages have four words, and 막힘 and 제외 say 보류 wherever a status is written")
    func theWords() {
        #expect(WorkItemStage.allCases.map(\.koreanName) == ["시작 전", "진행 중", "보류", "완료"])
        #expect(WorkItemStatus.allCases.map(\.koreanName) == ["시작 전", "진행 중", "보류", "완료", "보류"])
        #expect(Set(WorkItemStage.allCases.map(\.systemImage)).count == 4, "Each stage has its own glyph")
        #expect(WorkItemStatus.blocked.systemImage == WorkItemStatus.excluded.systemImage)
    }

    @Test("A time request on a task on hold says so in words that name 보류")
    func theRefusalWords() {
        #expect(WorkItemStage.onHoldFindingTimeMessage == "보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.")
        #expect(WorkItemStage.onHoldFindingTimeMessage.contains("보류"))
    }
}
