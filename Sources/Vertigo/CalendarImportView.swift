import SwiftUI

struct CalendarImportView: View {
    @ObservedObject var store: PlannerStore
    @Binding var automatic: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("dayStartCalendarID") private var calendarID = ""
    @State private var day: Date
    @State private var showingDatePicker = false
    @State private var feed: CalendarFeed?
    @State private var request = Request()
    @State private var selectedEvents = Set<String>()
    @State private var categoryChoices: [String: TaskKind] = [:]
    @State private var selectedTasks = Set<UUID>()
    @State private var errorText: String?

    private struct Request: Equatable {
        let id = UUID()
        var askForAccess = false
        var keepSelection = false
    }

    init(store: PlannerStore, automatic: Binding<Bool>) {
        self.store = store
        _automatic = automatic
        _day = State(initialValue: Calendar.current.startOfDay(for: store.selectedDate))
    }

    // The sheet may stay open over midnight. Hidden tasks must never move with an import.
    private var carryOverIDs: Set<UUID> {
        Calendar.current.isDateInToday(day) ? selectedTasks : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("캘린더 일정 가져오기").font(.system(size: 22, weight: .semibold))
                Spacer()
                dateControls
            }
            .padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    calendarSection
                    if Calendar.current.isDateInToday(day) { carryOverSection }
                }
                .padding(.horizontal, ControlLayout.sheetInset).padding(.bottom, 20)
            }
            if let errorText {
                EditorValidationNotice(message: errorText)
                    .padding(.horizontal, ControlLayout.sheetInset).padding(.bottom, 12)
            }
            Divider()
            HStack(spacing: 12) {
                Toggle("하루에 한 번 자동으로 열기", isOn: $automatic).toggleStyle(.checkbox)
                Spacer()
                ActionButton(title: "닫기") { dismiss() }.keyboardShortcut(.cancelAction)
                let count = carryOverIDs.count + selectedEvents.count
                ActionButton(title: count == 0 ? "가져오기" : "\(count)개 가져오기", action: save)
                    .keyboardShortcut(.defaultAction).disabled(count == 0)
            }
            .padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 16)
        }
        .frame(width: 640, height: 490)
        .controlSize(.regular)
        .background(Color(nsColor: .windowBackgroundColor))
        .respectsReducedMotion()
        .onChange(of: calendarID) { reloadEvents() }
        .task(id: request) { await load(request) }
    }

    private var dateControls: some View {
        HStack(spacing: 6) {
            IconActionButton(title: "이전 날", systemImage: "chevron.left", circular: true) { stepDay(-1) }
            Button { showingDatePicker.toggle() } label: {
                HStack(spacing: 6) {
                    Text(day.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).year().month(.wide).day().weekday(.wide)))
                        .monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(width: 180)
            }
            .help("가져올 날짜 선택")
            .accessibilityLabel("가져올 날짜 선택")
            .accessibilityValue(day.formatted(date: .complete, time: .omitted))
            .popover(isPresented: $showingDatePicker, arrowEdge: .bottom) {
                CalendarPicker(selection: Binding(get: { day }, set: { selectDay($0) }))
                    .fixedSize().padding(12)
            }
            IconActionButton(title: "다음 날", systemImage: "chevron.right", circular: true) { stepDay(1) }
            ActionButton(title: "오늘", labelInset: 2) { selectDay(.now) }
                .disabled(Calendar.current.isDateInToday(day))
        }
        .fixedSize()
    }

    private func stepDay(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: day) { selectDay(date) }
    }

    private func selectDay(_ date: Date) {
        showingDatePicker = false
        let next = Calendar.current.startOfDay(for: date)
        guard next != day else { return }
        day = next
        selectedTasks.removeAll()
        reloadEvents()
    }

    private func reloadEvents() {
        feed = nil
        selectedEvents.removeAll()
        errorText = nil
        request = Request()
    }

    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("일정 선택", systemImage: "calendar").font(.headline)
                Spacer()
                if case .ready(let calendars, _) = feed, !calendars.isEmpty {
                    Picker("캘린더", selection: $calendarID) {
                        Text("모든 캘린더").tag("")
                        if !calendarID.isEmpty && !calendars.contains(where: { $0.id == calendarID }) {
                            Text("사용할 수 없는 캘린더").tag(calendarID)
                        }
                        ForEach(calendars) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().frame(maxWidth: 230, alignment: .trailing)
                }
                if feed != nil {
                    IconActionButton(title: "캘린더 새로 고침", systemImage: "arrow.clockwise") {
                        request = Request(keepSelection: true)
                    }
                }
            }

            switch feed {
            case nil:
                ProgressView("일정을 확인하고 있어요.").controlSize(.small).frame(maxWidth: .infinity).padding()
            case .needsPermission:
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Mac 캘린더에 Google 계정을 추가하면 일정을 볼 수 있어요.")
                        Text("일정을 읽으려면 전체 접근이 필요해요. 원본은 변경하지 않아요.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    ActionButton(title: "캘린더 연결") { request = Request(askForAccess: true) }
                }
                .padding(16).background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            case .unavailable(let message):
                EditorValidationNotice(message: message)
            case .ready(let calendars, let events):
                if !calendarID.isEmpty && !calendars.contains(where: { $0.id == calendarID }) {
                    hint("선택한 캘린더를 찾을 수 없어요. 다른 캘린더를 선택해 주세요.")
                } else if events.isEmpty {
                    hint("이날은 일정이 없어요. Google 일정이 안 보이면 Mac 캘린더의 계정 설정을 확인하세요.")
                } else {
                    let rows = store.calendarImports(events, on: day, selected: selectedEvents)
                    HStack {
                        Text("선택한 일정만 복사해요. 종일 일정이나 시간이 겹치는 일정은 ‘배치할 일’로 가져와요.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        selectAll(rows.filter { $0.task != nil }.map(\.id), selection: $selectedEvents)
                    }
                    Text("가져올 때 분류를 저장해요. 다음에도 같은 제목의 일정에 적용돼요.")
                        .font(.callout).foregroundStyle(.secondary)
                    EditorFieldGroup {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { EditorFieldDivider() }
                            eventRow(row)
                        }
                    }
                }
            }
        }
    }

    private func eventRow(_ row: CalendarImport) -> some View {
        let title = row.event.title
        return HStack(spacing: 12) {
            Toggle(isOn: includes(row.id, in: $selectedEvents)) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.event.timeLabel).monospacedDigit().frame(width: 92, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).fontWeight(.medium).lineLimit(1).help(title)
                        Text(row.event.calendarName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let note = row.note {
                            let warning = row.task != nil && row.event.start != nil && row.task?.startMinute == nil
                            let warningColor = colorScheme == .dark ? Color.orange : Color.brown
                            Text(note).font(.callout).foregroundStyle(warning ? warningColor : Color.secondary)
                                .lineLimit(1).truncationMode(.middle).help(note)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox).disabled(row.task == nil)
            if let task = row.task {
                TaskKindPicker(selection: Binding(
                    get: { categoryChoices[title] ?? task.kind },
                    set: { categoryChoices[title] = $0 }
                ), categories: store.categories)
                .labelsHidden().frame(width: 116)
                .accessibilityLabel("\(title) 분류")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var carryOverSection: some View {
        let sources = store.carryOverSources
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("지난 7일간 끝내지 못한 일", systemImage: "arrow.uturn.forward").font(.headline)
                Spacer()
                selectAll(sources.flatMap(\.tasks).map(\.id), selection: $selectedTasks)
            }
            if sources.isEmpty {
                hint("지난 7일간 남은 할 일이 없어요.")
            } else {
                Text("선택한 할 일은 원래 날짜에서 오늘의 ‘배치할 일’로 옮겨요.")
                    .font(.callout).foregroundStyle(.secondary)
                EditorFieldGroup {
                    ForEach(sources, id: \.key) { source in
                        ForEach(source.tasks) { task in
                            if task.id != sources.first?.tasks.first?.id { EditorFieldDivider() }
                            Toggle(isOn: includes(task.id, in: $selectedTasks)) {
                                HStack(spacing: 12) {
                                    Text(source.key).monospacedDigit().foregroundStyle(.secondary)
                                        .frame(width: 92, alignment: .leading)
                                    Text(task.title).lineLimit(1).help(task.title)
                                    Spacer()
                                    Text(durationLabel(task.duration)).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .toggleStyle(.checkbox).padding(.horizontal, 14).padding(.vertical, 11)
                        }
                    }
                }
            }
        }
    }

    private func hint(_ message: String) -> some View {
        Text(message).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func includes<ID: Hashable>(_ id: ID, in selection: Binding<Set<ID>>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(id) }, set: { enabled in
            if enabled { selection.wrappedValue.insert(id) } else { selection.wrappedValue.remove(id) }
        })
    }

    @ViewBuilder
    private func selectAll<ID: Hashable>(_ ids: [ID], selection: Binding<Set<ID>>) -> some View {
        if !ids.isEmpty {
            let all = selection.wrappedValue.count == ids.count
            Button(all ? "전체 해제" : "전체 선택") {
                selection.wrappedValue = all ? [] : Set(ids)
            }
            .buttonStyle(.link).font(.callout)
        }
    }

    private func load(_ request: Request) async {
        let previous = selectedEvents
        let preserve: Bool
        if case .ready = feed { preserve = request.keepSelection } else { preserve = false }
        selectedEvents = []
        feed = nil
        let result = await CalendarFeed.read(day: day, calendarID: calendarID, requestAccess: request.askForAccess)
        guard !Task.isCancelled, request == self.request else { return }
        if case .ready(_, let events) = result {
            let rows = store.calendarImports(events, on: day, selected: Set(events.map(\.id)))
            selectedEvents = Set(rows.compactMap { row in
                guard let task = row.task else { return nil }
                return (preserve ? previous.contains(row.id) : task.startMinute != nil) ? row.id : nil
            })
        }
        feed = result
    }

    private func save() {
        var events: [CalendarEvent] = []
        if case .ready(_, let available) = feed {
            events = available.filter { selectedEvents.contains($0.id) }
        }
        if store.importCalendarEvents(events, on: day, carryOverIDs: carryOverIDs, categoryChoices: categoryChoices) {
            dismiss()
        } else {
            errorText = store.message ?? "가져올 항목을 다시 확인해 주세요."
            store.message = nil
        }
    }
}
