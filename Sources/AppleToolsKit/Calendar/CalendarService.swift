import CoreGraphics
import EventKit
import Foundation

public enum EventSpan: String, Sendable, CaseIterable {
    case thisEvent = "this"
    case futureEvents = "future"

    var ekSpan: EKSpan {
        self == .thisEvent ? .thisEvent : .futureEvents
    }
}

/// Calendar access through EventKit.
public final class CalendarService {
    private let store: EKEventStore
    private let formatter: DateFormatting

    public convenience init(formatter: DateFormatting) {
        self.init(store: EventKitAccess.shared.store, formatter: formatter)
    }

    /// Injectable store so DTO mapping can be tested without the singleton.
    init(store: EKEventStore, formatter: DateFormatting) {
        self.store = store
        self.formatter = formatter
    }

    // MARK: - Permission

    public func ensureAccess() throws {
        let state = PermissionService.state(for: .event)
        guard state == .fullAccess else {
            throw ToolError.permissionDenied(
                entity: "calendar",
                status: state.rawValue,
                hint: "Run `apple-tools permissions request`, or enable apple-tools under System Settings > Privacy & Security > Calendars."
            )
        }
    }

    // MARK: - Calendars

    public func calendars() -> [CalendarDTO] {
        store.calendars(for: .event)
            .map { calendar in
                CalendarDTO(
                    id: calendar.calendarIdentifier,
                    title: calendar.title,
                    kind: "event",
                    source: calendar.source?.title,
                    color: Self.hexColor(calendar.cgColor),
                    allowsModifications: calendar.allowsContentModifications,
                    isSubscribed: calendar.type == .subscription,
                    isImmutable: calendar.isImmutable
                )
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // MARK: - Resolution

    public func resolveCalendar(_ spec: String?) throws -> EKCalendar {
        let calendars = store.calendars(for: .event)
        guard let spec, !spec.isEmpty else {
            if let fallback = store.defaultCalendarForNewEvents ?? calendars.first(where: { $0.allowsContentModifications }) {
                return fallback
            }
            throw ToolError.notFound(
                "writable calendar",
                hint: "Create a calendar in Calendar.app, or pass --calendar <id>."
            )
        }

        if let byID = calendars.first(where: { $0.calendarIdentifier == spec }) {
            return byID
        }

        let exact = calendars.filter { $0.title == spec }
        if exact.count == 1, let match = exact.first { return match }
        if exact.count > 1 {
            throw ToolError.ambiguous(
                what: "calendars",
                query: spec,
                candidates: exact.map { "\($0.title) (\($0.calendarIdentifier))" }
            )
        }

        let loose = calendars.filter { $0.title.caseInsensitiveCompare(spec) == .orderedSame }
        if loose.count == 1, let match = loose.first { return match }
        if loose.count > 1 {
            throw ToolError.ambiguous(
                what: "calendars",
                query: spec,
                candidates: loose.map { "\($0.title) (\($0.calendarIdentifier))" }
            )
        }

        throw ToolError.notFound(
            "calendar",
            id: spec,
            hint: "Available calendars: \(calendars.map(\.title).sorted().joined(separator: ", "))"
        )
    }

    // MARK: - Query

    public func events(
        from: Date,
        to: Date,
        calendar: EKCalendar?,
        search: String?,
        includeAllDay: Bool = true
    ) -> [EKEvent] {
        let calendars = calendar.map { [$0] }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        var events = store.events(matching: predicate)

        if let search, !search.isEmpty {
            let needle = search.lowercased()
            events = events.filter { event in
                event.title?.lowercased().contains(needle) == true
                    || event.notes?.lowercased().contains(needle) == true
                    || event.location?.lowercased().contains(needle) == true
            }
        }
        if !includeAllDay {
            events = events.filter { !$0.isAllDay }
        }
        return events.sorted { $0.startDate < $1.startDate }
    }

    public func event(id: String) throws -> EKEvent {
        guard let event = store.event(withIdentifier: id) else {
            throw ToolError.notFound(
                "event",
                id: id,
                hint: "List events with `apple-tools events list` to find a valid id."
            )
        }
        return event
    }

    // MARK: - Mutation

    @discardableResult
    public func createEvent(
        calendar: EKCalendar,
        title: String,
        start: Date,
        end: Date,
        allDay: Bool,
        notes: String?,
        location: String?,
        url: String?,
        alarms: [EKAlarm]
    ) throws -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = end
        event.isAllDay = allDay
        event.notes = notes
        event.location = location
        if let url, let parsed = URL(string: url) {
            event.url = parsed
        }
        alarms.forEach(event.addAlarm)
        event.timeZone = allDay ? nil : TimeZone.current
        try store.save(event, span: .thisEvent, commit: true)
        return event
    }

    @discardableResult
    public func updateEvent(
        _ event: EKEvent,
        span: EventSpan,
        mutate: (EKEvent) -> Void
    ) throws -> EKEvent {
        mutate(event)
        try store.save(event, span: span.ekSpan, commit: true)
        return event
    }

    public func deleteEvent(_ event: EKEvent, span: EventSpan) throws {
        try store.remove(event, span: span.ekSpan, commit: true)
    }

    // MARK: - Mapping

    public func dto(_ event: EKEvent) -> EventDTO {
        let calendarRef = ContainerRef(
            id: event.calendar?.calendarIdentifier ?? "",
            title: event.calendar?.title ?? ""
        )
        let attendees = (event.attendees ?? []).map { participant -> AttendeeDTO in
            AttendeeDTO(
                name: participant.name,
                email: participant.url.absoluteString.replacingOccurrences(of: "mailto:", with: ""),
                role: Self.roleName(participant.participantRole),
                status: Self.statusName(participant.participantStatus),
                isCurrentUser: participant.isCurrentUser
            )
        }
        let alarms = (event.alarms ?? []).map(Self.alarmDTO)
        let recurrence = event.recurrenceRules?.first

        return EventDTO(
            id: event.eventIdentifier ?? "",
            externalId: event.calendarItemExternalIdentifier,
            calendar: calendarRef,
            title: event.title ?? "",
            notes: event.notes,
            location: event.location,
            url: event.url?.absoluteString,
            start: event.isAllDay ? formatter.dateOnly(event.startDate) : formatter.iso(event.startDate),
            end: event.isAllDay
                ? formatter.dateOnly(event.endDate.addingTimeInterval(-1))
                : formatter.iso(event.endDate),
            allDay: event.isAllDay,
            timeZone: event.timeZone?.identifier,
            status: Self.statusName(event.status),
            availability: Self.availabilityName(event.availability),
            isRecurring: event.hasRecurrenceRules,
            recurrenceRule: recurrence.map(Self.describe),
            organizer: event.organizer?.name ?? event.organizer?.url.absoluteString,
            attendees: attendees,
            alarms: alarms,
            created: event.creationDate.map(formatter.iso),
            modified: event.lastModifiedDate.map(formatter.iso)
        )
    }

    static func alarmDTO(_ alarm: EKAlarm) -> AlarmDTO {
        let absolute = alarm.absoluteDate
        return AlarmDTO(
            relativeSeconds: absolute == nil ? alarm.relativeOffset : nil,
            absolute: absolute.map { ISO8601DateFormatter().string(from: $0) },
            proximity: proximityName(alarm.proximity)
        )
    }

    static func proximityName(_ proximity: EKAlarmProximity) -> String? {
        switch proximity {
        case .none: return nil
        case .enter: return "enter"
        case .leave: return "leave"
        @unknown default: return "unknown"
        }
    }

    static func statusName(_ status: EKEventStatus) -> String {
        switch status {
        case .none: return "none"
        case .confirmed: return "confirmed"
        case .tentative: return "tentative"
        case .canceled: return "canceled"
        @unknown default: return "unknown"
        }
    }

    static func availabilityName(_ availability: EKEventAvailability) -> String {
        switch availability {
        case .notSupported: return "not_supported"
        case .busy: return "busy"
        case .free: return "free"
        case .tentative: return "tentative"
        case .unavailable: return "unavailable"
        @unknown default: return "unknown"
        }
    }

    static func roleName(_ role: EKParticipantRole) -> String {
        switch role {
        case .unknown: return "unknown"
        case .required: return "required"
        case .optional: return "optional"
        case .chair: return "chair"
        case .nonParticipant: return "non_participant"
        @unknown default: return "unknown"
        }
    }

    static func statusName(_ status: EKParticipantStatus) -> String {
        switch status {
        case .unknown: return "unknown"
        case .pending: return "pending"
        case .accepted: return "accepted"
        case .declined: return "declined"
        case .tentative: return "tentative"
        case .delegated: return "delegated"
        case .completed: return "completed"
        case .inProcess: return "in_process"
        @unknown default: return "unknown"
        }
    }

    static func describe(_ rule: EKRecurrenceRule) -> String {
        var parts: [String] = []
        switch rule.frequency {
        case .daily: parts.append("daily")
        case .weekly: parts.append("weekly")
        case .monthly: parts.append("monthly")
        case .yearly: parts.append("yearly")
        @unknown default: parts.append("unknown")
        }
        if rule.interval > 1 { parts.append("interval=\(rule.interval)") }
        if let end = rule.recurrenceEnd {
            if let date = end.endDate {
                parts.append("until=\(ISO8601DateFormatter().string(from: date))")
            } else if end.occurrenceCount > 0 {
                parts.append("count=\(end.occurrenceCount)")
            }
        }
        return parts.joined(separator: ";")
    }

    static func hexColor(_ color: CGColor?) -> String? {
        guard let color else { return nil }
        let converted = color.converted(
            to: CGColorSpace(name: CGColorSpace.sRGB)!,
            intent: .defaultIntent,
            options: nil
        ) ?? color
        guard let components = converted.components, components.count >= 3 else { return nil }
        let red = Int((components[0] * 255).rounded())
        let green = Int((components[1] * 255).rounded())
        let blue = Int((components[2] * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}
