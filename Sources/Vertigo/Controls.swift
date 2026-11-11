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
    static let editorInset: CGFloat = 20
    static let editorSpacing: CGFloat = 14
    static let fieldInset: CGFloat = 12
    static let fieldHeight: CGFloat = 36
}

struct EditorFieldGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct EditorFieldRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 12)
            content()
        }
        .font(.system(size: 13))
        .padding(.horizontal, ControlLayout.fieldInset)
        .frame(minHeight: ControlLayout.fieldHeight)
        .accessibilityElement(children: .contain)
    }
}

struct EditorFieldDivider: View {
    var body: some View { Divider().padding(.horizontal, ControlLayout.fieldInset) }
}

struct EditorValidationNotice: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14)).foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.orange.opacity(0.16)))
        .accessibilityElement(children: .combine)
    }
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
    var horizontalInset: CGFloat = ControlLayout.labelInset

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
        .padding(.horizontal, horizontalInset)
    }
}

struct ActionButton: View {
    let title: String
    var systemImage: String?
    var role: ButtonRole?
    var labelInset: CGFloat = ControlLayout.labelInset
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            ControlLabel(title: title, systemImage: systemImage, horizontalInset: labelInset)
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
    var size: CGFloat = 18
    let color: Color
    var weight: Font.Weight = .light
    var idleColor: Color = .secondary
    var idleOpacity: Double = 1
    var hitSize: CGFloat?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private var highlighted: Bool { isEnabled && hovering }
    private var targetSize: CGFloat { max(size, hitSize ?? size) }

    var body: some View {
        Button(action: action) {
            Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                .font(.system(size: size, weight: weight))
                .foregroundStyle(task.isComplete || highlighted ? color : idleColor)
                .opacity(task.isComplete || highlighted ? 1 : idleOpacity)
                .frame(width: size, height: size)
                .background(Circle().fill(color.opacity(highlighted ? 0.18 : 0)))
                .overlay(Circle().strokeBorder(color.opacity(highlighted ? 0.65 : 0), lineWidth: 1))
                .frame(width: targetSize, height: targetSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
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
    let categories: [TaskCategory]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ChoicePicker(title: "분류", selection: $selection) {
            ForEach(categories) { category in
                Label {
                    Text(category.title)
                } icon: {
                    Image(nsImage: menuIcon(for: category)).renderingMode(.original)
                }
                .tag(category.id)
            }
        }
        .help("분류 선택")
    }

    private func menuIcon(for category: TaskCategory) -> NSImage {
        let size = NSSize(width: ControlLayout.iconWidth, height: ControlLayout.iconWidth)
        let symbol = NSImage(systemSymbolName: category.symbol.rawValue, accessibilityDescription: category.symbol.title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        let tint = NSColor(category.textColor(in: colorScheme))
        // Native menu items discard SwiftUI foreground styles. Bake the tint into a non-template image.
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let symbol, symbol.size.width > 0, symbol.size.height > 0 else { return false }
            let scale = min(bounds.width / symbol.size.width, bounds.height / symbol.size.height)
            let width = symbol.size.width * scale, height = symbol.size.height * scale
            symbol.draw(in: NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height))
            tint.setFill()
            bounds.fill(using: .sourceIn)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = category.symbol.title
        return image
    }
}

struct CategorySymbolView: View {
    let category: TaskCategory
    var size: CGFloat = 12
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: category.symbol.rawValue)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(category.textColor(in: colorScheme))
            .frame(width: size + 2, height: size + 2)
            .accessibilityHidden(true)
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
