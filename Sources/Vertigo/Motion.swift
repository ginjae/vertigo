import SwiftUI

private struct TimelineTaskCreationKey: TransactionKey {
    static let defaultValue = false
}

extension Transaction {
    var createsTimelineTask: Bool {
        get { self[TimelineTaskCreationKey.self] }
        set { self[TimelineTaskCreationKey.self] = newValue }
    }
}

/// Short, non-repeating motion shared by the planner's interactions.
enum PlannerMotion {
    static let completionHold: Duration = .milliseconds(170)
    static let timelineNavigationDuration = 0.24

    static func hover(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.06)
    }

    static func feedback(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.08)
    }

    static func layout(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.09)
    }

    static func progress(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.12)
    }

    static func taskChange(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.20)
    }

    static func timelineNavigation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: timelineNavigationDuration)
    }

    static func symbolReplacement(reduceMotion: Bool) -> ContentTransition {
        reduceMotion ? .identity : .symbolEffect(.replace, options: .speed(2))
    }

    static func rowTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)),
            removal: .opacity
        )
    }

    static func taskRowTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .leading))
        )
    }
}

/// Plain controls keep their layout and hit area while giving gentle press feedback.
struct QuietPressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? pressedScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.4)
            .animation(PlannerMotion.hover(reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(PlannerMotion.hover(reduceMotion: reduceMotion), value: isEnabled)
    }
}

private struct QuietEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || appeared ? 1 : 0)
            .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: appeared)
            .onAppear { appeared = true }
    }
}

private struct AnimatedNumber<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(PlannerMotion.feedback(reduceMotion: reduceMotion), value: value)
    }
}

private struct ReducedMotionPolicy: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

extension View {
    func quietEntrance() -> some View { modifier(QuietEntrance()) }

    func animatedNumber<Value: Equatable>(value: Value) -> some View {
        modifier(AnimatedNumber(value: value))
    }

    func respectsReducedMotion() -> some View { modifier(ReducedMotionPolicy()) }
}
