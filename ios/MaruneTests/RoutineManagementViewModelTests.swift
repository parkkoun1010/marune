import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct RoutineManagementViewModelTests {
    @Test("Routine list separates active pace groups and archived Routines")
    func listSeparation() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let frontline = try await routineForViewModel(service, "전면", pace: .frontline, area: area)
        let maintenance = try await routineForViewModel(service, "유지", pace: .maintenance, area: area)
        let dormant = try await routineForViewModel(service, "휴면", pace: .dormant, area: area)
        let archived = try await routineForViewModel(service, "보관", pace: .frontline, area: area)
        try await service.archiveRoutine(archived)

        let viewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        #expect(viewModel.routines(in: .frontline).map(\.id) == [frontline.id])
        #expect(viewModel.routines(in: .maintenance).map(\.id) == [maintenance.id])
        #expect(viewModel.routines(in: .dormant).map(\.id) == [dormant.id])
        #expect(viewModel.archivedRoutines.map(\.id) == [archived.id])
    }

    @Test("Routine list refreshes after create, update, pace move, archive, and restore")
    func mutationRefreshesList() async throws {
        let persistence = try PersistenceController.preview()
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let viewModel = RoutineListViewModel(context: persistence.container.mainContext, owner: persistence.planningOwner)
        // The editor sets a level since step 1 S6, and the pace follows it: 집중 is `frontline`.
        var draft = RoutineEditorDraft(
            title: "새 루틴",
            level: .focus,
            lifeAreaID: area.id
        )

        #expect(await viewModel.createRoutine(from: draft))
        let routine = try #require(viewModel.routines(in: .frontline).first)
        draft.title = "수정 루틴"
        draft.level = .rest
        draft.normalMinutes = 40
        #expect(await viewModel.updateRoutine(routine, from: draft))
        #expect(viewModel.routines(in: .frontline).isEmpty)
        #expect(viewModel.routines(in: .dormant).map(\.id) == [routine.id])
        #expect(viewModel.routines(in: .dormant).first?.title == "수정 루틴")

        #expect(await viewModel.archiveRoutine(routine))
        #expect(viewModel.routines(in: .dormant).isEmpty)
        #expect(viewModel.archivedRoutines.map(\.id) == [routine.id])
        #expect(await viewModel.restoreRoutine(routine))
        #expect(viewModel.routines(in: .dormant).map(\.id) == [routine.id])
    }

    @Test("Failed Routine save preserves editor draft and stored model")
    func failedDraftIsPreserved() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(title: "원래", lifeAreaID: area.id)))
        let routine = try #require(viewModel.activeRoutines.first)
        let invalid = RoutineEditorDraft(
            title: "  ", notes: "작성 중", level: .focus,
            normalMinutes: 90, targetOccurrencesPerWeek: 7, lifeAreaID: area.id
        )

        #expect(!(await viewModel.updateRoutine(routine, from: invalid)))
        #expect(invalid.title == "  ")
        #expect(invalid.notes == "작성 중")
        #expect(routine.title == "원래")
        #expect(routine.paceState == .maintenance)
        #expect(viewModel.alert?.message == "루틴 제목을 입력해 주세요.")
    }

    /// 2026-11-22: the editor has one length. A routine made before stores shorter reduced and
    /// minimum lengths, which a save lowers just enough to keep their order, so it never fails
    /// because of them.
    @Test("Saving a length below the stored shorter lengths succeeds and lowers them just enough")
    func savingAShorterLengthKeepsTheOrder() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let service = RoutineService(context: context, owner: persistence.planningOwner)
        let made = try await service.createRoutine(
            title: "운동", paceState: .maintenance, normalMinutes: 60,
            reducedMinutes: 30, minimumMinutes: 15, targetOccurrencesPerWeek: 3,
            lifeArea: area
        )
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        func stored() throws -> [Int?] {
            let routine = try #require(viewModel.activeRoutines.first { $0.id == made.id })
            return [routine.normalMinutes, routine.reducedMinutes, routine.minimumMinutes]
        }
        func save(_ minutes: Int) async throws -> Bool {
            let routine = try #require(viewModel.activeRoutines.first { $0.id == made.id })
            var draft = RoutineEditorDraft(routine: routine)
            draft.normalMinutes = minutes
            return await viewModel.updateRoutine(routine, from: draft)
        }

        #expect(try await save(20))
        #expect(viewModel.alert == nil)
        #expect(try stored() == [20, 20, 15])
        #expect(try await save(10))
        #expect(try stored() == [10, 10, 10])
        #expect(try await save(90))
        #expect(try stored() == [90, 10, 10], "A longer length raises nothing")
    }

    @Test("A new routine stores its one length as its reduced and minimum lengths too")
    func aNewRoutineStoresItsOneLength() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)

        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "읽기", normalMinutes: 40, lifeAreaID: area.id
        )))
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "미정", durationIsKnown: false, lifeAreaID: area.id
        )))

        let timed = try #require(viewModel.activeRoutines.first { $0.title == "읽기" })
        let unknown = try #require(viewModel.activeRoutines.first { $0.title == "미정" })
        #expect([timed.normalMinutes, timed.reducedMinutes, timed.minimumMinutes] == [40, 40, 40])
        #expect([unknown.normalMinutes, unknown.reducedMinutes, unknown.minimumMinutes] == [nil, nil, nil])
    }

    /// Step 1 S6 (Q2): 관리 › 루틴 reads the weekly list's five words, so the group of resting routines
    /// is 쉼 where it was 쉬는 중.
    @Test("A routine's paces read 집중, 유지, and 쉼")
    func paceNames() {
        #expect(PaceState.allCases.map(\.routineKoreanName) == ["집중", "유지", "쉼"])
        #expect(!PaceState.allCases.map(\.routineKoreanName).contains("전면"))
        // The stored value does not change with the word.
        #expect(PaceState.frontline.rawValue == "frontline")
    }

    // MARK: - 수준 and 최소 (step 1 S6)

    @Test("A routine's level reads the weekly list's five words, in its order")
    func levelWords() {
        #expect(PlanningLevel.allCases.map(\.koreanName) == ["반드시", "집중", "유지", "여유", "쉼"])
        #expect(PlanningLevel.allCases.map {
            WeeklyPlanListView.word($0, of: .routine)
        } == PlanningLevel.allCases.map(\.koreanName), "관리 and the weekly list say the same words")
    }

    @Test("최소 shows at 집중 or 유지 with a weekly target, stays from 1 up to the target, and follows the target down")
    func theMinimumControl() {
        var draft = RoutineEditorDraft(title: "운동", level: .focus, targetOccurrencesPerWeek: 4)
        for level in PlanningLevel.allCases {
            draft.level = level
            #expect(draft.showsMinimum == (level == .focus || level == .maintain), "\(level)")
        }
        draft.level = .maintain
        draft.minimumOccurrences = 6
        #expect(draft.minimumOccurrences == 4, "최소 is at most the weekly target")
        draft.minimumOccurrences = 0
        #expect(draft.minimumOccurrences == nil, "0 is none")
        draft.minimumOccurrences = 3
        draft.targetOccurrencesPerWeek = 2
        #expect(draft.minimumOccurrences == 2, "최소 follows the weekly target down")
        draft.targetOccurrencesPerWeek = 0
        #expect(draft.minimumOccurrences == nil)
        #expect(!draft.showsMinimum, "With no weekly target there is no 최소 to set")
        draft.targetOccurrencesPerWeek = 5
        #expect(draft.minimumOccurrences == nil, "…and none comes back by itself")
        // Another level keeps the 최소 for when 집중 or 유지 comes back, as the weekly list does.
        draft.minimumOccurrences = 2
        draft.level = .required
        #expect(!draft.showsMinimum)
        draft.level = .focus
        #expect(draft.minimumOccurrences == 2)
        // A draft made with a 최소 above its target starts at the target.
        #expect(RoutineEditorDraft(
            title: "읽기", targetOccurrencesPerWeek: 2, minimumOccurrences: 5
        ).minimumOccurrences == 2)
    }

    @Test("Each level writes the routine's pace, and a row only for 반드시, 여유, or a 최소; the editor and the weekly list read it back")
    func eachLevelWritesItsPaceAndRow() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        let now = PersonalMVPJourney.date(day: 4, hour: 9)
        #expect(await viewModel.createRoutine(
            from: RoutineEditorDraft(title: "운동", targetOccurrencesPerWeek: 4, lifeAreaID: area.id),
            at: now
        ))
        let id = try #require(viewModel.activeRoutines.first).id
        let source = CommitmentSource.routine(routineID: id)
        func occurrences(_ count: Int) throws -> AllocationTargetIntent { .desired(try .occurrences(count)) }
        func band(_ minimum: Int, _ desired: Int) throws -> AllocationTargetIntent {
            .band(try AllocationTargetBand(minimum: .occurrences(minimum), desired: .occurrences(desired)))
        }
        // In this order, so each step leaves the one before it: 반드시 → 집중 takes a routine off 반드시.
        let steps: [(PlanningLevel, Int?, PaceState, CommitmentPolicy?, String)] = [
            (.required, nil, .frontline,
             CommitmentPolicy(strength: .required, role: .focus, horizon: .weekly, allocationTarget: try occurrences(4)),
             "반드시 keeps a row with the weekly target"),
            (.focus, nil, .frontline, nil, "Off 반드시 to 집중, the row goes"),
            (.optional, nil, .maintenance,
             CommitmentPolicy(strength: .optional, role: .maintain, horizon: .weekly, allocationTarget: try occurrences(4)),
             "여유 keeps a row and the pace of 유지"),
            (.maintain, nil, .maintenance, nil, "유지 needs no row"),
            (.focus, 2, .frontline,
             CommitmentPolicy(strength: .intended, role: .unspecified, horizon: .weekly, allocationTarget: try band(2, 4)),
             "A 최소 at 집중 is a band with no level"),
            (.maintain, 3, .maintenance,
             CommitmentPolicy(strength: .intended, role: .unspecified, horizon: .weekly, allocationTarget: try band(3, 4)),
             "A 최소 at 유지 too"),
            (.required, 2, .frontline,
             CommitmentPolicy(strength: .required, role: .focus, horizon: .weekly, allocationTarget: try occurrences(4)),
             "A 최소 means nothing at 반드시 and is not kept"),
            (.rest, nil, .dormant, nil, "쉼 rests the routine and its row goes"),
        ]
        let week = PlanningWeek(calendar: PersonalMVPJourney.calendar).overridePeriod(now: now)
        for (index, (level, minimum, pace, policy, note)) in steps.enumerated() {
            let routine = try #require(viewModel.activeRoutines.first { $0.id == id })
            var draft = viewModel.draft(for: routine)
            draft.level = level
            draft.minimumOccurrences = minimum
            #expect(await viewModel.updateRoutine(routine, from: draft, at: now.addingTimeInterval(Double(index + 1) * 60)), "\(note)")
            #expect(viewModel.alert == nil, "\(note)")

            let saved = try #require(viewModel.activeRoutines.first { $0.id == id })
            #expect(saved.paceState == pace, "\(note)")
            #expect(try await storedDefaultRow(of: source, in: persistence)?.policy == policy, "\(note)")
            let reread = viewModel.draft(for: saved)
            #expect(reread.level == level, "\(note): the editor opens on the level saved")
            #expect(reread.minimumOccurrences == (level == .focus || level == .maintain ? minimum : nil), "\(note)")
            #expect(viewModel.level(of: saved) == level, "\(note): the list's row says it")
            let list = try WeeklyPlanListBuilder(calendar: PersonalMVPJourney.calendar).build(
                try await persistence.planningOwner.weeklyPlanListSource(now: now, week: week)
            )
            let row = try #require(list.row("운동"))
            #expect(row.defaultWeek.level == level, "\(note): the weekly list starts from it")
            #expect(row.level == level, "\(note)")
            #expect(row.isThisWeekOnly == false, "\(note): a default is no value for this week")
            if level == .focus || level == .maintain {
                #expect(row.minimum == minimum, "\(note)")
            }
        }
    }

    @Test("A new routine saves its level and 최소 in the same write")
    func aNewRoutineSavesItsLevel() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)

        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "영어", level: .required, targetOccurrencesPerWeek: 5, lifeAreaID: area.id
        )))
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "독서", level: .maintain, targetOccurrencesPerWeek: 3, minimumOccurrences: 1, lifeAreaID: area.id
        )))
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "명상", level: .rest, lifeAreaID: area.id
        )))

        let english = try #require(viewModel.activeRoutines.first { $0.title == "영어" })
        let reading = try #require(viewModel.activeRoutines.first { $0.title == "독서" })
        let meditation = try #require(viewModel.activeRoutines.first { $0.title == "명상" })
        #expect(english.paceState == .frontline)
        #expect(try await storedDefaultRow(of: .routine(routineID: english.id), in: persistence)?.policy == CommitmentPolicy(
            strength: .required, role: .focus, horizon: .weekly, allocationTarget: .desired(try .occurrences(5))
        ))
        #expect(reading.paceState == .maintenance)
        #expect(try await storedDefaultRow(of: .routine(routineID: reading.id), in: persistence)?.policy == CommitmentPolicy(
            strength: .intended, role: .unspecified, horizon: .weekly,
            allocationTarget: .band(try AllocationTargetBand(minimum: .occurrences(1), desired: .occurrences(3)))
        ))
        #expect(meditation.paceState == .dormant)
        #expect(try await storedDefaultRow(of: .routine(routineID: meditation.id), in: persistence) == nil)
        #expect([english, reading, meditation].map(viewModel.level(of:)) == [.required, .maintain, .rest])
    }

    @Test("A save that changes no level, 최소, or weekly target keeps a stored row as it is")
    func otherChangesKeepTheRow() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "영어", level: .required, targetOccurrencesPerWeek: 4, lifeAreaID: area.id
        )))
        let routine = try #require(viewModel.activeRoutines.first)
        let source = CommitmentSource.routine(routineID: routine.id)
        let row = try await storedDefaultRow(of: source, in: persistence)
        #expect(row != nil)

        var draft = viewModel.draft(for: routine)
        draft.title = "영어 회화"
        draft.notes = "매일 조금씩"
        draft.normalMinutes = 45
        #expect(await viewModel.updateRoutine(routine, from: draft))
        #expect(viewModel.activeRoutines.first?.title == "영어 회화")
        #expect(try await storedDefaultRow(of: source, in: persistence) == row)
        // A level picked and then set back is no change either.
        draft = viewModel.draft(for: try #require(viewModel.activeRoutines.first))
        draft.level = .rest
        draft.level = .required
        #expect(await viewModel.updateRoutine(try #require(viewModel.activeRoutines.first), from: draft))
        #expect(try await storedDefaultRow(of: source, in: persistence) == row)
        #expect(viewModel.activeRoutines.first?.paceState == .frontline)
    }

    @Test("A save that fails writes nothing: not the fields, the pace, the row, or the 변경 기록")
    func aFailedSaveWritesNothing() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        #expect(await viewModel.createRoutine(from: RoutineEditorDraft(
            title: "운동", level: .required, targetOccurrencesPerWeek: 3, lifeAreaID: area.id
        )))
        let routine = try #require(viewModel.activeRoutines.first)
        let source = CommitmentSource.routine(routineID: routine.id)
        let row = try #require(try await storedDefaultRow(of: source, in: persistence))
        func trustCount() throws -> Int {
            try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }
        let trust = try trustCount()
        let failing = RoutineListViewModel(
            context: context,
            owner: ScheduleStoreActor(modelContainer: persistence.container, beforeSave: { throw InjectedSaveFailure() })
        )

        for (level, minimum) in [(PlanningLevel.focus, Int?.none), (.maintain, 2), (.optional, nil), (.rest, nil)] {
            var changed = failing.draft(for: routine)
            changed.title = "바뀐 운동"
            changed.level = level
            changed.targetOccurrencesPerWeek = 5
            changed.minimumOccurrences = minimum
            #expect(!(await failing.updateRoutine(routine, from: changed)), "\(level)")
            #expect(failing.alert?.message == RoutineErrorPresentation.genericSaveFailure)
            failing.clearAlert()

            let stored = try #require(try ModelContext(persistence.container).fetch(FetchDescriptor<Routine>())
                .first { $0.id == routine.id })
            #expect(stored.title == "운동", "\(level)")
            #expect(stored.paceState == .frontline, "\(level)")
            #expect(stored.targetOccurrencesPerWeek == 3, "\(level)")
            #expect(try await storedDefaultRow(of: source, in: persistence) == row, "\(level)")
            #expect(try trustCount() == trust, "\(level)")
        }

        // A new routine that fails is not made, and neither is its row.
        #expect(!(await failing.createRoutine(from: RoutineEditorDraft(
            title: "새 루틴", level: .optional, lifeAreaID: area.id
        ))))
        #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<Routine>()) == 1)
        #expect(try await persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 100).count == 1)
        #expect(try trustCount() == trust)
    }

    /// Step 1 S6, the 보류-project routine: the store refuses a row for a routine that rests with its
    /// project, so the editor locks its level at 쉼, as a project locks the 카테고리 of what it holds, and a
    /// save keeps the routine's own default as it is stored. 프로젝트 없음 unlocks it.
    @Test("A routine of a 보류 project reads 쉼, its editor is locked and keeps its own level, and a save keeps the default as stored")
    func aRoutineOfARestingProjectIsLocked() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let owner = persistence.planningOwner
        let now = PersonalMVPJourney.date(day: 4, hour: 9)
        let club = try await owner.createProject(
            values: ProjectWriteValues(
                title: "동아리", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .active, paceState: .frontline, lifeAreaID: area.id, activityCategoryID: nil
            ),
            at: now
        ).id
        let viewModel = RoutineListViewModel(context: context, owner: owner)
        let made = RoutineEditorDraft(
            title: "밴드 연습", level: .required, targetOccurrencesPerWeek: 3, lifeAreaID: area.id, projectID: club
        )
        #expect(!viewModel.levelIsLocked(made), "A 집중 project rests nothing")
        #expect(await viewModel.createRoutine(from: made, at: now))
        let routine = try #require(viewModel.activeRoutines.first)
        let source = CommitmentSource.routine(routineID: routine.id)
        let row = try #require(try await storedDefaultRow(of: source, in: persistence))
        #expect(row.policy.strength == .required)

        // 동아리 goes on hold.
        let projects = ProjectListViewModel(context: context, owner: owner)
        #expect(await projects.edit(
            try #require(projects.activeProjects.first { $0.id == club }), .classification(.onHold), at: now
        ))
        _ = viewModel.refresh()
        let resting = try #require(viewModel.activeRoutines.first)
        #expect(viewModel.level(of: resting) == .rest, "The list reads 쉼 while its project rests")
        var opened = viewModel.draft(for: resting)
        #expect(opened.level == .required, "The draft keeps the routine's own level")
        #expect(viewModel.levelIsLocked(opened), "…and the editor locks it")

        // A save while locked writes the title and the weekly target, and leaves the level, the pace,
        // and the row as stored, a level the draft held from before the lock included.
        opened.title = "밴드 합주"
        opened.targetOccurrencesPerWeek = 5
        opened.level = .focus
        #expect(await viewModel.updateRoutine(resting, from: opened, at: now.addingTimeInterval(60)))
        #expect(viewModel.alert == nil)
        let saved = try #require(viewModel.activeRoutines.first)
        #expect(saved.title == "밴드 합주")
        #expect(saved.targetOccurrencesPerWeek == 5)
        #expect(saved.paceState == .frontline)
        #expect(try await storedDefaultRow(of: source, in: persistence) == row)
        #expect(viewModel.draft(for: saved).level == .required)

        // A new routine linked to a resting project starts at 유지, as new routines do, with no row.
        let newDraft = RoutineEditorDraft(
            title: "공연 준비", level: .optional, targetOccurrencesPerWeek: 2, lifeAreaID: area.id, projectID: club
        )
        #expect(viewModel.levelIsLocked(newDraft))
        #expect(await viewModel.createRoutine(from: newDraft, at: now.addingTimeInterval(90)))
        let show = try #require(viewModel.activeRoutines.first { $0.title == "공연 준비" })
        #expect(show.paceState == .maintenance)
        #expect(try await storedDefaultRow(of: .routine(routineID: show.id), in: persistence) == nil)

        // 프로젝트 없음 unlocks it, and the level picked then is saved.
        var unlinked = viewModel.draft(for: saved)
        viewModel.updateProjectSelection(nil, in: &unlinked)
        #expect(!viewModel.levelIsLocked(unlinked))
        unlinked.level = .optional
        #expect(await viewModel.updateRoutine(saved, from: unlinked, at: now.addingTimeInterval(120)))
        let free = try #require(viewModel.activeRoutines.first { $0.id == routine.id })
        #expect(free.projectID == nil)
        #expect(free.paceState == .maintenance)
        #expect(try await storedDefaultRow(of: source, in: persistence)?.policy == CommitmentPolicy(
            strength: .optional, role: .maintain, horizon: .weekly, allocationTarget: .desired(try .occurrences(5))
        ))
        #expect(viewModel.level(of: free) == .optional)

        // A 완료 project rests its routines too.
        let linked = RoutineEditorDraft(title: "합주 녹음", lifeAreaID: area.id, projectID: club)
        #expect(await projects.edit(
            try #require(projects.activeProjects.first { $0.id == club }), .classification(.completed), at: now
        ))
        _ = viewModel.refresh()
        #expect(viewModel.levelIsLocked(linked))
    }

    @Test("The stored shorter lengths keep their order with any one length")
    func storedShorterLengths() {
        typealias Lengths = (reduced: Int, minimum: Int)
        func lengths(_ normal: Int, _ reduced: Int?, _ minimum: Int?) -> [Int] {
            let value: Lengths = RoutineWriteValues.storedShorterLengths(
                normal: normal, reduced: reduced, minimum: minimum
            )
            return [value.reduced, value.minimum]
        }

        #expect(lengths(40, nil, nil) == [40, 40])
        #expect(lengths(60, 30, 15) == [30, 15])
        #expect(lengths(20, 30, 15) == [20, 15])
        #expect(lengths(10, 30, 15) == [10, 10])
        #expect(lengths(90, 30, 15) == [30, 15])
    }

    @Test("Changing LifeArea clears only an invalid draft Category selection")
    func lifeAreaChangeClearsInvalidDraftCategory() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let health = try lifeService.createLifeArea(name: "건강")
        let rest = try lifeService.createLifeArea(name: "휴식")
        let exercise = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        let viewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        var draft = RoutineEditorDraft(
            title: "운동", lifeAreaID: health.id, activityCategoryID: exercise.id
        )

        #expect(viewModel.updateLifeAreaSelection(rest.id, in: &draft))
        #expect(draft.lifeAreaID == rest.id)
        #expect(draft.activityCategoryID == nil)
        #expect(!viewModel.updateLifeAreaSelection(health.id, in: &draft))
    }

    @Test("Routine editor options expose only active matching parents")
    func activeParentOptions() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let health = try lifeService.createLifeArea(name: "건강")
        let archivedArea = try lifeService.createLifeArea(name: "보관 영역")
        let exercise = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        let unassigned = try lifeService.createActivityCategory(name: "미분류")
        let archivedCategory = try lifeService.createActivityCategory(name: "보관 분류", lifeArea: health)
        try lifeService.archiveActivityCategory(archivedCategory)
        try lifeService.archiveLifeArea(archivedArea)

        let viewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        #expect(viewModel.activeLifeAreas.map(\.id) == [health.id])
        #expect(viewModel.categories(in: health.id).map(\.id) == [exercise.id])
        #expect(viewModel.categories(in: nil).map(\.id) == [unassigned.id])
        #expect(!viewModel.activeCategories.map(\.id).contains(archivedCategory.id))
    }

    @Test("Routine deletion impact and Korean domain messages are explicit")
    func deletionImpactAndPresentation() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let routine = try await routineForViewModel(service, "보관", area: area)
        try await service.archiveRoutine(routine)
        let viewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))

        #expect(viewModel.deletionImpact(for: routine).deletesRoutineOnly)
        #expect(RoutineErrorPresentation.message(for: .routineDurationsOutOfOrder) == "한 회 시간을 저장하지 못했어요. 다시 입력해 주세요.")
        #expect(RoutineErrorPresentation.message(for: .routineMinimumMinutesMustBePositive) == "한 회 시간은 1분 이상이어야 해요.")
        #expect(RoutineErrorPresentation.message(for: .routineCategoryLifeAreaMismatch) == "선택한 세부 카테고리가 이 카테고리에 속하지 않아요. 세부 카테고리를 다시 골라 주세요.")
        #expect(RoutineErrorPresentation.message(for: .cannotRestoreRoutineWhileLifeAreaIsArchived).contains("카테고리가 보관돼 있어요. 카테고리를 먼저 복원"))
        #expect(RoutineErrorPresentation.message(for: .cannotRestoreRoutineWhileActivityCategoryIsArchived).contains("세부 카테고리를 먼저 복원"))
        #expect(RoutineErrorPresentation.message(for: .routineReorderMustContainEntireActiveGroup) == "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요.")
        #expect(RoutineErrorPresentation.message(for: .routinePermanentDeleteRequiresArchive).contains("먼저 보관"))
    }

    @Test("Routine ViewModel mutations are reflected in Life Structure counts")
    func mutationsUpdateLifeStructureCounts() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        let routineViewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let lifeViewModel = LifeStructureViewModel(context: context)
        let draft = RoutineEditorDraft(
            title: "운동", lifeAreaID: area.id, activityCategoryID: category.id
        )

        #expect(await routineViewModel.createRoutine(from: draft))
        _ = lifeViewModel.refresh()
        #expect(lifeViewModel.activeRoutineCount(in: area) == 1)
        let routine = try #require(routineViewModel.activeRoutines.first)
        #expect(await routineViewModel.archiveRoutine(routine))
        _ = lifeViewModel.refresh()
        #expect(lifeViewModel.activeRoutineCount(in: area) == 0)
        #expect(await routineViewModel.restoreRoutine(routine))
        _ = lifeViewModel.refresh()
        #expect(lifeViewModel.activeRoutineCount(in: area) == 1)
    }
}

private struct InjectedSaveFailure: Error {}

/// An item's stored default row (a persistent intent), decoded, or nil. There is never more than one.
@MainActor
func storedDefaultRow(
    of source: CommitmentSource,
    in persistence: PersistenceController
) async throws -> ConfirmedCommitmentIntent? {
    let rows = try await persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000)
        .map(\.intent)
        .filter { $0.commitmentSource == source && $0.scope == .persistent }
    #expect(rows.count <= 1, "One default row at most for \(source)")
    return rows.first
}

@MainActor
private func routineForViewModel(
    _ service: RoutineService,
    _ title: String,
    pace: PaceState = .maintenance,
    area: LifeArea
) async throws -> Routine {
    try await service.createRoutine(
        title: title, paceState: pace, normalMinutes: 30,
        reducedMinutes: 15, minimumMinutes: 5, targetOccurrencesPerWeek: 3,
        lifeArea: area
    )
}
