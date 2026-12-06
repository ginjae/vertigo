import Foundation
import Testing
@testable import Vertigo

@MainActor
struct PlanningFlowTests {
    private func withRepository(_ run: (PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(PlanRepository(url: folder.appendingPathComponent("plans.json")))
    }

    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now))!
    }

    private func key(_ offset: Int) -> String { DayPlan.dayKey(day(offset)) }

    /// Each change is its own undo step, as each user action is in the app.
    private func undoManager(for store: PlannerStore) -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        store.undoManager = manager
        return manager
    }

    @Test func duplicatingCreatesAnIndependentUnscheduledTask() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let fixed = FixedTask(title: "수업 준비", duration: 45, kind: .work, startMinute: 600)
            #expect(store.upsertFixedTask(fixed))
            let scheduled = try #require(store.tasks.first { $0.fixedTaskID == fixed.id })
            store.toggle(scheduled)
            let original = try #require(store.tasks.first { $0.isComplete })
            let undo = undoManager(for: store)

            #expect(store.duplicate(original.id))
            let copy = try #require(store.unscheduled.first)
            #expect(copy.id != original.id)
            #expect(copy == DayTask(id: copy.id, title: fixed.title, duration: fixed.duration, kind: fixed.kind))
            #expect(store.tasks == [original, copy])
            #expect(store.fixedTasks == [fixed])
            #expect(try repository.load() == store.data)

            #expect(undo.undoActionName == "할 일 복제")
            undo.undo()
            #expect(store.tasks == [original])
            undo.redo()
            #expect(store.tasks == [original, copy])
        }
    }

    @Test func postponingToTomorrowLeavesTheTaskUnplacedEvenWhenItsTimeIsFree() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            store.selectedDate = day(1)
            let existing = DayTask(title: "내일 배치할 일")
            #expect(store.upsert(existing))

            store.selectedDate = day(0)
            let task = DayTask(title: "미룰 일", duration: 45, kind: .work, startMinute: 480)
            #expect(store.upsert(task))
            let undo = undoManager(for: store)
            #expect(store.move(task.id, byDays: 1, keepingTime: false))
            #expect(store.tasks.isEmpty)

            store.selectedDate = day(1)
            var postponed = task
            postponed.startMinute = nil
            #expect(store.unscheduled == [existing, postponed])
            #expect(store.scheduled.isEmpty)
            let saved = try repository.load()
            #expect(saved == store.data)

            undo.undo()
            #expect(store.scheduled == [task])
            #expect(store.data.days[key(1)] == [existing])
        }
    }

    @Test func movingToAnotherDayKeepsTheTimeOnlyWhereItIsFree() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            store.selectedDate = day(1)
            let busy = DayTask(title: "내일 일정", duration: 60, startMinute: 600)
            #expect(store.upsert(busy))
            store.selectedDate = day(0)
            let free = DayTask(title: "빈 시간으로", duration: 30, startMinute: 480)
            let clash = DayTask(title: "겹치는 일", duration: 30, startMinute: 615)
            let done = DayTask(title: "끝낸 일", isComplete: true)
            for task in [free, clash, done] { #expect(store.upsert(task)) }

            #expect(store.move(free.id, byDays: 1))
            #expect(store.move(clash.id, to: day(1)))
            #expect(!store.move(done.id, byDays: 1))
            #expect(!store.move(free.id, byDays: 1))
            #expect(!store.move(done.id, to: day(0)))
            #expect(store.tasks == [done])

            store.selectedDate = day(1)
            #expect(store.tasks.map(\.id) == [busy.id, free.id, clash.id])
            #expect(store.tasks[1].startMinute == 480)
            #expect(store.tasks[2].startMinute == nil)
            #expect(store.message == nil)
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func movedTaskYieldsToTheOtherDaysRepeatingTasksAndStopsRepeating() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let today = try #require(DayPlan.weekday(for: key(0)))
            let tomorrow = try #require(DayPlan.weekday(for: key(1)))
            let lesson = FixedTask(title: "수업", duration: 60, startMinute: 600, weekdays: [tomorrow])
            let walk = FixedTask(title: "산책", duration: 30, startMinute: 900, weekdays: [today])
            #expect(store.upsertFixedTask(lesson))
            #expect(store.upsertFixedTask(walk))
            let task = DayTask(title: "수업과 겹칠 일", duration: 30, startMinute: 615)
            #expect(store.upsert(task))
            let repeating = try #require(store.tasks.first { $0.fixedTaskID == walk.id })

            #expect(store.move(task.id, byDays: 1))
            #expect(store.move(repeating.id, byDays: 1))
            // Today's copy was moved, not skipped, so it does not come back.
            #expect(store.tasks.isEmpty)
            store.selectedDate = day(1)
            #expect(store.tasks.map(\.title) == ["수업", "수업과 겹칠 일", "산책"])
            #expect(store.tasks.map(\.startMinute) == [600, nil, 900])
            #expect(store.tasks[0].fixedTaskID == lesson.id)
            #expect(store.tasks[2].fixedTaskID == nil)
            store.selectedDate = day(0)
            #expect(store.tasks.isEmpty)
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func carryOverBringsUnfinishedOneOffTasksFromTheLastWeek() throws {
        try withRepository { repository in
            let unfinished = DayTask(title: "못 끝낸 일", duration: 45, kind: .work, startMinute: 600)
            let done = DayTask(title: "끝낸 일", isComplete: true, startMinute: 540)
            let repeating = DayTask(title: "반복하는 일", startMinute: 720, fixedTaskID: UUID())
            let earlier = DayTask(title: "그저께 일")
            let old = DayTask(title: "오래된 일")
            let existing = DayTask(title: "오늘 일")
            try repository.save(PlannerData(days: [key(-1): [unfinished, done, repeating], key(-2): [earlier],
                                                   key(-8): [old], key(0): [existing]], fixedTasks: []))
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.carryOverTasks.map(\.id) == [earlier.id, unfinished.id])

            #expect(store.carryOverToToday())
            #expect(store.unscheduled.map(\.id) == [existing.id, earlier.id, unfinished.id])
            #expect(store.unscheduled.last?.duration == 45)
            #expect(store.unscheduled.last?.kind == .work)
            #expect(store.data.days[key(-1)] == [done, repeating])
            #expect(store.data.days[key(-2)] == [])
            #expect(store.data.days[key(-8)] == [old])
            #expect(store.carryOverTasks.isEmpty)
            #expect(!store.carryOverToToday())
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func resizingChangesOnlyTheDurationAndNeverOverlaps() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let first = DayTask(title: "앞 일정", duration: 60, kind: .work, startMinute: 540)
            let second = DayTask(title: "뒤 일정", duration: 60, startMinute: 660)
            #expect(store.upsert(first))
            #expect(store.upsert(second))
            #expect(store.resize(first.id, to: DayPlan.maxDuration(for: first, among: store.tasks)))
            var expected = first
            expected.duration = 120
            #expect(store.tasks.first == expected)
            #expect(!store.resize(first.id, to: 120))
            #expect(store.message == nil)
            #expect(!store.resize(first.id, to: 135))
            #expect(store.message != nil)
            #expect(!store.resize(UUID(), to: 30))
            #expect(store.tasks == [expected, second])
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func resizingTheStartSavesBothTimesAsOneUndoableChange() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let fixed = FixedTask(title: "반복 일정", duration: 90, kind: .work, startMinute: 600)
            #expect(store.upsertFixedTask(fixed))
            let task = try #require(store.tasks.first { $0.fixedTaskID == fixed.id })
            let undo = undoManager(for: store)
            #expect(store.resizeStart(task.id, to: 630))
            var expected = task
            expected.startMinute = 630
            expected.duration = 60
            expected.fixedTaskID = nil
            #expect(store.tasks == [expected])
            #expect(store.fixedTasks == [fixed])
            #expect(undo.undoActionName == "시작 시간 변경")
            #expect(try repository.load() == store.data)

            undo.undo()
            #expect(store.tasks == [task])
            #expect(!undo.canUndo)
            #expect(try repository.load() == store.data)
            undo.redo()
            #expect(store.tasks == [expected])
            #expect(try repository.load() == store.data)
        }
    }

    @Test func invalidOrUnchangedStartResizesLeaveThePlanAndUndoHistoryAlone() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let previous = DayTask(title: "앞 일정", duration: 60, startMinute: 480)
            let task = DayTask(title: "조절할 일정", duration: 90, startMinute: 600)
            let unplaced = DayTask(title: "미배치")
            let done = DayTask(title: "완료한 일정", isComplete: true, startMinute: 780)
            for item in [previous, task, unplaced, done] { #expect(store.upsert(item)) }
            let before = store.data
            let undo = undoManager(for: store)
            for start in [600, 525, 601, 690, 705, -15] {
                #expect(!store.resizeStart(task.id, to: start))
                #expect(store.data == before)
                #expect(!undo.canUndo)
            }
            #expect(!store.resizeStart(unplaced.id, to: 900))
            #expect(!store.resizeStart(done.id, to: 795))
            #expect(!store.resizeStart(UUID(), to: 600))
            #expect(store.data == before)
            #expect(!undo.canUndo)
            #expect(try repository.load() == before)

            // Expanding to the adjacent boundary changes the start and duration together.
            #expect(store.resizeStart(task.id, to: 540))
            let resized = try #require(store.tasks.first { $0.id == task.id })
            #expect(resized.startMinute == 540)
            #expect(resized.duration == 150)
            #expect(resized.endMinute == task.endMinute)
            #expect(try repository.load() == store.data)
        }
    }

    @Test func reorderingMovesOnlyUnplacedTasks() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let placed = DayTask(title: "배치된 일", startMinute: 540)
            let done = DayTask(title: "끝낸 일", isComplete: true)
            let tasks = ["첫째", "둘째", "셋째"].map { DayTask(title: $0) }
            for task in [tasks[0], placed, tasks[1], done, tasks[2]] { #expect(store.upsert(task)) }

            #expect(store.reorderUnscheduled(tasks[2].id, before: tasks[0].id))
            #expect(store.unscheduled.map(\.id) == [tasks[2].id, tasks[0].id, tasks[1].id])
            #expect(store.reorderUnscheduled(tasks[2].id, before: nil))
            #expect(store.unscheduled.map(\.id) == [tasks[0].id, tasks[1].id, tasks[2].id])
            // Placed and finished tasks have no position in this list.
            for (id, target) in [(placed.id, tasks[0].id), (done.id, nil), (tasks[0].id, placed.id),
                                 (tasks[0].id, done.id), (tasks[0].id, tasks[0].id), (tasks[2].id, nil)] as [(UUID, UUID?)] {
                #expect(!store.reorderUnscheduled(id, before: target))
            }
            #expect(store.tasks.count == 5)
            #expect(store.scheduled == [placed])
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func undoAndRedoRestoreTheSavedPlanOneChangeAtATime() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let undo = undoManager(for: store)
            let task = DayTask(title: "되돌릴 일", duration: 45, startMinute: 600)
            #expect(store.upsert(task))
            #expect(undo.undoActionName == "할 일 추가")
            store.toggle(task)
            #expect(undo.undoActionName == "완료 표시")
            let completed = try #require(store.tasks.first)
            store.remove(completed)
            #expect(undo.undoActionName == "할 일 삭제")
            #expect(store.tasks.isEmpty)

            undo.undo()
            #expect(store.tasks == [completed])
            let afterUndo = try repository.load()
            #expect(afterUndo == store.data)
            undo.undo()
            #expect(store.tasks == [task])
            #expect(undo.redoActionName == "완료 표시")
            undo.redo()
            #expect(store.tasks == [completed])
            undo.undo()
            undo.undo()
            #expect(store.tasks.isEmpty)
            #expect(!undo.canUndo)
            undo.redo()
            #expect(store.tasks == [task])
            let saved = try repository.load()
            #expect(saved == store.data)

            // A new change after undoing starts a new future.
            #expect(store.schedule(task.id, at: nil))
            #expect(!undo.canRedo)
            #expect(undo.undoActionName == "시간 배치 해제")
        }
    }

    @Test func completionUsesTheCurrentTaskWhenTheDisplayedCardIsOlder() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let displayed = DayTask(title: "편집 전")
            #expect(store.upsert(displayed))

            var edited = displayed
            edited.title = "편집 후"
            edited.startMinute = 540
            #expect(store.upsert(edited))

            #expect(store.toggle(displayed))
            edited.isComplete = true
            #expect(store.tasks == [edited])
            let saved = try repository.load()
            #expect(saved == store.data)

            #expect(store.remove(edited))
            #expect(!store.toggle(displayed))
            #expect(store.tasks.isEmpty)
        }
    }

    @Test func failedAndUnchangedSavesLeaveNothingToUndo() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let undo = undoManager(for: store)
            let task = DayTask(title: "그대로인 일", startMinute: 600)
            #expect(store.upsert(task))
            undo.removeAllActions()
            #expect(store.upsert(task))
            #expect(!store.upsert(DayTask(title: "겹치는 일", startMinute: 600)))
            #expect(!store.resize(task.id, to: 30))
            #expect(!undo.canUndo)
        }
    }

    @Test func undoReturnsToTheDayOfTheChangeAndKeepsRepeatingTasksPlaced() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let undo = undoManager(for: store)
            // Meals placed by opening a day are upkeep, not something to undo.
            store.stepDay(1)
            #expect(store.tasks.count == 2)
            #expect(!undo.canUndo)
            store.stepDay(-1)

            let task = DayTask(title: "오늘 지울 일")
            #expect(store.upsert(task))
            store.remove(task)
            store.stepDay(2)
            #expect(store.tasks.count == 2)
            let later = DayPlan.dayKey(store.selectedDate)

            undo.undo()
            #expect(DayPlan.dayKey(store.selectedDate) == key(0))
            #expect(store.tasks.contains(task))
            // The day opened after the change still has its meals.
            #expect(store.data.days[later]?.count == 2)
            store.stepDay(2)
            undo.redo()
            #expect(DayPlan.dayKey(store.selectedDate) == key(0))
            #expect(!store.tasks.contains(task))
            #expect(store.tasks.count == 2)
            let saved = try repository.load()
            #expect(saved == store.data)
        }
    }

    @Test func undoCoversDayMovesCarryOverAndManagedLists() throws {
        try withRepository { repository in
            let leftover = DayTask(title: "어제 남은 일", startMinute: 600)
            try repository.save(PlannerData(days: [key(-1): [leftover]], fixedTasks: []))
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let undo = undoManager(for: store)
            let original = store.data

            #expect(store.carryOverToToday())
            let carried = try #require(store.tasks.first)
            #expect(store.move(carried.id, byDays: 1))
            #expect(store.upsertCategory(TaskCategory(title: "운동", symbol: .exercise, colorHex: "#D38231")))
            #expect(store.upsertFixedTask(FixedTask(title: "하루 정리", duration: 15, startMinute: 1260)))
            #expect(store.tasks.count == 1)
            let names = ["고정 할 일 추가", "분류 추가", "날짜 이동", "지난 할 일 가져오기"]
            for name in names {
                #expect(undo.undoActionName == name)
                undo.undo()
            }
            #expect(store.data == original)
            #expect(store.fixedTasks.isEmpty)
            #expect(store.categories == TaskCategory.defaults)
            #expect(try repository.load() == original)
            for _ in names { undo.redo() }
            #expect(store.fixedTasks.count == 1)
            #expect(store.categories.count == 4)
            #expect(store.data.days[key(-1)] == [])
            #expect(store.data.days[key(1)]?.contains { $0.id == leftover.id } == true)
        }
    }

    @Test func scheduledTimeIsSummedPerCategoryInCategoryOrder() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.scheduledByCategory.isEmpty)
            for task in [DayTask(title: "일상", duration: 30, kind: .life, startMinute: 480),
                         DayTask(title: "집중 1", duration: 90, kind: .focus, startMinute: 540),
                         DayTask(title: "집중 2", duration: 45, kind: .focus, isComplete: true, startMinute: 660),
                         DayTask(title: "미배치 업무", duration: 60, kind: .work)] {
                #expect(store.upsert(task))
            }
            let shares = store.scheduledByCategory
            #expect(shares.map(\.category.id) == [.focus, .life])
            #expect(shares.map(\.minutes) == [135, 30])
            #expect(shares.reduce(0) { $0 + $1.minutes } == store.scheduledMinutes)
        }
    }

    @Test func backupsKeepOneCopyPerDayAndOnlyTheNewestWeek() throws {
        try withRepository { repository in
            try repository.backUp(dayKey: "2026-11-01")
            #expect(!FileManager.default.fileExists(atPath: repository.backupFolder.path))
            let first = PlannerData(days: ["2026-11-01": [DayTask(title: "처음")]])
            try repository.save(first)
            try repository.backUp(dayKey: "2026-11-01")
            try repository.save(PlannerData(days: ["2026-11-01": [DayTask(title: "나중")]]))
            try repository.backUp(dayKey: "2026-11-01")
            let copy = PlanRepository(url: repository.backupFolder.appendingPathComponent("plans-2026-11-01.json"))
            #expect(try copy.load() == first)

            for day in 2...9 { try repository.backUp(dayKey: String(format: "2026-11-%02d", day)) }
            let names = try FileManager.default.contentsOfDirectory(atPath: repository.backupFolder.path).sorted()
            #expect(names == (3...9).map { String(format: "plans-2026-11-%02d.json", $0) })
        }
    }

    @Test func openingAPlanBacksItUpBeforeChangingItAndNeverBacksUpABrokenFile() throws {
        try withRepository { repository in
            let saved = PlannerData(days: [key(0): [DayTask(title: "어제까지의 계획")]], fixedTasks: [])
            try repository.save(saved)
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.upsert(DayTask(title: "오늘 추가한 일")))
            let copy = PlanRepository(url: repository.backupFolder.appendingPathComponent("plans-\(key(0)).json"))
            #expect(try copy.load() == saved)
            #expect(try repository.load() != saved)
            #expect(store.storageURL == repository.url)
            #expect(!store.storageFailed)
        }
        try withRepository { repository in
            try FileManager.default.createDirectory(at: repository.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("broken".utf8).write(to: repository.url)
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.storageFailed)
            #expect(!FileManager.default.fileExists(atPath: repository.backupFolder.path))
        }
    }

    @Test func timelineZoomMovesThroughItsStepsAndRepairsOddValues() {
        #expect(TimelineScale.steps.contains(TimelineScale.standard))
        #expect(TimelineScale.stepped(64, by: 1) == 80)
        #expect(TimelineScale.stepped(64, by: -1) == 52)
        #expect(TimelineScale.stepped(TimelineScale.standard, by: -2) == 48)
        #expect(TimelineScale.stepped(52, by: -1) == 48)
        #expect(TimelineScale.stepped(48, by: -1) == 48)
        #expect(TimelineScale.stepped(100, by: 1) == 100)
        #expect(TimelineScale.nearest(0) == 48)
        #expect(TimelineScale.nearest(71) == 64)
        #expect(TimelineScale.nearest(9999) == 100)
        // Even the shortest block at the smallest zoom keeps room for its title.
        #expect(TimelineLayout.blockHeight(15, CGFloat(TimelineScale.steps[0]) / 60) >= 11)
        #expect(TaskListWidth.clamped(0) == 260)
        #expect(TaskListWidth.clamped(330) == 330)
        #expect(TaskListWidth.clamped(9999) == 460)
    }
}
