import Combine
import SwiftUI

@main
struct VertigoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = PlannerStore()
    @StateObject private var actions = PlannerActions()

    var body: some Scene {
        Window("Vertigo", id: "planner") {
            PlannerView(store: store, actions: actions)
                .frame(minWidth: 840, minHeight: 560)
        }
        .defaultSize(width: 1100, height: 820)
        .windowToolbarStyle(.unified)
        .commands { PlannerCommands(actions: actions) }
    }
}

enum PlannerAction {
    case newTask, today, previousDay, nextDay, manageFixedTasks, manageCategories
}

/// Carries menu commands to the planner window, which ignores them while a sheet is open.
@MainActor
final class PlannerActions: ObservableObject {
    let requests = PassthroughSubject<PlannerAction, Never>()
}

struct PlannerCommands: Commands {
    let actions: PlannerActions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("새 할 일") { actions.requests.send(.newTask) }.keyboardShortcut("n")
        }
        CommandMenu("계획") {
            Button("오늘") { actions.requests.send(.today) }.keyboardShortcut("t")
            Button("이전 날") { actions.requests.send(.previousDay) }.keyboardShortcut("[")
            Button("다음 날") { actions.requests.send(.nextDay) }.keyboardShortcut("]")
            Divider()
            Button("고정 할 일 관리…") { actions.requests.send(.manageFixedTasks) }
            Button("분류 관리…") { actions.requests.send(.manageCategories) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension TaskCategory {
    var color: Color {
        Self.color(hex: colorHex)
    }

    static func color(hex: String) -> Color {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x6B7280
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }

    static func hex(from color: Color) -> String {
        guard let value = NSColor(color).usingColorSpace(.sRGB) else { return "#6B7280" }
        func channel(_ component: CGFloat) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(value.redComponent), channel(value.greenComponent), channel(value.blueComponent))
    }

    func textColor(in scheme: ColorScheme) -> Color {
        let value = UInt32(colorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x6B7280
        let brightness = (Double((value >> 16) & 255) * 0.2126 + Double((value >> 8) & 255) * 0.7152 + Double(value & 255) * 0.0722) / 255
        if (scheme == .light && brightness > 0.7) || (scheme == .dark && brightness < 0.3) { return .primary }
        return color
    }
}
