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

/// Trailing words such as "14:00" and "1시간 30분" in the quick-add field set the schedule directly.
enum QuickEntry {
    struct Result: Equatable {
        var title: String
        var duration: Int?
        var startMinute: Int?
    }

    static func parse(_ text: String) -> Result {
        let plain = Result(title: text.trimmingCharacters(in: .whitespacesAndNewlines))
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var start: Int?, hours: Int?, minutes: Int?
        while words.count > 1, let word = words.last {
            if start == nil, let value = clock(word) {
                start = value
            } else if minutes == nil, let value = amount(word, unit: "분") {
                minutes = value
            } else if hours == nil, let value = amount(word, unit: "시간") {
                hours = value
            } else if hours == nil, minutes == nil, let split = word.range(of: "시간"),
                      let hour = Int(word[..<split.lowerBound]), let minute = amount(String(word[split.upperBound...]), unit: "분") {
                hours = hour
                minutes = minute
            } else {
                break
            }
            words.removeLast()
        }
        guard start != nil || hours != nil || minutes != nil else { return plain }
        var duration: Int?
        if hours != nil || minutes != nil {
            let (scaled, overflow) = (hours ?? 0).multipliedReportingOverflow(by: 60)
            let (total, overflowed) = scaled.addingReportingOverflow(minutes ?? 0)
            // Anything the planner cannot store exactly stays in the title, where it is visible.
            guard !overflow, !overflowed, TimeEntry.durationRange.contains(total), total.isMultiple(of: TimeEntry.step) else { return plain }
            duration = total
        }
        return Result(title: words.joined(separator: " "), duration: duration, startMinute: start)
    }

    private static func clock(_ word: String) -> Int? {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute), minute.isMultiple(of: TimeEntry.step) else { return nil }
        return hour * 60 + minute
    }

    private static func amount(_ word: String, unit: String) -> Int? {
        guard word.hasSuffix(unit) else { return nil }
        let digits = word.dropLast(unit.count)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }
}

struct TaskDurationInput: View {
    @Binding var selection: Int
    var focus: FocusState<Bool>.Binding?
    var showsIcon = true
    var onCommit: () -> Void = {}

    var body: some View {
        MinuteInput(selection: $selection, mode: .duration, focus: focus, showsIcon: showsIcon, onCommit: onCommit)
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
    let showsIcon: Bool
    var onCommit: () -> Void = {}
    @State private var draft: String
    @FocusState private var localFocus: Bool
    private var editing: Bool {
        get { (focus ?? $localFocus).wrappedValue }
        nonmutating set { (focus ?? $localFocus).wrappedValue = newValue }
    }

    init(selection: Binding<Int>, mode: Mode, focus: FocusState<Bool>.Binding? = nil, showsIcon: Bool = true, onCommit: @escaping () -> Void = {}) {
        _selection = selection
        self.mode = mode
        self.focus = focus
        self.showsIcon = showsIcon
        self.onCommit = onCommit
        _draft = State(initialValue: mode.format(selection.wrappedValue))
    }

    var body: some View {
        HStack(spacing: 5) {
            if showsIcon {
                Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: ControlLayout.iconWidth).accessibilityHidden(true)
            }
            TextField(mode == .duration ? "30" : "09:00", text: $draft)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).monospacedDigit()
                .foregroundStyle(editing ? Color.primary : Color.clear)
                .frame(width: mode.fieldWidth)
                .focused(focus ?? $localFocus)
                // Native fields handle typing; a Text readout animates changes while unfocused.
                .overlay(alignment: .trailing) {
                    Text(mode.format(selection)).monospacedDigit()
                        .animatedNumber(value: selection)
                        .padding(.trailing, 5)
                        .opacity(editing ? 0 : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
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
        .buttonStyle(QuietPressStyle())
        .buttonRepeatBehavior(.enabled)
        .controlHover(in: RoundedRectangle(cornerRadius: 3))
        .disabled(increasing ? selection >= mode.range.upperBound : selection <= mode.range.lowerBound)
        .accessibilityLabel(actionTitle)
        .accessibilityValue(mode == .duration ? durationLabel(selection) : clockLabel(selection))
        .help(actionTitle)
    }
}
