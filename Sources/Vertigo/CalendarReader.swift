import EventKit
import Foundation

struct CalendarChoice: Identifiable, Sendable {
    let id: String
    let name: String
}

enum CalendarFeed: Sendable {
    case needsPermission
    case unavailable(String)
    case ready(calendars: [CalendarChoice], events: [CalendarEvent])

    /// EventKit's synchronous query stays off the main actor. No EventKit objects escape the read.
    static func read(day: Date, calendarID: String, requestAccess: Bool) async -> Self {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            return .unavailable("캘린더를 연결하려면 빌드한 Vertigo.app을 실행하세요.")
        }
        let denied = Self.unavailable("시스템 설정 → 개인정보 보호 및 보안 → 캘린더에서 Vertigo에 전체 접근을 허용한 뒤 새로 고침하세요.")
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .restricted { return .unavailable("이 Mac에서는 캘린더 접근이 제한되어 있어요.") }
        if status == .denied { return denied }
        if status != .fullAccess && !requestAccess { return .needsPermission }

        let store = EKEventStore()
        if status != .fullAccess {
            do {
                guard try await store.requestFullAccessToEvents() else { return denied }
            } catch {
                return .unavailable("캘린더 접근을 요청하지 못했습니다. \(error.localizedDescription)")
            }
        }

        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .day, for: day) else {
            return .unavailable("선택한 날짜를 확인하지 못했습니다.")
        }
        let calendars = store.calendars(for: .event)
        let choices = calendars.map {
            CalendarChoice(id: $0.calendarIdentifier, name: [$0.source?.title, $0.title].compactMap { $0 }.joined(separator: " · "))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let selected = calendars.filter { calendarID.isEmpty || $0.calendarIdentifier == calendarID }
        guard !selected.isEmpty else { return .ready(calendars: choices, events: []) }

        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: selected)
        let events = store.events(matching: predicate).compactMap { event -> CalendarEvent? in
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true
            else { return nil }
            let externalID = event.calendarItemExternalIdentifier
            let identifier = externalID.flatMap { $0.isEmpty ? nil : $0 } ?? event.calendarItemIdentifier
            let occurrence = event.hasRecurrenceRules || event.isDetached ? event.occurrenceDate ?? start : nil
            return CalendarEvent(identifier: identifier, occurrence: occurrence, title: event.title ?? "",
                                 calendarName: event.calendar?.title ?? "", startDate: start, endDate: end,
                                 allDay: event.isAllDay, day: interval, calendar: calendar)
        }
        return .ready(calendars: choices, events: events)
    }
}
