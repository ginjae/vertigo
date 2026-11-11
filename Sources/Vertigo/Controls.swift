import SwiftUI

enum ControlLayout {
    static let spacing: CGFloat = 8
    static let labelInset: CGFloat = 6
    static let iconWidth: CGFloat = 14
    static let sheetInset: CGFloat = 24
    static let editorWidth: CGFloat = 420
    static let formChoiceWidth: CGFloat = 156
    static let timeChoiceWidth: CGFloat = 64
    static let choiceSpacing: CGFloat = 20
}

private struct ControlHover<HoverShape: Shape>: ViewModifier {
    let shape: HoverShape
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                shape.fill(Color.primary.opacity(isEnabled && hovering ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

extension View {
    func controlHover<HoverShape: Shape>(in shape: HoverShape) -> some View {
        modifier(ControlHover(shape: shape))
    }
}

/// Native controls share one label geometry so icons do not change their optical insets.
struct ControlLabel: View {
    let title: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: ControlLayout.spacing) {
            if let systemImage {
                Image(systemName: systemImage)
                    .frame(width: ControlLayout.iconWidth)
                    .accessibilityHidden(true)
            }
            Text(title)
        }
        .fixedSize()
        .padding(.horizontal, ControlLayout.labelInset)
    }
}

struct ActionButton: View {
    let title: String
    var systemImage: String?
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            ControlLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}

struct IconActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).frame(width: 16, height: 16).padding(2)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct ChoicePicker<Selection: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Selection
    @ViewBuilder let content: () -> Content

    var body: some View {
        Picker(title, selection: $selection, content: content)
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .controlSize(.regular)
            .padding(.horizontal, ControlLayout.labelInset)
            .padding(.vertical, 3)
            .controlHover(in: Capsule())
    }
}

struct TaskCompletionButton: View {
    let task: DayTask
    let size: CGFloat
    let color: Color
    var weight: Font.Weight = .regular
    var idleColor: Color = .secondary
    var idleOpacity: Double = 1
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private var highlighted: Bool { isEnabled && hovering }

    var body: some View {
        Button(action: action) {
            Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                .font(.system(size: size, weight: weight))
                .foregroundStyle(task.isComplete || highlighted ? color : idleColor)
                .opacity(task.isComplete || highlighted ? 1 : idleOpacity)
                .frame(width: size, height: size)
                .background(Circle().fill(color.opacity(highlighted ? 0.18 : 0)))
                .overlay(Circle().strokeBorder(color.opacity(highlighted ? 0.65 : 0), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .accessibilityLabel(task.isComplete ? "완료 취소: \(task.title)" : "완료: \(task.title)")
        .help(task.isComplete ? "완료 취소" : "완료로 표시")
    }
}

struct ChoiceLabel: View {
    let title: String
    let systemImage: String
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 11))
                .foregroundStyle(color)
                .frame(width: ControlLayout.iconWidth)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}

struct TaskKindPicker: View {
    @Binding var selection: TaskKind

    var body: some View {
        ChoicePicker(title: "분류", selection: $selection) {
            ForEach(TaskKind.allCases) { kind in
                ChoiceLabel(title: kind.title, systemImage: "tag", color: kind.color).tag(kind)
            }
        }
        .help("분류 선택")
    }
}

struct TaskDurationPicker: View {
    @Binding var selection: Int
    var durations = Array(stride(from: 15, through: 720, by: 15))

    var body: some View {
        ChoicePicker(title: "소요 시간", selection: $selection) {
            ForEach(durations, id: \.self) { duration in
                ChoiceLabel(title: durationLabel(duration), systemImage: "clock").tag(duration)
            }
        }
        .help("소요 시간 선택")
    }
}
