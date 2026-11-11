import SwiftUI

struct TaskEditor: View {
    @ObservedObject var store: PlannerStore
    let original: DayTask
    @State private var task: DayTask
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: PlannerStore, original: DayTask) {
        self.store = store
        self.original = original
        _task = State(initialValue: original)
    }

    private var existing: Bool { store.tasks.contains { $0.id == original.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(existing ? "할 일 수정" : "새 할 일").font(.title2.weight(.semibold))
            TextField("무엇을 할까요?", text: $task.title)
                .textFieldStyle(.roundedBorder).font(.title3).focused($titleFocused)
                .accessibilityLabel("할 일 이름")
            Form {
                TaskScheduleFields(task: $task)
            }.formStyle(.grouped)
            if let errorText { Text(errorText).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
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
        .padding(ControlLayout.sheetInset).frame(width: ControlLayout.editorWidth)
        .controlSize(.regular)
        .onAppear { titleFocused = true }
        .onChange(of: task) { errorText = nil }
    }

    private func save() {
        do { try DayPlan.validate(task, among: store.tasks) }
        catch { errorText = error.localizedDescription; return }
        if store.upsert(task) { dismiss() }
        else { errorText = store.message; store.message = nil }
    }
}

struct TaskScheduleFields: View {
    @Binding var task: DayTask

    var body: some View {
        Group {
            LabeledContent("분류") {
                TaskKindPicker(selection: $task.kind)
                    .labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
            }
            LabeledContent("소요 시간") {
                TaskDurationPicker(selection: $task.duration)
                    .labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
            }
            Toggle("시간 배치", isOn: Binding(
                get: { task.startMinute != nil }, set: { task.startMinute = $0 ? 9 * 60 : nil }
            )).toggleStyle(.switch)
            if let start = task.startMinute {
                HStack {
                    Text("시작 시간")
                    Spacer()
                    HStack(spacing: 6) {
                        ChoicePicker(title: "시", selection: Binding(get: { start / 60 }, set: { task.startMinute = $0 * 60 + start % 60 })) {
                            ForEach(0..<24) { Text(String(format: "%02d", $0)).tag($0) }
                        }.labelsHidden().frame(width: ControlLayout.timeChoiceWidth)
                        Text(":")
                        ChoicePicker(title: "분", selection: Binding(get: { start % 60 }, set: { task.startMinute = start / 60 * 60 + $0 })) {
                            ForEach([0, 15, 30, 45], id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }.labelsHidden().frame(width: ControlLayout.timeChoiceWidth)
                    }
                    .monospacedDigit()
                    .frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
                }
                .accessibilityElement(children: .contain)
                LabeledContent("종료 시간", value: clockLabel(start + task.duration))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
