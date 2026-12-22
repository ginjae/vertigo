import Combine
import Foundation

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var data = PlannerData()
    @Published var selectedDate = Calendar.current.startOfDay(for: .now) {
        didSet { ensureFixedTasks(for: [DayPlan.dayKey(selectedDate)]) }
    }
    @Published var message: String?
    /// The window's manager, so plan changes share ⌘Z with text editing.
    weak var undoManager: UndoManager?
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
        let existing = next.categories.firstIndex(where: { $0.id == trimmed.id })
        if let existing { next.categories[existing] = trimmed }
        else { next.categories.append(trimmed) }
        return next == data || persist(next, undo: existing == nil ? "분류 추가" : "분류 수정")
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
        next.calendarKinds = next.calendarKinds.mapValues { $0 == kind ? replacement : $0 }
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
        return persist(next, undo: "분류 삭제")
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

    /// Scheduled time per category, in category order, for the day's summary bar.
    var scheduledByCategory: [(category: TaskCategory, minutes: Int)] {
        categories.compactMap { category in
            let minutes = tasks.filter { $0.startMinute != nil && $0.kind == category.id }.reduce(0) { $0 + $1.duration }
            return minutes > 0 ? (category, minutes) : nil
        }
    }

    @discardableResult
    func upsert(_ task: DayTask, action: String? = nil) -> Bool {
        guard categories.contains(where: { $0.id == task.kind }) else {
            message = CategoryError.missingCategory.localizedDescription
            return false
        }
        var trimmed = task
        trimmed.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try DayPlan.validate(trimmed, among: tasks) }
        catch { message = error.localizedDescription; return false }
        var next = tasks
        let existing = next.firstIndex(where: { $0.id == task.id })
        if let existing {
            let previous = next[existing]
            if previous.title != trimmed.title || previous.duration != trimmed.duration ||
                previous.kind != trimmed.kind || previous.startMinute != trimmed.startMinute {
                trimmed.fixedTaskID = nil
            }
            next[existing] = trimmed
        }
        else { next.append(trimmed) }
        return commit(next, undo: action ?? (existing == nil ? "할 일 추가" : "할 일 수정"))
    }

    @discardableResult
    func duplicate(_ id: UUID) -> Bool {
        guard let task = tasks.first(where: { $0.id == id }) else { return false }
        let copy = DayTask(title: task.title, duration: task.duration, kind: task.kind)
        return upsert(copy, action: "할 일 복제")
    }

    @discardableResult
    func toggle(_ task: DayTask) -> Bool {
        guard var next = tasks.first(where: { $0.id == task.id }) else { return false }
        next.isComplete.toggle()
        return upsert(next, action: next.isComplete ? "완료 표시" : "완료 취소")
    }

    @discardableResult
    func remove(_ task: DayTask) -> Bool {
        let current = tasks
        let remaining = current.filter { $0.id != task.id }
        guard remaining.count != current.count else { return false }
        return commit(remaining, undo: "할 일 삭제")
    }

    @discardableResult
    func schedule(_ id: UUID, at minute: Int?) -> Bool {
        guard var task = tasks.first(where: { $0.id == id }) else { return false }
        task.startMinute = minute
        return upsert(task, action: minute == nil ? "시간 배치 해제" : "시간 배치")
    }

    @discardableResult
    func resize(_ id: UUID, to duration: Int) -> Bool {
        guard var task = tasks.first(where: { $0.id == id }), task.duration != duration else { return false }
        task.duration = duration
        return upsert(task, action: "소요 시간 변경")
    }

    @discardableResult
    func resizeStart(_ id: UUID, to minute: Int) -> Bool {
        guard var task = tasks.first(where: { $0.id == id }), !task.isComplete,
              let end = task.endMinute, task.startMinute != minute else { return false }
        task.startMinute = minute
        task.duration = end - minute
        return upsert(task, action: "시작 시간 변경")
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
        return commit(next, undo: "시간 배치 해제")
    }

    /// Moves an unplaced task in front of another one, or to the end of the unplaced tasks.
    @discardableResult
    func reorderUnscheduled(_ id: UUID, before target: UUID?) -> Bool {
        guard id != target, let task = unscheduled.first(where: { $0.id == id }) else { return false }
        var next = tasks.filter { $0.id != id }
        let insertion: Int
        if let target {
            guard let index = next.firstIndex(where: { $0.id == target && $0.startMinute == nil && !$0.isComplete }) else { return false }
            insertion = index
        } else {
            insertion = next.lastIndex(where: { $0.startMinute == nil && !$0.isComplete }).map { $0 + 1 } ?? next.count
        }
        next.insert(task, at: insertion)
        guard next != tasks else { return false }
        return commit(next, undo: "순서 변경")
    }

    /// Keeps the time only when requested and the other day has room for it.
    @discardableResult
    func move(_ id: UUID, to date: Date, keepingTime: Bool = true) -> Bool {
        let source = DayPlan.dayKey(selectedDate), target = DayPlan.dayKey(date)
        guard source != target, var task = tasks.first(where: { $0.id == id }), !task.isComplete else { return false }
        var next = data
        // The other day's own repeating tasks take their places first.
        reconcileFixedTasks(in: &next, for: [target])
        task.fixedTaskID = nil
        var destination = next.days[target] ?? []
        if !keepingTime || (try? DayPlan.validate(task, among: destination)) == nil { task.startMinute = nil }
        destination.append(task)
        next.days[source]?.removeAll { $0.id == id }
        next.days[target] = destination
        return persist(next, undo: "날짜 이동")
    }

    @discardableResult
    func move(_ id: UUID, byDays offset: Int, keepingTime: Bool = true) -> Bool {
        guard let date = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { return false }
        return move(id, to: date, keepingTime: keepingTime)
    }

    static let carryOverDays = 7

    /// Unfinished tasks from the last week. Repeating tasks return on their own, so they are left out.
    var carryOverTasks: [DayTask] { carryOverSources.flatMap(\.tasks) }

    var carryOverSources: [(key: String, tasks: [DayTask])] {
        let today = Calendar.current.startOfDay(for: .now)
        return (1...Self.carryOverDays).reversed().compactMap { offset in
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = DayPlan.dayKey(date)
            let tasks = (data.days[key] ?? []).filter { !$0.isComplete && $0.fixedTaskID == nil }
            return tasks.isEmpty ? nil : (key, tasks)
        }
    }

    @discardableResult
    func carryOverToToday() -> Bool {
        importCalendarEvents([], on: .now, carryOverIDs: Set(carryOverTasks.map(\.id)))
    }

    /// Include recurring tasks even for an unopened date, without saving days browsed in the sheet.
    private func planForImport(on key: String) -> PlannerData {
        var next = data
        reconcileFixedTasks(in: &next, for: [key])
        return next
    }

    func calendarImports(_ events: [CalendarEvent], on date: Date, selected: Set<String>) -> [CalendarImport] {
        let key = DayPlan.dayKey(date)
        let existing = planForImport(on: key).days[key] ?? []
        return previewImports(events.filter { $0.dayKey == key }, selected: selected, existing: existing)
    }

    private func previewImports(_ events: [CalendarEvent], selected: Set<String>, existing: [DayTask]) -> [CalendarImport] {
        guard !events.isEmpty else { return [] }
        // A local task retains its source even after it is edited or postponed.
        let imported = Set(data.days.values.joined().compactMap(\.calendarEventID))
        let fallback = category(for: .work).id
        return CalendarImport.preview(events, selected: selected, existing: existing, imported: imported) { title in
            guard let kind = data.calendarKinds[title], categories.contains(where: { $0.id == kind }) else {
                return fallback
            }
            return kind
        }
    }

    /// Save both sections together so a failed write or a single undo restores every source day.
    @discardableResult
    func importCalendarEvents(_ events: [CalendarEvent], on date: Date, carryOverIDs: Set<UUID> = [],
                              categoryChoices: [String: TaskKind] = [:]) -> Bool {
        let day = Calendar.current.startOfDay(for: date)
        let key = DayPlan.dayKey(day)
        guard events.allSatisfy({ $0.dayKey == key }) else {
            message = "선택한 날짜와 일정의 날짜가 다릅니다. 일정을 다시 확인해 주세요."
            return false
        }
        guard carryOverIDs.isEmpty || Calendar.current.isDateInToday(day) else {
            message = "지난 할 일은 오늘로만 옮길 수 있습니다."
            return false
        }
        var next = planForImport(on: key)
        var tasks = next.days[key] ?? []
        let originalCount = tasks.count
        var additions = previewImports(events, selected: Set(events.map(\.id)), existing: tasks).compactMap(\.task)
        for index in additions.indices {
            let title = additions[index].title
            guard let kind = categoryChoices[title] else { continue }
            guard categories.contains(where: { $0.id == kind }) else {
                message = CategoryError.missingCategory.localizedDescription
                return false
            }
            additions[index].kind = kind
            next.calendarKinds[title] = kind
        }
        tasks += additions
        let sources = carryOverIDs.isEmpty ? [] : carryOverSources
        for source in sources {
            let moved = source.tasks.filter { carryOverIDs.contains($0.id) }
            guard !moved.isEmpty else { continue }
            let ids = Set(moved.map(\.id))
            next.days[source.key]?.removeAll { ids.contains($0.id) }
            tasks += moved.map { task in
                var unplaced = task
                unplaced.startMinute = nil
                return unplaced
            }
        }
        guard tasks.count > originalCount else { return false }
        next.days[key] = tasks
        let action = additions.isEmpty ? "지난 할 일 가져오기" : "캘린더 일정 가져오기"
        guard persist(next, undo: action, on: day) else { return false }
        if !Calendar.current.isDate(selectedDate, inSameDayAs: day) { selectedDate = day }
        return true
    }

    private func commit(_ tasks: [DayTask], undo action: String) -> Bool {
        var next = data
        next.days[DayPlan.dayKey(selectedDate)] = tasks
        return persist(next, undo: action)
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
        let existing = templates.firstIndex(where: { $0.id == fixed.id })
        if let existing { templates[existing] = fixed }
        else { templates.append(fixed) }
        next.fixedTasks = templates
        reconcileFixedTasks(in: &next, for: managedDayKeys, changed: [fixed.id])
        return persist(next, undo: existing == nil ? "고정 할 일 추가" : "고정 할 일 수정")
    }

    @discardableResult
    func removeFixedTask(_ task: FixedTask) -> Bool {
        var next = data
        next.fixedTasks = (next.fixedTasks ?? []).filter { $0.id != task.id }
        reconcileFixedTasks(in: &next, for: managedDayKeys, changed: [task.id])
        return persist(next, undo: "고정 할 일 삭제")
    }

    private var managedDayKeys: Set<String> {
        let today = DayPlan.dayKey(.now)
        var keys = Set(data.days.keys).union([today])
        let selected = DayPlan.dayKey(selectedDate)
        if selected >= today { keys.insert(selected) }
        return keys
    }

    /// Changes made by the user name their undo action. Automatic upkeep passes none and stays out of the history.
    private func persist(_ next: PlannerData, undo action: String? = nil, on date: Date? = nil) -> Bool {
        guard storageAvailable else {
            message = "저장이 중단된 상태입니다. 계획 파일을 확인한 뒤 앱을 다시 열어 주세요."
            return false
        }
        do {
            try repository.save(next)
            let previous = data
            data = next
            if let action, previous != next { registerUndo(restoring: previous, on: date ?? selectedDate, action: action) }
            return true
        } catch {
            message = "변경 사항을 저장하지 못했습니다.\n\(error.localizedDescription)"
            return false
        }
    }

    private func registerUndo(restoring snapshot: PlannerData, on date: Date, action: String) {
        guard let undoManager else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.restore(snapshot, on: date, action: action) }
        }
        undoManager.setActionName(action)
        undoManager.endUndoGrouping()
    }

    private func restore(_ snapshot: PlannerData, on date: Date, action: String) {
        let current = data
        var next = snapshot
        // Repeating tasks placed after the snapshot are not history; place them again.
        reconcileFixedTasks(in: &next, for: [DayPlan.dayKey(date), DayPlan.dayKey(selectedDate)])
        guard persist(next) else { return }
        registerUndo(restoring: current, on: date, action: action)
        // Show the day where the change happened.
        if !Calendar.current.isDate(selectedDate, inSameDayAs: date) { selectedDate = date }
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
                if let index = tasks.firstIndex(where: {
                    $0.fixedTaskID == fixed.id || ($0.fixedTaskID == nil && $0.calendarEventID == nil && fixed.matches($0))
                }) {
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
        ], undo: "예시 추가")
    }
}
