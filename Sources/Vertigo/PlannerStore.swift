import Combine
import Foundation

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var data = PlannerData()
    @Published var selectedDate = Calendar.current.startOfDay(for: .now) {
        didSet { ensureFixedTasks(for: [DayPlan.dayKey(selectedDate)]) }
    }
    @Published var message: String?
    private let repository: PlanRepository
    private var storageAvailable = true
    private var lastToday = Calendar.current.startOfDay(for: .now)

    init(repository: PlanRepository = .standard, defaultMeals: [DayTask] = DayPlan.defaultMeals) {
        self.repository = repository
        do { data = try repository.load() }
        catch {
            storageAvailable = false
            message = "계획을 불러오지 못했습니다. 원본 파일을 보호하기 위해 저장을 중단했습니다.\n\(error.localizedDescription)"
        }
        if storageAvailable {
            var next = data
            let migrating = next.fixedTasks == nil
            if migrating {
                next.fixedTasks = defaultMeals.map {
                    FixedTask(id: $0.id, title: $0.title, duration: $0.duration, kind: $0.kind, startMinute: $0.startMinute)
                }
                migrateMeals(in: &next)
            }
            reconcileFixedTasks(in: &next, for: Set(next.days.keys).union([DayPlan.dayKey(selectedDate)]),
                                includePast: migrating)
            if next != data { _ = persist(next) }
        }
    }

    var fixedTasks: [FixedTask] {
        (data.fixedTasks ?? []).sorted {
            if $0.startMinute != $1.startMinute { return ($0.startMinute ?? 1440) < ($1.startMinute ?? 1440) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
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
        if let index = next.firstIndex(where: { $0.id == task.id }) {
            let previous = next[index]
            if previous.title != trimmed.title || previous.duration != trimmed.duration ||
                previous.kind != trimmed.kind || previous.startMinute != trimmed.startMinute {
                trimmed.fixedTaskID = nil
            }
            next[index] = trimmed
        }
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
        task.fixedTaskID = nil
        var next = tasks.filter { $0.id != id }
        let insertion = next.lastIndex(where: { $0.startMinute == nil && !$0.isComplete }).map { $0 + 1 } ?? 0
        next.insert(task, at: insertion)
        return commit(next)
    }

    private func commit(_ tasks: [DayTask]) -> Bool {
        var next = data
        next.days[DayPlan.dayKey(selectedDate)] = tasks
        return persist(next)
    }

    @discardableResult
    func upsertFixedTask(_ task: FixedTask) -> Bool {
        var fixed = task
        fixed.title = fixed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let others = fixed.isEnabled ? fixedTasks.filter(\.isEnabled).map(\.template) : []
        do { try DayPlan.validate(fixed.template, among: others) }
        catch { message = error.localizedDescription; return false }
        var next = data
        var templates = next.fixedTasks ?? []
        if templates.first(where: { $0.id == fixed.id }) == fixed { return true }
        if let index = templates.firstIndex(where: { $0.id == fixed.id }) { templates[index] = fixed }
        else { templates.append(fixed) }
        next.fixedTasks = templates
        reconcileFixedTasks(in: &next, for: managedDayKeys, changed: [fixed.id])
        return persist(next)
    }

    @discardableResult
    func setFixedTaskEnabled(_ task: FixedTask, _ enabled: Bool) -> Bool {
        var next = task
        next.isEnabled = enabled
        return upsertFixedTask(next)
    }

    @discardableResult
    func removeFixedTask(_ task: FixedTask) -> Bool {
        var next = data
        next.fixedTasks = (next.fixedTasks ?? []).filter { $0.id != task.id }
        reconcileFixedTasks(in: &next, for: managedDayKeys, changed: [task.id])
        return persist(next)
    }

    private var managedDayKeys: Set<String> {
        let today = DayPlan.dayKey(.now)
        var keys = Set(data.days.keys).union([today])
        let selected = DayPlan.dayKey(selectedDate)
        if selected >= today { keys.insert(selected) }
        return keys
    }

    private func persist(_ next: PlannerData) -> Bool {
        guard storageAvailable else {
            message = "저장이 중단된 상태입니다. 계획 파일을 확인한 뒤 앱을 다시 열어 주세요."
            return false
        }
        do {
            try repository.save(next)
            data = next
            return true
        } catch {
            message = "변경 사항을 저장하지 못했습니다.\n\(error.localizedDescription)"
            return false
        }
    }

    private func ensureFixedTasks(for dayKeys: Set<String>) {
        guard storageAvailable else { return }
        var next = data
        reconcileFixedTasks(in: &next, for: dayKeys)
        if next != data { _ = persist(next) }
    }

    private func migrateMeals(in next: inout PlannerData) {
        // Link only unchanged legacy meals. A removed or customized meal stays a day-specific choice.
        for key in Array(next.days.keys) {
            var tasks = next.days[key] ?? []
            var applied = next.fixedTaskDays[key] ?? []
            for fixed in next.fixedTasks ?? [] {
                let title = fixed.title.filter { !$0.isWhitespace }
                let shortTitle = title.replacingOccurrences(of: "시간", with: "")
                if let index = tasks.firstIndex(where: {
                    let existing = $0.title.filter { !$0.isWhitespace }
                    return existing == title || existing == shortTitle
                }) {
                    applied.insert(fixed.id)
                    if tasks[index].duration == fixed.duration && tasks[index].kind == fixed.kind &&
                        tasks[index].startMinute == fixed.startMinute {
                        tasks[index].fixedTaskID = fixed.id
                    }
                } else if next.mealDefaultDays.contains(key) {
                    applied.insert(fixed.id)
                }
            }
            next.days[key] = tasks
            if !applied.isEmpty { next.fixedTaskDays[key] = applied }
        }
    }

    private func reconcileFixedTasks(in next: inout PlannerData, for dayKeys: Set<String>,
                                     changed: Set<UUID> = [], includePast: Bool = false) {
        let templates = next.fixedTasks ?? []
        guard !templates.isEmpty || !changed.isEmpty else { return }
        let today = DayPlan.dayKey(.now)
        for key in dayKeys {
            if !includePast && key < today && next.days[key] != nil { continue }
            var tasks = next.days[key] ?? []
            var applied = next.fixedTaskDays[key] ?? []
            for index in tasks.indices.reversed() {
                guard let id = tasks[index].fixedTaskID, changed.contains(id), !tasks[index].isComplete else { continue }
                guard let fixed = templates.first(where: { $0.id == id }), fixed.isEnabled else {
                    tasks.remove(at: index)
                    applied.remove(id)
                    continue
                }
                let updated = fixed.instance(id: tasks[index].id)
                if (try? DayPlan.validate(updated, among: tasks)) != nil { tasks[index] = updated }
            }
            for fixed in templates where fixed.isEnabled && !applied.contains(fixed.id) {
                if let index = tasks.firstIndex(where: { $0.fixedTaskID == fixed.id || ($0.fixedTaskID == nil && fixed.matches($0)) }) {
                    tasks[index].fixedTaskID = fixed.id
                    applied.insert(fixed.id)
                    continue
                }
                let instance = fixed.instance()
                guard (try? DayPlan.validate(instance, among: tasks)) != nil else { continue }
                tasks.append(instance)
                applied.insert(fixed.id)
            }
            next.days[key] = tasks
            next.fixedTaskDays[key] = applied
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
