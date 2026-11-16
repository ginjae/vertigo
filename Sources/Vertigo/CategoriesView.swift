import SwiftUI

struct CategoriesView: View {
    @ObservedObject var store: PlannerStore
    @State private var editor: TaskCategory?
    @State private var deleting: TaskCategory?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("분류 관리").font(.system(size: 24, weight: .semibold))
                    Text("기호와 색으로 할 일을 구분하세요.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                ActionButton(title: "분류 추가", systemImage: "plus") { editor = TaskCategory(title: "") }
            }.padding(ControlLayout.sheetInset)

            List {
                ForEach(store.categories) { category in
                    HStack(spacing: 14) {
                        CategorySymbolView(category: category, size: 20)
                            .frame(width: 40, height: 40)
                            .background(category.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(category.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            let usage = store.categoryUsage(category.id)
                            Text("할 일 \(usage.tasks)개 · 고정 할 일 \(usage.fixedTasks)개")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ActionButton(title: "수정") { editor = category }
                            .accessibilityLabel("분류 수정: \(category.title)")
                        IconActionButton(title: "분류 삭제: \(category.title)", systemImage: "trash") { deleting = category }
                            .disabled(store.categories.count == 1)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .contain)
                    .transition(.opacity)
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
            .padding(.horizontal, ControlLayout.sheetInset).padding(.bottom, ControlLayout.sheetInset)
            .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: store.categories)

            Divider()
            HStack(spacing: 20) {
                Text("분류를 수정하면 기존 할 일과 고정 할 일에도 반영됩니다.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                ActionButton(title: "완료") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, ControlLayout.sheetInset).padding(.vertical, 16)
        }
        .frame(width: 620, height: 400).controlSize(.regular)
        .background(Color(nsColor: .windowBackgroundColor))
        .quietEntrance()
        .respectsReducedMotion()
        .sheet(item: $editor) { category in CategoryEditor(store: store, original: category) }
        .sheet(item: $deleting) { category in CategoryDeletion(store: store, original: category) }
    }
}

private struct CategoryEditor: View {
    @ObservedObject var store: PlannerStore
    let original: TaskCategory
    @State private var draft: TaskCategory
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let palette = ["#8C5CAD", "#3D66D1", "#4A8A6E", "#139BA5", "#D38231", "#CF647C", "#B39729", "#6B7280"]
    private var existing: Bool { store.categories.contains { $0.id == original.id } }

    init(store: PlannerStore, original: TaskCategory) {
        self.store = store
        self.original = original
        _draft = State(initialValue: original)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ControlLayout.editorSpacing) {
            Text(existing ? "분류 수정" : "새 분류").font(.title2.weight(.semibold))
            TextField("분류 이름", text: $draft.title)
                .textFieldStyle(.roundedBorder).font(.title3).focused($titleFocused)
                .accessibilityLabel("분류 이름")
            EditorFieldGroup {
                EditorFieldRow(title: "기호") {
                    ChoicePicker(title: "분류 기호", selection: $draft.symbol) {
                        ForEach(CategorySymbol.allCases) { symbol in
                            ChoiceLabel(title: symbol.title, systemImage: symbol.rawValue).tag(symbol)
                        }
                    }.labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
                }
                EditorFieldDivider()
                EditorFieldRow(title: "색상") {
                    Text(draft.colorHex).font(.system(size: 11)).monospaced().foregroundStyle(.secondary)
                    ColorPicker("분류 색상", selection: Binding(
                        get: { draft.color }, set: { draft.colorHex = TaskCategory.hex(from: $0) }
                    ), supportsOpacity: false).labelsHidden()
                }
                HStack(spacing: 10) {
                    ForEach(palette, id: \.self) { hex in
                        Button {
                            draft.colorHex = hex
                        } label: {
                            Circle().fill(TaskCategory.color(hex: hex))
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if draft.colorHex == hex {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white).transition(.opacity)
                                    }
                                }
                                .padding(3)
                                .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: draft.colorHex == hex)
                        }
                        .buttonStyle(QuietPressStyle()).controlHover(in: Circle())
                        .accessibilityLabel("분류 색상 \(hex)")
                        .accessibilityValue(draft.colorHex == hex ? "선택됨" : "선택 안 됨")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, ControlLayout.fieldInset).padding(.bottom, 10)
            }
            HStack(spacing: 12) {
                CategorySymbolView(category: draft, size: 24).frame(width: 36, height: 36)
                Text(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "분류 미리보기" : draft.title)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                RoundedRectangle(cornerRadius: 2).fill(draft.color).frame(width: 4, height: 28)
            }
            .padding(10)
            .background(draft.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(draft.color.opacity(0.2)))
            .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: draft.colorHex)
            if let errorText { EditorValidationNotice(message: errorText) }
            HStack {
                Spacer()
                ActionButton(title: "취소") { dismiss() }.keyboardShortcut(.cancelAction)
                ActionButton(title: existing ? "저장" : "추가", action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(ControlLayout.editorInset).frame(width: ControlLayout.editorWidth)
        .fixedSize(horizontal: false, vertical: true).controlSize(.regular)
        .quietEntrance()
        .respectsReducedMotion()
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: errorText)
        .onAppear { titleFocused = true }
        .onChange(of: draft) { errorText = nil }
    }

    private func save() {
        if store.upsertCategory(draft) { dismiss() }
        else { errorText = store.message; store.message = nil }
    }
}

private struct CategoryDeletion: View {
    @ObservedObject var store: PlannerStore
    let original: TaskCategory
    @State private var replacement: TaskKind
    @State private var errorText: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: PlannerStore, original: TaskCategory) {
        self.store = store
        self.original = original
        _replacement = State(initialValue: store.categories.first { $0.id != original.id }?.id ?? original.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ControlLayout.editorSpacing) {
            Text("분류 삭제").font(.title2.weight(.semibold))
            Text("‘\(original.title)’ 분류를 삭제합니다.")
            let usage = store.categoryUsage(original.id)
            if usage.tasks + usage.fixedTasks > 0 {
                Text("연결된 할 일 \(usage.tasks)개와 고정 할 일 \(usage.fixedTasks)개의 분류를 함께 변경합니다.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                EditorFieldGroup {
                    EditorFieldRow(title: "옮길 분류") {
                        TaskKindPicker(selection: $replacement, categories: store.categories.filter { $0.id != original.id })
                            .labelsHidden().frame(width: ControlLayout.formChoiceWidth, alignment: .trailing)
                    }
                }
            }
            if let errorText { EditorValidationNotice(message: errorText) }
            HStack {
                Spacer()
                ActionButton(title: "취소") { dismiss() }.keyboardShortcut(.cancelAction)
                ActionButton(title: "삭제", role: .destructive) {
                    if store.removeCategory(original.id, replacingWith: replacement) { dismiss() }
                    else { errorText = store.message; store.message = nil }
                }
            }
        }
        .padding(ControlLayout.editorInset).frame(width: ControlLayout.editorWidth)
        .fixedSize(horizontal: false, vertical: true).controlSize(.regular)
        .quietEntrance()
        .respectsReducedMotion()
        .animation(PlannerMotion.layout(reduceMotion: reduceMotion), value: errorText)
    }
}
