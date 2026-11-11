import SwiftUI

enum ControlLayout {
    static let spacing: CGFloat = 8
    static let labelInset: CGFloat = 6
    static let iconWidth: CGFloat = 14
    static let sheetInset: CGFloat = 24
    static let editorWidth: CGFloat = 420
    static let formChoiceWidth: CGFloat = 156
    static let timeChoiceWidth: CGFloat = 64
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
