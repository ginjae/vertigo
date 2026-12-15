import SwiftUI

struct PlannerView: View {
    @ObservedObject var store: PlannerStore
    let actions: PlannerActions
    @State private var draftTitle = ""
    @State private var draftDuration = 30
    @State private var draftKind = TaskKind.focus
    @FocusState private var newTaskFocused: Bool
    @FocusState private var durationFocused: Bool
    @State private var editor: DayTask?
    @State private var editorPresentation: EditorPresentation?
    @State private var completionHolds: [UUID: CompletionHold] = [:]
    @State private var showingCalendar = false
    @State private var showingCalendarImport = false
    @State private var showingFixedTasks = false
    @State private var showingCategories = false
    @State private var drag = TaskDragState()
    @State private var scrollRequest = 0
    @Namespace private var taskRowSpace
    @AppStorage("taskListWidth") private var listWidth = TaskListWidth.standard
    @AppStorage("scheduledSectionCollapsed") private var scheduledCollapsed = false
    @AppStorage("completedSectionCollapsed") private var completedCollapsed = false
    @AppStorage("carryOverDismissedDay") private var carryOverDismissedDay = ""
    @AppStorage("automaticDayStart") private var automaticDayStart = true
    @AppStorage("lastDayStart") private var lastDayStart = ""
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct EditorPresentation {
        let date: Date
        let tasks: [DayTask]
        let animatesChange: Bool
    }

    private struct CompletionHold: Equatable {
        let id = UUID()
        let wasComplete: Bool
    }

    private var displayedTasks: [DayTask] {
        if let editorPresentation, editorPresentation.date == store.selectedDate {
            return editorPresentation.tasks
        }
        return store.tasks
    }

    private var listAnimation: Animation? {
        drag.session == nil ? PlannerMotion.taskChange(reduceMotion: reduceMotion) : nil
    }

    private var isBusy: Bool {
        editor != nil || showingCalendarImport || showingFixedTasks || showingCategories || store.message != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                taskList.frame(width: CGFloat(TaskListWidth.clamped(listWidth)), alignment: .leading)
                TaskListWidthHandle(width: $listWidth)
                DayTimeline(store: store, tasks: displayedTasks, drag: drag, scrollRequest: scrollRequest,
                            edit: { editor = $0 }, toggleCompletion: toggleCompletion, manageCategories: showCategories)
            }
        }
        .coordinateSpace(name: "planner")
        .onPreferenceChange(TaskDragFramesKey.self) { drag.updateFrames($0, store: store) }
        .onPreferenceChange(TaskRowFramesKey.self) { drag.updateRowFrames($0, store: store) }
        .overlay(alignment: .topLeading) { TaskDragPreview(store: store, drag: drag).allowsHitTesting(false) }
        .onExitCommand { drag.reset() }
        .background(Color(nsColor: .windowBackgroundColor))
        .quietEntrance()
        .respectsReducedMotion()
        .toolbar {
            planningControls
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            ToolbarItem {
                Button("이전 날", systemImage: "chevron.left") { store.stepDay(-1) }
                    .labelStyle(.iconOnly).help("이전 날 (⌘[)")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            ToolbarItem {
                Button(action: goToToday) { Text("오늘").frame(minWidth: 36) }
                    .help("오늘의 현재 시각으로 이동 (⌘T)")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            ToolbarItem {
                Button("다음 날", systemImage: "chevron.right") { store.stepDay(1) }
                    .labelStyle(.iconOnly).help("다음 날 (⌘])")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
            ToolbarItem {
                // The header names the day; this button only opens the calendar.
                Button { showingCalendar.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .frame(width: ControlLayout.iconWidth)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, ControlLayout.labelInset)
                }
                .help("날짜 선택")
                .accessibilityLabel("날짜 선택")
                .accessibilityValue(store.selectedDate.formatted(date: .complete, time: .omitted))
                .controlHover(in: Capsule())
                .popover(isPresented: $showingCalendar, arrowEdge: .bottom) {
                    CalendarPicker(selection: $store.selectedDate)
                        .fixedSize().padding(12)
                }
            }
        }
        .defaultFocus($newTaskFocused, true)
        .onAppear { normalizeDraftKind(); startDayIfNeeded(); focusNewTask() }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onChange(of: store.categories.map(\.id)) { normalizeDraftKind() }
        .onChange(of: store.selectedDate) {
            completionHolds.removeAll()
            showingCalendar = false
            drag.reset()
            startDayIfNeeded()
            focusNewTask()
        }
        .onChange(of: reduceMotion) { if reduceMotion { completionHolds.removeAll() } }
        .onChange(of: editor != nil) { if editor != nil { newTaskFocused = false } }
        .onChange(of: showingCalendar) {
            if showingCalendar { newTaskFocused = false }
            else { focusNewTask() }
        }
        .onChange(of: store.message) {
            if store.message != nil { newTaskFocused = false }
            else { focusNewTask() }
        }
        .onChange(of: draftKind) { focusNewTask() }
        .onChange(of: drag.session?.id) { if drag.session == nil { focusNewTask() } }
        .onReceive(actions.requests) { perform($0) }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in focusNewTask() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.tick(.now)
            startDayIfNeeded()
            focusNewTask()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if let window = notification.object as? NSWindow, window === NSApp.mainWindow { focusNewTask() }
        }
        .sheet(item: $editor, onDismiss: finishEditing) { task in
            TaskEditor(store: store, original: task) { previousTasks, animateChange in
                if !reduceMotion {
                    // Keep the old row and block visible until the native sheet has closed.
                    editorPresentation = EditorPresentation(date: store.selectedDate, tasks: previousTasks,
                                                            animatesChange: animateChange)
                }
            }
        }
        .sheet(isPresented: $showingCalendarImport, onDismiss: focusNewTask) {
            CalendarImportView(store: store, automatic: $automaticDayStart)
        }
        .sheet(isPresented: $showingFixedTasks, onDismiss: focusNewTask) { FixedTasksView(store: store) }
        .sheet(isPresented: $showingCategories, onDismiss: focusNewTask) { CategoriesView(store: store) }
        .alert("계획을 확인해 주세요", isPresented: Binding(
            get: { !showingCalendarImport && !showingFixedTasks && !showingCategories && store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            if store.storageFailed {
                Button("Finder에서 보기") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.storageURL])
                    store.message = nil
                }
            }
            Button("확인", role: .cancel) { store.message = nil }
        } message: { Text(store.message ?? "") }
    }

    @ToolbarContentBuilder
    private var planningControls: some ToolbarContent {
        ToolbarItem {
            ActionButton(title: "캘린더 일정 가져오기", systemImage: "calendar.badge.plus", action: showCalendarImport)
                .help("날짜를 선택해 캘린더 일정 가져오기")
                .disabled(store.storageFailed)
        }
        ToolbarItem {
            ActionButton(title: "고정 할 일 관리", systemImage: "pin", action: showFixedTasks)
                .help("반복할 요일과 시간 관리")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(dayTitle).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                .contentTransition(reduceMotion ? .identity : .opacity)
            if let relativeDay {
                let today = Calendar.current.isDateInToday(store.selectedDate)
                Text(relativeDay).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(today ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background((today ? Color.accentColor : Color.secondary).opacity(0.12), in: Capsule())
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    .transition(.opacity)
            }
            Spacer(minLength: 12)
            if !store.tasks.isEmpty { summary.transition(.opacity) }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .animation(PlannerMotion.timelineNavigation(reduceMotion: reduceMotion), value: store.selectedDate)
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: store.tasks.isEmpty)
    }

    private var dayTitle: String {
        var style = Date.FormatStyle.dateTime.locale(Locale(identifier: "ko_KR")).month(.wide).day().weekday(.wide)
        // The year only matters once it is not this one.
        if !Calendar.current.isDate(store.selectedDate, equalTo: .now, toGranularity: .year) { style = style.year() }
        return store.selectedDate.formatted(style)
    }

    private var relativeDay: String? {
        if Calendar.current.isDateInToday(store.selectedDate) { return "오늘" }
        if Calendar.current.isDateInTomorrow(store.selectedDate) { return "내일" }
        if Calendar.current.isDateInYesterday(store.selectedDate) { return "어제" }
        return nil
    }

    private var summary: some View {
        HStack(spacing: 22) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 3)
                    Circle().trim(from: 0, to: Double(store.completed) / Double(max(1, store.tasks.count)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(PlannerMotion.progress(reduceMotion: reduceMotion), value: store.completed)
                        .animation(PlannerMotion.progress(reduceMotion: reduceMotion), value: store.tasks.count)
                }.frame(width: 18, height: 18)
                Text("\(store.completed)/\(store.tasks.count)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .animatedNumber(value: "\(store.completed)/\(store.tasks.count)")
                Text("완료").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("완료 \(store.completed)/\(store.tasks.count)")
            HStack(spacing: 8) {
                CategoryTimeBar(shares: store.scheduledByCategory).frame(width: 84, height: 6)
                Text(durationLabel(store.scheduledMinutes)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                    .animatedNumber(value: store.scheduledMinutes)
                Text("배치").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("할 일").font(.headline)
                .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 12)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(.secondary)
                    TextField("오늘 무엇을 할까요?", text: $draftTitle)
                        .textFieldStyle(.plain).onSubmit(addTask)
                        .focused($newTaskFocused)
                        .accessibilityLabel("새 할 일 이름")
                        .help("이름 뒤에 시간을 적으면 바로 배치돼요. 예: 회의 14:00 1시간")
                }
                HStack(spacing: 4) {
                    quickEntryOptions
                    Spacer(minLength: 0)
                    quickEntryAddButton
                }.controlSize(.regular)
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
            .padding(.horizontal, 14).padding(.bottom, 18)

            GeometryReader { viewport in
                let tasks = displayedTasks
                let pending = tasks.filter { !isInCompletedSection($0) }
                let unplaced = pending.filter { $0.startMinute == nil }
                let scheduled = pending.filter { $0.startMinute != nil }.sorted { $0.startMinute! < $1.startMinute! }
                let done = tasks.filter(isInCompletedSection)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if showsCarryOver { carryOverBanner.transition(PlannerMotion.rowTransition(reduceMotion: reduceMotion)) }
                        if tasks.isEmpty { emptyList.transition(PlannerMotion.rowTransition(reduceMotion: reduceMotion)) }
                        else {
                            taskSection("배치할 일", tasks: unplaced, emptyHint: "모든 할 일이 제자리를 찾았어요.", acceptsDrops: true)
                                .taskDragRegion(.unscheduled)
                            if !scheduled.isEmpty {
                                taskSection("시간이 정해진 일", tasks: scheduled, collapsed: $scheduledCollapsed)
                            }
                            if !done.isEmpty { taskSection("완료", tasks: done, collapsed: $completedCollapsed) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
                    .animation(listAnimation, value: [unplaced.map(\.id), scheduled.map(\.id), done.map(\.id)])
                    .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: showsCarryOver)
                    .transaction { transaction in
                        // Keep the sidebar still during a drag or when the selected range becomes a task.
                        if drag.session != nil || transaction.createsTimelineTask {
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                    }
                }
                .taskDragRegion(.listViewport)
            }
        }
        .background(.background.opacity(0.4))
    }

    private var quickEntryOptions: some View {
        HStack(spacing: 0) {
            TaskKindPicker(selection: $draftKind, categories: store.categories)
                .labelsHidden().frame(width: 68)
                .accessibilityLabel("새 할 일 분류")
            TaskDurationInput(selection: $draftDuration, focus: $durationFocused, showsIcon: false, onCommit: focusNewTask)
                .labelsHidden().fixedSize()
        }
    }

    private var quickEntryAddButton: some View {
        ActionButton(title: "추가", labelInset: 0, action: addTask)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var emptyList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "checklist").font(.system(size: 27, weight: .light)).foregroundStyle(.secondary)
            Text("하루의 시작은\n작은 할 일 하나부터.").font(.system(size: 18, weight: .medium)).lineSpacing(4)
            Text("할 일을 적고, 하루 중 어울리는 시간에 놓아 보세요.")
                .font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(4)
            ActionButton(title: "예시로 둘러보기") { store.addExamples() }.controlSize(.small)
        }.padding(.horizontal, 6).padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var showsCarryOver: Bool {
        Calendar.current.isDateInToday(store.selectedDate) && carryOverDismissedDay != DayPlan.dayKey(.now) &&
            !store.carryOverTasks.isEmpty
    }

    private var carryOverBanner: some View {
        let waiting = store.carryOverTasks
        return HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.forward").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text("끝내지 못한 지난 할 일 \(waiting.count)개").font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            ActionButton(title: "가져오기", labelInset: 0) { store.carryOverToToday() }.controlSize(.small)
            Button { carryOverDismissedDay = DayPlan.dayKey(.now) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20).contentShape(Circle())
            }
            .buttonStyle(.plain).controlHover(in: Circle())
            .accessibilityLabel("오늘은 숨기기").help("오늘은 숨기기")
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .help(waiting.map(\.title).joined(separator: "\n"))
    }

    private func taskSection(_ title: String, tasks: [DayTask], emptyHint: String? = nil,
                             acceptsDrops: Bool = false, collapsed: Binding<Bool>? = nil) -> some View {
        VStack(alignment: .leading, spacing: TaskListLayout.rowSpacing) {
            sectionHeader(title, count: tasks.count, collapsed: collapsed)
            if collapsed?.wrappedValue != true {
                if tasks.isEmpty, let emptyHint {
                    Text(emptyHint).font(.system(size: 11)).foregroundStyle(.tertiary).padding(6)
                }
                ForEach(tasks) { task in
                    let row = TaskRow(task: task, store: store, drag: drag,
                                      toggle: { toggleCompletion(task) }, edit: { editor = task })
                        .matchedGeometryEffect(id: task.id, in: taskRowSpace, properties: .position)
                        .transition(PlannerMotion.taskRowTransition(reduceMotion: reduceMotion))
                    if acceptsDrops {
                        row.taskRowFrame(task.id)
                            .overlay { ReorderMark(drag: drag, row: task.id, isLast: task.id == tasks.last?.id) }
                    } else {
                        row
                    }
                }
                if acceptsDrops && drag.hoveringUnscheduled, let task = returningTask {
                    UnscheduledDropCard(task: task, category: store.category(for: task.kind), targeted: drag.returningToList)
                        .quietEntrance()
                        .taskDragRegion(.returnCard)
                        .allowsHitTesting(false)
                }
            }
        }
        .transition(PlannerMotion.rowTransition(reduceMotion: reduceMotion))
    }

    @ViewBuilder
    private func sectionHeader(_ title: String, count: Int, collapsed: Binding<Bool>?) -> some View {
        let label = HStack(spacing: 4) {
            if let collapsed {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(collapsed.wrappedValue ? 0 : 90))
            }
            Text(title)
            Spacer()
            Text("\(count)").monospacedDigit().animatedNumber(value: count)
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 5)
        if let collapsed {
            Button {
                withAnimation(PlannerMotion.layout(reduceMotion: reduceMotion)) { collapsed.wrappedValue.toggle() }
            } label: { label.contentShape(Rectangle()) }
                .buttonStyle(QuietPressStyle(pressedScale: 0.995))
                .accessibilityLabel("\(title) \(count)개")
                .accessibilityValue(collapsed.wrappedValue ? "접힘" : "펼쳐짐")
                .help(collapsed.wrappedValue ? "펼치기" : "접기")
        } else {
            label
        }
    }

    private var returningTask: DayTask? {
        store.tasks.first { $0.id == drag.taskID && $0.startMinute != nil && !$0.isComplete }
    }

    private func isInCompletedSection(_ task: DayTask) -> Bool {
        completionHolds[task.id]?.wasComplete ?? task.isComplete
    }

    private func toggleCompletion(_ task: DayTask) {
        guard let current = store.tasks.first(where: { $0.id == task.id }), store.toggle(current) else { return }
        let wasComplete = completionHolds[task.id]?.wasComplete ?? current.isComplete
        guard !reduceMotion, drag.session == nil, wasComplete == current.isComplete else {
            completionHolds[task.id] = nil
            return
        }

        // Keep the saved state visible in its old row until the check has settled.
        let hold = CompletionHold(wasComplete: wasComplete)
        completionHolds[task.id] = hold
        Task { @MainActor in
            try? await Task.sleep(for: PlannerMotion.completionHold)
            guard completionHolds[task.id] == hold else { return }
            completionHolds[task.id] = nil
        }
    }

    private func finishEditing() {
        if let presentation = editorPresentation {
            let animation = presentation.animatesChange ? PlannerMotion.taskChange(reduceMotion: reduceMotion) : nil
            var transaction = Transaction(animation: animation)
            transaction.disablesAnimations = animation == nil
            withTransaction(transaction) { editorPresentation = nil }
        }
        focusNewTask()
    }

    private func addTask() {
        guard !draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let entry = QuickEntry.parse(draftTitle)
        if store.upsert(DayTask(title: entry.title, duration: entry.duration ?? draftDuration,
                                kind: draftKind, startMinute: entry.startMinute)) {
            draftTitle = ""
            forgetFieldUndo()
            focusNewTask()
        }
    }

    /// The field keeps its own undo history, which would answer the next ⌘Z with the cleared text
    /// instead of removing the task just added.
    private func forgetFieldUndo() {
        // Runs after SwiftUI has cleared the field and recorded that.
        Task { @MainActor in
            (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager?.removeAllActions()
        }
    }

    private func perform(_ action: PlannerAction) {
        guard !isBusy else { return }
        switch action {
        case .newTask: showingCalendar = false; focusNewTask()
        case .today: goToToday()
        case .previousDay: store.stepDay(-1)
        case .nextDay: store.stepDay(1)
        case .importCalendar: showCalendarImport()
        case .manageFixedTasks: showFixedTasks()
        case .manageCategories: showCategories()
        }
    }

    private func goToToday() {
        store.selectedDate = Calendar.current.startOfDay(for: .now)
        scrollRequest += 1
    }

    private func startDayIfNeeded() {
        guard automaticDayStart, Calendar.current.isDateInToday(store.selectedDate),
              lastDayStart != DayPlan.dayKey(.now), !showingCalendar, drag.session == nil else { return }
        showCalendarImport()
    }

    private func showCalendarImport() {
        guard !isBusy, !store.storageFailed else { return }
        newTaskFocused = false
        showingCalendar = false
        drag.reset()
        if Calendar.current.isDateInToday(store.selectedDate) { lastDayStart = DayPlan.dayKey(store.selectedDate) }
        showingCalendarImport = true
    }

    private func showFixedTasks() {
        newTaskFocused = false
        showingCalendar = false
        drag.reset()
        showingFixedTasks = true
    }

    private func showCategories() {
        newTaskFocused = false
        showingCalendar = false
        drag.reset()
        showingCategories = true
    }

    private func focusNewTask() {
        // Wait for native sheets and menus to finish returning their first responder.
        Task { @MainActor in
            guard !durationFocused, !showingCalendar, !isBusy, drag.session == nil else { return }
            newTaskFocused = true
        }
    }

    private func normalizeDraftKind() {
        if !store.categories.contains(where: { $0.id == draftKind }) { draftKind = store.defaultCategory.id }
    }
}

enum TaskListWidth {
    static let standard = 330.0
    static let range = 260.0...460.0
    static func clamped(_ width: Double) -> Double { min(range.upperBound, max(range.lowerBound, width)) }
}

/// The divider between the list and the timeline, which drags to resize the list.
private struct TaskListWidthHandle: View {
    @Binding var width: Double
    @State private var origin: Double?

    var body: some View {
        Divider()
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .resizePointer(vertical: false)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("planner"))
                            .onChanged { value in
                                let start = origin ?? TaskListWidth.clamped(width)
                                origin = start
                                width = TaskListWidth.clamped(start + value.translation.width)
                            }
                            .onEnded { _ in origin = nil }
                    )
                    .help("끌어서 목록 너비 조절")
                    .accessibilityHidden(true)
            }
            .zIndex(1)
    }
}

/// Scheduled time split by category.
private struct CategoryTimeBar: View {
    let shares: [(category: TaskCategory, minutes: Int)]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var summary: String {
        shares.isEmpty ? "배치한 시간 없음" : shares.map { "\($0.category.title) \(durationLabel($0.minutes))" }.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { proxy in
            let total = CGFloat(max(1, shares.reduce(0) { $0 + $1.minutes }))
            let width = proxy.size.width - CGFloat(max(0, shares.count - 1))
            HStack(spacing: 1) {
                ForEach(shares, id: \.category.id) { share in
                    share.category.color.frame(width: max(2, width * CGFloat(share.minutes) / total))
                        .transition(.opacity)
                }
            }
            .animation(PlannerMotion.progress(reduceMotion: reduceMotion), value: shares.map(\.minutes))
            .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: shares.map(\.category.colorHex))
        }
        .background(.quaternary)
        .clipShape(Capsule())
        .help(summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("분류별 배치 시간: \(summary)")
    }
}

/// The line that shows where a dragged, unplaced task will land.
private struct ReorderMark: View {
    let drag: TaskDragState
    let row: UUID
    let isLast: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let insertion = drag.insertion
        let above = insertion?.before == row
        let below = insertion != nil && insertion?.before == nil && isLast
        Color.clear
            .overlay(alignment: above ? .top : .bottom) {
                if above || below {
                    Capsule().fill(Color.accentColor).frame(height: 2)
                        .offset(y: (above ? -1 : 1) * (TaskListLayout.rowSpacing / 2 + 1))
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(PlannerMotion.hover(reduceMotion: reduceMotion), value: above || below)
    }
}

private struct TaskRow: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    let drag: TaskDragState
    let toggle: () -> Void
    let edit: () -> Void
    @State private var hovering = false

    var body: some View {
        TaskRowCard(task: task, category: store.category(for: task.kind), hovering: hovering, toggle: toggle, edit: edit)
            .onHover { hovering = $0 }
            .contextMenu { TaskMenu(task: task, store: store, toggle: toggle, edit: edit) }
            .modifier(TaskDragSource(task: task, store: store, drag: drag, appearance: .list(hovering: hovering)))
    }
}
