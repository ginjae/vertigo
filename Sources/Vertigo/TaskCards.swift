import SwiftUI

enum TaskCardAppearance: Equatable {
    case list(hovering: Bool)
    case timeline(hovering: Bool, pointsPerMinute: CGFloat)

    var isTimeBlock: Bool {
        if case .timeline = self { return true }
        return false
    }
}

// The source and the dragged copy share these views, including their controls and styling.
struct TaskRowCard: View {
    let task: DayTask
    let category: TaskCategory
    let hovering: Bool
    var toggle: () -> Void = {}
    var edit: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TaskCompletionButton(task: task, size: 18, color: category.textColor(in: colorScheme), weight: .light, action: toggle)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(category.emoji).font(.system(size: 12)).accessibilityHidden(true)
                    Text(task.title).font(.system(size: 13, weight: .medium))
                        .strikethrough(task.isComplete).foregroundStyle(task.isComplete ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 5) {
                    Circle().fill(category.color).overlay(Circle().strokeBorder(.quaternary, lineWidth: 0.5)).frame(width: 5, height: 5)
                    Text(task.startMinute == nil ? durationLabel(task.duration) : task.timeLabel)
                        .monospacedDigit()
                }.font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: edit)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit() }
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary)
                .opacity(hovering && !task.isComplete ? 1 : 0).padding(.top, 3).accessibilityHidden(true)
        }
        .padding(12)
        .background(hovering ? Color(nsColor: .controlBackgroundColor) : Color(nsColor: .textBackgroundColor).opacity(0.65),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

struct TimelineTaskCard: View {
    let task: DayTask
    let category: TaskCategory
    let hovering: Bool
    let pointsPerMinute: CGFloat
    var toggle: () -> Void = {}
    var tint: Color?
    var showsCompactTime = false
    @Environment(\.colorScheme) private var colorScheme
    private var color: Color { tint ?? category.color }
    private var labelColor: Color { tint ?? category.textColor(in: colorScheme) }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3)
                .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(category.emoji).font(.system(size: 12)).accessibilityHidden(true)
                    Text(task.title).font(.system(size: 12, weight: .medium))
                        .strikethrough(task.isComplete).lineLimit(1)
                    if showsCompactTime && task.duration < 30 {
                        Spacer(minLength: 0)
                        Text(task.timeLabel).font(.system(size: 10)).monospacedDigit()
                            .fixedSize().opacity(0.75)
                    }
                }
                if task.duration >= 30 {
                    Text(task.timeLabel + " · " + durationLabel(task.duration))
                        .font(.system(size: 10)).monospacedDigit().opacity(0.75)
                }
            }
            Spacer(minLength: 0)
            TaskCompletionButton(task: task, size: 14, color: labelColor, idleColor: labelColor, idleOpacity: 0.5, action: toggle)
        }
        .padding(.horizontal, 9)
        .frame(height: CGFloat(task.duration) * pointsPerMinute - 3)
        .foregroundStyle(labelColor)
        .background(color.opacity(task.isComplete ? 0.05 : hovering ? 0.16 : 0.11), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(labelColor.opacity(hovering ? 0.35 : 0.15)))
        .opacity(task.isComplete ? 0.65 : 1)
    }
}
