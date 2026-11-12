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

    @Test func failedAndUnchangedSavesLeaveNothingToUndo() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let undo = undoManager(for: store)
            let task = DayTask(title: "그대로인 일", startMinute: 600)
            #expect(store.upsert(task))
            undo.removeAllActions()
            #expect(store.upsert(task))
            #expect(!store.upsert(DayTask(title: "겹치는 일", startMinute: 600)))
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
}
