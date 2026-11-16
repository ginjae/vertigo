import Foundation

struct TaskKind: RawRepresentable, Codable, Hashable, Identifiable, Sendable {
    let rawValue: String
    var id: Self { self }
    static let focus = Self(rawValue: "focus")
    static let work = Self(rawValue: "work")
    static let life = Self(rawValue: "life")

    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

struct DayTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var duration: Int = 30
    var kind: TaskKind = .focus
    var isComplete = false
    var startMinute: Int?
    var fixedTaskID: UUID?

    var endMinute: Int? { startMinute.map { $0 + duration } }
    var timeLabel: String {
        guard let startMinute, let endMinute else { return "아직 배치하지 않음" }
        return "\(clockLabel(startMinute))–\(clockLabel(endMinute))"
    }
}

enum Weekday: Int, Codable, CaseIterable, Identifiable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    var id: Self { self }
    static let displayOrder: [Self] = [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
    static let everyDay = Set(allCases)

    var title: String {
        switch self {
        case .monday: "월"
        case .tuesday: "화"
        case .wednesday: "수"
        case .thursday: "목"
        case .friday: "금"
        case .saturday: "토"
        case .sunday: "일"
        }
    }
}

struct FixedTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var duration = 30
    var kind = TaskKind.life
    var startMinute: Int? = 9 * 60
    var weekdays = Weekday.everyDay

    var recurrenceLabel: String {
        if weekdays == Weekday.everyDay { return "매일" }
        if weekdays.isEmpty { return "요일 미선택" }
        return Weekday.displayOrder.filter { weekdays.contains($0) }.map(\.title).joined(separator: " · ")
    }

    func occurs(on dayKey: String) -> Bool {
        guard let weekday = DayPlan.weekday(for: dayKey) else { return false }
        return weekdays.contains(weekday)
    }

    var template: DayTask {
        DayTask(id: id, title: title, duration: duration, kind: kind, startMinute: startMinute)
    }

    func instance(id: UUID = UUID()) -> DayTask {
        DayTask(id: id, title: title, duration: duration, kind: kind, startMinute: startMinute, fixedTaskID: self.id)
    }

    func matches(_ task: DayTask) -> Bool {
        title == task.title && duration == task.duration && kind == task.kind && startMinute == task.startMinute
    }

    private enum CodingKeys: String, CodingKey { case id, title, duration, kind, startMinute, weekdays }
    private enum LegacyCodingKeys: String, CodingKey { case isEnabled }
}

extension FixedTask {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        duration = try values.decode(Int.self, forKey: .duration)
        kind = try values.decode(TaskKind.self, forKey: .kind)
        startMinute = try values.decodeIfPresent(Int.self, forKey: .startMinute)
        if let saved = try values.decodeIfPresent(Set<Weekday>.self, forKey: .weekdays) {
            weekdays = saved
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            // Keep previously paused tasks unplaced until the user chooses their weekdays.
            weekdays = try legacy.decodeIfPresent(Bool.self, forKey: .isEnabled) == false ? [] : Weekday.everyDay
        }
    }
}

struct PlannerData: Codable, Equatable {
    var version = 1
    var days: [String: [DayTask]] = [:]
    var mealDefaultDays: Set<String> = []
    var fixedTasks: [FixedTask]?
    var fixedTaskDays: [String: Set<UUID>] = [:]
    var categories = TaskCategory.defaults

    private enum CodingKeys: String, CodingKey { case version, days, mealDefaultDays, fixedTasks, fixedTaskDays, categories }
}

extension PlannerData {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        days = try values.decode([String: [DayTask]].self, forKey: .days)
        mealDefaultDays = try values.decodeIfPresent(Set<String>.self, forKey: .mealDefaultDays) ?? []
        fixedTasks = try values.decodeIfPresent([FixedTask].self, forKey: .fixedTasks)
        fixedTaskDays = try values.decodeIfPresent([String: Set<UUID>].self, forKey: .fixedTaskDays) ?? [:]
        categories = try values.decodeIfPresent([TaskCategory].self, forKey: .categories) ?? TaskCategory.defaults
    }
}

struct TaskPlacement: Equatable {
    let task: DayTask
    let issue: String?
    var isValid: Bool { issue == nil }
}

enum PlanError: LocalizedError, Equatable {
    case invalidTitle, invalidDuration, invalidWeekdays, outsideDay, overlap(String), missingTask

    var errorDescription: String? {
        switch self {
        case .invalidTitle: "할 일의 이름을 입력해 주세요."
        case .invalidDuration: "소요 시간은 15분부터 12시간까지, 15분 단위로 설정해 주세요."
        case .invalidWeekdays: "반복할 요일을 하나 이상 선택해 주세요."
        case .outsideDay: "시간 블록은 00:00부터 24:00 사이에 배치해 주세요."
        case .overlap(let title): "‘\(title)’ 일정과 시간이 겹칩니다. 다른 시간에 놓아 주세요."
        case .missingTask: "이 날짜에서 할 일을 찾을 수 없습니다."
        }
    }
}

enum DayPlan {
    static var defaultMeals: [DayTask] {
        [DayTask(title: "점심시간", duration: 60, kind: .life, startMinute: 11 * 60 + 30),
         DayTask(title: "저녁시간", duration: 60, kind: .life, startMinute: 17 * 60 + 30)]
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func weekday(for dayKey: String, calendar: Calendar = .current) -> Weekday? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return nil }
        return Weekday(rawValue: calendar.component(.weekday, from: date))
    }

    /// Civil-clock minutes keep the grid at 00:00–24:00 even across DST changes.
    static func minute(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static func snapped(_ minute: Double) -> Int { Int((minute / 15).rounded()) * 15 }

    /// How far a drop may slide to reach free time before it is refused.
    static let snapReach = 120

    /// Preview and drop share one snapped, day-bounded proposal.
    static func placement(_ task: DayTask, near minute: Double, grabOffset: Double = 0, among tasks: [DayTask]) -> TaskPlacement {
        var proposed = task
        let wanted = minute - grabOffset
        proposed.startMinute = min(max(0, 1440 - task.duration), max(0, snapped(wanted)))
        do {
            try validate(proposed, among: tasks)
            return TaskPlacement(task: proposed, issue: nil)
        } catch PlanError.overlap(let title) {
            // A drop over another block slides to the closest free time instead of failing.
            if let free = freeStart(for: proposed, closestTo: wanted, among: tasks) {
                proposed.startMinute = free
                return TaskPlacement(task: proposed, issue: nil)
            }
            return TaskPlacement(task: proposed, issue: PlanError.overlap(title).localizedDescription)
        } catch {
            return TaskPlacement(task: proposed, issue: error.localizedDescription)
        }
    }

    static func freeStart(for task: DayTask, closestTo wanted: Double, among tasks: [DayTask]) -> Int? {
        guard let origin = task.startMinute else { return nil }
        let candidates: [Int] = stride(from: 15, through: snapReach, by: 15)
            .flatMap { [origin + $0, origin - $0] }
            .filter { $0 >= 0 && $0 + task.duration <= 1440 }
            .sorted {
                let first = abs(Double($0) - wanted), second = abs(Double($1) - wanted)
                // An exact tie lands after the block in the way.
                return first != second ? first < second : $0 > $1
            }
        for start in candidates {
            var moved = task
            moved.startMinute = start
            do {
                try validate(moved, among: tasks)
                return start
            } catch {
                continue
            }
        }
        return nil
    }

    /// The longest a block can last from its start before the next block or midnight.
    static func maxDuration(for task: DayTask, among tasks: [DayTask]) -> Int {
        guard let start = task.startMinute else { return 720 }
        let next = tasks.compactMap { other in other.id == task.id ? nil : other.startMinute }
            .filter { $0 > start }.min() ?? 1440
        return min(720, next - start)
    }

    /// Moves only the top edge, keeping the end fixed and stopping at the previous block.
    static func resizingStart(_ task: DayTask, near minute: Double, among tasks: [DayTask]) -> DayTask? {
        guard let start = task.startMinute, let end = task.endMinute else { return nil }
        let previousEnd = tasks.compactMap { other in other.id == task.id ? nil : other.endMinute }
            .filter { $0 <= start }.max() ?? 0
        let earliest = max(0, end - 720, previousEnd)
        var resized = task
        let nextStart = min(end - 15, max(earliest, snapped(min(1440, max(0, minute)))))
        resized.startMinute = nextStart
        resized.duration = end - nextStart
        return resized
    }

    /// The block drawn by dragging across empty time. Nil when the drag starts inside another block.
    static func creationRange(from anchor: Double, to current: Double, among tasks: [DayTask]) -> (start: Int, duration: Int)? {
        let anchor = min(1439, max(0, anchor))
        var lower = 0, upper = 1440
        for task in tasks {
            guard let start = task.startMinute else { continue }
            let end = start + task.duration
            if Double(start) <= anchor && anchor < Double(end) { return nil }
            if Double(end) <= anchor { lower = max(lower, end) } else { upper = min(upper, start) }
        }
        var start = max(lower, Int((min(anchor, current) / 15).rounded(.down)) * 15)
        var end = min(upper, Int((max(anchor, current) / 15).rounded(.up)) * 15)
        if end - start < 15 {
            end = min(upper, start + 15)
            start = max(lower, end - 15)
        }
        if end - start > 720 {
            if current >= anchor { end = start + 720 } else { start = end - 720 }
        }
        return end - start >= 15 ? (start, end - start) : nil
    }

    static func validate(_ task: DayTask, among tasks: [DayTask]) throws {
        guard !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PlanError.invalidTitle
        }
        guard (15...720).contains(task.duration), task.duration.isMultiple(of: 15) else {
            throw PlanError.invalidDuration
        }
        guard let start = task.startMinute else { return }
        let end = start + task.duration
        guard start >= 0, end <= 1440, start.isMultiple(of: 15) else { throw PlanError.outsideDay }
        if let conflict = tasks.first(where: { other in
            guard other.id != task.id, let otherStart = other.startMinute else { return false }
            return start < otherStart + other.duration && end > otherStart
        }) { throw PlanError.overlap(conflict.title) }
    }
}

func clockLabel(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

func durationLabel(_ minute: Int) -> String {
    if minute < 60 { return "\(minute)분" }
    return minute.isMultiple(of: 60) ? "\(minute / 60)시간" : "\(minute / 60)시간 \(minute % 60)분"
}

struct PlanRepository {
    let url: URL

    static var standard: Self {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(url: base.appendingPathComponent("Vertigo/plans.json"))
    }

    func load() throws -> PlannerData {
        guard FileManager.default.fileExists(atPath: url.path) else { return PlannerData() }
        let data = try JSONDecoder().decode(PlannerData.self, from: Data(contentsOf: url))
        guard data.version == 1 else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "지원하지 않는 계획 파일 버전입니다."])
        }
        return data
    }

    func save(_ data: PlannerData) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(data).write(to: url, options: .atomic)
    }

    static let backupLimit = 7
    var backupFolder: URL { url.deletingLastPathComponent().appendingPathComponent("Backups") }

    /// Keeps one copy per day, taken before that day's first change, and drops the oldest copies.
    func backUp(dayKey: String) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return }
        let copy = backupFolder.appendingPathComponent("plans-\(dayKey).json")
        guard !files.fileExists(atPath: copy.path) else { return }
        try files.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        try files.copyItem(at: url, to: copy)
        let copies = try files.contentsOfDirectory(atPath: backupFolder.path)
            .filter { $0.hasPrefix("plans-") && $0.hasSuffix(".json") }.sorted()
        for name in copies.dropLast(Self.backupLimit) {
            try files.removeItem(at: backupFolder.appendingPathComponent(name))
        }
    }
}
