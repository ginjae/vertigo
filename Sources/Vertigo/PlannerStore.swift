import Combine
import Foundation

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var data = PlannerData()
    @Published var selectedDate = Calendar.current.startOfDay(for: .now) {
        didSet { ensureDefaultMeals(for: [DayPlan.dayKey(selectedDate)]) }
    }
    @Published var message: String?
    private let repository: PlanRepository
    private let defaultMeals: [DayTask]
    private var storageAvailable = true
    private var lastToday = Calendar.current.startOfDay(for: .now)

    init(repository: PlanRepository = .standard, defaultMeals: [DayTask] = DayPlan.defaultMeals) {
        self.repository = repository
        self.defaultMeals = defaultMeals
        do { data = try repository.load() }
        catch {
            storageAvailable = false
            message = "계획을 불러오지 못했습니다. 원본 파일을 보호하기 위해 저장을 중단했습니다.\n\(error.localizedDescription)"
        }
        ensureDefaultMeals(for: Set(data.days.keys).union([DayPlan.dayKey(selectedDate)]))
    }

    var tasks: [DayTask] { data.days[DayPlan.dayKey(selectedDate)] ?? [] }
    var completed: Int { tasks.filter(\.isComplete).count }
    var scheduledMinutes: Int { tasks.filter { $0.startMinute != nil }.reduce(0) { $0 + $1.duration } }
    var unscheduled: [DayTask] { tasks.filter { !$0.isComplete && $0.startMinute == nil } }
    var scheduled: [DayTask] { tasks.filter { !$0.isComplete && $0.startMinute != nil }.sorted { $0.startMinute! < $1.startMinute! } }

    @discardableResult
    func upsert(_ task: DayTask) -> Bool {
        var trimmed = task
        trimmed.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try DayPlan.validate(trimmed, among: tasks) }
        catch { message = error.localizedDescription; return false }
        var next = tasks
        if let index = next.firstIndex(where: { $0.id == task.id }) { next[index] = trimmed }
        else { next.append(trimmed) }
        return commit(next)
    }

    func toggle(_ task: DayTask) {
        var next = task
        next.isComplete.toggle()
        upsert(next)
    }

    func remove(_ task: DayTask) { _ = commit(tasks.filter { $0.id != task.id }) }

    @discardableResult
    func schedule(_ id: UUID, at minute: Int?) -> Bool {
        guard var task = tasks.first(where: { $0.id == id }) else { return false }
        task.startMinute = minute
        return upsert(task)
    }

    /// The return card sits after the unplaced tasks; keep the saved order identical.
    @discardableResult
    func returnToUnscheduled(_ id: UUID) -> Bool {
        guard var task = tasks.first(where: { $0.id == id }), task.startMinute != nil, !task.isComplete else { return false }
        task.startMinute = nil
        var next = tasks.filter { $0.id != id }
        let insertion = next.lastIndex(where: { $0.startMinute == nil && !$0.isComplete }).map { $0 + 1 } ?? 0
        next.insert(task, at: insertion)
        return commit(next)
    }

    private func commit(_ tasks: [DayTask]) -> Bool {
        guard storageAvailable else {
            message = "저장이 중단된 상태입니다. 계획 파일을 확인한 뒤 앱을 다시 열어 주세요."
            return false
        }
        var next = data
        next.days[DayPlan.dayKey(selectedDate)] = tasks
        do {
            try repository.save(next)
            data = next
            return true
        } catch {
            message = "변경 사항을 저장하지 못했습니다.\n\(error.localizedDescription)"
            return false
        }
    }

    private func ensureDefaultMeals(for dayKeys: Set<String>) {
        guard storageAvailable, !defaultMeals.isEmpty else { return }
        var next = data
        for key in dayKeys where !next.mealDefaultDays.contains(key) {
            var tasks = next.days[key] ?? []
            for template in defaultMeals {
                let title = template.title.filter { !$0.isWhitespace }
                let shortTitle = title.replacingOccurrences(of: "시간", with: "")
                guard !tasks.contains(where: {
                    let existingTitle = $0.title.filter { !$0.isWhitespace }
                    return existingTitle == title || existingTitle == shortTitle
                }) else { continue }
                var meal = template
                meal.id = UUID()
                // Preserve existing plans when introducing defaults to a saved day.
                do { try DayPlan.validate(meal, among: tasks) }
                catch { continue }
                tasks.append(meal)
            }
            next.days[key] = tasks
            next.mealDefaultDays.insert(key)
        }
        guard next != data else { return }
        do {
            try repository.save(next)
            data = next
        } catch {
            message = "기본 식사 시간을 저장하지 못했습니다.\n\(error.localizedDescription)"
        }
    }

    func stepDay(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) { selectedDate = date }
    }

    func tick(_ now: Date) {
        let today = Calendar.current.startOfDay(for: now)
        if today != lastToday {
            if Calendar.current.isDate(selectedDate, inSameDayAs: lastToday) { selectedDate = today }
            lastToday = today
        }
    }

    func addExamples() {
        guard tasks.isEmpty else { return }
        _ = commit([
            DayTask(title: "오늘의 가장 중요한 일", duration: 90, kind: .focus, startMinute: 9 * 60),
            DayTask(title: "메일과 메시지 정리", duration: 30, kind: .work, startMinute: 11 * 60),
            DayTask(title: "가볍게 산책하기", duration: 30, kind: .life, startMinute: 12 * 60 + 30),
            DayTask(title: "새로운 아이디어 정리", duration: 45, kind: .focus),
            DayTask(title: "하루 돌아보기", duration: 15, kind: .life),
        ])
    }
}
