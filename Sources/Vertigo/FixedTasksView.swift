import SwiftUI

struct FixedTasksView: View {
    @ObservedObject var store: PlannerStore
    @State private var editor: FixedTask?
    @State private var deleting: FixedTask?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("고정 할 일 관리").font(.system(size: 24, weight: .semibold))
                    Text("반복할 요일과 시간을 관리하세요.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                ActionButton(title: "고정 할 일 추가", systemImage: "plus") { editor = FixedTask(title: "") }
            }
            .padding(ControlLayout.sheetInset)

            if store.fixedTasks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "pin").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text("반복할 기본 계획을 만들어 보세요.").font(.headline)
                    Text("식사, 운동, 하루 정리처럼 반복되는 일을 추가할 수 있어요.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .quietEntrance()
                .transition(.opacity)
            } else {
                List {
                    ForEach(store.fixedTasks) { task in
                        let category = store.category(for: task.kind)
                        HStack(spacing: 16) {
                            CategorySymbolView(category: category, size: 18)
                                .frame(width: 38, height: 38)
                                .background(category.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(task.title).font(.system(size: 14, weight: .medium))
                                HStack(spacing: 12) {
                                    Text(category.title).foregroundStyle(category.textColor(in: colorScheme))
                                    Label {
                                        Text(task.startMinute == nil ? "시간 미지정" : task.template.timeLabel)
                                            .monospacedDigit().animatedNumber(value: task.template.timeLabel)
                                    } icon: {
                                        Image(systemName: "clock")
                                    }
                                    Text(durationLabel(task.duration))
                                        .monospacedDigit().animatedNumber(value: task.duration)
                                    Label(task.recurrenceLabel, systemImage: "repeat")
                                }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            ActionButton(title: "수정") { editor = task }
                                .accessibilityLabel("고정 할 일 수정: \(task.title)")
                            IconActionButton(title: "고정 할 일 삭제: \(task.title)", systemImage: "trash") {
                                deleting = task
                            }
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .contain)
                        .transition(.opacity)
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
                .padding(.horizontal, ControlLayout.sheetInset).padding(.bottom, ControlLayout.sheetInset)
                .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: store.fixedTasks)
                .transition(.opacity)
            }

            Divider()
            HStack(alignment: .bottom, spacing: 24) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("변경은 오늘과 앞으로의 계획에 반영되며, 완료 여부는 유지됩니다.")
                    Text("지난 기록과 날짜에서 따로 바꾼 일, 다른 일정과 겹치는 날은 기존 계획을 유지합니다.")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton(title: "완료") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 16)
        }
        .frame(width: 720, height: 480)
        .controlSize(.regular)
        .background(Color(nsColor: .windowBackgroundColor))
        .quietEntrance()
        .respectsReducedMotion()
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: store.fixedTasks.isEmpty)
        .sheet(item: $editor) { task in FixedTaskEditor(store: store, original: task) }
        // Deleting reaches every coming day, so it asks first.
        .confirmationDialog("‘\(deleting?.title ?? "")’ 고정 할 일을 삭제할까요?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { task in
            Button("삭제", role: .destructive) { _ = store.removeFixedTask(task) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("오늘과 앞으로의 계획에서 사라집니다. 완료한 일과 지난 기록은 그대로 둡니다.")
        }
        .alert("고정 할 일을 확인해 주세요", isPresented: Binding(
            get: { editor == nil && store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("확인", role: .cancel) { store.message = nil }
        } message: { Text(store.message ?? "") }
    }
}

private struct FixedTaskEditor: View {
    @ObservedObject var store: PlannerStore
    let original: FixedTask
    @State private var draft: DayTask
    @State private var repeatEveryDay: Bool
    @State private var weekdays: Set<Weekday>
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: PlannerStore, original: FixedTask) {
        self.store = store
        self.original = original
        var initial = original.template
        initial.kind = store.category(for: original.kind).id
        _draft = State(initialValue: initial)
        _repeatEveryDay = State(initialValue: original.weekdays == Weekday.everyDay)
        _weekdays = State(initialValue: original.weekdays == Weekday.everyDay
                          ? [.monday, .tuesday, .wednesday, .thursday, .friday] : original.weekdays)
    }

    private var existing: Bool { store.fixedTasks.contains { $0.id == original.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: ControlLayout.editorSpacing) {
            Text(existing ? "고정 할 일 수정" : "고정 할 일 추가").font(.title2.weight(.semibold))
            TextField("어떤 일을 반복할까요?", text: $draft.title)
                .textFieldStyle(.roundedBorder).font(.title3).focused($titleFocused)
                .accessibilityLabel("고정 할 일 이름")
            EditorFieldGroup {
                EditorFieldRow(title: "반복") {
                    ChoicePicker(title: "반복", selection: $repeatEveryDay) {
                        ChoiceLabel(title: "매일", systemImage: "repeat").tag(true)
                        ChoiceLabel(title: "특정 요일", systemImage: "calendar").tag(false)
                    }.labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
                }
                if !repeatEveryDay {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: ControlLayout.spacing) {
                            ForEach(Weekday.displayOrder) { weekday in
                                Toggle(isOn: Binding(
                                    get: { weekdays.contains(weekday) },
                                    set: { if $0 { weekdays.insert(weekday) } else { weekdays.remove(weekday) } }
                                )) { Text(weekday.title).frame(minWidth: 22) }
                                .toggleStyle(.button)
                                .buttonBorderShape(.capsule)
                                .controlHover(in: Capsule())
                                .accessibilityLabel("\(weekday.title)요일 반복")
                            }
                        }
                        Text("반복할 요일을 여러 개 선택할 수 있어요.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, ControlLayout.fieldInset).padding(.bottom, 10)
                    .transition(.opacity)
                }
                EditorFieldDivider()
                TaskScheduleFields(task: $draft, store: store)
            }
            .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: repeatEveryDay)
            if let errorText {
                EditorValidationNotice(message: errorText)
            }
            HStack {
                Spacer()
                ActionButton(title: "취소") { dismiss() }.keyboardShortcut(.cancelAction)
                ActionButton(title: existing ? "저장" : "추가", action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!repeatEveryDay && weekdays.isEmpty))
            }
        }
        .padding(ControlLayout.editorInset).frame(width: ControlLayout.editorWidth)
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.regular)
        .quietEntrance()
        .respectsReducedMotion()
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: errorText)
        .onAppear { titleFocused = true }
        .onChange(of: draft) { errorText = nil }
        .onChange(of: repeatEveryDay) { errorText = nil }
        .onChange(of: weekdays) { errorText = nil }
    }

    private func save() {
        let task = FixedTask(id: original.id, title: draft.title, duration: draft.duration,
                             kind: draft.kind, startMinute: draft.startMinute,
                             weekdays: repeatEveryDay ? Weekday.everyDay : weekdays)
        if store.upsertFixedTask(task) { dismiss() }
        else { errorText = store.message; store.message = nil }
    }
}
