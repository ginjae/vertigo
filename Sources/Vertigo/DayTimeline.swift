import SwiftUI

struct DayTimeline: View {
    @ObservedObject var store: PlannerStore
    let tasks: [DayTask]
    let drag: TaskDragState
    /// Changes whenever the timeline should return to the current time, even on the same day.
    let scrollRequest: Int
    let edit: (DayTask) -> Void
    let toggleCompletion: (DayTask) -> Void
    let manageCategories: () -> Void
    @AppStorage(TimelineScale.key) private var storedHourHeight = TimelineScale.standard
    @State private var appliedHourHeight: CGFloat?
    @State private var zoomAnchor: ZoomAnchor?
    @State private var viewport = Viewport()
    @GestureState private var creation: TimeRange?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var requestedHourHeight: CGFloat { CGFloat(TimelineScale.nearest(storedHourHeight)) }
    private var hourHeight: CGFloat { appliedHourHeight ?? requestedHourHeight }
    private var pointsPerMinute: CGFloat { hourHeight / 60 }
    private var navigationAnimation: Animation? {
        drag.session == nil ? PlannerMotion.timelineNavigation(reduceMotion: reduceMotion) : nil
    }

    private struct TimeRange: Equatable {
        let start: Int
        let duration: Int
    }

    private struct ScrollUpdate: Equatable {
        let day: String
        let hourHeight: CGFloat
        let request: Int
    }

    private struct ZoomAnchor: Hashable {
        let hour: CGFloat
        let hourHeight: CGFloat
    }

    @MainActor
    private final class Viewport {
        var gridTop: CGFloat = 0
        var height: CGFloat = 0

        func centerHour(at hourHeight: CGFloat) -> CGFloat? {
            guard height > 0 else { return nil }
            return min(24, max(0, (height / 2 - gridTop) / hourHeight))
        }
    }

    private enum ScrollTarget: Hashable {
        case now
        case zoom(ZoomAnchor)
    }

    private enum TimelineSpace: Hashable {
        case viewport
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let nowMinute = Calendar.current.isDateInToday(store.selectedDate) ? DayPlan.minute(context.date) : nil
            let day = DayPlan.dayKey(store.selectedDate)
            let update = ScrollUpdate(day: day, hourHeight: requestedHourHeight, request: scrollRequest)
            VStack(spacing: 0) {
                header
                ScrollViewReader { proxy in
                    ScrollView {
                        GeometryReader { geometry in
                            let cardWidth = max(1, geometry.size.width - TimelineLayout.leadingInset - TimelineLayout.trailingInset)
                            ZStack(alignment: .topLeading) {
                                grid(nowMinute: nowMinute)
                                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                                        guard location.x >= TimelineLayout.leadingInset,
                                              location.x <= geometry.size.width - TimelineLayout.trailingInset else { return }
                                        let minute = min(1425, max(0, DayPlan.snapped(location.y / hourHeight * 60)))
                                        edit(DayTask(title: "", startMinute: minute))
                                    }
                                    .gesture(creationGesture(width: geometry.size.width))
                                dayContent(nowMinute: nowMinute, cardWidth: cardWidth)
                                    .id(day)
                                    .transition(.opacity)
                                if let placement = drag.placement {
                                    PlacementPreview(placement: placement, category: store.category(for: placement.task.kind),
                                                     pointsPerMinute: pointsPerMinute, nowMinute: nowMinute)
                                        .frame(width: cardWidth)
                                        .offset(x: TimelineLayout.leadingInset, y: CGFloat(placement.task.startMinute!) * pointsPerMinute)
                                        .allowsHitTesting(false)
                                        .zIndex(3)
                                        .transaction { transaction in
                                            // Track the pointer immediately; the time text owns its animation.
                                            transaction.animation = nil
                                        }
                                }
                            }
                            .frame(height: hourHeight * 24)
                            // The selection follows the drag without contributing to the grid's layout.
                            .overlay(alignment: .topLeading) {
                                if let creation {
                                    CreationPreview(start: creation.start, duration: creation.duration)
                                        .quietEntrance()
                                        .frame(width: cardWidth, height: TimelineLayout.blockHeight(creation.duration, pointsPerMinute))
                                        .offset(x: TimelineLayout.leadingInset, y: CGFloat(creation.start) * pointsPerMinute)
                                        .allowsHitTesting(false)
                                }
                            }
                            .overlay(alignment: .topLeading) {
                                if let nowMinute {
                                    nowLine(nowMinute, width: geometry.size.width).transition(.opacity)
                                }
                            }
                            .taskDragRegion(.timeline)
                            .animation(navigationAnimation, value: day)
                            .animation(navigationAnimation, value: hourHeight)
                        }
                        .frame(height: hourHeight * 24)
                        .background(alignment: .topLeading) {
                            if let zoomAnchor {
                                zoomMarker(zoomAnchor, proxy: proxy)
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.frame(in: .named(TimelineSpace.viewport)).minY
                        } action: { viewport.gridTop = $0 }
                        .padding(.top, 12).padding(.bottom, 24)
                    }
                    .coordinateSpace(name: TimelineSpace.viewport)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport.height = $0 }
                    .modifier(TimelineAutoScroll(direction: drag.autoScroll))
                    .taskDragRegion(.timelineViewport)
                    .onChange(of: update, initial: true) { previous, current in
                        updateScroll(from: previous, to: current, proxy: proxy, now: context.date)
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: context.date, initial: true) { store.tick(context.date) }
            .onChange(of: hourHeight, initial: true) { drag.pointsPerMinute = pointsPerMinute }
        }
    }

    private func dayContent(nowMinute: Int?, cardWidth: CGFloat) -> some View {
        let scheduled = tasks.filter { $0.startMinute != nil }
        return ZStack(alignment: .topLeading) {
            if let nowMinute {
                Rectangle().fill(Color.primary.opacity(0.035))
                    .frame(width: cardWidth, height: CGFloat(nowMinute) * pointsPerMinute)
                    .offset(x: TimelineLayout.leadingInset)
                    .allowsHitTesting(false)
            }
            if tasks.isEmpty && drag.placement == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("오늘의 시간을 만들어 보세요").font(.system(size: 14, weight: .bold))
                    Text("할 일을 끌어 놓거나, 빈 시간을 끌거나 더블클릭하세요.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                .padding(.leading, TimelineLayout.leadingInset).padding(.trailing, TimelineLayout.trailingInset)
                .offset(y: hourHeight * 9 + 10)
                .allowsHitTesting(false)
                .opacity(creation == nil ? 1 : 0)
                .accessibilityHidden(creation != nil)
                .transition(.opacity)
            }
            ForEach(scheduled) { task in
                TimelineBlock(task: task, store: store, drag: drag, pointsPerMinute: pointsPerMinute,
                              nowMinute: nowMinute,
                              toggle: { toggleCompletion(task) }, edit: { edit(task) })
                    .frame(width: cardWidth)
                    .offset(x: TimelineLayout.leadingInset)
                    .zIndex(drag.taskID == task.id ? 2 : 1)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(drag.session == nil ? PlannerMotion.taskChange(reduceMotion: reduceMotion) : nil,
                   value: scheduled.map(\.id))
        .animation(drag.session == nil ? PlannerMotion.taskChange(reduceMotion: reduceMotion) : nil,
                   value: tasks.isEmpty)
    }

    private func updateScroll(from previous: ScrollUpdate, to current: ScrollUpdate, proxy: ScrollViewProxy, now: Date) {
        let changedDay = previous.day != current.day
        let wantsNow = previous.request != current.request
        let changedScale = previous.hourHeight != current.hourHeight
        if changedScale, !changedDay, !wantsNow,
           let center = zoomAnchor?.hour ?? viewport.centerHour(at: previous.hourHeight) {
            zoomAnchor = ZoomAnchor(hour: center, hourHeight: current.hourHeight)
        } else {
            zoomAnchor = nil
        }
        appliedHourHeight = current.hourHeight

        if wantsNow {
            withAnimation(navigationAnimation) {
                proxy.scrollTo(ScrollTarget.now, anchor: .center)
            }
        } else if changedDay {
            withAnimation(navigationAnimation) { scrollToStart(proxy, now: now) }
        } else if previous == current {
            scrollToStart(proxy, now: now)
        }
    }

    private func zoomMarker(_ anchor: ZoomAnchor, proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: max(0, anchor.hour * anchor.hourHeight - 0.5))
            Color.clear.frame(height: 1).id(ScrollTarget.zoom(anchor))
        }
        .id(anchor)
        .allowsHitTesting(false)
        // Resolve the scroll target after the grid has its new layout size.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
            guard zoomAnchor == anchor else { return }
            withAnimation(navigationAnimation) {
                proxy.scrollTo(ScrollTarget.zoom(anchor), anchor: .center)
            }
        }
        .task(id: anchor) {
            try? await Task.sleep(for: .seconds(PlannerMotion.timelineNavigationDuration))
            if !Task.isCancelled && zoomAnchor == anchor { zoomAnchor = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("타임라인").font(.system(size: 14, weight: .bold))
            Spacer()
            GeometryReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(store.categories) { category in
                            HStack(spacing: 5) {
                                CategorySymbolView(category: category, size: 11)
                                Text(category.title).font(.system(size: 12)).foregroundStyle(.secondary)
                            }.fixedSize().help(category.title)
                        }
                    }.frame(minWidth: proxy.size.width, minHeight: 24, alignment: .trailing)
                }
            }.frame(height: 24)
            headerButton("pencil", title: "분류 관리", action: manageCategories)
            Divider().frame(height: 14)
            headerButton("minus.magnifyingglass", title: "타임라인 축소") { zoom(-1) }
                .disabled(hourHeight <= CGFloat(TimelineScale.steps[0]))
            headerButton("1.magnifyingglass", title: "타임라인 1배 (기본 크기, ⌘0)") { storedHourHeight = TimelineScale.standard }
                .disabled(hourHeight == CGFloat(TimelineScale.standard))
            headerButton("plus.magnifyingglass", title: "타임라인 확대") { zoom(1) }
                .disabled(hourHeight >= CGFloat(TimelineScale.steps[TimelineScale.steps.count - 1]))
        }.padding(.leading, 24).padding(.trailing, 18).padding(.vertical, 14)
    }

    private func headerButton(_ systemImage: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(QuietPressStyle()).controlHover(in: Circle())
        .accessibilityLabel(title).help(title)
    }

    private func zoom(_ offset: Int) {
        storedHourHeight = TimelineScale.stepped(storedHourHeight, by: offset)
    }

    private func grid(nowMinute: Int?) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<24) { hour in
                HStack(alignment: .top, spacing: 14) {
                    Text(clockLabel(hour * 60))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                        .frame(width: 42, height: 14, alignment: .trailing)
                        // Centered on its line, like the current-time label that can take its place.
                        .offset(y: -7)
                        .opacity(isBesideNow(hour, nowMinute) ? 0 : 1)
                    GeometryReader { proxy in
                        Path { path in
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                        }.stroke(.quaternary, lineWidth: 1)
                        Path { path in
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                        }.stroke(.quaternary.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                            .offset(y: hourHeight / 2)
                    }
                }
                .padding(.leading, 10).padding(.trailing, TimelineLayout.trailingInset)
                .frame(height: hourHeight).id(hour)
            }
        }
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { proxy in
                Path { path in
                    path.move(to: CGPoint(x: TimelineLayout.leadingInset, y: proxy.size.height))
                    path.addLine(to: CGPoint(x: proxy.size.width - TimelineLayout.trailingInset, y: proxy.size.height))
                }.stroke(.quaternary, lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomLeading) {
            Text("24:00").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                .frame(width: 52, height: 14, alignment: .trailing).offset(y: 7)
                .opacity(isBesideNow(24, nowMinute) ? 0 : 1)
        }
    }

    /// The red current-time label replaces an hour label it would otherwise cover.
    private func isBesideNow(_ hour: Int, _ nowMinute: Int?) -> Bool {
        guard let nowMinute else { return false }
        return abs(CGFloat(hour * 60 - nowMinute)) * pointsPerMinute < 13
    }

    private func nowLine(_ minute: Int, width: CGFloat) -> some View {
        let labelHeight: CGFloat = 12
        return VStack(alignment: .leading, spacing: 0) {
            // Give the scroll target a layout position that matches the visible line.
            Color.clear.frame(height: CGFloat(minute) * pointsPerMinute)
            HStack(spacing: 8) {
                Text(clockLabel(minute))
                    .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    .animatedNumber(value: minute)
                    .foregroundStyle(Color.red).frame(width: 48, alignment: .trailing)
                HStack(spacing: 0) {
                    Circle().fill(.red).frame(width: 5, height: 5)
                    Rectangle().fill(.red.opacity(0.7)).frame(height: 1)
                }
            }
            .frame(width: width - TimelineLayout.trailingInset - 4, height: labelHeight)
            .id(ScrollTarget.now)
            .padding(.leading, 4)
        }
        .padding(.top, -labelHeight / 2)
        .allowsHitTesting(false)
        .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: minute)
    }

    private func creationGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .local)
            .updating($creation) { value, range, transaction in
                transaction.animation = nil
                range = creationRange(for: value, width: width)
            }
            .onEnded { value in
                if let range = creationRange(for: value, width: width) {
                    edit(DayTask(title: "", duration: range.duration, startMinute: range.start))
                }
            }
    }

    private func creationRange(for value: DragGesture.Value, width: CGFloat) -> TimeRange? {
        guard value.startLocation.x >= TimelineLayout.leadingInset,
              value.startLocation.x <= width - TimelineLayout.trailingInset else { return nil }
        return DayPlan.creationRange(from: value.startLocation.y / pointsPerMinute,
                                     to: value.location.y / pointsPerMinute, among: store.tasks)
            .map { TimeRange(start: $0.start, duration: $0.duration) }
    }

    private func scrollToStart(_ proxy: ScrollViewProxy, now: Date) {
        let hour = Calendar.current.isDateInToday(store.selectedDate) ? min(20, max(6, DayPlan.minute(now) / 60 - 1)) : 8
        proxy.scrollTo(hour, anchor: .top)
    }
}

/// Scrolls the timeline while a dragged task rests near its top or bottom edge.
private struct TimelineAutoScroll: ViewModifier {
    let direction: Int

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.modifier(Scroller(direction: direction))
        } else {
            content
        }
    }

    @available(macOS 15, *)
    private struct Scroller: ViewModifier {
        let direction: Int
        @State private var position = ScrollPosition()
        @State private var metrics = Metrics()
        private let pointsPerSecond: CGFloat = 840

        @MainActor
        final class Metrics {
            var offset: CGFloat = 0
            var limit: CGFloat = 0
        }

        func body(content: Content) -> some View {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                    [geometry.contentOffset.y, max(0, geometry.contentSize.height - geometry.containerSize.height)]
                } action: { _, next in
                    metrics.offset = next[0]
                    metrics.limit = next[1]
                }
                .task(id: direction) {
                    guard direction != 0 else { return }
                    while !Task.isCancelled {
                        let next = min(metrics.limit, max(0, metrics.offset + CGFloat(direction) * pointsPerSecond / 60))
                        if next != metrics.offset {
                            metrics.offset = next
                            position.scrollTo(y: next)
                        }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
        }
    }
}

private struct CreationPreview: View {
    let start: Int
    let duration: Int
    private var timeSummary: String { "\(clockLabel(start))–\(clockLabel(start + duration)) · \(durationLabel(duration))" }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
            Text(timeSummary)
                .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
                .animatedNumber(value: timeSummary)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
        .accessibilityLabel("새 할 일 미리보기: \(clockLabel(start))–\(clockLabel(start + duration))")
    }
}

private struct PlacementPreview: View {
    let placement: TaskPlacement
    let category: TaskCategory
    let pointsPerMinute: CGFloat
    let nowMinute: Int?
    @Environment(\.colorScheme) private var colorScheme
    private var color: Color { placement.isValid ? category.textColor(in: colorScheme) : .red }
    private var height: CGFloat { TimelineLayout.blockHeight(placement.task.duration, pointsPerMinute) }
    private var isCurrent: Bool { placement.isValid && placement.task.isCurrent(at: nowMinute) }

    var body: some View {
        TimelineTaskCard(task: placement.task, category: category, hovering: true, height: height,
                         tint: placement.isValid ? nil : .red, isCurrent: isCurrent)
            .overlay {
                RoundedRectangle(cornerRadius: min(6, height / 3))
                    .strokeBorder(color.opacity(isCurrent ? 0.3 : 0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
            .overlay(alignment: .trailing) {
                if !placement.isValid && height >= 16 {
                    Text("시간이 겹쳐 놓을 수 없어요").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red).padding(.trailing, 10)
                        .transition(.opacity)
                }
            }
            .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
            .compositingGroup()
            .opacity(TaskCardAppearance.dragOpacity)
            .accessibilityLabel("배치 미리보기: \(placement.task.title), \(placement.task.timeLabel), \(placement.issue ?? "배치 가능")")
    }
}

/// The menu shared by a task's list row and its timeline block.
struct TaskMenu: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    let toggle: () -> Void
    let edit: () -> Void
    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var viewingToday: Bool { Calendar.current.isDate(store.selectedDate, inSameDayAs: today) }

    var body: some View {
        Button("수정…", action: edit)
        Button("복제") { store.duplicate(task.id) }
        Button(task.isComplete ? "완료 취소" : "완료", action: toggle)
        if task.startMinute != nil { Button("시간 배치 해제") { store.schedule(task.id, at: nil) } }
        if !task.isComplete {
            Divider()
            Button(viewingToday ? "내일로 미루기" : "다음 날로 옮기기") {
                store.move(task.id, byDays: 1, keepingTime: !viewingToday)
            }
            if !viewingToday { Button("오늘로 옮기기") { store.move(task.id, to: today) } }
        }
        Divider()
        Button("삭제", role: .destructive) { store.remove(task) }
    }
}

private struct TimelineBlock: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    let drag: TaskDragState
    let pointsPerMinute: CGFloat
    let nowMinute: Int?
    let toggle: () -> Void
    let edit: () -> Void
    @State private var hovering = false
    @State private var resizedTask: DayTask?
    @Environment(\.colorScheme) private var colorScheme
    private var category: TaskCategory { store.category(for: task.kind) }
    /// Both the position and height follow the edge being dragged.
    private var shown: DayTask { resizedTask ?? task }
    private var height: CGFloat { TimelineLayout.blockHeight(shown.duration, pointsPerMinute) }
    private var isCurrent: Bool { drag.taskID != task.id && shown.isCurrent(at: nowMinute) }

    var body: some View {
        TimelineBlockFrame(top: CGFloat(shown.startMinute ?? 0) * pointsPerMinute, height: height) { height, expanded in
            draggableCard(height: height, expanded: expanded)
                .overlay(alignment: .leading) {
                    TaskCompletionButton(task: task, size: TimelineLayout.completionSize(for: height),
                                         color: category.textColor(in: colorScheme),
                                         idleColor: category.textColor(in: colorScheme), idleOpacity: 0.6,
                                         hitSize: min(TimelineLayout.completionHit, height), action: toggle)
                        .frame(width: TimelineLayout.completionHit)
                        .offset(x: TimelineLayout.completionCenter - TimelineLayout.completionHit / 2)
                }
                .overlay(alignment: .top) {
                    if !task.isComplete { resizeHandle(atTop: true, height: height) }
                }
                .overlay(alignment: .bottom) {
                    if !task.isComplete { resizeHandle(atTop: false, height: height) }
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.title), \(shown.timeLabel)")
        .onDisappear { resizedTask = nil }
    }

    private func draggableCard(height: CGFloat, expanded: Double) -> some View {
        TimelineTaskCard(task: shown, category: category, hovering: hovering || resizedTask != nil,
                         height: height, expandedFraction: expanded, animatesTime: resizedTask != nil,
                         isCurrent: isCurrent, showsCompletion: false)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: edit)
        .contextMenu { TaskMenu(task: task, store: store, toggle: toggle, edit: edit) }
        .help("\(task.title) · \(task.timeLabel)")
        .modifier(TaskDragSource(task: task, store: store, drag: drag,
                                 appearance: .timeline(hovering: hovering, pointsPerMinute: pointsPerMinute)))
    }

    /// Sits above the card as a sibling, so resizing never starts a move.
    private func resizeHandle(atTop: Bool, height: CGFloat) -> some View {
        Color.clear
            .frame(height: min(7, height / 3))
            .contentShape(Rectangle())
            .resizePointer(vertical: true)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("planner"))
                    .onChanged { value in
                        let delta = value.translation.height / pointsPerMinute
                        if atTop, let start = task.startMinute {
                            resizedTask = DayPlan.resizingStart(task, near: Double(start) + delta, among: store.tasks)
                        } else {
                            let wanted = DayPlan.snapped(Double(task.duration) + delta)
                            var resized = task
                            resized.duration = min(DayPlan.maxDuration(for: task, among: store.tasks), max(15, wanted))
                            resizedTask = resized
                        }
                    }
                    .onEnded { _ in
                        if let resizedTask {
                            if atTop, let start = resizedTask.startMinute {
                                store.resizeStart(task.id, to: start)
                            } else {
                                store.resize(task.id, to: resizedTask.duration)
                            }
                        }
                        resizedTask = nil
                    }
            )
            .padding(.leading, TimelineLayout.completionCenter + TimelineLayout.completionHit / 2)
            .accessibilityHidden(true)
    }
}

/// The card and its controls lay out from the same samples during a move or resize.
nonisolated struct TimelineBlockFrame<Content: View>: View, Animatable {
    private var top: CGFloat
    private var height: CGFloat
    private var expanded: Double
    private let content: @MainActor (CGFloat, Double) -> Content

    init(top: CGFloat, height: CGFloat, @ViewBuilder content: @escaping @MainActor (CGFloat, Double) -> Content) {
        self.top = top
        self.height = height
        self.expanded = height >= TimelineLayout.expandedCardHeight ? 1 : 0
        self.content = content
    }

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, Double>> {
        get { AnimatablePair(top, AnimatablePair(height, expanded)) }
        set {
            top = newValue.first
            height = newValue.second.first
            expanded = newValue.second.second
        }
    }

    @MainActor var body: some View {
        content(height, expanded)
            .offset(y: top)
            // Apply each sample directly. The layout inside it has already been interpolated.
            .transaction { $0.animation = nil }
    }
}
