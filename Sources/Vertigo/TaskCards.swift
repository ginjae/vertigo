import SwiftUI

enum TaskCardAppearance: Equatable {
    static let dragOpacity = 0.65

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TaskCompletionButton(task: task, color: category.textColor(in: colorScheme), action: toggle)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                CategorySymbolView(category: category, size: 11)
                    .centeredOnFirstTextLine(fontSize: 13)
                Text(task.title).font(.system(size: 13, weight: .medium))
                    .strikethrough(task.isComplete).foregroundStyle(task.isComplete ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(task.startMinute == nil ? durationLabel(task.duration) : task.timeLabel)
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .animatedNumber(value: task.startMinute == nil ? durationLabel(task.duration) : task.timeLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: edit)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit() }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
        .background(Color(nsColor: .textBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        .animation(PlannerMotion.hover(reduceMotion: reduceMotion), value: hovering)
        .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: task.isComplete)
        .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: category.colorHex)
    }
}

struct TimelineTaskCard: View {
    let task: DayTask
    let category: TaskCategory
    let hovering: Bool
    let height: CGFloat
    var expandedFraction: Double?
    var animatesTime = true
    /// Replaces the category color, for a placement that cannot be dropped.
    var tint: Color?
    /// The block whose time includes now.
    var isCurrent = false
    /// False where an interactive completion button is laid over the same spot.
    var showsCompletion = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { tint ?? category.color }
    private var tone: Color { tint ?? category.textColor(in: colorScheme) }
    private var titleSize: CGFloat { min(14, max(9, (height * 0.74).rounded(.down))) }
    private var expanded: Double { expandedFraction ?? (height >= TimelineLayout.expandedCardHeight ? 1 : 0) }
    private var timeSummary: String { task.timeLabel + " · " + durationLabel(task.duration) }
    private var completionSize: CGFloat { TimelineLayout.completionSize(for: height) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: min(6, height / 3)) }
    private var feedback: Animation? { PlannerMotion.feedback(reduceMotion: reduceMotion) }
    private var hoverFeedback: Animation? { PlannerMotion.hover(reduceMotion: reduceMotion) }

    var body: some View {
        HStack(alignment: .center, spacing: TimelineLayout.cardSpacing) {
            RoundedRectangle(cornerRadius: 2).fill(accent.opacity(task.isComplete ? 0.45 : 1))
                .animation(feedback, value: task.isComplete)
                .animation(feedback, value: category.colorHex)
                .frame(width: TimelineLayout.barWidth).padding(.vertical, min(4, height / 5))
            Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                .contentTransition(PlannerMotion.symbolReplacement(reduceMotion: reduceMotion))
                .font(.system(size: completionSize, weight: .light))
                .foregroundStyle(tone).opacity(!showsCompletion ? 0 : task.isComplete ? 1 : 0.6)
                .animation(feedback, value: task.isComplete)
                .animation(feedback, value: category.colorHex)
                .frame(width: TimelineLayout.completionColumnWidth, height: completionSize)
                .accessibilityHidden(true)
            HStack(alignment: .center, spacing: 6) {
                CategorySymbolView(category: category, size: max(8, titleSize - 2), tint: tint)
                    .frame(width: TimelineLayout.categoryColumnWidth)
                    .opacity(task.isComplete ? 0.6 : 1)
                    .animation(feedback, value: task.isComplete)
                ZStack(alignment: .leading) {
                    if expanded < 1 {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            titleText
                            timeText.font(.system(size: min(11, titleSize)))
                                .foregroundStyle(tint ?? Color.secondary).fixedSize()
                        }
                        .opacity(1 - expanded)
                        .accessibilityHidden(expanded >= 0.5)
                    }
                    if expanded > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            titleText
                            timeText.font(.system(size: 12)).foregroundStyle(tint ?? Color.secondary)
                        }
                        .opacity(expanded)
                        .accessibilityHidden(expanded < 0.5)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, TimelineLayout.cardInset)
        .frame(height: height)
        .clipped()
        // Style feedback stays inside the card's frame, so it cannot retime its layout.
        .background {
            shape.fill(accent.opacity(task.isComplete ? 0.05 : hovering ? 0.17 : 0.12))
                .animation(hoverFeedback, value: hovering)
                .animation(feedback, value: task.isComplete)
                .animation(feedback, value: category.colorHex)
        }
        // An opaque base keeps the hour lines from running through the text.
        .background(Color(nsColor: .textBackgroundColor), in: shape)
        .overlay {
            if isCurrent {
                // Draw the current-time outline at the card's bounds, without interpolating its style.
                shape.strokeBorder(tone.opacity(0.75), lineWidth: 1.5)
                    .transaction { $0.animation = nil }
                    .transition(.identity)
            } else {
                shape.strokeBorder(tone, lineWidth: 1)
                    .animation(hoverFeedback) { border in
                        border.opacity(hovering ? 0.4 : 0.18)
                    }
                    .animation(feedback, value: category.colorHex)
                    .transition(.identity)
            }
        }
    }

    private var titleText: some View {
        Text(task.title).font(.system(size: titleSize, weight: .semibold))
            .strikethrough(task.isComplete).lineLimit(1)
            .foregroundStyle(tint ?? (task.isComplete ? Color.secondary : Color.primary))
            .animation(feedback, value: task.isComplete)
    }

    private var timeText: some View {
        Text(timeSummary).monospacedDigit()
            .contentTransition(animatesTime && !reduceMotion ? .numericText() : .identity)
            .animation(animatesTime ? feedback : nil, value: timeSummary)
    }
}
