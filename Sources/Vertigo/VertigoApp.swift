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
