import EventKit
import Foundation

public enum ReminderStatusFilter: String, Sendable, CaseIterable {
    case incomplete
    case completed
    case all
}

/// Reminders access through EventKit.
public final class RemindersService {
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
        let state = PermissionService.state(for: .reminder)
        guard state == .fullAccess else {
            throw ToolError.permissionDenied(
                entity: "reminders",
                status: state.rawValue,
                hint: "Run `apple-tools permissions request`, or enable apple-tools under System Settings > Privacy & Security > Reminders."
            )
        }
    }

    // MARK: - Lists

    public func lists() -> [CalendarDTO] {
        store.calendars(for: .reminder)
            .map { calendar in
                CalendarDTO(
                    id: calendar.calendarIdentifier,
                    title: calendar.title,
                    kind: "reminder",
                    source: calendar.source?.title,
                    color: CalendarService.hexColor(calendar.cgColor),
                    allowsModifications: calendar.allowsContentModifications,
                    isSubscribed: calendar.type == .subscription,
                    isImmutable: calendar.isImmutable
                )
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func resolveList(_ spec: String?) throws -> EKCalendar {
        let calendars = store.calendars(for: .reminder)
        guard let spec, !spec.isEmpty else {
            if let fallback = store.defaultCalendarForNewReminders() ?? calendars.first(where: { $0.allowsContentModifications }) {
                return fallback
            }
            throw ToolError.notFound(
                "writable reminder list",
                hint: "Create a list in Reminders.app, or pass --list <id>."
            )
        }

        if let byID = calendars.first(where: { $0.calendarIdentifier == spec }) {
            return byID
        }

        let exact = calendars.filter { $0.title == spec }
        if exact.count == 1, let match = exact.first { return match }
        if exact.count > 1 {
            throw ToolError.ambiguous(
                what: "reminder lists",
                query: spec,
                candidates: exact.map { "\($0.title) (\($0.calendarIdentifier))" }
            )
        }

        let loose = calendars.filter { $0.title.caseInsensitiveCompare(spec) == .orderedSame }
        if loose.count == 1, let match = loose.first { return match }
        if loose.count > 1 {
            throw ToolError.ambiguous(
                what: "reminder lists",
                query: spec,
                candidates: loose.map { "\($0.title) (\($0.calendarIdentifier))" }
            )
        }

        throw ToolError.notFound(
            "reminder list",
            id: spec,
            hint: "Available lists: \(calendars.map(\.title).sorted().joined(separator: ", "))"
        )
    }

    // MARK: - Query

    public func reminders(
        list: EKCalendar?,
        status: ReminderStatusFilter,
        dueAfter: Date?,
        dueBefore: Date?,
        search: String?
    ) async -> [EKReminder] {
        let calendars = list.map { [$0] }
        let predicate: NSPredicate
        switch status {
        case .incomplete:
            predicate = store.predicateForIncompleteReminders(
                withDueDateStarting: dueAfter,
                ending: dueBefore,
                calendars: calendars
            )
        case .completed:
            predicate = store.predicateForCompletedReminders(
                withCompletionDateStarting: dueAfter,
                ending: dueBefore,
                calendars: calendars
            )
        case .all:
            predicate = store.predicateForReminders(in: calendars)
        }

        var reminders = await fetch(predicate)

        if status == .all, dueBefore != nil || dueAfter != nil {
            reminders = reminders.filter { reminder in
                guard let due = dueDate(of: reminder) else { return false }
                if let dueAfter, due < dueAfter { return false }
                if let dueBefore, due > dueBefore { return false }
                return true
            }
        }
        if let search, !search.isEmpty {
            let needle = search.lowercased()
            reminders = reminders.filter { reminder in
                reminder.title.lowercased().contains(needle)
                    || (reminder.notes?.lowercased().contains(needle) ?? false)
            }
        }

        return reminders.sorted { lhs, rhs in
            let lhsDue = dueDate(of: lhs)
            let rhsDue = dueDate(of: rhs)
            switch (lhsDue, rhsDue) {
            case let (l?, r?):
                if l != r { return l < r }
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            default:
                break
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    public func reminder(id: String) throws -> EKReminder {
        guard let item = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ToolError.notFound(
                "reminder",
                id: id,
                hint: "List reminders with `apple-tools reminders list` to find a valid id."
            )
        }
        return item
    }

    private func fetch(_ predicate: NSPredicate) async -> [EKReminder] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
    }

    // MARK: - Mutation

    @discardableResult
    public func createReminder(
        list: EKCalendar,
        title: String,
        notes: String?,
        url: String?,
        priority: Int,
        due: Date?,
        dueAllDay: Bool,
        alarms: [EKAlarm]
    ) throws -> EKReminder {
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        reminder.notes = notes
        reminder.priority = priority
        if let url, let parsed = URL(string: url) {
            reminder.url = parsed
        }
        if let due {
            reminder.dueDateComponents = Self.dueComponents(due, allDay: dueAllDay)
        }
        alarms.forEach(reminder.addAlarm)
        try store.save(reminder, commit: true)
        return reminder
    }

    @discardableResult
    public func save(_ reminder: EKReminder, mutate: (EKReminder) -> Void) throws -> EKReminder {
        mutate(reminder)
        try store.save(reminder, commit: true)
        return reminder
    }

    public func delete(_ reminder: EKReminder) throws {
        try store.remove(reminder, commit: true)
    }

    // MARK: - Mapping

    public func dto(_ reminder: EKReminder) -> ReminderDTO {
        let list = ContainerRef(
            id: reminder.calendar?.calendarIdentifier ?? "",
            title: reminder.calendar?.title ?? ""
        )
        let due = dueDate(of: reminder)
        let allDay = due.map { _ in isDayPrecision(reminder.dueDateComponents) }

        return ReminderDTO(
            id: reminder.calendarItemIdentifier,
            externalId: reminder.calendarItemExternalIdentifier,
            list: list,
            title: reminder.title,
            notes: reminder.notes,
            url: reminder.url?.absoluteString,
            completed: reminder.isCompleted,
            completionDate: reminder.completionDate.map(formatter.iso),
            due: due.map { allDay == true ? formatter.dateOnly($0) : formatter.iso($0) },
            dueAllDay: allDay,
            startDate: reminder.startDateComponents.flatMap(Self.date(from:)).map(formatter.iso),
            priority: reminder.priority,
            alarms: (reminder.alarms ?? []).map(CalendarService.alarmDTO),
            created: reminder.creationDate.map(formatter.iso),
            modified: reminder.lastModifiedDate.map(formatter.iso)
        )
    }

    // MARK: - Date components

    public static func dueComponents(_ date: Date, allDay: Bool) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components: Set<Calendar.Component> = allDay
            ? [.year, .month, .day]
            : [.year, .month, .day, .hour, .minute, .second]
        var result = calendar.dateComponents(components, from: date)
        result.calendar = calendar
        result.timeZone = calendar.timeZone
        return result
    }

    static func date(from components: DateComponents) -> Date? {
        if let calendar = components.calendar {
            return calendar.date(from: components)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? .current
        return calendar.date(from: components)
    }

    func dueDate(of reminder: EKReminder) -> Date? {
        reminder.dueDateComponents.flatMap(Self.date(from:))
    }

    func isDayPrecision(_ components: DateComponents?) -> Bool {
        guard let components else { return false }
        return components.hour == nil && components.minute == nil && components.second == nil
    }
}
