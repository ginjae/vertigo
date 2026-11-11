import Foundation
import Testing
@testable import Vertigo

@MainActor
struct FixedTasksTests {
    private func withRepository(_ run: (PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(PlanRepository(url: folder.appendingPathComponent("plans.json")))
    }

    @Test func managementAddsEditsDisablesReenablesAndDeletesPersistedTasks() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            var fixed = FixedTask(title: "하루 정리", duration: 15, startMinute: 1260)
            #expect(store.upsertFixedTask(fixed))
            let originalID = try #require(store.tasks.first?.id)
            #expect(store.tasks.first?.fixedTaskID == fixed.id)
            fixed.title = "하루 돌아보기"
            fixed.startMinute = 1320
            #expect(store.upsertFixedTask(fixed))
            #expect(store.tasks.first?.id == originalID)
            #expect(store.tasks.first?.title == fixed.title)
            #expect(store.tasks.first?.startMinute == 1320)
            #expect(store.setFixedTaskEnabled(fixed, false))
            #expect(store.tasks.isEmpty)
            store.stepDay(1)
            #expect(store.tasks.isEmpty)
            #expect(store.setFixedTaskEnabled(fixed, true))
            #expect(store.tasks.count == 1)
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.fixedTasks == [fixed])
            #expect(reopened.tasks.count == 1)
            #expect(reopened.removeFixedTask(fixed))
            #expect(reopened.tasks.isEmpty)
            #expect(reopened.fixedTasks.isEmpty)
            let empty = PlannerStore(repository: repository)
            #expect(empty.fixedTasks.isEmpty)
            empty.stepDay(1)
            #expect(empty.tasks.isEmpty)
        }
    }

    @Test func globalEditsPreservePastCompletedAndDaySpecificPlans() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let today = DayPlan.dayKey(store.selectedDate)
            let originalToday = try #require(store.tasks.first { $0.title == "저녁시간" })
            store.stepDay(-1)
            let pastKey = DayPlan.dayKey(store.selectedDate)
            let past = store.tasks
            store.stepDay(2)
            var customized = try #require(store.tasks.first { $0.title == "저녁시간" })
            customized.startMinute = 1140
            #expect(store.upsert(customized))
            customized.fixedTaskID = nil
            let customKey = DayPlan.dayKey(store.selectedDate)
            store.stepDay(1)
            let completed = try #require(store.tasks.first { $0.title == "저녁시간" })
            store.toggle(completed)
            let completedKey = DayPlan.dayKey(store.selectedDate)
            let completedPlan = store.tasks
            var dinner = try #require(store.fixedTasks.first { $0.title == "저녁시간" })
            dinner.title = "저녁 식사"
            dinner.startMinute = 1110
            #expect(store.upsertFixedTask(dinner))
            #expect(store.data.days[pastKey] == past)
            #expect(store.data.days[customKey]?.first { $0.id == customized.id } == customized)
            #expect(store.data.days[completedKey] == completedPlan)
            let updated = try #require(store.data.days[today]?.first { $0.id == originalToday.id })
            #expect(updated.title == dinner.title)
            #expect(updated.startMinute == 1110)
            store.stepDay(1)
            #expect(store.tasks.first { $0.fixedTaskID == dinner.id }?.startMinute == 1110)
        }
    }

    @Test func daySpecificDeletionsAndUnscheduledOverridesAreNotRecreated() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let lunch = try #require(store.tasks.first { $0.title == "점심시간" })
            let dinner = try #require(store.tasks.first { $0.title == "저녁시간" })
            store.remove(lunch)
            #expect(store.returnToUnscheduled(dinner.id))
            var fixedLunch = try #require(store.fixedTasks.first { $0.title == "점심시간" })
            #expect(store.setFixedTaskEnabled(fixedLunch, false))
            fixedLunch.title = "점심 식사"
            #expect(store.upsertFixedTask(fixedLunch))
            #expect(store.tasks.count == 1)
            #expect(store.tasks.first?.id == dinner.id)
            #expect(store.tasks.first?.startMinute == nil)
            #expect(store.tasks.first?.fixedTaskID == nil)
            store.stepDay(1)
            #expect(store.tasks.count == 2)
            #expect(store.tasks.contains { $0.title == "점심 식사" })
        }
    }

    @Test func legacyMealMigrationHonorsDeletedAndCustomizedMeals() throws {
        try withRepository { repository in
            let day = DayPlan.dayKey(.now)
            let dinner = DayTask(title: "저녁", duration: 60, kind: .life, startMinute: 1050)
            let legacy = PlannerData(days: [day: [dinner]], mealDefaultDays: [day])
            try repository.save(legacy)
            let store = PlannerStore(repository: repository)
            #expect(store.fixedTasks.count == 2)
            #expect(store.tasks.count == 1)
            #expect(store.tasks.first?.id == dinner.id)
            #expect(store.tasks.first?.title == dinner.title)
            #expect(store.tasks.first?.startMinute == dinner.startMinute)
            #expect(store.tasks.first?.fixedTaskID != nil)
            let before = store.data
            let fixedDinner = try #require(store.fixedTasks.first { $0.title == "저녁시간" })
            #expect(store.upsertFixedTask(fixedDinner))
            #expect(store.data == before)
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.data == before)
        }
    }

    @Test func configurationConflictsAreRejectedAndDailyConflictsKeepExistingTimes() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let before = store.data
            #expect(!store.upsertFixedTask(FixedTask(title: "겹치는 고정 일", startMinute: 720)))
            #expect(store.data == before)
            store.message = nil
            let meeting = DayTask(title: "기존 회의", duration: 30, kind: .work, startMinute: 660)
            #expect(store.upsert(meeting))
            var lunch = try #require(store.fixedTasks.first { $0.title == "점심시간" })
            lunch.startMinute = 660
            #expect(store.upsertFixedTask(lunch))
            #expect(store.tasks.first { $0.fixedTaskID == lunch.id }?.startMinute == 690)
            #expect(store.tasks.first { $0.id == meeting.id } == meeting)
            store.stepDay(1)
            #expect(store.tasks.first { $0.fixedTaskID == lunch.id }?.startMinute == 660)
        }
    }

    @Test func disabledOverlappingTasksCanBeSavedButCannotBeEnabled() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let fixed = FixedTask(title: "다른 점심", startMinute: 720, isEnabled: false)
            #expect(store.upsertFixedTask(fixed))
            let before = store.data
            #expect(!store.setFixedTaskEnabled(fixed, true))
            #expect(store.data == before)
            #expect(store.fixedTasks.first { $0.id == fixed.id }?.isEnabled == false)
        }
    }

    @Test func untimedFixedTasksCanBeAssignedATimeLater() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            var fixed = FixedTask(title: "매일 확인", duration: 15, kind: .work, startMinute: nil)
            #expect(store.upsertFixedTask(fixed))
            #expect(store.unscheduled.first?.fixedTaskID == fixed.id)
            fixed.startMinute = 540
            #expect(store.upsertFixedTask(fixed))
            #expect(store.unscheduled.isEmpty)
            #expect(store.scheduled.first?.startMinute == 540)
        }
    }

    @Test func failedSavingDoesNotPublishPartialConfigurationOrDailyChanges() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository)
            let before = store.data
            try FileManager.default.removeItem(at: repository.url)
            try FileManager.default.createDirectory(at: repository.url, withIntermediateDirectories: true)
            #expect(!store.upsertFixedTask(FixedTask(title: "저장 실패", duration: 15, startMinute: 1260)))
            #expect(store.data == before)
            #expect(store.message != nil)
        }
    }
}
