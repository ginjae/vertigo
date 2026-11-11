import Foundation

enum CategorySymbol: String, Codable, CaseIterable, Identifiable, Sendable {
    case target = "scope", briefcase = "briefcase", leaf = "leaf", book = "book.closed"
    case study = "graduationcap", heart = "heart", exercise = "figure.run", meal = "fork.knife"
    case coffee = "cup.and.saucer", house = "house", shopping = "cart", people = "person.2"
    case idea = "lightbulb", art = "paintbrush", music = "music.note", travel = "airplane"
    case tools = "wrench.and.screwdriver", tag = "tag"

    var id: Self { self }
    var title: String {
        switch self {
        case .target: "과녁"
        case .briefcase: "서류가방"
        case .leaf: "잎"
        case .book: "책"
        case .study: "학사모"
        case .heart: "하트"
        case .exercise: "달리기"
        case .meal: "식사"
        case .coffee: "커피"
        case .house: "집"
        case .shopping: "장보기"
        case .people: "사람들"
        case .idea: "전구"
        case .art: "붓"
        case .music: "음표"
        case .travel: "비행기"
        case .tools: "도구"
        case .tag: "태그"
        }
    }
}

struct TaskCategory: Codable, Identifiable, Equatable, Sendable {
    var id = TaskKind(rawValue: UUID().uuidString.lowercased())
    var title: String
    var symbol = CategorySymbol.tag
    var colorHex = "#8C5CAD"

    static var defaults: [Self] {
        [Self(id: .focus, title: "집중", symbol: .target, colorHex: "#8C5CAD"),
         Self(id: .work, title: "업무", symbol: .briefcase, colorHex: "#3D66D1"),
         Self(id: .life, title: "일상", symbol: .leaf, colorHex: "#4A8A6E")]
    }

    static func normalizedColor(_ value: String) -> String? {
        var digits = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, digits.allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        return "#" + digits
    }

    private enum CodingKeys: String, CodingKey { case id, title, symbol, colorHex }
}

extension TaskCategory {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(TaskKind.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        colorHex = try values.decode(String.self, forKey: .colorHex)
        let saved = try values.decodeIfPresent(String.self, forKey: .symbol)
        // Legacy emoji metadata keeps its identity and color while adopting a monochrome icon.
        symbol = saved.flatMap(CategorySymbol.init(rawValue:)) ?? Self.defaults.first { $0.id == id }?.symbol ?? .tag
    }
}

enum CategoryError: LocalizedError {
    case invalidTitle, duplicateTitle, invalidColor, lastCategory, missingCategory

    var errorDescription: String? {
        switch self {
        case .invalidTitle: "분류 이름을 입력해 주세요."
        case .duplicateTitle: "같은 이름의 분류가 있습니다. 다른 이름을 입력해 주세요."
        case .invalidColor: "분류 색상을 다시 선택해 주세요."
        case .lastCategory: "분류는 하나 이상 있어야 합니다."
        case .missingCategory: "사용할 분류를 다시 선택해 주세요."
        }
    }
}
