import SwiftUI

@main
struct VertigoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = PlannerStore()

    var body: some Scene {
        Window("Vertigo", id: "planner") {
            PlannerView(store: store)
                .frame(minWidth: 840, minHeight: 560)
        }
        .defaultSize(width: 1100, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension TaskKind {
    var color: Color {
        switch self {
        case .focus: Color(red: 0.55, green: 0.36, blue: 0.68)
        case .work: Color(red: 0.24, green: 0.40, blue: 0.82)
        case .life: Color(red: 0.29, green: 0.54, blue: 0.43)
        }
    }
}
