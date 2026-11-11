import Foundation

struct TaskCategory: Codable, Identifiable, Equatable, Sendable {
    var id = TaskKind(rawValue: UUID().uuidString.lowercased())
    var title: String
    var emoji = "🏷️"
    var colorHex = "#8C5CAD"

    static var defaults: [Self] {
        [Self(id: .focus, title: "집중", emoji: "🎯", colorHex: "#8C5CAD"),
         Self(id: .work, title: "업무", emoji: "💼", colorHex: "#3D66D1"),
         Self(id: .life, title: "일상", emoji: "🌿", colorHex: "#4A8A6E")]
    }

    static func normalizedColor(_ value: String) -> String? {
        var digits = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, digits.allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        return "#" + digits
    }

    static func isSingleEmoji(_ value: String) -> Bool {
        value.count == 1 && value.unicodeScalars.contains { $0.properties.isEmoji } &&
            value.unicodeScalars.contains { !$0.isASCII }
    }
}

enum CategoryError: LocalizedError {
    case invalidTitle, duplicateTitle, invalidEmoji, invalidColor, lastCategory, missingCategory

    var errorDescription: String? {
        switch self {
        case .invalidTitle: "분류 이름을 입력해 주세요."
        case .duplicateTitle: "같은 이름의 분류가 있습니다. 다른 이름을 입력해 주세요."
        case .invalidEmoji: "분류에 사용할 이모지를 하나 선택해 주세요."
        case .invalidColor: "분류 색상을 다시 선택해 주세요."
        case .lastCategory: "분류는 하나 이상 있어야 합니다."
        case .missingCategory: "사용할 분류를 다시 선택해 주세요."
        }
    }
}
