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
    let hovering: Bool
    var toggle: () -> Void = {}
    var edit: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: toggle) {
                Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(task.isComplete ? task.kind.color : .secondary)
            }.buttonStyle(.plain).accessibilityLabel(task.isComplete ? "완료 취소: \(task.title)" : "완료: \(task.title)")
            VStack(alignment: .leading, spacing: 6) {
                Text(task.title).font(.system(size: 13, weight: .medium))
                    .strikethrough(task.isComplete).foregroundStyle(task.isComplete ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Circle().fill(task.kind.color).frame(width: 5, height: 5)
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
    let hovering: Bool
    let pointsPerMinute: CGFloat
    var toggle: () -> Void = {}
    var tint: Color?
    var showsCompactTime = false
    private var color: Color { tint ?? task.kind.color }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3)
                .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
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
            Button(action: toggle) {
                Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14)).opacity(task.isComplete ? 1 : 0.5)
            }.buttonStyle(.plain).accessibilityLabel(task.isComplete ? "완료 취소: \(task.title)" : "완료: \(task.title)")
        }
        .padding(.horizontal, 9)
        .frame(height: CGFloat(task.duration) * pointsPerMinute - 3)
        .foregroundStyle(color)
        .background(color.opacity(task.isComplete ? 0.05 : hovering ? 0.16 : 0.11), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(hovering ? 0.35 : 0.15)))
        .opacity(task.isComplete ? 0.65 : 1)
    }
}
