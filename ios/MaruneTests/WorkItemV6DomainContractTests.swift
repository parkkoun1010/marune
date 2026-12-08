import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Unified WorkItem V6 domain contract")
struct WorkItemV6DomainContractTests {
    @Test("V6 has fourteen models and replaces ProjectStep with WorkItem")
    func schemaShape() {
        #expect(MaruneSchemaV6.versionIdentifier == Schema.Version(6, 0, 0))
        #expect(MaruneSchemaV6.models.count == 14)
        let names = Set(MaruneSchemaV6.models.map { String(describing: $0) })
        #expect(names.contains { $0.contains("WorkItem") })
        #expect(!names.contains { $0.contains("ProjectStep") })
    }

    @Test("Project-linked WorkItem derives Area and owns no standalone Area")
    func projectLinkedXOR() throws {
        let area = LifeArea(name: "학업")
        let project = Project(title: "졸업 프로젝트", lifeArea: area)
        let item = WorkItem(title: "발표자료", project: project)

        #expect(try WorkItemDomainValidator.validate(item) == .projectLinked)
        #expect(item.effectiveLifeArea?.id == area.id)
        #expect(item.userFacingRole == .step)
    }

    @Test("Standalone WorkItem requires one explicit active Area")
    func standaloneXOR() throws {
        let area = LifeArea(name: "건강")
        let item = WorkItem(title: "검진 예약", standaloneLifeArea: area)

        #expect(try WorkItemDomainValidator.validate(item) == .standalone)
        #expect(item.effectiveLifeArea?.id == area.id)
        #expect(item.userFacingRole == .task)
    }

    @Test("Archived historical ownership remains structurally valid")
    func archivedHistoricalOwnership() throws {
        let archivedAt = Date(timeIntervalSince1970: 1_788_000_000)
        let area = LifeArea(name: "보관 영역", archivedAt: archivedAt)
        let project = Project(
            title: "보관 프로젝트",
            lifeArea: area,
            archivedAt: archivedAt
        )
        let item = WorkItem(title: "보존 단계", project: project)

        #expect(try WorkItemDomainValidator.validate(item) == .projectLinked)
        #expect(item.effectiveLifeArea?.id == area.id)
    }

    @Test("Both and neither ownership shapes are rejected")
    func invalidXOR() {
        let area = LifeArea(name: "창작")
        let project = Project(title: "앨범", lifeArea: area)

        #expect(throws: WorkItemDomainError.invalidOwnership) {
            try WorkItemDomainValidator.validate(WorkItem(title: "믹스"))
        }
        #expect(throws: WorkItemDomainError.invalidOwnership) {
            try WorkItemDomainValidator.validate(WorkItem(
                title: "믹스",
                project: project,
                standaloneLifeArea: area
            ))
        }
    }

    @Test("Unknown effort remains nil")
    func nilEffort() throws {
        let item = WorkItem(
            title: "분량 미정",
            estimatedMinutes: nil,
            standaloneLifeArea: LifeArea(name: "학업")
        )
        #expect(item.estimatedMinutes == nil)
        #expect(try WorkItemDomainValidator.validate(item) == .standalone)
    }

    @Test("Deadline distinguishes none date-only and exact datetime")
    func deadlineShapes() throws {
        let dateOnly = try WorkItemDeadline.dateOnly(
            localDateKey: "2026-09-04",
            timeZoneIdentifier: "Asia/Seoul"
        )
        let exactDate = Date(timeIntervalSince1970: 1_788_500_000)
        let exact = WorkItemDeadline.exactDateTime(exactDate)

        #expect(WorkItemDeadline.none.kind == .none)
        #expect(dateOnly.kind == .dateOnly)
        #expect(dateOnly.localDateKey == "2026-09-04")
        #expect(dateOnly.exactDate == nil)
        #expect(exact.kind == .exactDateTime)
        #expect(exact.exactDate == exactDate)
        #expect(exact.localDateKey == nil)
    }

    @Test("Exact deadline rejects non-finite instants deterministically")
    func nonFiniteExactDeadline() {
        let area = LifeArea(name: "학업")
        for raw in [Double.nan, Double.infinity, -Double.infinity] {
            let deadline = WorkItemDeadline.exactDateTime(
                Date(timeIntervalSinceReferenceDate: raw)
            )
            #expect(deadline.isValidShape == false)
            #expect(throws: WorkItemDomainError.invalidDeadline) {
                try WorkItemDomainValidator.validate(WorkItem(
                    title: "잘못된 마감",
                    deadline: deadline,
                    standaloneLifeArea: area
                ))
            }
        }
    }

    @Test("Typed WorkItem deadline derives only an execution boundary")
    func deadlineExecutionBoundary() throws {
        let projectDeadline = Date(timeIntervalSince1970: 1_800_100_000)
        let exact = Date(timeIntervalSince1970: 1_800_090_000)
        let dateOnly = try WorkItemDeadline.dateOnly(
            localDateKey: "2027-01-15",
            timeZoneIdentifier: "Asia/Seoul"
        )

        #expect(try WorkItemDeadline.none.executionBoundary(
            projectDeadline: projectDeadline
        ) == projectDeadline)
        #expect(try WorkItemDeadline.exactDateTime(exact).executionBoundary(
            projectDeadline: projectDeadline
        ) == exact)
        #expect(try dateOnly.executionBoundary(projectDeadline: nil)
            == PlanningLocalDateDeadline(
                localDateKey: "2027-01-15",
                timeZoneIdentifier: "Asia/Seoul"
            )?.exclusiveEnd)
    }

    @Test("Deadline never changes commitment or direction semantics")
    func deadlineIsIndependentFromCommitment() throws {
        let area = LifeArea(name: "학업")
        let plain = WorkItem(title: "보고서", standaloneLifeArea: area)
        let dated = WorkItem(
            title: "보고서",
            deadline: try .dateOnly(
                localDateKey: "2026-09-04",
                timeZoneIdentifier: "Asia/Seoul"
            ),
            standaloneLifeArea: area
        )

        #expect(WorkItemCommitmentSemantics.resolve(plain) == .unspecified)
        #expect(WorkItemCommitmentSemantics.resolve(dated) == .unspecified)
    }

    @Test("Completion status and completion timestamp form one valid fact")
    func completionShape() {
        let area = LifeArea(name: "학업")
        #expect(throws: WorkItemDomainError.invalidCompletion) {
            try WorkItemDomainValidator.validate(WorkItem(
                title: "끝난 작업",
                status: .completed,
                completedAt: nil,
                standaloneLifeArea: area
            ))
        }
        #expect(throws: WorkItemDomainError.invalidCompletion) {
            try WorkItemDomainValidator.validate(WorkItem(
                title: "아직 작업",
                status: .notStarted,
                completedAt: Date(),
                standaloneLifeArea: area
            ))
        }
    }
}
