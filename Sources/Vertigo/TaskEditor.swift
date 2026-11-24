import SwiftUI

struct TaskEditor: View {
    @ObservedObject var store: PlannerStore
    let original: DayTask
    @State private var task: DayTask
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: PlannerStore, original: DayTask) {
        self.store = store
        self.original = original
        var initial = original
        initial.kind = store.category(for: original.kind).id
        _task = State(initialValue: initial)
    }

    private var existing: Bool { store.tasks.contains { $0.id == original.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: ControlLayout.editorSpacing) {
            Text(existing ? "할 일 수정" : "새 할 일").font(.title2.weight(.semibold))
            TextField("무엇을 할까요?", text: $task.title)
                .textFieldStyle(.roundedBorder).font(.title3).focused($titleFocused)
                .accessibilityLabel("할 일 이름")
            EditorFieldGroup {
                TaskScheduleFields(task: $task, store: store)
            }
            if let errorText { EditorValidationNotice(message: errorText) }
            HStack {
                if existing {
                    ActionButton(title: "삭제", role: .destructive) { store.remove(original); dismiss() }
                }
                Spacer()
                ActionButton(title: "취소") { dismiss() }.keyboardShortcut(.cancelAction)
                ActionButton(title: existing ? "저장" : "추가", action: save).keyboardShortcut(.defaultAction)
                    .disabled(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(ControlLayout.editorInset).frame(width: ControlLayout.editorWidth)
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.regular)
        .quietEntrance()
        .respectsReducedMotion()
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: errorText)
        .onAppear { titleFocused = true }
        .onChange(of: task) { errorText = nil }
    }

    private func save() {
        do { try DayPlan.validate(task, among: store.tasks) }
        catch { errorText = error.localizedDescription; return }
        let saved = withTransaction(\.createsTimelineTask, !existing) { store.upsert(task) }
        if saved { dismiss() }
        else { errorText = store.message; store.message = nil }
    }
}

struct TaskScheduleFields: View {
    @Binding var task: DayTask
    @ObservedObject var store: PlannerStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            EditorFieldRow(title: "분류") {
                TaskKindPicker(selection: $task.kind, categories: store.categories)
                    .labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
            }
            EditorFieldDivider()
            EditorFieldRow(title: "소요 시간") {
                TaskDurationInput(selection: $task.duration)
                    .labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
            }
            EditorFieldDivider()
            EditorFieldRow(title: "시간 배치") {
                Toggle("시간 배치", isOn: Binding(
                    get: { task.startMinute != nil },
                    set: { scheduled in
                        withAnimation(PlannerMotion.layout(reduceMotion: reduceMotion)) {
                            task.startMinute = scheduled ? 9 * 60 : nil
                        }
                    }
                )).labelsHidden().toggleStyle(.switch)
            }
            if let start = task.startMinute {
                EditorFieldDivider()
                EditorFieldRow(title: "시작 시간") {
                    TaskStartTimeInput(selection: Binding(
                        get: { task.startMinute ?? 9 * 60 }, set: { task.startMinute = $0 }
                    ))
                    .frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
                }
                EditorFieldDivider()
                EditorFieldRow(title: "종료 시간") {
                    Text(clockLabel(start + task.duration)).monospacedDigit()
                        .animatedNumber(value: start + task.duration)
                }.foregroundStyle(.secondary)
            }
        }
    }
}
