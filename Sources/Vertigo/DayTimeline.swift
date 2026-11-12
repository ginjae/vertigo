import SwiftUI

struct DayTimeline: View {
    @ObservedObject var store: PlannerStore
    @ObservedObject var drag: TaskDragState
    /// Changes whenever the timeline should return to the current time, even on the same day.
    let scrollRequest: Int
    let edit: (DayTask) -> Void
    let manageCategories: () -> Void
    private let hourHeight: CGFloat = 80

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(spacing: 0) {
                HStack {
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
                            }.frame(minWidth: proxy.size.width, alignment: .trailing)
                        }
                    }.frame(height: 18)
                    Button(action: manageCategories) {
                        Image(systemName: "pencil").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24).contentShape(Circle())
                    }
                    .buttonStyle(.plain).controlHover(in: Circle())
                    .accessibilityLabel("분류 관리").help("분류 관리")
                }.padding(.horizontal, 24).padding(.vertical, 20)

                ScrollViewReader { proxy in
                    ScrollView {
                        GeometryReader { geometry in
                            ZStack(alignment: .topLeading) {
                                grid
                                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                                        guard location.x >= TimelineLayout.leadingInset,
                                              location.x <= geometry.size.width - TimelineLayout.cardTrailingInset else { return }
                                        let minute = min(1425, max(0, DayPlan.snapped(location.y / hourHeight * 60)))
                                        edit(DayTask(title: "", startMinute: minute))
                                    }
                                if store.tasks.isEmpty && drag.placement == nil {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("오늘의 시간을 만들어 보세요").font(.system(size: 14, weight: .bold))
                                        Text("할 일을 끌어 놓거나 빈 시간을 더블클릭하세요.")
                                            .font(.system(size: 12)).foregroundStyle(.secondary)
                                    }
                                    .padding(16)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                                    .padding(.leading, TimelineLayout.leadingInset).padding(.trailing, TimelineLayout.cardTrailingInset)
                                    .offset(y: hourHeight * 9 + 10)
                                    .allowsHitTesting(false)
                                }
                                ForEach(store.tasks.filter { $0.startMinute != nil }) { task in
                                    TimelineBlock(task: task, store: store, drag: drag, pointsPerMinute: hourHeight / 60,
                                                  toggle: { store.toggle(task) }, edit: { edit(task) })
                                        .frame(width: max(1, geometry.size.width - TimelineLayout.leadingInset - TimelineLayout.trailingInset))
                                        .offset(x: TimelineLayout.leadingInset, y: CGFloat(task.startMinute!) / 60 * hourHeight)
                                        .zIndex(drag.taskID == task.id ? 2 : 0)
                                }
                                if let placement = drag.placement {
                                    PlacementPreview(placement: placement, category: store.category(for: placement.task.kind), pointsPerMinute: hourHeight / 60)
                                        .frame(width: max(1, geometry.size.width - TimelineLayout.leadingInset - TimelineLayout.cardTrailingInset),
                                               height: CGFloat(placement.task.duration) / 60 * hourHeight - 3)
                                        .offset(x: TimelineLayout.leadingInset, y: CGFloat(placement.task.startMinute!) / 60 * hourHeight)
                                        .allowsHitTesting(false)
                                        .zIndex(3)
                                }
                                if Calendar.current.isDateInToday(store.selectedDate) {
                                    nowLine(context.date, width: geometry.size.width)
                                }
                            }
                            .frame(height: hourHeight * 24)
                            .taskDragRegion(.timeline)
                        }
                        .frame(height: hourHeight * 24)
                        .padding(.top, 12).padding(.bottom, 24)
                    }
                    .taskDragRegion(.timelineViewport)
                    .onAppear { scrollToStart(proxy, now: context.date) }
                    .onChange(of: store.selectedDate) {
                        scrollToStart(proxy, now: context.date)
                    }
                    .onChange(of: scrollRequest) { scrollToStart(proxy, now: context.date) }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: context.date, initial: true) { store.tick(context.date) }
        }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24) { hour in
                HStack(alignment: .top, spacing: 14) {
                    Text(clockLabel(hour * 60))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                        .frame(width: 42, alignment: .trailing)
                    GeometryReader { proxy in
                        Path { path in
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                        }.stroke(.quaternary, lineWidth: 1)
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: hourHeight / 2))
                            path.addLine(to: CGPoint(x: proxy.size.width, y: hourHeight / 2))
                        }.stroke(.quaternary.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    }
                }
                .padding(.leading, 10).padding(.trailing, TimelineLayout.cardTrailingInset)
                .frame(height: hourHeight).id(hour)
            }
        }
        .contentShape(Rectangle())
        .overlay(alignment: .bottomLeading) {
            Text("24:00").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                .frame(width: 52, alignment: .trailing).offset(y: 6)
        }
    }

    private func nowLine(_ now: Date, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(clockLabel(DayPlan.minute(now)))
                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Color.red).frame(width: 48, alignment: .trailing)
            HStack(spacing: 0) {
                Circle().fill(.red).frame(width: 5, height: 5)
                Rectangle().fill(.red.opacity(0.7)).frame(height: 1)
            }
        }
        .frame(width: width - TimelineLayout.cardTrailingInset - 4, height: 12)
        .offset(x: 4, y: CGFloat(DayPlan.minute(now)) / 60 * hourHeight - 6)
        .allowsHitTesting(false)
    }

    private func scrollToStart(_ proxy: ScrollViewProxy, now: Date) {
        let hour = Calendar.current.isDateInToday(store.selectedDate) ? min(20, max(6, DayPlan.minute(now) / 60 - 1)) : 8
        proxy.scrollTo(hour, anchor: .top)
    }
}

struct TimelineStatus: View {
    @ObservedObject var drag: TaskDragState

    var body: some View {
        HStack {
            if let placement = drag.placement {
                Text(placement.isValid ? "\(placement.task.timeLabel) · 놓아서 배치" : "다른 일정과 시간이 겹칩니다")
                    .foregroundStyle(placement.isValid ? Color.accentColor : .red)
            } else {
                Text("드래그하여 이동 · 더블클릭하여 수정")
            }
            Spacer()
            Text("00:00–24:00").monospacedDigit()
        }
        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct PlacementPreview: View {
    let placement: TaskPlacement
    let category: TaskCategory
    let pointsPerMinute: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    private var color: Color { placement.isValid ? category.textColor(in: colorScheme) : .red }

    var body: some View {
        TimelineTaskCard(task: placement.task, category: category, hovering: true, pointsPerMinute: pointsPerMinute,
                         tint: color, showsCompactTime: true)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(color.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
            .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
            .accessibilityLabel("배치 미리보기: \(placement.task.title), \(placement.task.timeLabel), \(placement.issue ?? "배치 가능")")
    }
}

/// The menu shared by a task's list row and its timeline block.
struct TaskMenu: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    let edit: () -> Void
    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var viewingToday: Bool { Calendar.current.isDate(store.selectedDate, inSameDayAs: today) }

    var body: some View {
        Button("수정…", action: edit)
        Button(task.isComplete ? "완료 취소" : "완료") { store.toggle(task) }
        if task.startMinute != nil { Button("시간 배치 해제") { store.schedule(task.id, at: nil) } }
        if !task.isComplete {
            Divider()
            Button(viewingToday ? "내일로 미루기" : "다음 날로 옮기기") { store.move(task.id, byDays: 1) }
            if !viewingToday { Button("오늘로 옮기기") { store.move(task.id, to: today) } }
        }
        Divider()
        Button("삭제", role: .destructive) { store.remove(task) }
    }
}

private struct TimelineBlock: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    @ObservedObject var drag: TaskDragState
    let pointsPerMinute: CGFloat
    let toggle: () -> Void
    let edit: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme
    private var category: TaskCategory { store.category(for: task.kind) }
    private var height: CGFloat { CGFloat(task.duration) * pointsPerMinute - 3 }

    var body: some View {
        HStack(spacing: TimelineLayout.completionSpacing) {
            draggableCard.frame(maxWidth: .infinity)
            TaskCompletionButton(task: task, color: category.textColor(in: colorScheme),
                                 idleColor: category.textColor(in: colorScheme), idleOpacity: 0.5,
                                 hitSize: min(TimelineLayout.completionWidth, height), action: toggle)
                .frame(width: TimelineLayout.completionWidth)
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.title), \(task.timeLabel)")
    }

    private var draggableCard: some View {
        TimelineTaskCard(task: task, category: category, hovering: hovering, pointsPerMinute: pointsPerMinute)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: edit)
        .contextMenu { TaskMenu(task: task, store: store, edit: edit) }
        .help("\(task.title) · \(task.timeLabel)\n" + (task.isComplete ? "더블클릭하여 수정" : "드래그하여 이동하거나 더블클릭하여 수정"))
        .modifier(TaskDragSource(task: task, store: store, drag: drag,
                                 appearance: .timeline(hovering: hovering, pointsPerMinute: pointsPerMinute)))
    }
}
