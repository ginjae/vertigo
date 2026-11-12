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
            // Only a file that loaded cleanly is worth keeping as a backup.
            try? repository.backUp(dayKey: DayPlan.dayKey(.now))
            var next = data
            let migrating = next.fixedTasks == nil
            if migrating {
                next.fixedTasks = defaultMeals.map {
                    FixedTask(id: $0.id, title: $0.title, duration: $0.duration, kind: $0.kind, startMinute: $0.startMinute)
                }
                migrateMeals(in: &next)
            }
            repairCategoryReferences(in: &next)
            reconcileFixedTasks(in: &next, for: Set(next.days.keys).union([DayPlan.dayKey(selectedDate)]),
                                includePast: migrating)
            if next != data { _ = persist(next) }
        }
    }

    var storageURL: URL { repository.url }
    var storageFailed: Bool { !storageAvailable }

    var fixedTasks: [FixedTask] {
        (data.fixedTasks ?? []).sorted {
            if $0.startMinute != $1.startMinute { return ($0.startMinute ?? 1440) < ($1.startMinute ?? 1440) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    var categories: [TaskCategory] { data.categories }
    var defaultCategory: TaskCategory { categories.first ?? TaskCategory.defaults[0] }

    func category(for kind: TaskKind) -> TaskCategory {
        categories.first { $0.id == kind } ?? defaultCategory
    }

    func categoryUsage(_ kind: TaskKind) -> (tasks: Int, fixedTasks: Int) {
        (data.days.values.reduce(0) { $0 + $1.filter { $0.kind == kind }.count },
         (data.fixedTasks ?? []).filter { $0.kind == kind }.count)
    }

    @discardableResult
    func upsertCategory(_ category: TaskCategory) -> Bool {
        var trimmed = category
        trimmed.title = category.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard !trimmed.title.isEmpty else { throw CategoryError.invalidTitle }
            guard !categories.contains(where: {
                $0.id != trimmed.id && $0.title.localizedCaseInsensitiveCompare(trimmed.title) == .orderedSame
            }) else { throw CategoryError.duplicateTitle }
            guard let color = TaskCategory.normalizedColor(trimmed.colorHex) else { throw CategoryError.invalidColor }
            trimmed.colorHex = color
        } catch { message = error.localizedDescription; return false }
        var next = data
        if let index = next.categories.firstIndex(where: { $0.id == trimmed.id }) { next.categories[index] = trimmed }
        else { next.categories.append(trimmed) }
        return next == data || persist(next)
    }

    @discardableResult
    func removeCategory(_ kind: TaskKind, replacingWith replacement: TaskKind) -> Bool {
        guard categories.count > 1 else { message = CategoryError.lastCategory.localizedDescription; return false }
        guard kind != replacement, categories.contains(where: { $0.id == kind }),
              categories.contains(where: { $0.id == replacement }) else {
            message = CategoryError.missingCategory.localizedDescription
            return false
        }
        var next = data
        next.categories.removeAll { $0.id == kind }
        for key in Array(next.days.keys) {
            next.days[key] = next.days[key]?.map { task in
                var updated = task
                if updated.kind == kind { updated.kind = replacement }
                return updated
            }
        }
        next.fixedTasks = next.fixedTasks?.map { task in
            var updated = task
            if updated.kind == kind { updated.kind = replacement }
            return updated
        }
        return persist(next)
    }

    private func repairCategoryReferences(in next: inout PlannerData) {
        if next.categories.isEmpty { next.categories = TaskCategory.defaults }
        let referenced = Set(next.days.values.flatMap { $0.map(\.kind) } + (next.fixedTasks ?? []).map(\.kind))
        for kind in referenced.sorted(by: { $0.rawValue < $1.rawValue }) where !next.categories.contains(where: { $0.id == kind }) {
            if let original = TaskCategory.defaults.first(where: { $0.id == kind }) { next.categories.append(original) }
            else {
                var suffix = 1
                while next.categories.contains(where: { $0.title == "기타 \(suffix)" }) { suffix += 1 }
                next.categories.append(TaskCategory(id: kind, title: "기타 \(suffix)", colorHex: "#6B7280"))
            }
        }
    }

    var tasks: [DayTask] { data.days[DayPlan.dayKey(selectedDate)] ?? [] }
    var completed: Int { tasks.filter(\.isComplete).count }
    var scheduledMinutes: Int { tasks.filter { $0.startMinute != nil }.reduce(0) { $0 + $1.duration } }
    var unscheduled: [DayTask] { tasks.filter { !$0.isComplete && $0.startMinute == nil } }
    var scheduled: [DayTask] { tasks.filter { !$0.isComplete && $0.startMinute != nil }.sorted { $0.startMinute! < $1.startMinute! } }

    @discardableResult
    func upsert(_ task: DayTask) -> Bool {
        guard categories.contains(where: { $0.id == task.kind }) else {
            message = CategoryError.missingCategory.localizedDescription
            return false
        }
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
        guard categories.contains(where: { $0.id == task.kind }) else {
            message = CategoryError.missingCategory.localizedDescription
            return false
        }
        var fixed = task
        fixed.title = fixed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let others = fixedTasks.filter { !fixed.weekdays.isDisjoint(with: $0.weekdays) }.map(\.template)
        do {
            guard !fixed.weekdays.isEmpty else { throw PlanError.invalidWeekdays }
            try DayPlan.validate(fixed.template, among: others)
        }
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
                let previous = tasks[index]
                // Completed instances also catch up with template edits missed by older versions.
                guard key >= today, let id = previous.fixedTaskID,
                      changed.contains(id) || previous.isComplete else { continue }
                guard let fixed = templates.first(where: { $0.id == id }), fixed.occurs(on: key) else {
                    guard !previous.isComplete else { continue }
                    tasks.remove(at: index)
                    applied.remove(id)
                    continue
                }
                var updated = fixed.instance(id: previous.id)
                updated.isComplete = previous.isComplete
                if (try? DayPlan.validate(updated, among: tasks)) != nil { tasks[index] = updated }
            }
            for fixed in templates where fixed.occurs(on: key) && !applied.contains(fixed.id) {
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
            if storageAvailable { try? repository.backUp(dayKey: DayPlan.dayKey(now)) }
        }
    }

    func addExamples() {
        guard tasks.isEmpty else { return }
        _ = commit([
            DayTask(title: "오늘의 가장 중요한 일", duration: 90, kind: category(for: .focus).id, startMinute: 9 * 60),
            DayTask(title: "메일과 메시지 정리", duration: 30, kind: category(for: .work).id, startMinute: 11 * 60),
            DayTask(title: "가볍게 산책하기", duration: 30, kind: category(for: .life).id, startMinute: 12 * 60 + 30),
            DayTask(title: "새로운 아이디어 정리", duration: 45, kind: category(for: .focus).id),
            DayTask(title: "하루 돌아보기", duration: 15, kind: category(for: .life).id),
        ])
    }
}
