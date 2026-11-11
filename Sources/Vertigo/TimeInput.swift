import SwiftUI

enum TimeEntry {
    static let step = 15
    static let durationRange = 15...720
    static let startRange = 0...1425

    static func duration(from text: String) -> Int? {
        guard let minutes = Int(text), minutes >= 0 else { return nil }
        return DayPlan.snapped(Double(min(durationRange.upperBound, max(durationRange.lowerBound, minutes))))
    }

    static func start(from text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let hour: Int, minute: Int
        if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
            hour = h
            minute = m
        } else if parts.count == 1, !text.isEmpty, text.count <= 4, let number = Int(text) {
            hour = text.count <= 2 ? number : number / 100
            minute = text.count <= 2 ? 0 : number % 100
        } else {
            return nil
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return min(startRange.upperBound, DayPlan.snapped(Double(hour * 60 + minute)))
    }
}

struct TaskDurationInput: View {
    @Binding var selection: Int
    var focus: FocusState<Bool>.Binding?
    var onCommit: () -> Void = {}

    var body: some View {
        MinuteInput(selection: $selection, mode: .duration, focus: focus, onCommit: onCommit)
    }
}

struct TaskStartTimeInput: View {
    @Binding var selection: Int

    var body: some View {
        MinuteInput(selection: $selection, mode: .start)
    }
}

private struct MinuteInput: View {
    enum Mode {
        case duration, start

        var title: String { self == .duration ? "소요 시간" : "시작 시간" }
        var range: ClosedRange<Int> { self == .duration ? TimeEntry.durationRange : TimeEntry.startRange }
        var fieldWidth: CGFloat { self == .duration ? 34 : 56 }
        var help: String {
            self == .duration ? "분 단위로 입력하세요. 15분씩 조절할 수 있어요. (15–720분)" : "24시간 형식으로 입력하세요. 예: 09:30 · 15분씩 조절할 수 있어요."
        }
        func format(_ value: Int) -> String { self == .duration ? String(value) : clockLabel(value) }
        func parse(_ text: String) -> Int? { self == .duration ? TimeEntry.duration(from: text) : TimeEntry.start(from: text) }
        func clean(_ text: String) -> String {
            String(text.filter { "0123456789".contains($0) || (self == .start && $0 == ":") })
        }
    }

    @Binding var selection: Int
    let mode: Mode
    var focus: FocusState<Bool>.Binding?
    var onCommit: () -> Void = {}
    @State private var draft: String
    @FocusState private var localFocus: Bool
    private var editing: Bool {
        get { (focus ?? $localFocus).wrappedValue }
        nonmutating set { (focus ?? $localFocus).wrappedValue = newValue }
    }

    init(selection: Binding<Int>, mode: Mode, focus: FocusState<Bool>.Binding? = nil, onCommit: @escaping () -> Void = {}) {
        _selection = selection
        self.mode = mode
        self.focus = focus
        self.onCommit = onCommit
        _draft = State(initialValue: mode.format(selection.wrappedValue))
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: ControlLayout.iconWidth).accessibilityHidden(true)
            TextField(mode == .duration ? "30" : "09:00", text: $draft)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).monospacedDigit()
                .frame(width: mode.fieldWidth)
                .focused(focus ?? $localFocus)
                .accessibilityLabel(mode == .duration ? "소요 시간(분)" : "시작 시간(24시간)")
                .onSubmit {
                    finishEditing()
                    editing = false
                    onCommit()
                }
            if mode == .duration { Text("분").foregroundStyle(.secondary) }
            VStack(spacing: 0) {
                stepButton(increasing: true)
                Divider().padding(.horizontal, 3)
                stepButton(increasing: false)
            }
            .frame(width: 18)
            .fixedSize()
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary).allowsHitTesting(false)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4).padding(.vertical, 2)
        .help(mode.help)
        .onChange(of: draft) {
            let cleaned = mode.clean(draft)
            if draft != cleaned { draft = cleaned }
            // Publish valid input while editing so clicking Save never uses an old value.
            if let value = mode.parse(cleaned), selection != value { selection = value }
        }
        .onChange(of: selection) { if !editing { draft = mode.format(selection) } }
        .onChange(of: editing) { if !editing { finishEditing() } }
    }

    private func finishEditing() {
        if let value = mode.parse(draft) { selection = value }
        draft = mode.format(selection)
    }

    private func stepButton(increasing: Bool) -> some View {
        let actionTitle = mode.title + " 15분 " + (mode == .duration
            ? (increasing ? "늘리기" : "줄이기") : (increasing ? "늦추기" : "앞당기기"))
        return Button {
            let bounded = min(mode.range.upperBound, max(mode.range.lowerBound, selection))
            let value = min(mode.range.upperBound, max(mode.range.lowerBound, bounded + (increasing ? TimeEntry.step : -TimeEntry.step)))
            selection = value
            draft = mode.format(value)
            editing = false
            onCommit()
        } label: {
            Image(systemName: increasing ? "chevron.up" : "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .frame(width: 18, height: 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .controlHover(in: RoundedRectangle(cornerRadius: 3))
        .disabled(increasing ? selection >= mode.range.upperBound : selection <= mode.range.lowerBound)
        .accessibilityLabel(actionTitle)
        .accessibilityValue(mode == .duration ? durationLabel(selection) : clockLabel(selection))
        .help(actionTitle)
    }
}
