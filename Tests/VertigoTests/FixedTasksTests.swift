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

    @Test func managementAddsEditsChangesWeekdaysAndDeletesPersistedTasks() throws {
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
            let twoDaysLater = try #require(Calendar.current.date(byAdding: .day, value: 2, to: store.selectedDate))
            fixed.weekdays = [try #require(DayPlan.weekday(for: DayPlan.dayKey(twoDaysLater)))]
            #expect(store.upsertFixedTask(fixed))
            #expect(store.tasks.isEmpty)
            store.stepDay(1)
            #expect(store.tasks.isEmpty)
            fixed.weekdays = Weekday.everyDay
            #expect(store.upsertFixedTask(fixed))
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

    @Test func globalEditsUpdateCompletedTasksAndPreservePastAndDaySpecificPlans() throws {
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
            var dinner = try #require(store.fixedTasks.first { $0.title == "저녁시간" })
            dinner.title = "저녁 식사"
            dinner.startMinute = 1110
            #expect(store.upsertFixedTask(dinner))
            #expect(store.data.days[pastKey] == past)
            #expect(store.data.days[customKey]?.first { $0.id == customized.id } == customized)
            var updatedCompleted = dinner.instance(id: completed.id)
            updatedCompleted.isComplete = true
            #expect(store.data.days[completedKey]?.first { $0.id == completed.id } == updatedCompleted)
            let updated = try #require(store.data.days[today]?.first { $0.id == originalToday.id })
            #expect(updated.title == dinner.title)
            #expect(updated.startMinute == 1110)
            store.stepDay(1)
            #expect(store.tasks.first { $0.fixedTaskID == dinner.id }?.startMinute == 1110)
        }
    }

    @Test func completedFixedTaskEditsRetainCompletionAndIdentityAcrossRelaunches() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            var fixed = FixedTask(title: "반복 일정", duration: 30, startMinute: 540)
            #expect(store.upsertFixedTask(fixed))
            let original = try #require(store.tasks.first)
            store.toggle(original)
            fixed.title = "수정한 반복 일정"
            fixed.startMinute = 600
            fixed.duration = 45
            fixed.kind = .work
            #expect(store.upsertFixedTask(fixed))
            var expected = fixed.instance(id: original.id)
            expected.isComplete = true
            #expect(store.tasks == [expected])
            #expect(store.completed == 1)
            #expect(store.scheduledMinutes == 45)
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.tasks == [expected])
            fixed.startMinute = nil
            #expect(reopened.upsertFixedTask(fixed))
            expected.startMinute = nil
            #expect(reopened.tasks == [expected])
            #expect(reopened.completed == 1)
            #expect(reopened.scheduledMinutes == 0)
            #expect(PlannerStore(repository: repository).tasks == [expected])
        }
    }

    @Test func reopeningRepairsStaleCompletedSchedulesAndPreservesConflictsPastAndOverrides() throws {
        try withRepository { repository in
            let today = Calendar.current.startOfDay(for: .now)
            func key(_ offset: Int) throws -> String {
                DayPlan.dayKey(try #require(Calendar.current.date(byAdding: .day, value: offset, to: today)))
            }
            let original = FixedTask(title: "이전 일정", duration: 30, startMinute: 540)
            var fixed = original
            fixed.title = "변경한 일정"
            fixed.startMinute = 600
            fixed.duration = 45
            var completed = original.instance()
            completed.isComplete = true
            var past = completed
            past.id = UUID()
            var conflicting = completed
            conflicting.id = UUID()
            var custom = completed
            custom.id = UUID()
            custom.fixedTaskID = nil
            custom.startMinute = 720
            let meeting = DayTask(title: "기존 일정", duration: 30, kind: .work, startMinute: 600)
            let pastKey = try key(-1), todayKey = try key(0), conflictKey = try key(1), customKey = try key(2)
            let days = [pastKey: [past], todayKey: [completed], conflictKey: [conflicting, meeting], customKey: [custom]]
            try repository.save(PlannerData(days: days, fixedTasks: [fixed],
                                           fixedTaskDays: Dictionary(uniqueKeysWithValues: days.keys.map { ($0, [fixed.id]) })))
            let store = PlannerStore(repository: repository)
            var expected = fixed.instance(id: completed.id)
            expected.isComplete = true
            #expect(store.tasks == [expected])
            #expect(store.data.days[pastKey] == [past])
            #expect(store.data.days[conflictKey] == [conflicting, meeting])
            #expect(store.data.days[customKey] == [custom])
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.data == store.data)
        }
    }

    @Test func removingATemplatePreservesCompletedRecordsAndRemovesPendingInstances() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let fixed = FixedTask(title: "반복 일정", startMinute: 540)
            #expect(store.upsertFixedTask(fixed))
            store.toggle(try #require(store.tasks.first))
            let todayKey = DayPlan.dayKey(store.selectedDate)
            let completed = store.tasks
            store.stepDay(1)
            #expect(store.tasks.count == 1)
            #expect(store.removeFixedTask(fixed))
            #expect(store.tasks.isEmpty)
            #expect(store.data.days[todayKey] == completed)
            #expect(PlannerStore(repository: repository).tasks == completed)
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
            let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: store.selectedDate))
            fixedLunch.weekdays = [try #require(DayPlan.weekday(for: DayPlan.dayKey(tomorrow)))]
            #expect(store.upsertFixedTask(fixedLunch))
            fixedLunch.title = "점심 식사"
            fixedLunch.weekdays = Weekday.everyDay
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
            let pastKey = DayPlan.dayKey(try #require(Calendar.current.date(byAdding: .day, value: -1, to: .now)))
            let dinner = DayTask(title: "저녁", duration: 60, kind: .life, startMinute: 1050)
            let pastDinner = DayTask(title: "저녁", duration: 60, kind: .life, isComplete: true, startMinute: 1050)
            let legacy = PlannerData(days: [day: [dinner], pastKey: [pastDinner]], mealDefaultDays: [day, pastKey])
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
            var expectedPast = pastDinner
            expectedPast.fixedTaskID = fixedDinner.id
            #expect(store.data.days[pastKey] == [expectedPast])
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

    @Test func identicalTimesAreAllowedOnlyOnSeparateWeekdays() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let monday = FixedTask(title: "월요일 회의", startMinute: 540, weekdays: [.monday])
            var tuesday = FixedTask(title: "화요일 회의", startMinute: 540, weekdays: [.tuesday])
            #expect(store.upsertFixedTask(monday))
            #expect(store.upsertFixedTask(tuesday))
            let before = store.data
            tuesday.weekdays.insert(.monday)
            #expect(!store.upsertFixedTask(tuesday))
            #expect(store.data == before)
            #expect(store.message == PlanError.overlap(monday.title).localizedDescription)
            tuesday.weekdays = []
            #expect(!store.upsertFixedTask(tuesday))
            #expect(store.message == PlanError.invalidWeekdays.localizedDescription)
            #expect(store.data == before)
        }
    }

    @Test func selectedWeekdaysRepeatAcrossWeeksAndRelaunches() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let fixed = FixedTask(title: "운동", duration: 45, startMinute: 540,
                                  weekdays: [.monday, .wednesday, .friday])
            #expect(store.upsertFixedTask(fixed))
            for _ in 0..<14 {
                store.stepDay(1)
                let weekday = try #require(Weekday(rawValue: Calendar.current.component(.weekday, from: store.selectedDate)))
                #expect(store.tasks.count == (fixed.weekdays.contains(weekday) ? 1 : 0))
                #expect(store.tasks.allSatisfy { $0.fixedTaskID == fixed.id && $0.startMinute == 540 })
            }
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.fixedTasks == [fixed])
            #expect(reopened.data.days == store.data.days)
            #expect(fixed.recurrenceLabel == "월 · 수 · 금")
        }
    }

    @Test func weekdayChangesKeepCompletedPastAndDaySpecificExceptions() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            var fixed = FixedTask(title: "일일 확인", startMinute: 540)
            #expect(store.upsertFixedTask(fixed))
            let completed = try #require(store.tasks.first)
            store.toggle(completed)
            let today = DayPlan.dayKey(store.selectedDate)
            let completedPlan = store.tasks
            store.stepDay(-1)
            let pastKey = DayPlan.dayKey(store.selectedDate)
            let past = store.tasks
            store.stepDay(2)
            var custom = try #require(store.tasks.first)
            custom.startMinute = 600
            #expect(store.upsert(custom))
            let customKey = DayPlan.dayKey(store.selectedDate)
            let customPlan = store.tasks
            store.stepDay(1)
            store.remove(try #require(store.tasks.first))
            let deletedKey = DayPlan.dayKey(store.selectedDate)
            store.stepDay(1)
            let removedKey = DayPlan.dayKey(store.selectedDate)
            store.stepDay(1)
            let retainedKey = DayPlan.dayKey(store.selectedDate)
            let retained = store.tasks
            fixed.weekdays = [try #require(DayPlan.weekday(for: retainedKey))]
            #expect(store.upsertFixedTask(fixed))
            #expect(store.data.days[today] == completedPlan)
            #expect(store.data.days[pastKey] == past)
            #expect(store.data.days[customKey] == customPlan)
            #expect(store.data.days[deletedKey]?.isEmpty == true)
            #expect(store.data.days[removedKey]?.isEmpty == true)
            #expect(store.data.days[retainedKey] == retained)
            fixed.weekdays = Weekday.everyDay
            #expect(store.upsertFixedTask(fixed))
            #expect(store.data.days[removedKey]?.count == 1)
            #expect(store.data.days[deletedKey]?.isEmpty == true)
            #expect(store.data.days[customKey] == customPlan)
            #expect(store.data.days[today] == completedPlan)
            #expect(store.data.days[pastKey] == past)
        }
    }

    @Test func legacyRepeatSwitchMigratesWithoutReactivatingPausedTasks() throws {
        for enabled in [true, false] {
            try withRepository { repository in
                let original = FixedTask(title: "기존 고정 할 일", startMinute: 540)
                var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
                object.removeValue(forKey: "weekdays")
                object["isEnabled"] = enabled
                let migrated = try JSONDecoder().decode(FixedTask.self, from: JSONSerialization.data(withJSONObject: object))
                #expect(migrated.weekdays == (enabled ? Weekday.everyDay : []))
                try repository.save(PlannerData(fixedTasks: [migrated]))
                let store = PlannerStore(repository: repository)
                #expect(store.tasks.count == (enabled ? 1 : 0))
                let reopened = PlannerStore(repository: repository)
                #expect(reopened.fixedTasks == [migrated])
                let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(migrated)) as? [String: Any])
                #expect(encoded["isEnabled"] == nil)
                #expect(encoded["weekdays"] != nil)
            }
        }
    }

    @Test func weekdayUsesTheLocalCalendarAndHandlesSunday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        #expect(DayPlan.weekday(for: "2026-11-09", calendar: calendar) == .monday)
        #expect(DayPlan.weekday(for: "2026-11-14", calendar: calendar) == .saturday)
        #expect(DayPlan.weekday(for: "2026-11-15", calendar: calendar) == .sunday)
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
