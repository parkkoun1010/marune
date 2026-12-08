import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct Phase3BDomainSchemaTests {
    private struct GraphFixture {
        let area: UUID
        let category: UUID
        let project: UUID
        let step: UUID
        let routine: UUID
        let externalBlock: UUID
        let routineBlock: UUID
        let workBlockBlock: UUID
        let link: UUID
        let occurrence: UUID
        let workBlock: UUID
        let record: UUID
        let session: UUID
    }

    @Test("ScheduledBlock maintains LifeArea and ActivityCategory inverses")
    func scheduledBlockClassificationRelationships() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let area = try lifeService.createLifeArea(name: "일정 영역")
        let category = try lifeService.createActivityCategory(name: "일정 분류", lifeArea: area)
        let block = makeBlock(title: "분류 일정", lifeArea: area, category: category)
        context.insert(block)
        try context.save()

        #expect(block.lifeArea?.id == area.id)
        #expect(block.activityCategory?.id == category.id)
        #expect(area.scheduledBlocks?.contains { $0.id == block.id } == true)
        #expect(category.scheduledBlocks?.contains { $0.id == block.id } == true)
    }

    @Test("Deleting a ScheduledBlock cascades structural details and preserves execution")
    func scheduledBlockDeletionRules() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let block = makeBlock(title: "구조 삭제")
        let link = ExternalEventLink(
            externalIdentifier: "external",
            acceptedContentHash: "hash",
            scheduledBlock: block
        )
        let occurrence = RoutineOccurrence(
            titleSnapshot: "루틴",
            plannedMinutesSnapshot: 20,
            scheduledBlock: block
        )
        let workBlock = ProjectWorkBlock(
            stepTitleSnapshot: "단계",
            estimatedMinutesSnapshot: 30,
            scheduledBlock: block
        )
        let record = ExecutionRecord(
            scheduledBlockIDSnapshot: block.id,
            actualDurationSeconds: 600,
            titleSnapshot: block.title,
            scheduledBlock: block
        )
        context.insert(block)
        context.insert(link)
        context.insert(occurrence)
        context.insert(workBlock)
        context.insert(record)
        try context.save()

        #expect(block.externalEventLink?.id == link.id)
        #expect(block.routineOccurrence?.id == occurrence.id)
        #expect(block.projectWorkBlock?.id == workBlock.id)
        #expect(block.executionRecords?.map(\.id) == [record.id])

        context.delete(block)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<ScheduledBlock>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ExternalEventLink>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<RoutineOccurrence>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ProjectWorkBlock>()).isEmpty)
        let records = try context.fetch(FetchDescriptor<ExecutionRecord>())
        #expect(records.count == 1)
        #expect(records.first?.scheduledBlock == nil)
        #expect(records.first?.scheduledBlockIDSnapshot == block.id)
    }

    @Test("Routine permanent deletion nullifies occurrence origin but preserves history")
    func routineDeletionPreservesOccurrence() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let routineService = RoutineService(context: context, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let routine = try await routineService.createRoutine(
            title: "보존 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area
        )
        let routineID = routine.id
        let managedRoutine = try #require(try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.id == routineID }
        )).first)
        let block = makeBlock(title: "루틴 회차", kind: .routineOccurrence)
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: managedRoutine.title,
            durationVariant: .reduced,
            plannedMinutesSnapshot: try #require(managedRoutine.reducedMinutes),
            routine: managedRoutine,
            scheduledBlock: block
        )
        context.insert(block)
        context.insert(occurrence)
        try context.save()

        try await routineService.archiveRoutine(routine)
        try await routineService.permanentlyDeleteRoutine(routine)

        let verificationContext = ModelContext(persistence.container)
        let occurrences = try verificationContext.fetch(FetchDescriptor<RoutineOccurrence>())
        #expect(occurrences.count == 1)
        #expect(occurrences.first?.routine == nil)
        #expect(occurrences.first?.routineIDSnapshot == routine.id)
        #expect(occurrences.first?.scheduledBlock?.id == block.id)
    }

    @Test("Project deletion cascades Steps but nullifies preserved work-block origins")
    func projectDeletionPreservesWorkBlock() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let project = try await service.createProject(title: "삭제 프로젝트", lifeArea: area)
        let step = try await service.createStep(in: project, title: "삭제될 단계")
        let stepID = step.id
        let managedStep = try #require(try context.fetch(FetchDescriptor<ProjectStep>(
            predicate: #Predicate { $0.id == stepID }
        )).first)
        let block = makeBlock(title: "보존 작업", kind: .projectStepWork)
        let workBlock = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: step.estimatedMinutes ?? 0,
            projectStep: managedStep,
            scheduledBlock: block
        )
        context.insert(block)
        context.insert(workBlock)
        try context.save()

        try await service.archiveProject(project)
        try await service.permanentlyDeleteProject(project)

        #expect(try service.fetchSteps().isEmpty)
        let verificationContext = ModelContext(persistence.container)
        let workBlocks = try verificationContext.fetch(FetchDescriptor<ProjectWorkBlock>())
        #expect(workBlocks.count == 1)
        #expect(workBlocks.first?.projectStep == nil)
        #expect(workBlocks.first?.projectStepIDSnapshot == step.id)
        #expect(workBlocks.first?.scheduledBlock?.id == block.id)
    }

    @Test("LifeArea and Category deletion nullify ScheduledBlock classification")
    func classificationDeletionPreservesBlocks() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)

        let area = try service.createLifeArea(name: "삭제 영역")
        let areaBlock = makeBlock(title: "영역 일정", lifeArea: area)
        context.insert(areaBlock)
        try context.save()
        try service.archiveLifeArea(area)
        _ = try await persistence.planningOwner.deleteLifeAreaIfUnreferenced(
            lifeAreaID: area.id,
            expectedImpactFingerprint: try await persistence.planningOwner
                .lifeAreaDeletionImpact(lifeAreaID: area.id).fingerprint,
            at: Date(timeIntervalSince1970: 10_000)
        )
        let areaBlockID = areaBlock.id
        let freshAfterAreaDelete = ModelContext(persistence.container)
        #expect(try freshAfterAreaDelete.fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == areaBlockID }?.lifeArea == nil)

        let category = try service.createActivityCategory(name: "삭제 분류")
        let categoryBlock = makeBlock(title: "분류 일정", category: category)
        context.insert(categoryBlock)
        try context.save()
        try service.archiveActivityCategory(category)
        try service.permanentlyDeleteActivityCategory(category)
        #expect(categoryBlock.activityCategory == nil)
        #expect(try context.fetch(FetchDescriptor<ScheduledBlock>()).count == 2)
    }

    @Test("ExecutionRecord distinguishes unknown and confirmed zero duration")
    func actualDurationOptionalityAndSessionCascade() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let unknown = ExecutionRecord(titleSnapshot: "미확인")
        let notDone = ExecutionRecord(
            executionState: .notDone,
            actualDurationSeconds: 0,
            titleSnapshot: "미수행"
        )
        let session = ExecutionSession(
            startedAt: Date(timeIntervalSince1970: 2_000),
            endedAt: Date(timeIntervalSince1970: 2_060),
            durationSeconds: 60,
            record: notDone
        )
        context.insert(unknown)
        context.insert(notDone)
        context.insert(session)
        try context.save()

        #expect(unknown.actualDurationSeconds == nil)
        #expect(notDone.actualDurationSeconds == 0)
        #expect(notDone.sessions?.map(\.id) == [session.id])

        context.delete(notDone)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<ExecutionSession>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ExecutionRecord>()).map(\.id) == [unknown.id])
    }

    @Test("Schedule enum accessors use safe fallbacks")
    func scheduleEnumFallbacks() {
        let block = makeBlock(title: "알 수 없는 일정")
        block.kindRaw = "future-kind"
        block.planStateRaw = "future-plan"
        block.constraintRaw = "future-constraint"
        block.timeSemanticsRaw = "future-time"
        block.availabilityRaw = "future-availability"
        block.approvalSourceRaw = "future-approval"
        let link = ExternalEventLink(acceptedContentHash: "")
        link.providerRaw = "future-provider"
        let occurrence = RoutineOccurrence(titleSnapshot: "회차", plannedMinutesSnapshot: 10)
        occurrence.durationVariantRaw = "future-duration"
        let record = ExecutionRecord(titleSnapshot: "기록")
        record.executionStateRaw = "future-execution"
        record.sourceRaw = "future-source"

        #expect(block.kind == .maruneFixed)
        #expect(block.planState == .planned)
        #expect(block.constraint == .flexible)
        #expect(block.timeSemantics == .absolute)
        #expect(block.availability == .unknown)
        #expect(block.approvalSource == .directUser)
        #expect(link.provider == .appleCalendar)
        #expect(occurrence.durationVariant == .normal)
        #expect(record.executionState == .inProgress)
        #expect(record.source == .unknown)
    }

    @Test("All-day keys, relationships, and snapshots persist after disk reopen")
    func newDomainGraphPersistsAfterReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneV2Graph-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let ids = try await writeV2Graph(to: storeURL)
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = persistence.container.mainContext
        let areas = try context.fetch(FetchDescriptor<LifeArea>())
        let categories = try context.fetch(FetchDescriptor<ActivityCategory>())
        let projects = try context.fetch(FetchDescriptor<Project>())
        let steps = try context.fetch(FetchDescriptor<ProjectStep>())
        let routines = try context.fetch(FetchDescriptor<Routine>())
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let links = try context.fetch(FetchDescriptor<ExternalEventLink>())
        let occurrences = try context.fetch(FetchDescriptor<RoutineOccurrence>())
        let workBlocks = try context.fetch(FetchDescriptor<ProjectWorkBlock>())
        let records = try context.fetch(FetchDescriptor<ExecutionRecord>())
        let area = try #require(areas.first { $0.id == ids.area })
        let category = try #require(categories.first { $0.id == ids.category })
        let project = try #require(projects.first { $0.id == ids.project })
        let step = try #require(steps.first { $0.id == ids.step })
        let routine = try #require(routines.first { $0.id == ids.routine })
        let externalBlock = try #require(blocks.first { $0.id == ids.externalBlock })
        let routineBlock = try #require(blocks.first { $0.id == ids.routineBlock })
        let workBlockBlock = try #require(blocks.first { $0.id == ids.workBlockBlock })
        let link = try #require(links.first { $0.id == ids.link })
        let occurrence = try #require(occurrences.first { $0.id == ids.occurrence })
        let workBlock = try #require(workBlocks.first { $0.id == ids.workBlock })
        let record = try #require(records.first { $0.id == ids.record })

        #expect(externalBlock.isAllDay)
        #expect(externalBlock.allDayStartDateKey == "2026-08-03")
        #expect(externalBlock.allDayEndDateKey == "2026-08-04")
        #expect(externalBlock.externalEventLink?.id == ids.link)
        #expect(link.scheduledBlock?.id == ids.externalBlock)
        #expect(link.calendarTitleSnapshot == "개인")
        #expect(area.scheduledBlocks?.map(\.id).contains(ids.externalBlock) == true)
        #expect(category.scheduledBlocks?.map(\.id).contains(ids.routineBlock) == true)
        #expect(routine.occurrences?.map(\.id) == [ids.occurrence])
        #expect(occurrence.routine?.id == ids.routine)
        #expect(occurrence.scheduledBlock?.id == ids.routineBlock)
        #expect(routineBlock.routineOccurrence?.id == ids.occurrence)
        #expect(occurrence.routineIDSnapshot == ids.routine)
        #expect(occurrence.titleSnapshot == "재개방 루틴")
        #expect(project.steps?.map(\.id) == [ids.step])
        #expect(step.workBlocks?.map(\.id) == [ids.workBlock])
        #expect(workBlock.projectStep?.id == ids.step)
        #expect(workBlock.scheduledBlock?.id == ids.workBlockBlock)
        #expect(workBlockBlock.projectWorkBlock?.id == ids.workBlock)
        #expect(workBlock.projectIDSnapshot == ids.project)
        #expect(workBlock.stepTitleSnapshot == "재개방 단계")
        #expect(record.scheduledBlock?.id == ids.externalBlock)
        #expect(record.sessions?.map(\.id) == [ids.session])
        #expect(record.scheduledBlockIDSnapshot == ids.externalBlock)
    }

    private func writeV2Graph(to storeURL: URL) async throws -> GraphFixture {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: persistence.planningOwner)
        let routineService = RoutineService(context: context, owner: persistence.planningOwner)
        let start = Date(timeIntervalSince1970: 1_775_347_200)
        let area = try lifeService.createLifeArea(name: "재개방 영역")
        let category = try lifeService.createActivityCategory(name: "재개방 분류", lifeArea: area)
        let project = try await projectService.createProject(title: "재개방 프로젝트", lifeArea: area)
        let step = try await projectService.createStep(
            in: project,
            title: "재개방 단계",
            estimatedMinutes: 45
        )
        let routine = try await routineService.createRoutine(
            title: "재개방 루틴",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 4,
            lifeArea: area,
            activityCategory: category
        )
        let projectID = project.id
        let stepID = step.id
        let routineID = routine.id
        let managedProject = try #require(try context.fetch(FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == projectID }
        )).first)
        let managedStep = try #require(try context.fetch(FetchDescriptor<ProjectStep>(
            predicate: #Predicate { $0.id == stepID }
        )).first)
        let managedRoutine = try #require(try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.id == routineID }
        )).first)
        let externalBlock = ScheduledBlock(
            title: "종일 일정",
            kind: .appleFixed,
            constraint: .hard,
            timeSemantics: .allDay,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(86_400),
            isAllDay: true,
            allDayStartDateKey: "2026-08-03",
            allDayEndDateKey: "2026-08-04",
            blocksPlanning: false,
            lifeArea: area
        )
        let link = ExternalEventLink(
            externalIdentifier: "event-1",
            acceptedContentHash: "content-hash",
            calendarTitleSnapshot: "개인",
            sourceTitleSnapshot: "iCloud",
            scheduledBlock: externalBlock
        )
        let routineBlock = ScheduledBlock(
            title: "재개방 루틴 회차",
            kind: .routineOccurrence,
            plannedStart: start.addingTimeInterval(90_000),
            plannedEnd: start.addingTimeInterval(91_800),
            lifeArea: area,
            activityCategory: category
        )
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: managedRoutine.id,
            titleSnapshot: managedRoutine.title,
            durationVariant: .reduced,
            plannedMinutesSnapshot: try #require(managedRoutine.reducedMinutes),
            generationKey: "routine-2026-08-04",
            routine: managedRoutine,
            scheduledBlock: routineBlock
        )
        let workBlockBlock = ScheduledBlock(
            title: "재개방 프로젝트 작업",
            kind: .projectStepWork,
            plannedStart: start.addingTimeInterval(180_000),
            plannedEnd: start.addingTimeInterval(182_700),
            lifeArea: area
        )
        let workBlock = ProjectWorkBlock(
            projectIDSnapshot: managedProject.id,
            projectStepIDSnapshot: managedStep.id,
            projectTitleSnapshot: managedProject.title,
            stepTitleSnapshot: managedStep.title,
            estimatedMinutesSnapshot: managedStep.estimatedMinutes ?? 0,
            projectStep: managedStep,
            scheduledBlock: workBlockBlock
        )
        let record = ExecutionRecord(
            source: .importedFixedEventAttendance,
            scheduledBlockIDSnapshot: externalBlock.id,
            actualDurationSeconds: nil,
            titleSnapshot: externalBlock.title,
            originKind: .appleFixed,
            lifeAreaIDSnapshot: area.id,
            plannedStartSnapshot: externalBlock.plannedStart,
            plannedEndSnapshot: externalBlock.plannedEnd,
            scheduledBlock: externalBlock
        )
        let session = ExecutionSession(
            startedAt: start,
            endedAt: start.addingTimeInterval(60),
            durationSeconds: 60,
            record: record
        )
        context.insert(externalBlock)
        context.insert(routineBlock)
        context.insert(workBlockBlock)
        context.insert(link)
        context.insert(occurrence)
        context.insert(workBlock)
        context.insert(record)
        context.insert(session)
        try context.save()
        return GraphFixture(
            area: area.id,
            category: category.id,
            project: project.id,
            step: step.id,
            routine: routine.id,
            externalBlock: externalBlock.id,
            routineBlock: routineBlock.id,
            workBlockBlock: workBlockBlock.id,
            link: link.id,
            occurrence: occurrence.id,
            workBlock: workBlock.id,
            record: record.id,
            session: session.id
        )
    }

    private func makeBlock(
        title: String,
        kind: ScheduledBlockKind = .maruneFixed,
        lifeArea: LifeArea? = nil,
        category: ActivityCategory? = nil
    ) -> ScheduledBlock {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return ScheduledBlock(
            title: title,
            kind: kind,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(3_600),
            lifeArea: lifeArea,
            activityCategory: category
        )
    }
}
