import Foundation
import Testing
@testable import Vertigo

struct PlanTests {
    @Test func overlapRejectsAndAdjacentBlocksAreAllowed() throws {
        let first = DayTask(title: "집중", duration: 60, startMinute: 540)
        let adjacent = DayTask(title: "다음 일", duration: 30, startMinute: 600)
        try DayPlan.validate(adjacent, among: [first])
        let overlapping = DayTask(title: "겹치는 일", duration: 30, startMinute: 585)
        #expect(throws: PlanError.overlap("집중")) { try DayPlan.validate(overlapping, among: [first]) }
        let enclosing = DayTask(title: "긴 일", duration: 120, startMinute: 510)
        #expect(throws: PlanError.overlap("집중")) { try DayPlan.validate(enclosing, among: [first]) }
    }

    @Test func movingIgnoresItsOwnPreviousPosition() throws {
        let original = DayTask(title: "집중", duration: 60, startMinute: 540)
        var moved = original
        moved.startMinute = 555
        try DayPlan.validate(moved, among: [original])
    }

    @Test func placementPreviewSnapsAndKeepsWholeDurationInsideDay() {
        let task = DayTask(title: "집중", duration: 90)
        #expect(DayPlan.placement(task, near: 548, among: []).task.startMinute == 555)
        let midnight = DayPlan.placement(task, near: -30, among: [])
        #expect(midnight.task.startMinute == 0)
        #expect(midnight.isValid)
        let late = DayPlan.placement(task, near: 1440, among: [])
        #expect(late.task.startMinute == 1350)
        #expect(late.task.endMinute == 1440)
        #expect(late.isValid)
    }

    @Test func placementPreviewAndSavedValidationAgreeOnConflicts() throws {
        let first = DayTask(title: "기존 일정", duration: 60, startMinute: 540)
        let task = DayTask(title: "옮길 일", duration: 30)
        // Nearby free time must not pull the preview away from the pointer.
        for (pointer, start) in [(550.0, 555), (580.0, 585), (555.0, 555)] {
            let blocked = DayPlan.placement(task, near: pointer, among: [first])
            #expect(blocked.task.startMinute == start)
            #expect(!blocked.isValid)
            #expect(throws: PlanError.overlap("기존 일정")) { try DayPlan.validate(blocked.task, among: [first]) }
        }
        let wall = DayTask(title: "긴 일정", duration: 720, startMinute: 360)
        let blocked = DayPlan.placement(task, near: 720, among: [wall])
        #expect(blocked.task.startMinute == 720)
        #expect(!blocked.isValid)
        #expect(throws: PlanError.overlap("긴 일정")) { try DayPlan.validate(blocked.task, among: [wall]) }
        let adjacent = DayPlan.placement(task, near: 600, among: [first])
        #expect(adjacent.isValid)
        try DayPlan.validate(adjacent.task, among: [first])
        #expect(DayPlan.placement(first, near: 555, among: [first]).isValid)
    }

    @Test func movingBlockKeepsTheGrabbedPointUnderThePointer() {
        let task = DayTask(title: "배치된 일", duration: 90, startMinute: 540)
        let unchanged = DayPlan.placement(task, near: 585, grabOffset: 45, among: [task])
        #expect(unchanged.task.startMinute == 540)
        let moved = DayPlan.placement(task, near: 645, grabOffset: 45, among: [task])
        #expect(moved.task.startMinute == 600)
        #expect(moved.task.duration == 90)
        #expect(moved.isValid)
    }

    @Test func occupiedSlotsKeepTheProposedTimeAtDayEdgesAndBetweenNeighbors() {
        let morning = DayTask(title: "새벽 일정", duration: 60, startMinute: 0)
        let task = DayTask(title: "옮길 일", duration: 30)
        let early = DayPlan.placement(task, near: 10, among: [morning])
        #expect(early.task.startMinute == 15)
        #expect(!early.isValid)
        let evening = DayTask(title: "밤 일정", duration: 60, startMinute: 1380)
        let late = DayPlan.placement(task, near: 1430, among: [evening])
        #expect(late.task.startMinute == 1410)
        #expect(late.task.endMinute == 1440)
        #expect(!late.isValid)
        let first = DayTask(title: "앞 일정", duration: 60, startMinute: 540)
        let second = DayTask(title: "뒤 일정", duration: 60, startMinute: 600)
        let between = DayPlan.placement(task, near: 590, among: [first, second])
        #expect(between.task.startMinute == 585)
        #expect(!between.isValid)
    }

    @Test func resizingStopsAtTheNextBlockMidnightAndTwelveHours() {
        let first = DayTask(title: "앞 일정", duration: 60, startMinute: 540)
        let second = DayTask(title: "뒤 일정", duration: 30, startMinute: 660)
        let late = DayTask(title: "밤 일정", duration: 15, startMinute: 1380)
        let tasks = [first, second, late, DayTask(title: "미배치")]
        #expect(DayPlan.maxDuration(for: first, among: tasks) == 120)
        #expect(DayPlan.maxDuration(for: second, among: tasks) == 720)
        #expect(DayPlan.maxDuration(for: late, among: tasks) == 60)
        #expect(DayPlan.maxDuration(for: DayTask(title: "미배치"), among: tasks) == 720)
    }

    @Test func resizingTheStartKeepsTheEndAndStopsAtThePreviousBlock() throws {
        let previous = DayTask(title: "앞 일정", duration: 60, isComplete: true, startMinute: 480)
        let task = DayTask(title: "조절할 일정", duration: 90, kind: .work, startMinute: 600)
        let next = DayTask(title: "뒤 일정", duration: 30, startMinute: 720)
        let tasks = [previous, task, next, DayTask(title: "미배치")]
        for (wanted, expected) in [(637.0, 630), (638, 645), (585, 585), (300, 540), (900, 675)] {
            let resized = try #require(DayPlan.resizingStart(task, near: wanted, among: tasks))
            #expect(resized.startMinute == expected)
            #expect(resized.endMinute == task.endMinute)
            #expect(resized.id == task.id)
            #expect(resized.title == task.title)
            #expect(resized.kind == task.kind)
            try DayPlan.validate(resized, among: tasks)
        }
        #expect(DayPlan.resizingStart(DayTask(title: "미배치"), near: 600, among: tasks) == nil)
    }

    @Test func resizingTheStartRespectsMidnightAndDurationLimits() throws {
        let morning = DayTask(title: "새벽 일정", duration: 60, startMinute: 30)
        let night = DayTask(title: "자정까지", duration: 60, startMinute: 1380)
        for (task, wanted, expected) in [(morning, -300.0, 0), (morning, 300, 75),
                                          (night, 0, 720), (night, 2000, 1425)] {
            let resized = try #require(DayPlan.resizingStart(task, near: wanted, among: [task]))
            #expect(resized.startMinute == expected)
            #expect(resized.endMinute == task.endMinute)
            try DayPlan.validate(resized, among: [task])
        }
    }

    @Test func draggingAcrossEmptyTimeDrawsABlockBetweenItsNeighbors() throws {
        let first = DayTask(title: "앞 일정", duration: 60, startMinute: 540)
        let second = DayTask(title: "뒤 일정", duration: 60, startMinute: 720)
        let tasks = [first, second, DayTask(title: "미배치")]
        let down = try #require(DayPlan.creationRange(from: 617, to: 668, among: tasks))
        #expect(down.start == 615)
        #expect(down.duration == 45)
        let up = try #require(DayPlan.creationRange(from: 668, to: 617, among: tasks))
        #expect(up.start == 630)
        #expect(up.duration == 45)
        // The drawn block never crosses the blocks around it.
        let clipped = try #require(DayPlan.creationRange(from: 650, to: 900, among: tasks))
        #expect(clipped.start == 645)
        #expect(clipped.duration == 75)
        let above = try #require(DayPlan.creationRange(from: 650, to: 300, among: tasks))
        #expect(above.start == 600)
        #expect(above.duration == 45)
        // Movement that snaps to a nonzero duration can select the minimum quarter hour.
        let small = try #require(DayPlan.creationRange(from: 600, to: 608, among: tasks))
        #expect(small.start == 600)
        #expect(small.duration == 15)
        #expect(DayPlan.creationRange(from: 560, to: 700, among: tasks) == nil)
        let long = try #require(DayPlan.creationRange(from: 0, to: 1440, among: []))
        #expect(long.start == 0)
        #expect(long.duration == 720)
        let end = try #require(DayPlan.creationRange(from: 1439, to: 1431, among: []))
        #expect(end.start == 1425)
        #expect(end.duration == 15)
        // Every drawn block is one the editor can save as it is.
        for range in [down, up, clipped, above, small, end] {
            try DayPlan.validate(DayTask(title: "새 일", duration: range.duration, startMinute: range.start), among: tasks)
        }
        try DayPlan.validate(DayTask(title: "새 일", duration: long.duration, startMinute: long.start), among: [])
    }

    @Test func returningToTheDragOriginClearsTheCreationRange() throws {
        for anchor in [600.0, 617.0] {
            let down = try #require(DayPlan.creationRange(from: anchor, to: anchor + 60, among: []))
            #expect(down.duration == 60)
            #expect(DayPlan.creationRange(from: anchor, to: anchor + 0.1, among: []) == nil)
            #expect(DayPlan.creationRange(from: anchor, to: anchor, among: []) == nil)

            // Continuing past the origin can start a selection in the other direction.
            let up = try #require(DayPlan.creationRange(from: anchor, to: anchor - 60, among: []))
            #expect(up.duration == 60)
            #expect(DayPlan.creationRange(from: anchor, to: anchor - 0.1, among: []) == nil)
            #expect(DayPlan.creationRange(from: anchor, to: anchor, among: []) == nil)
        }
    }

    @Test func creationIgnoresMovementThatStillRoundsToZero() {
        for anchor in [0.0, 600.0, 617.0, 1439.0] {
            for offset in [-7.49, 0, 7.49] {
                #expect(DayPlan.creationRange(from: anchor, to: anchor + offset, among: []) == nil)
            }
        }
    }

    @Test func changingCreationDirectionKeepsASingleSnappedAnchor() throws {
        let origins: [(minute: Double, snapped: Int)] = [(617, 615), (623, 630)]
        let movements: [(offset: Double, duration: Int)] = [
            (60, 60), (15, 15), (8, 15), (0, 0), (-8, -15), (-15, -15), (-60, -60),
        ]
        for origin in origins {
            // Exercise both down-then-up and up-then-down paths through the same origin.
            for path in [movements, Array(movements.reversed())] {
                for movement in path {
                    let proposed = DayPlan.creationRange(from: origin.minute, to: origin.minute + movement.offset, among: [])
                    if movement.duration == 0 {
                        #expect(proposed == nil)
                        continue
                    }
                    let range = try #require(proposed)
                    #expect(range.duration == abs(movement.duration))
                    #expect(range.start == origin.snapped + min(0, movement.duration))
                    try DayPlan.validate(DayTask(title: "새 일", duration: range.duration, startMinute: range.start), among: [])
                }
            }
        }
    }

    @Test func creationClipsTheMovingEndWithoutMovingTheAnchor() throws {
        let tasks = [DayTask(title: "앞 일정", duration: 60, startMinute: 540),
                     DayTask(title: "뒤 일정", duration: 60, startMinute: 720)]
        let down = try #require(DayPlan.creationRange(from: 650, to: 900, among: tasks))
        #expect(down.start == 645)
        #expect(down.duration == 75)
        let up = try #require(DayPlan.creationRange(from: 650, to: 300, among: tasks))
        #expect(up.start == 600)
        #expect(up.duration == 45)
        #expect(up.start + up.duration == down.start)
        #expect(DayPlan.creationRange(from: 0, to: -30, among: []) == nil)
        #expect(DayPlan.creationRange(from: 1439, to: 2000, among: []) == nil)

        let longDown = try #require(DayPlan.creationRange(from: 617, to: 2000, among: []))
        #expect(longDown.start == 615)
        #expect(longDown.duration == 720)
        let longUp = try #require(DayPlan.creationRange(from: 1007, to: -1000, among: []))
        #expect(longUp.start == 285)
        #expect(longUp.duration == 720)
    }

    @Test func dayEdgesAndQuarterHourBoundaries() throws {
        try DayPlan.validate(DayTask(title: "자정", duration: 15, startMinute: 0), among: [])
        try DayPlan.validate(DayTask(title: "마지막", duration: 15, startMinute: 1425), among: [])
        for start in [-15, 1, 1440] {
            #expect(throws: PlanError.outsideDay) {
                try DayPlan.validate(DayTask(title: "범위 밖", duration: 15, startMinute: start), among: [])
            }
        }
        #expect(DayPlan.snapped(547) == 540)
        #expect(DayPlan.snapped(548) == 555)
        #expect(throws: PlanError.invalidTitle) { try DayPlan.validate(DayTask(title: "  \n"), among: []) }
        #expect(throws: PlanError.invalidDuration) { try DayPlan.validate(DayTask(title: "일", duration: 10), among: []) }
    }

    @Test func dayKeyUsesLocalCalendarAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let before = ISO8601DateFormatter().date(from: "2026-11-11T14:59:00Z")!
        let after = ISO8601DateFormatter().date(from: "2026-11-11T15:00:00Z")!
        #expect(DayPlan.dayKey(before, calendar: calendar) == "2026-11-11")
        #expect(DayPlan.dayKey(after, calendar: calendar) == "2026-11-12")
        #expect(DayPlan.minute(after, calendar: calendar) == 0)
    }

    @Test func persistenceRoundTripsDaysAndDoesNotSilentlyDiscardCorruption() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = PlanRepository(url: folder.appendingPathComponent("plans.json"))
        #expect(try repository.load() == PlannerData())
        let data = PlannerData(days: [
            "2026-11-11": [DayTask(title: "계획", duration: 45, kind: .work, isComplete: true, startMinute: 600)],
            "2026-11-12": [DayTask(title: "다음 날")],
        ])
        try repository.save(data)
        #expect(try repository.load() == data)
        try Data("broken".utf8).write(to: repository.url)
        #expect(throws: (any Error).self) { try repository.load() }
    }

    @Test @MainActor func scheduleFailureKeepsSavedPlanAndDatesStaySeparate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = PlanRepository(url: folder.appendingPathComponent("plans.json"))
        let store = PlannerStore(repository: repository, defaultMeals: [])
        let task = DayTask(title: "첫 일", duration: 60, startMinute: 540)
        #expect(store.upsert(task))
        let other = DayTask(title: "다른 일", duration: 30)
        #expect(store.upsert(other))
        #expect(!store.schedule(other.id, at: 555))
        #expect(store.tasks.last?.startMinute == nil)
        #expect(store.schedule(other.id, at: 600))
        #expect(store.schedule(other.id, at: nil))
        store.toggle(task)
        #expect(store.completed == 1)
        store.stepDay(1)
        #expect(store.tasks.isEmpty)
        store.stepDay(-1)
        #expect(store.tasks.count == 2)
        #expect(try repository.load() == store.data)
    }

    @Test @MainActor func failedLoadNeverOverwritesOriginalFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("plans.json")
        let broken = Data("broken".utf8)
        try broken.write(to: url)
        let store = PlannerStore(repository: PlanRepository(url: url), defaultMeals: [])
        #expect(store.message != nil)
        #expect(!store.upsert(DayTask(title: "새 일")))
        #expect(try Data(contentsOf: url) == broken)
    }

    @Test @MainActor func returningScheduledTaskMatchesTheReturnCardPositionAndPersists() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = PlanRepository(url: folder.appendingPathComponent("plans.json"))
        let store = PlannerStore(repository: repository, defaultMeals: [])
        let returning = DayTask(title: "되돌릴 일", duration: 45, kind: .work, startMinute: 540)
        let first = DayTask(title: "미배치 1")
        let remaining = DayTask(title: "유지할 일정", duration: 60, startMinute: 660)
        let second = DayTask(title: "미배치 2")
        let completed = DayTask(title: "완료한 일정", isComplete: true, startMinute: 780)
        for task in [returning, first, remaining, second, completed] { #expect(store.upsert(task)) }
        #expect(store.returnToUnscheduled(returning.id))
        #expect(store.unscheduled.map(\.id) == [first.id, second.id, returning.id])
        #expect(store.tasks.count == 5)
        #expect(store.unscheduled.last?.duration == 45)
        #expect(store.unscheduled.last?.kind == .work)
        #expect(store.scheduled.map(\.id) == [remaining.id])
        #expect(store.tasks.first { $0.id == completed.id } == completed)
        #expect(!store.returnToUnscheduled(completed.id))
        #expect(!store.returnToUnscheduled(returning.id))
        #expect(try repository.load() == store.data)
    }
}
