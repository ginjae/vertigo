import Foundation
import Testing
@testable import Vertigo

@MainActor
struct CalendarImportTests {
    private let calendar = Calendar.current
    private var today: DateInterval { calendar.dateInterval(of: .day, for: .now)! }
    private var yesterdayKey: String { DayPlan.dayKey(today.start.addingTimeInterval(-1)) }

    private func withStore(_ run: (PlannerStore, PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = PlanRepository(url: folder.appendingPathComponent("plans.json"))
        try run(PlannerStore(repository: repository, defaultMeals: []), repository)
    }

    private func meeting(_ title: String, _ start: Int, _ end: Int, allDay: Bool = false,
                         occurrence: Date? = nil) -> CalendarEvent {
        func time(_ minutes: Int) -> Date {
            if minutes < 0 { return today.start.addingTimeInterval(Double(minutes * 60)) }
            if minutes >= 1440 { return today.end.addingTimeInterval(Double((minutes - 1440) * 60)) }
            return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: today.start)!
        }
        return CalendarEvent(identifier: title, occurrence: occurrence, title: title, calendarName: "연구실",
                             startDate: time(start), endDate: time(end), allDay: allDay, day: today)!
    }

    @Test func calendarAndSelectedCarryOverCommitAndUndoTogether() throws {
        try withStore { (store, repository) throws in
            let left = DayTask(title: "어제 할 일", duration: 60, startMinute: 600)
            let keep = DayTask(title: "두고 갈 일")
            let done = DayTask(title: "끝낸 일", isComplete: true)
            store.stepDay(-1)
            for task in [left, keep, done] { #expect(store.upsert(task)) }
            store.stepDay(1)
            let original = store.data
            let undo = UndoManager()
            undo.groupsByEvent = false
            store.undoManager = undo
            let event = meeting("회의", 600, 645)
            let deadline = meeting("논문 제출", 0, 1440, allDay: true)
            #expect(store.importToday(events: [deadline, event], carryOverIDs: [left.id, done.id]))
            #expect(store.data.days[yesterdayKey] == [keep, done])
            #expect(store.scheduled.map(\.timeLabel) == ["10:00–10:45"])
            #expect(store.scheduled.first?.kind == .work)
            #expect(store.unscheduled.map(\.title) == ["논문 제출", "어제 할 일"])
            #expect(store.unscheduled.map(\.duration) == [30, 60])
            let imported = store.data
            #expect(try repository.load() == imported)
            undo.undo()
            #expect(store.data == original)
            #expect(!undo.canUndo)
            #expect(try repository.load() == original)
            undo.redo()
            #expect(store.data == imported)
            #expect(try repository.load() == imported)
        }
    }

    @Test func conflictsWithFixedAndSelectedEventsNeverOverwriteTheTimeline() throws {
        try withStore { store, _ in
            #expect(store.upsertFixedTask(FixedTask(title: "수업", duration: 60, startMinute: 600)))
            let first = meeting("첫 회의", 540, 585)
            let second = meeting("둘째 회의", 570, 600)
            let clash = meeting("미팅", 645, 675)
            let events = [clash, second, first]
            let all = store.calendarImports(events, selected: Set(events.map(\.id)))
            #expect(all.map(\.task?.startMinute) == [540, nil, nil])
            #expect(all[1].note?.contains("첫 회의") == true)
            #expect(all[2].note?.contains("수업") == true)
            let some = store.calendarImports(events, selected: [second.id, clash.id])
            #expect(some[1].task?.startMinute == 570)
            #expect(store.importToday(events: [clash, second], carryOverIDs: []))
            #expect(store.scheduled.map(\.title) == ["둘째 회의", "수업"])
            #expect(store.unscheduled.map(\.title) == ["미팅"])
            for task in store.tasks { try DayPlan.validate(task, among: store.tasks) }
        }
    }

    @Test func partialDaysAndIrregularTimesFitTheGrid() throws {
        try withStore { store, _ in
            let early = meeting("야간", -90, 7)
            let short = meeting("  ", 607, 612)
            let late = meeting("심야", 1438, 1470)
            let long = meeting("장시간 일정", 300, 1200)
            let events = [early, short, late, long]
            let rows = store.calendarImports(events, selected: Set(events.map(\.id)))
            #expect(rows.map(\.event.timeLabel) == ["00:00–00:07", "05:00–20:00", "10:07–10:12", "23:58–24:00"])
            #expect(rows.first?.note?.contains("00:00–00:15") == true)
            #expect(store.importToday(events: events, carryOverIDs: []))
            #expect(store.scheduled.map(\.timeLabel) == ["00:00–00:15", "10:00–10:15", "23:45–24:00"])
            #expect(store.scheduled[1].title == "제목 없는 일정")
            #expect(store.unscheduled.first?.duration == 720)
            for task in store.tasks { try DayPlan.validate(task, among: store.tasks) }
        }
    }

    @Test func occurrencesSurviveEditingPostponementAndReloadWithoutDuplicates() throws {
        try withStore { store, repository in
            let first = meeting("반복", 540, 570, occurrence: today.start)
            let second = meeting("반복", 660, 690, occurrence: today.start.addingTimeInterval(7200))
            let changed = meeting("반복", 780, 810, occurrence: today.start)
            #expect(first.id != second.id)
            #expect(first.id == changed.id)
            #expect(store.importToday(events: [first, first, second], carryOverIDs: []))
            #expect(store.tasks.count == 2)
            var edited = try #require(store.scheduled.first)
            edited.title = "내가 정한 이름"
            #expect(store.upsert(edited))
            #expect(store.duplicate(edited.id))
            #expect(store.unscheduled.first?.calendarEventID == nil)
            #expect(store.move(edited.id, byDays: 1))
            let reopened = PlannerStore(repository: repository)
            let preview = reopened.calendarImports([changed, second], selected: [])
            #expect(preview.count == 2)
            #expect(preview.allSatisfy { $0.task == nil })
            #expect(!reopened.importToday(events: [changed, second], carryOverIDs: []))
            #expect(reopened.data == store.data)
            let remaining = try #require(reopened.scheduled.first)
            #expect(reopened.remove(remaining))
            #expect(reopened.importToday(events: [second], carryOverIDs: []))
        }
    }

    @Test func onlyEventsIntersectingTodayCanBeImported() throws {
        try withStore { store, _ in
            let yesterday = calendar.dateInterval(of: .day, for: today.start.addingTimeInterval(-1))!
            func event(_ start: Date, _ end: Date, day: DateInterval) -> CalendarEvent? {
                CalendarEvent(identifier: "test", occurrence: nil, title: "일정", calendarName: "Google",
                              startDate: start, endDate: end, allDay: true, day: day)
            }
            #expect(event(yesterday.start, today.start, day: today) == nil)
            #expect(event(today.end, today.end.addingTimeInterval(60), day: today) == nil)
            #expect(event(today.start, today.start, day: today) == nil)
            let stale = try #require(event(yesterday.start, today.start, day: yesterday))
            #expect(!store.importToday(events: [stale], carryOverIDs: []))
            #expect(store.tasks.isEmpty)
            #expect(store.message != nil)
        }
    }

    @Test func deletedWorkCategoryFallsBackAndMatchingFixedTaskDoesNotClaimTheImport() throws {
        try withStore { store, _ in
            #expect(store.removeCategory(.work, replacingWith: .focus))
            let event = meeting("회의", 600, 630)
            #expect(store.importToday(events: [event], carryOverIDs: []))
            let imported = try #require(store.tasks.first)
            #expect(imported.kind == store.defaultCategory.id)
            #expect(store.upsertFixedTask(FixedTask(title: "회의", kind: imported.kind, startMinute: 600)))
            #expect(store.tasks == [imported])
        }
    }

    @Test func failedImportKeepsEverySourceAndTheUndoStackIntact() throws {
        try withStore { store, repository in
            let task = DayTask(title: "어제 할 일")
            store.stepDay(-1)
            #expect(store.upsert(task))
            store.stepDay(1)
            let undo = UndoManager()
            store.undoManager = undo
            let before = store.data
            try FileManager.default.removeItem(at: repository.url)
            try FileManager.default.createDirectory(at: repository.url, withIntermediateDirectories: true)
            let event = meeting("회의", 600, 630)
            #expect(!store.importToday(events: [event], carryOverIDs: [task.id]))
            #expect(store.data == before)
            #expect(store.message != nil)
            #expect(!undo.canUndo)
        }
    }
}
