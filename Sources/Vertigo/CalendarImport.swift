import CryptoKit
import Foundation

/// Only the portion of an event on the planner's local day crosses the EventKit boundary.
struct CalendarEvent: Identifiable, Sendable {
    let id: String
    let dayKey: String
    let title: String
    let calendarName: String
    let start: Int?
    let end: Int?

    init?(identifier: String, occurrence: Date?, title: String, calendarName: String,
          startDate: Date, endDate: Date, allDay: Bool, day: DateInterval, calendar: Calendar = .current) {
        guard startDate < day.end, endDate > day.start, startDate < endDate else { return nil }
        dayKey = DayPlan.dayKey(day.start, calendar: calendar)
        // Repeated occurrences share an external ID. Keep edits to a single occurrence linked,
        // and avoid writing the account's raw calendar identifiers to plans.json.
        let instance = occurrence.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        let key = "\(dayKey):\(instance):\(identifier)"
        id = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmed.isEmpty ? "제목 없는 일정" : trimmed
        self.calendarName = calendarName
        if allDay {
            start = nil
            end = nil
        } else {
            start = startDate <= day.start ? 0 : DayPlan.minute(startDate, calendar: calendar)
            let partialMinute = calendar.component(.second, from: endDate) > 0
            end = endDate >= day.end ? 1440 : DayPlan.minute(endDate, calendar: calendar) + (partialMinute ? 1 : 0)
        }
    }

    var timeLabel: String {
        guard let start, let end else { return "종일" }
        return "\(clockLabel(start))–\(clockLabel(end))"
    }
}

struct CalendarImport: Identifiable {
    let event: CalendarEvent
    let task: DayTask?
    let note: String?
    var id: String { event.id }

    /// Preview and commit reserve slots in the same order. Unchecked events never take a slot.
    static func preview(_ events: [CalendarEvent], selected: Set<String>, existing: [DayTask],
                        imported: Set<String>, kind: (String) -> TaskKind) -> [CalendarImport] {
        var reserved = existing
        var seen = Set<String>()
        let ordered = events.sorted {
            ($0.start ?? 1440, $0.title, $0.id) < ($1.start ?? 1440, $1.title, $1.id)
        }
        return ordered.compactMap { event in
            guard seen.insert(event.id).inserted else { return nil }
            guard !imported.contains(event.id) else {
                return CalendarImport(event: event, task: nil, note: "이미 가져옴")
            }
            var task = DayTask(title: event.title, kind: kind(event.title), calendarEventID: event.id)
            guard let start = event.start, let end = event.end else {
                return CalendarImport(event: event, task: task, note: "배치할 일 · 30분")
            }

            // Cover the full meeting on the 15-minute grid, including an end at midnight.
            let lower = start / 15 * 15
            let upper = (end + 14) / 15 * 15
            guard end > start, upper - lower <= 720 else {
                task.duration = end > start ? 720 : 30
                return CalendarImport(event: event, task: task, note: "시간 조정 필요 · 배치할 일 \(durationLabel(task.duration))")
            }
            task.startMinute = lower
            task.duration = upper - lower
            do {
                try DayPlan.validate(task, among: reserved)
                if selected.contains(event.id) { reserved.append(task) }
                let note = start == lower && end == upper ? nil : "\(task.timeLabel)에 배치"
                return CalendarImport(event: event, task: task, note: note)
            } catch PlanError.overlap(let title) {
                task.startMinute = nil
                return CalendarImport(event: event, task: task, note: "‘\(title)’과 겹침 · 배치할 일")
            } catch {
                return CalendarImport(event: event, task: nil, note: error.localizedDescription)
            }
        }
    }
}
