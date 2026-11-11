import Foundation
import Testing
@testable import Vertigo

@MainActor
struct CategoriesTests {
    private func withRepository(_ run: (PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(PlanRepository(url: folder.appendingPathComponent("plans.json")))
    }

    @Test func legacyCategoryIdentifiersAndPlansStayIntact() throws {
        try withRepository { repository in
            let day = DayPlan.dayKey(.now)
            let tasks = [DayTask(title: "기존 집중", kind: .focus, isComplete: true, startMinute: 540),
                         DayTask(title: "기존 업무", kind: .work), DayTask(title: "기존 일상", kind: .life)]
            let legacy = PlannerData(days: [day: tasks], fixedTasks: [])
            var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
            json.removeValue(forKey: "categories")
            try FileManager.default.createDirectory(at: repository.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json).write(to: repository.url)
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.categories == TaskCategory.defaults)
            #expect(store.tasks == tasks)
            for task in tasks {
                let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(task)) as? [String: Any])
                #expect(encoded["kind"] as? String == task.kind.rawValue)
            }
        }
    }

    @Test func categoryCustomizationPersistsWithoutRewritingTaskIdentityOrSchedule() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            var category = TaskCategory(title: " 운동 ", symbol: .exercise, colorHex: "d38231")
            #expect(store.upsertCategory(category))
            category.title = "운동"
            category.colorHex = "#D38231"
            #expect(store.category(for: category.id) == category)
            let task = DayTask(title: "산책", kind: category.id, isComplete: true, startMinute: 540)
            #expect(store.upsert(task))
            #expect(store.upsertFixedTask(FixedTask(title: "반복 운동", kind: category.id, startMinute: 600)))
            let plans = store.data.days
            let fixed = store.fixedTasks
            category.title = "건강"
            category.symbol = .heart
            category.colorHex = "#139BA5"
            #expect(store.upsertCategory(category))
            #expect(store.data.days == plans)
            #expect(store.fixedTasks == fixed)
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.category(for: category.id) == category)
            #expect(reopened.tasks.first { $0.id == task.id } == task)
            #expect(reopened.fixedTasks.first?.kind == category.id)
        }
    }

    @Test func deletingAUsedCategoryReassignsEveryRecordWithoutChangingItsOtherFields() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let category = TaskCategory(title: "운동", symbol: .exercise, colorHex: "#139BA5")
            #expect(store.upsertCategory(category))
            let fixed = FixedTask(title: "매일 운동", kind: category.id, startMinute: 540)
            #expect(store.upsertFixedTask(fixed))
            store.toggle(try #require(store.tasks.first))
            store.stepDay(-1)
            let pastKey = DayPlan.dayKey(store.selectedDate)
            store.stepDay(2)
            var override = try #require(store.tasks.first)
            override.startMinute = 600
            #expect(store.upsert(override))
            let before = store.data
            let usage = store.categoryUsage(category.id)
            #expect(usage.tasks == 3)
            #expect(usage.fixedTasks == 1)
            #expect(store.removeCategory(category.id, replacingWith: .work))
            for (day, tasks) in before.days {
                let saved = try #require(store.data.days[day])
                #expect(saved.count == tasks.count)
                for task in tasks {
                    var expected = task
                    if expected.kind == category.id { expected.kind = .work }
                    #expect(saved.first { $0.id == task.id } == expected)
                }
            }
            #expect(store.data.days[pastKey]?.first?.kind == .work)
            #expect(store.data.fixedTaskDays == before.fixedTaskDays)
            var expectedFixed = fixed
            expectedFixed.kind = .work
            #expect(store.fixedTasks == [expectedFixed])
            #expect(!store.categories.contains { $0.id == category.id })
            store.stepDay(1)
            #expect(store.tasks.first?.kind == .work)
            #expect(store.tasks.first?.fixedTaskID == fixed.id)
            let reopened = PlannerStore(repository: repository)
            #expect(!reopened.categories.contains { $0.id == category.id })
            #expect(reopened.data.days == store.data.days)
        }
    }

    @Test func lastCategoryAndInvalidReplacementAreProtectedAndExamplesUseRemainingCategories() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let before = store.data
            #expect(!store.removeCategory(.focus, replacingWith: .focus))
            #expect(!store.removeCategory(.focus, replacingWith: TaskKind(rawValue: "missing")))
            #expect(store.data == before)
            #expect(store.removeCategory(.focus, replacingWith: .work))
            #expect(store.removeCategory(.work, replacingWith: .life))
            #expect(!store.removeCategory(.life, replacingWith: .focus))
            #expect(store.categories.map(\.id) == [.life])
            #expect(!store.upsert(DayTask(title: "삭제된 분류", kind: .focus)))
            #expect(!store.upsertFixedTask(FixedTask(title: "삭제된 분류", kind: .work)))
            store.addExamples()
            #expect(store.tasks.count == 5)
            #expect(store.tasks.allSatisfy { $0.kind == .life })
        }
    }

    @Test func invalidCategoryEditsNeverChangeSavedData() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            let before = store.data
            let invalid = [TaskCategory(title: "  "), TaskCategory(title: " 집중 "),
                           TaskCategory(title: "운동", colorHex: "#GG1234"),
                           TaskCategory(title: "운동", colorHex: "##123456")]
            for category in invalid {
                #expect(!store.upsertCategory(category))
                #expect(store.data == before)
                let saved = try repository.load()
                #expect(saved == before)
            }
            #expect(store.upsertCategory(TaskCategory(title: "Health")))
            #expect(!store.upsertCategory(TaskCategory(title: "health")))
        }
    }

    @Test func missingCategoryMetadataIsRecoveredWithoutDroppingTasks() throws {
        try withRepository { repository in
            let kind = TaskKind(rawValue: "custom-existing-id")
            let task = DayTask(title: "기존 사용자 분류", kind: kind, isComplete: true)
            let day = DayPlan.dayKey(.now)
            try repository.save(PlannerData(days: [day: [task]], fixedTasks: [], categories: [TaskCategory.defaults[2]]))
            let store = PlannerStore(repository: repository)
            #expect(store.tasks == [task])
            #expect(store.category(for: kind).id == kind)
            var recovered = store.category(for: kind)
            recovered.title = "복구한 분류"
            #expect(store.upsertCategory(recovered))
            let reopened = PlannerStore(repository: repository)
            #expect(reopened.categories.count == 2)
            #expect(reopened.category(for: kind).title == recovered.title)
            #expect(reopened.tasks == [task])
        }
    }

    @Test func failedCategoryWritesNeverPublishPartialReassignments() throws {
        try withRepository { repository in
            let store = PlannerStore(repository: repository, defaultMeals: [])
            #expect(store.upsert(DayTask(title: "보존할 일", kind: .focus)))
            let before = store.data
            try FileManager.default.removeItem(at: repository.url)
            try FileManager.default.createDirectory(at: repository.url, withIntermediateDirectories: true)
            #expect(!store.removeCategory(.focus, replacingWith: .work))
            #expect(store.data == before)
            #expect(!store.upsertCategory(TaskCategory(title: "저장 실패")))
            #expect(store.data == before)
            #expect(store.message != nil)
        }
    }

    @Test func legacyEmojiCategoriesAdoptSymbolsWithoutChangingNamesColorsOrReferences() throws {
        let symbols: [CategorySymbol] = [.target, .briefcase, .leaf, .tag]
        for (index, id) in ["focus", "work", "life", "custom-existing-id"].enumerated() {
            let legacy: [String: String] = ["id": id, "title": "내 분류", "emoji": "🎯", "colorHex": "#139BA5"]
            let category = try JSONDecoder().decode(TaskCategory.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(category.id.rawValue == id)
            #expect(category.title == "내 분류")
            #expect(category.colorHex == "#139BA5")
            #expect(category.symbol == symbols[index])
            let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(category)) as? [String: String])
            #expect(encoded["symbol"] == symbols[index].rawValue)
            #expect(encoded["emoji"] == nil)
        }
    }

    @Test func unknownSavedSymbolsFallBackWithoutLosingTheCategory() throws {
        let saved = Data(##"{"id":"custom-existing-id","title":"기존 분류","symbol":"unavailable-symbol","colorHex":"#3D66D1"}"##.utf8)
        let category = try JSONDecoder().decode(TaskCategory.self, from: saved)
        #expect(category.id.rawValue == "custom-existing-id")
        #expect(category.title == "기존 분류")
        #expect(category.symbol == .tag)
        #expect(category.colorHex == "#3D66D1")
    }

    @Test func rgbColorsAreNormalizedAndValidated() {
        #expect(TaskCategory.normalizedColor(" 8c5cad ") == "#8C5CAD")
        #expect(TaskCategory.normalizedColor("#139BA5") == "#139BA5")
        #expect(TaskCategory.normalizedColor("#12345") == nil)
    }
}
