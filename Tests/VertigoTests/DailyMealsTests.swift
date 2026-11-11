import Foundation
import Testing
@testable import Vertigo

@MainActor
struct DailyMealsTests {
    private func withRepository(_ run: (PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(PlanRepository(url: folder.appendingPathComponent("plans.json")))
    }

    private func expectMeals(_ tasks: [DayTask]) {
        #expect(tasks.count == 2)
        #expect(tasks.map(\.title) == ["점심시간", "저녁시간"])
        #expect(tasks.map(\.startMinute) == [690, 1050])
        #expect(tasks.allSatisfy { $0.duration == 60 && $0.kind == .life && !$0.isComplete })
    }

    @Test func newDatesGetTheirOwnMealsOnceAndPersistTheirIdentities() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let today = DayPlan.dayKey(store.selectedDate)
            let first = store.tasks
            expectMeals(first)
            store.stepDay(2)
            let future = store.tasks
            expectMeals(future)
            #expect(Set(first.map(\.id)).isDisjoint(with: future.map(\.id)))
            store.stepDay(-2)
            #expect(store.tasks == first)
            let saved = try repository.load()
            #expect(saved == store.data)
            #expect(saved.fixedTaskDays[today]?.count == 2)
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.tasks == first)
            reopened.stepDay(2)
            #expect(reopened.tasks == future)
        }
    }

    @Test func olderFilesGetMealsOnEverySavedDateWithoutDuplicatingExistingDinner() throws {
        try withRepository { repository in
            let existingDinner = DayTask(title: "저녁", duration: 60, kind: .life, startMinute: 1050)
            let legacy = PlannerData(days: ["2026-11-09": [], "2026-11-10": [existingDinner]])
            try repository.save(legacy)
            // Files created before this feature have no initialization markers.
            var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: repository.url)) as? [String: Any])
            object.removeValue(forKey: "mealDefaultDays")
            try JSONSerialization.data(withJSONObject: object).write(to: repository.url)

            let store = PlannerStore(repository: repository)
            expectMeals(try #require(store.data.days["2026-11-09"]))
            let previous = try #require(store.data.days["2026-11-10"])
            #expect(previous.count == 2)
            #expect(previous.first?.id == existingDinner.id)
            #expect(previous.first?.title == existingDinner.title)
            #expect(previous.first?.startMinute == existingDinner.startMinute)
            #expect(previous.first?.fixedTaskID != nil)
            #expect(previous.last?.title == "점심시간")
            #expect(previous.last?.startMinute == 690)
            #expect(store.data.fixedTaskDays["2026-11-09"]?.count == 2)
        }
    }

    @Test func deletedOrEditedMealsStayThatWayAfterNavigationAndRelaunch() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            store.remove(try #require(store.tasks.first { $0.title == "점심시간" }))
            var dinner = try #require(store.tasks.first { $0.title == "저녁시간" })
            dinner.title = "늦은 저녁"
            dinner.startMinute = 1110
            #expect(store.upsert(dinner))
            dinner.fixedTaskID = nil
            store.stepDay(1)
            expectMeals(store.tasks)
            store.stepDay(-1)
            #expect(store.tasks == [dinner])
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.tasks == [dinner])
        }
    }

    @Test func introducingDefaultsNeverMovesOrOverlapsExistingPlans() throws {
        try withRepository { repository in
            let day = DayPlan.dayKey(.now)
            let meeting = DayTask(title: "기존 회의", duration: 30, kind: .work, startMinute: 720)
            let dinner = DayTask(title: "저녁", duration: 60, kind: .life, startMinute: 1050)
            try repository.save(PlannerData(days: [day: [meeting, dinner]]))
            let store = PlannerStore(repository: repository)
            #expect(store.tasks.map(\.id) == [meeting.id, dinner.id])
            #expect(store.tasks.first == meeting)
            #expect(store.tasks.last?.title == dinner.title)
            #expect(store.message == nil)
            for task in store.tasks { try DayPlan.validate(task, among: store.tasks) }
        }
    }

    @Test func midnightCreatesMealsForTheNewToday() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let previousDate = store.selectedDate
            let previous = store.tasks
            let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: previousDate))
            store.tick(tomorrow)
            #expect(DayPlan.dayKey(store.selectedDate) == DayPlan.dayKey(tomorrow))
            expectMeals(store.tasks)
            #expect(store.data.days[DayPlan.dayKey(previousDate)] == previous)
            #expect(Set(previous.map(\.id)).isDisjoint(with: store.tasks.map(\.id)))
        }
    }

    @Test func aBrokenFileIsNeverOverwrittenByDefaultInitialization() throws {
        try withRepository { repository in
            try FileManager.default.createDirectory(at: repository.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let broken = Data("broken".utf8)
            try broken.write(to: repository.url)
            let store = PlannerStore(repository: repository)
            #expect(store.message != nil)
            #expect(store.tasks.isEmpty)
            let after = try Data(contentsOf: repository.url)
            #expect(after == broken)
        }
    }
}
