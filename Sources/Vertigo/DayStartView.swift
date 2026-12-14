import SwiftUI

struct DayStartView: View {
    @ObservedObject var store: PlannerStore
    let day: Date
    @Binding var automatic: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("dayStartCalendarID") private var calendarID = ""
    @State private var feed: CalendarFeed?
    @State private var request = Request()
    @State private var selectedEvents = Set<String>()
    @State private var selectedTasks = Set<UUID>()
    @State private var errorText: String?

    private struct Request: Equatable {
        let id = UUID()
        var askForAccess = false
        var keepSelection = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("하루 시작").font(.system(size: 24, weight: .semibold))
                Text(day.formatted(.dateTime.locale(Locale(identifier: "ko_KR")).month(.wide).day().weekday(.wide)))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    calendarSection
                    carryOverSection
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
                ActionButton(title: "건너뛰기") { dismiss() }.keyboardShortcut(.cancelAction)
                let count = selectedTasks.count + selectedEvents.count
                ActionButton(title: count == 0 ? "가져오기" : "\(count)개 가져오기", action: save)
                    .keyboardShortcut(.defaultAction).disabled(count == 0)
            }
            .padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 16)
        }
        .frame(width: 640, height: 490)
        .controlSize(.regular)
        .background(Color(nsColor: .windowBackgroundColor))
        .respectsReducedMotion()
        .onChange(of: calendarID) { request = Request() }
        .task(id: request) { await load(request) }
    }

    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("캘린더 일정", systemImage: "calendar").font(.headline)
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
                        Text("Mac 캘린더에 Google 계정을 추가하면 오늘 일정을 볼 수 있어요.")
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
                    hint("오늘 일정이 없어요. Google 일정이 안 보이면 Mac 캘린더의 계정 설정을 확인하세요.")
                } else {
                    let rows = store.calendarImports(events, selected: selectedEvents)
                    HStack {
                        Text("선택한 일정만 복사해요. 종일 일정이나 시간이 겹치는 일정은 ‘배치할 일’로 가져와요.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        selectAll(rows.filter { $0.task != nil }.map(\.id), selection: $selectedEvents)
                    }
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
        Toggle(isOn: includes(row.id, in: $selectedEvents)) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(row.event.timeLabel).monospacedDigit().frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.event.title).fontWeight(.medium).lineLimit(1)
                    Text(row.event.calendarName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(row.event.title)
                Spacer(minLength: 0)
                if let note = row.note {
                    let warning = row.task != nil && row.event.start != nil && row.task?.startMinute == nil
                    let warningColor = colorScheme == .dark ? Color.orange : Color.brown
                    Text(note).font(.callout).foregroundStyle(warning ? warningColor : Color.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 218, alignment: .trailing).help(note)
                }
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox).disabled(row.task == nil)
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
        guard !Task.isCancelled else { return }
        if case .ready(_, let events) = result {
            let rows = store.calendarImports(events, selected: Set(events.map(\.id)))
            selectedEvents = Set(rows.compactMap { row in
                guard let task = row.task else { return nil }
                return (preserve ? previous.contains(row.id) : task.startMinute != nil) ? row.id : nil
            })
        }
        feed = result
    }

    private func save() {
        guard Calendar.current.isDateInToday(day) else {
            store.tick(.now)
            return
        }
        var events: [CalendarEvent] = []
        if case .ready(_, let available) = feed {
            events = available.filter { selectedEvents.contains($0.id) }
        }
        if store.importToday(events: events, carryOverIDs: selectedTasks) {
            dismiss()
        } else {
            errorText = store.message ?? "가져올 항목을 다시 확인해 주세요."
            store.message = nil
        }
    }
}
