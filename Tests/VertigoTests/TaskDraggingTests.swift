import Foundation
import Testing
@testable import Vertigo

@MainActor
struct TaskDraggingTests {
    private let source = CGRect(x: 16, y: 300, width: 294, height: 64)
    private let targets: [TaskDragRegion: CGRect] = [
        .timeline: CGRect(x: 330, y: -600, width: 770, height: 1920),
        .timelineViewport: CGRect(x: 330, y: 200, width: 770, height: 500),
        .listViewport: CGRect(x: 0, y: 280, width: 330, height: 420),
        .unscheduled: CGRect(x: 16, y: 290, width: 294, height: 90),
    ]
    private let card = CGRect(x: 16, y: 387, width: 294, height: 64)

    private func withStore(_ run: (PlannerStore, TaskDragState, PlanRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = PlanRepository(url: folder.appendingPathComponent("plans.json"))
        let store = PlannerStore(repository: repository, defaultMeals: [])
        let drag = TaskDragState()
        drag.updateFrames(targets, store: store)
        try run(store, drag, repository)
    }

    private func begin(_ task: DayTask, store: PlannerStore, drag: TaskDragState,
                       frame: CGRect? = nil, point: CGPoint? = nil, timeBlock: Bool = false) throws -> UUID {
        try #require(drag.begin(task, dayKey: DayPlan.dayKey(store.selectedDate), sourceFrame: frame ?? source,
                   at: point ?? CGPoint(x: 100, y: 320),
                   appearance: timeBlock ? .timeline(hovering: false, pointsPerMinute: drag.pointsPerMinute) : .list(hovering: false)))
    }

    @Test func dragStartsWithAPreviewAndPreservesTheExactGrabPoint() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "제목에서 끌기")
            #expect(store.upsert(task))
            _ = try begin(task, store: store, drag: drag, point: CGPoint(x: 250, y: 340))
            #expect(drag.previewFrame == source)
            drag.move(to: CGPoint(x: 700, y: 500), store: store)
            #expect(drag.previewFrame == source.offsetBy(dx: 450, dy: 160))
            #expect(drag.previewFrame!.minX + 234 == drag.location!.x)
            #expect(drag.previewFrame!.minY + 40 == drag.location!.y)
            #expect(store.unscheduled.map(\.id) == [task.id])
        }
    }

    @Test func leftToTimelineCommitsSynchronouslyAtTheShownTime() throws {
        try withStore { store, drag, repository in
            let task = DayTask(title: "배치할 일", duration: 45)
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            // The scrolled grid's y = -600, so y = 220 means 10:15.
            let point = CGPoint(x: 600, y: 220)
            drag.move(to: point, store: store)
            let preview = try #require(drag.placement)
            #expect(preview.task.startMinute == 615)
            #expect(preview.task.isCurrent(at: 615))
            #expect(!preview.task.isCurrent(at: 660))
            #expect(store.tasks.first?.startMinute == nil)
            #expect(drag.end(token, at: point, store: store))
            #expect(store.scheduled.first?.startMinute == 615)
            #expect(store.scheduled.first?.isCurrent(at: 615) == true)
            let saved = try repository.load()
            #expect(saved == store.data)
            #expect(drag.session == nil)
            #expect(drag.previewFrame == nil)
        }
    }

    @Test func returnOnlyRevealsOverTheSectionAndOnlyAcceptsTheDrawnCard() throws {
        try withStore { store, drag, repository in
            let task = DayTask(title: "되돌릴 일", startMinute: 540)
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            #expect(!drag.hoveringUnscheduled)
            drag.move(to: CGPoint(x: 100, y: 550), store: store)
            #expect(!drag.hoveringUnscheduled)
            drag.move(to: CGPoint(x: 100, y: 320), store: store)
            #expect(drag.hoveringUnscheduled)
            #expect(!drag.returningToList)
            // A card is added only after layout has measured what is actually visible.
            var expanded = targets
            expanded[.returnCard] = card
            drag.updateFrames(expanded, store: store)
            drag.move(to: CGPoint(x: 100, y: 410), store: store)
            #expect(drag.returningToList)
            #expect(drag.end(token, at: CGPoint(x: 100, y: 410), store: store))
            #expect(store.unscheduled.map(\.id) == [task.id])
            let saved = try repository.load()
            #expect(saved == store.data)
            #expect(!drag.hoveringUnscheduled)
            #expect(drag.frames[.returnCard] == nil)
        }
    }

    @Test func enteringTheFutureReturnCardDirectlyRevealsItBeforeAcceptingADrop() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "반환 칸 위치로 바로 끌기", startMinute: 540)
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            let point = CGPoint(x: 100, y: 410)
            #expect(!targets[.unscheduled]!.contains(point))
            #expect(drag.frames[.returnCard] == nil)

            drag.move(to: point, store: store)
            #expect(drag.hoveringUnscheduled)
            #expect(!drag.returningToList)
            #expect(store.tasks.first == task)

            var expanded = targets
            expanded[.unscheduled] = targets[.unscheduled]!.union(card)
            expanded[.returnCard] = card
            drag.updateFrames(expanded, store: store)
            #expect(drag.returningToList)
            #expect(drag.end(token, at: point, store: store))
            #expect(store.unscheduled.map(\.id) == [task.id])
        }
    }

    @Test func expectedReturnRegionStaysWithinOneCardAndTheVisibleList() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "반환 감지 경계", startMinute: 540)
            #expect(store.upsert(task))
            _ = try begin(task, store: store, drag: drag)
            drag.move(to: CGPoint(x: 100, y: 410), store: store)
            #expect(drag.hoveringUnscheduled)

            var expanded = targets
            expanded[.unscheduled] = targets[.unscheduled]!.union(card)
            expanded[.returnCard] = card
            drag.updateFrames(expanded, store: store)
            drag.move(to: CGPoint(x: 100, y: 490), store: store)
            #expect(!drag.hoveringUnscheduled)

            drag.updateFrames(targets, store: store)
            drag.move(to: CGPoint(x: 10, y: 410), store: store)
            #expect(!drag.hoveringUnscheduled)
            var clipped = targets
            clipped[.listViewport] = CGRect(x: 0, y: 280, width: 330, height: 100)
            drag.updateFrames(clipped, store: store)
            drag.move(to: CGPoint(x: 100, y: 410), store: store)
            #expect(!drag.hoveringUnscheduled)
        }
    }

    @Test func droppingInTheSectionOutsideTheDottedCardKeepsTheSchedule() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "점선 밖", startMinute: 540)
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            drag.move(to: CGPoint(x: 100, y: 320), store: store)
            var expanded = targets
            expanded[.returnCard] = card
            drag.updateFrames(expanded, store: store)
            #expect(!drag.end(token, at: CGPoint(x: 100, y: 320), store: store))
            #expect(store.tasks.first == task)
        }
    }

    @Test func invisibleOrRoundedCornerOfReturnCardCannotAcceptADrop() throws {
        for point in [CGPoint(x: 100, y: 410), CGPoint(x: card.minX, y: card.minY)] {
            try withStore { store, drag, _ in
                let task = DayTask(title: "그려진 점선만", startMinute: 540)
                #expect(store.upsert(task))
                let token = try begin(task, store: store, drag: drag)
                drag.move(to: CGPoint(x: 100, y: 320), store: store)
                if point.x == card.minX {
                    var expanded = targets
                    expanded[.returnCard] = card
                    drag.updateFrames(expanded, store: store)
                }
                #expect(!drag.end(token, at: point, store: store))
                #expect(store.tasks.first == task)
            }
        }
    }

    @Test func movingTimelineBlockUsesTheMouseDownOffsetWithoutAHoverEvent() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "시간 블록", duration: 90, startMinute: 600)
            #expect(store.upsert(task))
            let block = CGRect(x: 396, y: 200, width: 680, height: 117)
            let token = try begin(task, store: store, drag: drag, frame: block,
                              point: CGPoint(x: 500, y: 260), timeBlock: true)
            drag.move(to: CGPoint(x: 500, y: 340), store: store)
            #expect(drag.placement?.task.startMinute == 660)
            #expect(drag.previewFrame?.minY == 280)
            #expect(drag.end(token, at: CGPoint(x: 500, y: 340), store: store))
            #expect(store.scheduled.first?.startMinute == 660)
        }
    }

    @Test func sourceMovingDuringReturnLayoutDoesNotMoveTheGrabPoint() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "목록에서 반환", startMinute: 540)
            #expect(store.upsert(task))
            _ = try begin(task, store: store, drag: drag)
            drag.move(to: CGPoint(x: 100, y: 320), store: store)
            let before = drag.previewFrame
            var expanded = targets
            expanded[.returnCard] = card
            drag.updateFrames(expanded, store: store)
            #expect(drag.previewFrame == before)
        }
    }

    @Test func scrollingRecalculatesPlacementButClippedAreasCannotReceiveDrops() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "스크롤 좌표")
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            drag.move(to: CGPoint(x: 600, y: 220), store: store)
            #expect(drag.placement?.task.startMinute == 615)
            var scrolled = targets
            scrolled[.timeline] = targets[.timeline]!.offsetBy(dx: 0, dy: -80)
            drag.updateFrames(scrolled, store: store)
            #expect(drag.placement?.task.startMinute == 675)
            #expect(!drag.end(token, at: CGPoint(x: 600, y: 100), store: store))
            #expect(store.tasks.first == task)
        }
    }

    @Test func invalidOverlapOrTimeGutterCannotCommit() throws {
        for point in [CGPoint(x: 600, y: 220), CGPoint(x: 350, y: 220)] {
            try withStore { store, drag, repository in
                // Twelve hours leave no free time within reach of 10:15.
                let fixed = DayTask(title: "기존 일정", duration: 720, startMinute: 360)
                let task = DayTask(title: "옮길 일")
                #expect(store.upsert(fixed))
                #expect(store.upsert(task))
                let token = try begin(task, store: store, drag: drag)
                drag.move(to: point, store: store)
                #expect(drag.placement?.isValid != true)
                #expect(!drag.end(token, at: point, store: store))
                #expect(store.unscheduled.map(\.id) == [task.id])
                let saved = try repository.load()
                #expect(saved == store.data)
            }
        }
    }

    @Test func droppingOverABlockKeepsTheShownConflictAndDoesNotSave() throws {
        try withStore { store, drag, repository in
            let fixed = DayTask(title: "기존 일정", duration: 60, startMinute: 600)
            let task = DayTask(title: "옮길 일")
            #expect(store.upsert(fixed))
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            let before = store.data
            // y = 220 is 10:15, so the preview stays there despite free time at 11:00.
            let point = CGPoint(x: 600, y: 220)
            drag.move(to: point, store: store)
            #expect(drag.placement?.task.startMinute == 615)
            #expect(drag.placement?.isValid == false)
            #expect(!drag.end(token, at: point, store: store))
            #expect(store.data == before)
            #expect(try repository.load() == before)
        }
    }

    @Test func timelineDragFollowsOccupiedTimeThenRecoversAtFreeTime() throws {
        try withStore { store, drag, repository in
            let fixed = DayTask(title: "기존 일정", duration: 60, startMinute: 600)
            let task = DayTask(title: "옮길 일", duration: 30, startMinute: 690)
            #expect(store.upsert(fixed))
            #expect(store.upsert(task))
            let block = CGRect(x: 396, y: 320, width: 680, height: 38)
            let token = try begin(task, store: store, drag: drag, frame: block,
                                  point: CGPoint(x: 500, y: 340), timeBlock: true)
            let before = store.data
            drag.move(to: CGPoint(x: 600, y: 240), store: store)
            #expect(drag.placement?.task.startMinute == 615)
            #expect(drag.placement?.isValid == false)
            #expect(drag.previewFrame == block.offsetBy(dx: 100, dy: -100))
            #expect(store.data == before)

            let free = CGPoint(x: 600, y: 300)
            drag.move(to: free, store: store)
            #expect(drag.placement?.task.startMinute == 660)
            #expect(drag.placement?.isValid == true)
            #expect(drag.end(token, at: free, store: store))
            #expect(store.scheduled.first { $0.id == task.id }?.startMinute == 660)
            #expect(try repository.load() == store.data)
        }
    }

    @Test func trailingInsetCannotReceiveTimelineDrops() throws {
        for x: CGFloat in [1080, 1095] {
            try withStore { store, drag, repository in
                let task = DayTask(title: "오른쪽 여백으로 이동")
                #expect(store.upsert(task))
                let token = try begin(task, store: store, drag: drag)
                let point = CGPoint(x: x, y: 220)
                drag.move(to: point, store: store)
                #expect(drag.placement == nil)
                #expect(!drag.end(token, at: point, store: store))
                #expect(store.tasks == [task])
                #expect(try repository.load() == store.data)
            }
        }
        try withStore { store, drag, _ in
            let task = DayTask(title: "카드 오른쪽 끝으로 이동")
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            #expect(drag.end(token, at: CGPoint(x: 1076, y: 220), store: store))
            #expect(store.tasks.first?.startMinute == 615)
        }
    }

    @Test func zoomedTimelinePlacesByItsOwnScale() throws {
        try withStore { store, drag, _ in
            drag.pointsPerMinute = 64.0 / 60
            var zoomed = targets
            zoomed[.timeline] = CGRect(x: 330, y: -600, width: 770, height: 1536)
            drag.updateFrames(zoomed, store: store)
            let task = DayTask(title: "축소한 타임라인", duration: 60, startMinute: 600)
            #expect(store.upsert(task))
            // The block starts at y = 40 on screen; grabbing 32 points in is half an hour.
            let block = CGRect(x: 396, y: 40, width: 680, height: 62)
            let token = try begin(task, store: store, drag: drag, frame: block,
                                  point: CGPoint(x: 500, y: 72), timeBlock: true)
            drag.move(to: CGPoint(x: 500, y: 216), store: store)
            #expect(drag.placement?.task.startMinute == 735)
            #expect(drag.end(token, at: CGPoint(x: 500, y: 216), store: store))
            #expect(store.scheduled.first?.startMinute == 735)
        }
    }

    @Test func restingNearATimelineEdgeAsksItToScroll() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "가장자리로 끌기")
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            #expect(drag.autoScroll == 0)
            for (y, direction) in [(210.0, -1), (450.0, 0), (690.0, 1), (243.0, -1), (245.0, 0)] {
                drag.move(to: CGPoint(x: 600, y: y), store: store)
                #expect(drag.autoScroll == direction)
                #expect(drag.placement != nil)
            }
            drag.move(to: CGPoint(x: 600, y: 690), store: store)
            // Leaving the timeline, or ending the drag, stops the scrolling.
            drag.move(to: CGPoint(x: 100, y: 690), store: store)
            #expect(drag.autoScroll == 0)
            drag.move(to: CGPoint(x: 600, y: 690), store: store)
            #expect(drag.end(token, at: CGPoint(x: 600, y: 690), store: store))
            #expect(drag.autoScroll == 0)
        }
    }

    @Test func draggingAnUnplacedTaskPastAnotherRowReordersTheList() throws {
        try withStore { store, drag, repository in
            let tasks = ["첫째", "둘째", "셋째"].map { DayTask(title: $0) }
            for task in tasks { #expect(store.upsert(task)) }
            #expect(store.upsert(DayTask(title: "배치된 일", startMinute: 540)))
            var frames = targets
            frames[.unscheduled] = CGRect(x: 16, y: 290, width: 294, height: 140)
            drag.updateFrames(frames, store: store)
            @MainActor func measure() {
                // Rows are 36 points tall and 7 apart, below the section's header.
                let rows = store.unscheduled.enumerated().map { index, task in
                    (task.id, CGRect(x: 16, y: 310 + CGFloat(index) * 43, width: 294, height: 36))
                }
                drag.updateRowFrames(Dictionary(uniqueKeysWithValues: rows), store: store)
            }
            measure()

            // Past the middle of the second row, the first task lands in front of the third.
            var token = try begin(tasks[0], store: store, drag: drag)
            drag.move(to: CGPoint(x: 100, y: 380), store: store)
            #expect(drag.insertion == ListInsertion(before: tasks[2].id))
            #expect(!drag.hoveringUnscheduled)
            #expect(drag.end(token, at: CGPoint(x: 100, y: 380), store: store))
            #expect(store.unscheduled.map(\.id) == [tasks[1].id, tasks[0].id, tasks[2].id])
            #expect(drag.insertion == nil)
            measure()

            // Below every row is the end of the unplaced tasks, before placed ones in the saved order.
            token = try begin(tasks[1], store: store, drag: drag)
            drag.move(to: CGPoint(x: 100, y: 425), store: store)
            #expect(drag.insertion == ListInsertion(before: nil))
            #expect(drag.end(token, at: CGPoint(x: 100, y: 425), store: store))
            #expect(store.unscheduled.map(\.id) == [tasks[0].id, tasks[2].id, tasks[1].id])
            #expect(store.scheduled.count == 1)
            measure()

            // A drop where the task already sits, or outside the section, moves nothing.
            for point in [CGPoint(x: 100, y: 425), CGPoint(x: 100, y: 415), CGPoint(x: 100, y: 500), CGPoint(x: 10, y: 330)] {
                token = try begin(tasks[1], store: store, drag: drag)
                drag.move(to: point, store: store)
                #expect(drag.insertion == nil)
                #expect(!drag.end(token, at: point, store: store))
            }
            #expect(store.unscheduled.map(\.id) == [tasks[0].id, tasks[2].id, tasks[1].id])
            #expect(try repository.load() == store.data)
        }
    }

    @Test func cancelledOrPreviousSessionsCannotCommitOrClearTheNextDrag() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "취소와 재시도")
            #expect(store.upsert(task))
            let previous = try begin(task, store: store, drag: drag)
            drag.cancel(previous)
            #expect(!drag.end(previous, at: CGPoint(x: 600, y: 220), store: store))
            let current = try begin(task, store: store, drag: drag)
            drag.cancel(previous)
            #expect(!drag.end(previous, at: CGPoint(x: 600, y: 220), store: store))
            #expect(drag.session?.id == current)
            #expect(drag.end(current, at: CGPoint(x: 600, y: 220), store: store))
        }
    }

    @Test func completedTasksCannotStartDragsUntilCompletionIsUndone() throws {
        for startMinute: Int? in [nil, 540] {
            try withStore { store, drag, _ in
                let task = DayTask(title: "완료한 일", isComplete: true, startMinute: startMinute)
                #expect(store.upsert(task))
                for appearance in [TaskCardAppearance.list(hovering: true), .timeline(hovering: true, pointsPerMinute: drag.pointsPerMinute)] {
                    let token = drag.begin(task, dayKey: DayPlan.dayKey(store.selectedDate), sourceFrame: source,
                                           at: CGPoint(x: 100, y: 320), appearance: appearance)
                    #expect(token == nil)
                    drag.move(to: CGPoint(x: 600, y: 220), store: store)
                    #expect(drag.session == nil)
                    #expect(drag.previewFrame == nil)
                    #expect(drag.placement == nil)
                    #expect(!drag.hoveringUnscheduled)
                    #expect(store.tasks.first == task)
                }

                store.toggle(task)
                let active = try #require(store.tasks.first)
                let token = try begin(active, store: store, drag: drag)
                #expect(drag.end(token, at: CGPoint(x: 600, y: 220), store: store))
                #expect(store.scheduled.first?.startMinute == 615)
            }
        }
    }

    @Test func completingATaskDuringADragCancelsItsPreviewAndDrop() throws {
        try withStore { store, drag, _ in
            let task = DayTask(title: "도중에 완료", startMinute: 540)
            #expect(store.upsert(task))
            let token = try begin(task, store: store, drag: drag)
            let point = CGPoint(x: 600, y: 220)
            drag.move(to: point, store: store)
            #expect(drag.placement?.task.startMinute == 615)
            store.toggle(task)
            #expect(!drag.end(token, at: point, store: store))
            #expect(store.tasks.first?.isComplete == true)
            #expect(store.tasks.first?.startMinute == 540)
            #expect(drag.session == nil)
            #expect(drag.previewFrame == nil)
            #expect(drag.placement == nil)
        }
    }

    @Test func unscheduledAndDifferentDayTasksCannotReturn() throws {
        for task in [DayTask(title: "이미 미배치"),
                     DayTask(title: "다른 날짜", startMinute: 540)] {
            try withStore { store, drag, _ in
                #expect(store.upsert(task))
                let token = try begin(task, store: store, drag: drag)
                if task.title == "다른 날짜" { store.stepDay(1); #expect(store.upsert(task)) }
                drag.move(to: CGPoint(x: 100, y: 320), store: store)
                #expect(!drag.hoveringUnscheduled)
                #expect(!drag.end(token, at: CGPoint(x: 100, y: 320), store: store))
                #expect(store.tasks.first == task)
            }
        }
    }

    @Test func repeatedRoundTripsUseTheSamePointerPathAndSaveImmediately() throws {
        try withStore { store, drag, repository in
            let task = DayTask(title: "반복 드래그", duration: 45, kind: .work)
            #expect(store.upsert(task))
            for _ in 0..<20 {
                let placing = try begin(try #require(store.tasks.first), store: store, drag: drag)
                #expect(drag.end(placing, at: CGPoint(x: 600, y: 220), store: store))
                let returning = try begin(try #require(store.tasks.first), store: store, drag: drag)
                drag.move(to: CGPoint(x: 100, y: 320), store: store)
                var expanded = targets
                expanded[.returnCard] = card
                drag.updateFrames(expanded, store: store)
                #expect(drag.end(returning, at: CGPoint(x: 100, y: 410), store: store))
                #expect(store.tasks.first == task)
                let saved = try repository.load()
                #expect(saved == store.data)
            }
        }
    }
}
