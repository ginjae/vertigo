import Observation
import SwiftUI

enum TaskDragRegion: Hashable {
    case timeline, timelineViewport, unscheduled, returnCard, listViewport
}

enum TaskListLayout {
    static let rowSpacing: CGFloat = 7
    static let returnCardHeight: CGFloat = 64
}

enum TimelineLayout {
    static let leadingInset: CGFloat = 66
    static let trailingInset: CGFloat = 24
    static let cardInset: CGFloat = 9
    static let barWidth: CGFloat = 3
    static let cardSpacing: CGFloat = 8
    /// Keep column centers fixed even when short blocks use smaller glyphs.
    static let completionColumnWidth: CGFloat = 18
    static let categoryColumnWidth: CGFloat = 14
    static let completionHit: CGFloat = 28
    static let expandedCardHeight: CGFloat = 38
    /// A drag resting this close to the top or bottom of the visible timeline scrolls it.
    static let autoScrollZone: CGFloat = 44

    static func blockHeight(_ duration: Int, _ pointsPerMinute: CGFloat) -> CGFloat {
        let hourHeight = pointsPerMinute * 60
        // Keep quarter-hour labels readable at the most compact scale.
        let spacing: CGFloat = hourHeight >= 80 ? 3 : hourHeight < 52 ? 1 : 2
        return CGFloat(duration) * pointsPerMinute - spacing
    }

    static func completionSize(for height: CGFloat) -> CGFloat { min(18, max(9, height - 5)) }

    /// The completion button is laid over the card here, so its clicks never reach the card's drag or double-click.
    static let completionCenter = cardInset + barWidth + cardSpacing + completionColumnWidth / 2
}

enum TimelineScale {
    static let key = "timelineHourHeight"
    static let steps: [Double] = [48, 52, 64, 80, 100]
    static let standard = 64.0

    static func nearest(_ value: Double) -> Double {
        steps.min { abs($0 - value) < abs($1 - value) } ?? standard
    }

    static func stepped(_ value: Double, by offset: Int) -> Double {
        let index = steps.firstIndex(of: nearest(value)) ?? 0
        return steps[min(steps.count - 1, max(0, index + offset))]
    }

    /// Menu commands change the stored value; the timeline observes the same key.
    static var stored: Double {
        get { UserDefaults.standard.object(forKey: key) as? Double ?? standard }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

struct TaskDragFramesKey: PreferenceKey {
    static var defaultValue: [TaskDragRegion: CGRect] { [:] }
    static func reduce(value: inout [TaskDragRegion: CGRect], nextValue: () -> [TaskDragRegion: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct TaskRowFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

extension View {
    func taskDragRegion(_ region: TaskDragRegion) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: TaskDragFramesKey.self,
                                       value: [region: proxy.frame(in: .named("planner"))])
            }
        }
    }

    func taskRowFrame(_ id: UUID) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: TaskRowFramesKey.self, value: [id: proxy.frame(in: .named("planner"))])
            }
        }
    }
}

struct TaskDragSession {
    let id = UUID()
    let task: DayTask
    let dayKey: String
    let sourceFrame: CGRect
    let startPoint: CGPoint
    let grabOffset: Double
    let appearance: TaskCardAppearance
}

/// Where an unplaced task lands in the list: in front of `before`, or at the end.
struct ListInsertion: Equatable {
    let before: UUID?
}

/// Each view redraws only for the properties it reads, so the pointer moving redraws just the preview.
@MainActor
@Observable
final class TaskDragState {
    private(set) var session: TaskDragSession?
    private(set) var location: CGPoint?
    private(set) var placement: TaskPlacement?
    private(set) var returningToList = false
    private(set) var hoveringUnscheduled = false
    private(set) var insertion: ListInsertion?
    /// −1 scrolls the timeline up and 1 down while a drag rests near its edge.
    private(set) var autoScroll = 0
    @ObservationIgnored private(set) var frames: [TaskDragRegion: CGRect] = [:]
    @ObservationIgnored private(set) var rowFrames: [UUID: CGRect] = [:]
    /// The timeline's current scale; the timeline keeps it in step with its zoom.
    @ObservationIgnored var pointsPerMinute: CGFloat = 80.0 / 60

    var taskID: UUID? { session?.task.id }
    var previewFrame: CGRect? {
        guard let session, let location else { return nil }
        // Freeze the original frame even when revealing the return card reflows the list.
        return session.sourceFrame.offsetBy(dx: location.x - session.startPoint.x,
                                            dy: location.y - session.startPoint.y)
    }

    @discardableResult
    func begin(_ task: DayTask, dayKey: String, sourceFrame: CGRect, at point: CGPoint,
               appearance: TaskCardAppearance = .list(hovering: false)) -> UUID? {
        guard !task.isComplete else { return nil }
        reset()
        let offset = appearance.isTimeBlock ? min(Double(task.duration), max(0, (point.y - sourceFrame.minY) / pointsPerMinute)) : 0
        let next = TaskDragSession(task: task, dayKey: dayKey, sourceFrame: sourceFrame,
                                   startPoint: point, grabOffset: offset, appearance: appearance)
        session = next
        location = point
        return next.id
    }

    func updateFrames(_ next: [TaskDragRegion: CGRect], store: PlannerStore) {
        guard frames != next else { return }
        frames = next
        if let location { move(to: location, store: store) }
    }

    func updateRowFrames(_ next: [UUID: CGRect], store: PlannerStore) {
        guard rowFrames != next else { return }
        rowFrames = next
        if let location { move(to: location, store: store) }
    }

    func move(to point: CGPoint, store: PlannerStore) {
        guard let session else { return }
        if location != point { location = point }
        guard session.dayKey == DayPlan.dayKey(store.selectedDate),
              let task = store.tasks.first(where: { $0.id == session.task.id }) else {
            setTargets()
            return
        }
        guard !task.isComplete else {
            cancel(session.id)
            return
        }

        if let timeline = frames[.timeline], let viewport = frames[.timelineViewport],
           viewport.contains(point),
           point.x >= timeline.minX + TimelineLayout.leadingInset,
           point.x <= timeline.maxX - TimelineLayout.trailingInset,
           point.y >= timeline.minY, point.y <= timeline.maxY {
            let proposed = DayPlan.placement(task, near: (point.y - timeline.minY) / pointsPerMinute,
                                            grabOffset: session.grabOffset, among: store.tasks)
            let edge = point.y < viewport.minY + TimelineLayout.autoScrollZone ? -1
                : point.y > viewport.maxY - TimelineLayout.autoScrollZone ? 1 : 0
            setTargets(placement: proposed, autoScroll: edge)
            return
        }

        if task.startMinute == nil {
            setTargets(insertion: listInsertion(for: task, at: point, store: store))
            return
        }

        var region = frames[.unscheduled] ?? .zero
        if let card = frames[.returnCard] {
            region = region.union(card)
        } else if !region.isEmpty {
            // Reveal the card from its future location without reserving any layout space.
            let expectedCard = CGRect(x: region.minX, y: region.maxY + TaskListLayout.rowSpacing,
                                      width: region.width, height: TaskListLayout.returnCardHeight)
            region = region.union(expectedCard)
        }
        let hovering = frames[.listViewport]?.contains(point) == true && region.contains(point)
        let returning = hovering && Self.contains(point, in: frames[.returnCard] ?? .zero)
        setTargets(hovering: hovering, returning: returning)
    }

    @discardableResult
    func end(_ sessionID: UUID, at point: CGPoint, store: PlannerStore) -> Bool {
        guard let session, session.id == sessionID else { return false }
        defer { cancel(sessionID) }
        move(to: point, store: store)
        if returningToList { return store.returnToUnscheduled(session.task.id) }
        if let insertion { return store.reorderUnscheduled(session.task.id, before: insertion.before) }
        if let placement, placement.isValid {
            return store.schedule(session.task.id, at: placement.task.startMinute)
        }
        return false
    }

    func cancel(_ sessionID: UUID) {
        if session?.id == sessionID { reset() }
    }

    func reset() {
        session = nil
        location = nil
        frames.removeValue(forKey: .returnCard)
        setTargets()
    }

    static func contains(_ point: CGPoint, in frame: CGRect) -> Bool {
        guard !frame.isEmpty else { return false }
        return RoundedRectangle(cornerRadius: 8).path(in: frame).contains(point)
    }

    /// The row the pointer has passed decides the new position; a drop where the task already sits is no move.
    private func listInsertion(for task: DayTask, at point: CGPoint, store: PlannerStore) -> ListInsertion? {
        guard frames[.listViewport]?.contains(point) == true,
              let region = frames[.unscheduled],
              region.insetBy(dx: 0, dy: -TaskListLayout.rowSpacing).contains(point) else { return nil }
        let rows = store.unscheduled
        guard let current = rows.firstIndex(where: { $0.id == task.id }) else { return nil }
        let target = rows.first { row in
            guard row.id != task.id, let frame = rowFrames[row.id] else { return false }
            return frame.midY > point.y
        }
        let following = current + 1 < rows.count ? rows[current + 1].id : nil
        return target?.id == following ? nil : ListInsertion(before: target?.id)
    }

    private func setTargets(placement next: TaskPlacement? = nil, hovering: Bool = false, returning: Bool = false,
                            insertion nextInsertion: ListInsertion? = nil, autoScroll edge: Int = 0) {
        if placement != next { placement = next }
        if hoveringUnscheduled != hovering { hoveringUnscheduled = hovering }
        if returningToList != returning { returningToList = returning }
        if insertion != nextInsertion { insertion = nextInsertion }
        if autoScroll != edge { autoScroll = edge }
    }
}

struct TaskDragSource: ViewModifier {
    let task: DayTask
    let store: PlannerStore
    let drag: TaskDragState
    let appearance: TaskCardAppearance
    @State private var sourceFrame = CGRect.zero
    @State private var sessionID: UUID?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("planner")) } action: { sourceFrame = $0 }
            .highPriorityGesture(
                // A local gesture owns the entire interaction, including its synchronous end.
                DragGesture(minimumDistance: 4, coordinateSpace: .named("planner"))
                    .onChanged { value in
                        if sessionID == nil {
                            sessionID = drag.begin(task, dayKey: DayPlan.dayKey(store.selectedDate),
                                                   sourceFrame: sourceFrame, at: value.startLocation,
                                                   appearance: appearance)
                        }
                        guard drag.session?.id == sessionID else { return }
                        drag.move(to: value.location, store: store)
                    }
                    .onEnded { value in
                        if let sessionID { drag.end(sessionID, at: value.location, store: store) }
                        sessionID = nil
                    },
                including: task.isComplete ? .subviews : .all
            )
            .opacity(drag.taskID == task.id ? 0.35 : 1)
            .onChange(of: task.isComplete) {
                if task.isComplete { cancelDrag() }
            }
            .onDisappear(perform: cancelDrag)
    }

    private func cancelDrag() {
        if let sessionID { drag.cancel(sessionID) }
        sessionID = nil
    }
}

struct TaskDragPreview: View {
    @ObservedObject var store: PlannerStore
    let drag: TaskDragState

    var body: some View {
        // The snapped timeline card becomes the drag preview while over a time slot.
        if drag.placement == nil, let session = drag.session, let frame = drag.previewFrame {
            Group {
                switch session.appearance {
                case .list(let hovering):
                    TaskRowCard(task: session.task, category: store.category(for: session.task.kind), hovering: hovering)
                case .timeline(let hovering, let pointsPerMinute):
                    TimelineTaskCard(task: session.task, category: store.category(for: session.task.kind), hovering: hovering,
                                     height: TimelineLayout.blockHeight(session.task.duration, pointsPerMinute))
                }
            }
            .frame(width: frame.width, height: frame.height)
            .shadow(color: .black.opacity(0.16), radius: 7, y: 3)
            .compositingGroup()
            .opacity(TaskCardAppearance.dragOpacity)
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

struct UnscheduledDropCard: View {
    let task: DayTask
    let category: TaskCategory
    let targeted: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var color: Color { category.textColor(in: colorScheme) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.backward.circle").font(.system(size: 20, weight: .light))
            VStack(alignment: .leading, spacing: 5) {
                Text(task.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(targeted ? "놓으면 시간 배치 해제 · \(durationLabel(task.duration))" : "점선 안에 놓아 시간 배치 해제")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(targeted ? color : .secondary)
        .padding(.horizontal, 12).frame(height: TaskListLayout.returnCardHeight)
        .background(color.opacity(targeted ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(color.opacity(targeted ? 0.75 : 0.25),
                              style: StrokeStyle(lineWidth: targeted ? 1.5 : 1, dash: [5, 3]))
        }
        .accessibilityLabel("배치할 일로 되돌리기: \(task.title)")
        .animation(PlannerMotion.hover(reduceMotion: reduceMotion), value: targeted)
    }
}

extension View {
    /// Shows a resize pointer over drag handles.
    @ViewBuilder
    func resizePointer(vertical: Bool) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(vertical ? .rowResize : .columnResize)
        } else {
            onHover { inside in
                if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push() } else { NSCursor.pop() }
            }
        }
    }
}
