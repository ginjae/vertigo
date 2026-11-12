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
    @State private var showingCalendar = false
    @State private var showingFixedTasks = false
    @State private var showingCategories = false
    @StateObject private var drag = TaskDragState()
    @State private var scrollRequest = 0
    @AppStorage("carryOverDismissedDay") private var carryOverDismissedDay = ""
    @Environment(\.undoManager) private var undoManager

    private var isBusy: Bool {
        editor != nil || showingFixedTasks || showingCategories || store.message != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                taskList.frame(width: 330)
                Divider()
                DayTimeline(store: store, drag: drag, scrollRequest: scrollRequest,
                            edit: { editor = $0 }, manageCategories: showCategories)
            }
            Divider()
            HStack(spacing: 0) {
                Label("할 일을 오른쪽 시간에 끌어 놓으세요", systemImage: "hand.draw")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .frame(width: 330, height: 44, alignment: .leading)
                    .background(.background.opacity(0.4))
                Divider()
                TimelineStatus(drag: drag)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }.frame(height: 44)
        }
        .coordinateSpace(name: "planner")
        .onPreferenceChange(TaskDragFramesKey.self) { drag.updateFrames($0, store: store) }
        .overlay(alignment: .topLeading) { TaskDragPreview(store: store, drag: drag).allowsHitTesting(false) }
        .onExitCommand { drag.reset() }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem {
                ActionButton(title: "고정 할 일 관리", systemImage: "pin", action: showFixedTasks)
                    .help("반복할 요일과 시간 관리")
            }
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
                Button { showingCalendar.toggle() } label: {
                    HStack(spacing: ControlLayout.spacing) {
                        Image(systemName: "calendar")
                            .frame(width: ControlLayout.iconWidth)
                        Text(store.selectedDate.formatted(.dateTime.locale(Locale(identifier: "ko_KR"))
                            .year().month(.twoDigits).day(.twoDigits)))
                            .monospacedDigit()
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
        .onAppear { normalizeDraftKind(); focusNewTask() }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onChange(of: store.categories.map(\.id)) { normalizeDraftKind() }
        .onChange(of: store.selectedDate) { showingCalendar = false; drag.reset(); focusNewTask() }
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in focusNewTask() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if let window = notification.object as? NSWindow, window === NSApp.mainWindow { focusNewTask() }
        }
        .sheet(item: $editor, onDismiss: focusNewTask) { task in TaskEditor(store: store, original: task) }
        .sheet(isPresented: $showingFixedTasks, onDismiss: focusNewTask) { FixedTasksView(store: store) }
        .sheet(isPresented: $showingCategories, onDismiss: focusNewTask) { CategoriesView(store: store) }
        .alert("계획을 확인해 주세요", isPresented: Binding(
            get: { !showingFixedTasks && !showingCategories && store.message != nil },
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

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text(Calendar.current.isDateInToday(store.selectedDate) ? "TODAY" : "DAILY PLAN")
                    .font(.system(size: 10, weight: .semibold)).tracking(2.5).foregroundStyle(.secondary)
                Text(store.selectedDate.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month(.wide).day().weekday(.wide)))
                    .font(.system(size: 27, weight: .semibold))
            }
            Spacer()
            HStack(spacing: 28) {
                summary(value: "\(store.completed)/\(store.tasks.count)", caption: "완료")
                summary(value: durationLabel(store.scheduledMinutes), caption: "배치한 시간")
                if !store.tasks.isEmpty {
                    ZStack {
                        Circle().stroke(.quaternary, lineWidth: 4)
                        Circle().trim(from: 0, to: Double(store.completed) / Double(store.tasks.count))
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    }.frame(width: 38, height: 38)
                }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 23)
    }

    private func summary(value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 18, weight: .medium)).monospacedDigit()
            Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("할 일").font(.headline)
                Spacer()
                Text("\(store.tasks.count)").foregroundStyle(.tertiary).monospacedDigit()
            }.padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 16)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(.secondary)
                    TextField("오늘 무엇을 할까요?", text: $draftTitle)
                        .textFieldStyle(.plain).onSubmit(addTask)
                        .focused($newTaskFocused)
                        .accessibilityLabel("새 할 일 이름")
                        .help("이름 뒤에 시간을 적으면 바로 배치돼요. 예: 회의 14:00 1시간")
                }
                HStack(spacing: 8) {
                    HStack(spacing: ControlLayout.choiceSpacing) {
                        TaskKindPicker(selection: $draftKind, categories: store.categories)
                            .labelsHidden().frame(width: 84)
                            .accessibilityLabel("새 할 일 분류")
                        TaskDurationInput(selection: $draftDuration, focus: $durationFocused, onCommit: focusNewTask)
                            .labelsHidden().fixedSize()
                    }
                    Spacer(minLength: 0)
                    ActionButton(title: "추가", labelInset: 0, action: addTask)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.controlSize(.regular)
            }
            .padding(12)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
            .padding(.horizontal, 18).padding(.bottom, 18)

            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if showsCarryOver { carryOverBanner }
                        if store.tasks.isEmpty { emptyList }
                        else {
                            taskSection("배치할 일", tasks: store.unscheduled, emptyHint: "모든 할 일이 제자리를 찾았어요.", acceptsReturns: true)
                                .taskDragRegion(.unscheduled)
                            if !store.scheduled.isEmpty { taskSection("시간이 정해진 일", tasks: store.scheduled) }
                            let done = store.tasks.filter(\.isComplete)
                            if !done.isEmpty { taskSection("완료", tasks: done) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
                }
                .taskDragRegion(.listViewport)
            }
        }
        .background(.background.opacity(0.4))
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

    private func taskSection(_ title: String, tasks: [DayTask], emptyHint: String? = nil, acceptsReturns: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: TaskListLayout.rowSpacing) {
            HStack {
                Text(title)
                Spacer()
                Text("\(tasks.count)").monospacedDigit()
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 5)
            if tasks.isEmpty, let emptyHint {
                Text(emptyHint).font(.system(size: 11)).foregroundStyle(.tertiary).padding(6)
            }
            ForEach(tasks) { task in
                TaskRow(task: task, store: store, drag: drag, edit: { editor = task })
            }
            if acceptsReturns && drag.hoveringUnscheduled, let task = returningTask {
                UnscheduledDropCard(task: task, category: store.category(for: task.kind), targeted: drag.returningToList)
                    .taskDragRegion(.returnCard)
                    .allowsHitTesting(false)
            }
        }
    }

    private var returningTask: DayTask? {
        store.tasks.first { $0.id == drag.taskID && $0.startMinute != nil && !$0.isComplete }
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
        case .manageFixedTasks: showFixedTasks()
        case .manageCategories: showCategories()
        }
    }

    private func goToToday() {
        store.selectedDate = Calendar.current.startOfDay(for: .now)
        scrollRequest += 1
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
            guard !durationFocused, editor == nil, !showingCalendar, !showingFixedTasks, !showingCategories,
                  store.message == nil, drag.session == nil else { return }
            newTaskFocused = true
        }
    }

    private func normalizeDraftKind() {
        if !store.categories.contains(where: { $0.id == draftKind }) { draftKind = store.defaultCategory.id }
    }
}

private struct TaskRow: View {
    let task: DayTask
    @ObservedObject var store: PlannerStore
    @ObservedObject var drag: TaskDragState
    let edit: () -> Void
    @State private var hovering = false

    var body: some View {
        TaskRowCard(task: task, category: store.category(for: task.kind), hovering: hovering, toggle: { store.toggle(task) }, edit: edit)
            .onHover { hovering = $0 }
            .contextMenu { TaskMenu(task: task, store: store, edit: edit) }
            .modifier(TaskDragSource(task: task, store: store, drag: drag, appearance: .list(hovering: hovering)))
    }
}
