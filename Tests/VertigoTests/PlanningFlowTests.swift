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
