import AppleToolsKit
import ArgumentParser
import EventKit
import Foundation

extension EventSpan: ExpressibleByArgument {}

struct EventsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "events",
        abstract: "List, create, update, and delete calendar events.",
        subcommands: [List.self, Get.self, Create.self, Update.self, Delete.self]
    )

    // MARK: - list

    struct List: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List events in a time range."
        )

        var commandPath: String { "events.list" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Start of the range. Defaults to the start of today.")
        var from: String?

        @Option(name: .long, help: "End of the range. Defaults to 7 days after --from.")
        var to: String?

        @Option(name: .long, help: "Calendar id or title.")
        var calendar: String?

        @Option(name: .long, help: "Case-insensitive match on title, notes, or location.")
        var search: String?

        @Flag(name: .customLong("exclude-all-day"), help: "Skip all-day events.")
        var excludeAllDay = false

        @Option(name: .long, help: "Maximum number of events (default 100, max 1000).")
        var limit: Int?

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = CalendarService(formatter: context.formatter)
            try service.ensureAccess()

            let start: Date
            if let from {
                start = try CommandSupport.parseDate(from, context: context)
            } else {
                start = CommandSupport.startOfDay(Date(), timeZone: context.formatter.timeZone)
            }
            let end = try to.map {
                try CommandSupport.parseDate($0, context: context, default: .endOfDay)
            } ?? start.addingTimeInterval(7 * 86_400)

            guard end > start else {
                throw ToolError.invalidArgument("--to must be later than --from.")
            }
            guard end.timeIntervalSince(start) <= 2 * 365 * 86_400 else {
                throw ToolError.invalidArgument("Range is too large; the maximum is about two years.")
            }

            let calendarFilter = try calendar.map { try service.resolveCalendar($0) }
            let events = service.events(
                from: start,
                to: end,
                calendar: calendarFilter,
                search: search,
                includeAllDay: !excludeAllDay
            )
            let maxCount = min(max(limit ?? 100, 1), 1_000)
            let page = Array(events.prefix(maxCount)).map(service.dto)

            return CommandOutput(
                data: AnyEncodable(page),
                meta: Meta(count: page.count, truncated: events.count > page.count),
                table: EventsCommand.table(page),
                plain: EventsCommand.plain(page)
            )
        }
    }

    // MARK: - get

    struct Get: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "get",
            abstract: "Show one event by id."
        )

        var commandPath: String { "events.get" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Event id.")
        var id: String

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = CalendarService(formatter: context.formatter)
            try service.ensureAccess()
            let event = service.dto(try service.event(id: id))
            return CommandOutput(
                data: AnyEncodable(event),
                table: EventsCommand.detail(event),
                plain: EventsCommand.plain([event])
            )
        }
    }

    // MARK: - create

    struct Create: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "create",
            abstract: "Create an event."
        )

        var commandPath: String { "events.create" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Event title.")
        var title: String

        @Option(name: .long, help: "Start time. Absolute only: ISO 8601, \"2026-12-03 10:00\", or a date with --all-day.")
        var start: String

        @Option(name: .long, help: "End time.")
        var end: String?

        @Option(name: .long, help: "Duration instead of --end, e.g. 30m or 1h30m.")
        var duration: String?

        @Option(name: .long, help: "Calendar id or title. Defaults to the default calendar.")
        var calendar: String?

        @Flag(name: .long, help: "Create an all-day event.")
        var allDay = false

        @Option(name: .long, help: "Event notes.")
        var notes: String?

        @Option(name: .long, help: "Event location.")
        var location: String?

        @Option(name: .long, help: "Event URL.")
        var url: String?

        @Option(name: .customLong("alarm-before"), help: "Alarm before start, e.g. 15m. Repeatable.")
        var alarmBefore: [String] = []

        @Option(name: .customLong("alarm-after"), help: "Alarm after start, e.g. 5m. Repeatable.")
        var alarmAfter: [String] = []

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = CalendarService(formatter: context.formatter)
            try service.ensureAccess()

            if allDay && duration != nil {
                throw ToolError.invalidArgument(
                    "--all-day cannot be combined with --duration.",
                    hint: "Use --end with a date for a multi-day all-day event."
                )
            }

            var startDate = try CommandSupport.parseDate(start, context: context)
            var endDate = try EventsCommand.resolveEnd(
                start: startDate,
                end: end,
                duration: duration,
                allDay: allDay,
                context: context
            )

            try CommandSupport.requireExplicitTime(start, label: "Start", allDay: allDay)
            if let end {
                try CommandSupport.requireExplicitTime(end, label: "End", allDay: allDay)
            }
            if allDay {
                try CommandSupport.requireWholeDay(
                    startDate,
                    raw: start,
                    label: "Start",
                    timeZone: context.formatter.timeZone
                )
                if let end {
                    try CommandSupport.requireWholeDay(
                        endDate,
                        raw: end,
                        label: "End",
                        timeZone: context.formatter.timeZone
                    )
                }
                (startDate, endDate) = EventsCommand.normalizeAllDay(
                    start: startDate,
                    end: endDate,
                    timeZone: context.formatter.timeZone
                )
            }

            let targetCalendar = try service.resolveCalendar(calendar)
            let alarms = try CommandSupport.eventAlarms(before: alarmBefore, after: alarmAfter)

            if globals.dryRun {
                return CommandSupport.dryRun("events.create", [
                    "title": .string(title),
                    "start": .string(context.formatter.iso(startDate)),
                    "end": .string(context.formatter.iso(endDate)),
                    "allDay": .bool(allDay),
                    "calendar": .string(targetCalendar.title),
                ])
            }

            let event = try service.createEvent(
                calendar: targetCalendar,
                title: title,
                start: startDate,
                end: endDate,
                allDay: allDay,
                notes: notes,
                location: location,
                url: url,
                alarms: alarms
            )
            let dto = service.dto(event)
            return CommandOutput(
                data: AnyEncodable(dto),
                table: EventsCommand.detail(dto),
                plain: EventsCommand.plain([dto])
            )
        }
    }

    // MARK: - update

    struct Update: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "update",
            abstract: "Update fields on an existing event."
        )

        var commandPath: String { "events.update" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Event id.")
        var id: String

        @Option(name: .long, help: "New title.")
        var title: String?

        @Option(name: .long, help: "New start time.")
        var start: String?

        @Option(name: .long, help: "New end time.")
        var end: String?

        @Option(name: .long, help: "New duration, e.g. 45m.")
        var duration: String?

        @Option(name: .long, help: "Move to another calendar (id or title).")
        var calendar: String?

        @Flag(name: .long, help: "Mark the event as all-day.")
        var allDay = false

        @Option(name: .long, help: "New notes.")
        var notes: String?

        @Option(name: .long, help: "New location.")
        var location: String?

        @Option(name: .long, help: "New URL.")
        var url: String?

        @Option(name: .long, help: "this (default) or future, for recurring events.")
        var span: EventSpan = .thisEvent

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = CalendarService(formatter: context.formatter)
            try service.ensureAccess()
            let event = try service.event(id: id)

            if allDay && duration != nil {
                throw ToolError.invalidArgument(
                    "--all-day cannot be combined with --duration.",
                    hint: "Use --end with a date for a multi-day all-day event."
                )
            }

            var newStart = try start.map { try CommandSupport.parseDate($0, context: context) }
            var newEnd: Date?
            if let end {
                newEnd = try CommandSupport.parseDate(end, context: context, default: .endOfDay)
            } else if let duration {
                newEnd = (newStart ?? event.startDate)
                    .addingTimeInterval(try CommandSupport.parseDuration(duration))
            }

            if let start {
                try CommandSupport.requireExplicitTime(start, label: "Start", allDay: allDay)
            }
            if let end {
                try CommandSupport.requireExplicitTime(end, label: "End", allDay: allDay)
            }
            if allDay {
                if let start, let newStart {
                    try CommandSupport.requireWholeDay(
                        newStart,
                        raw: start,
                        label: "Start",
                        timeZone: context.formatter.timeZone
                    )
                }
                if let end, let newEnd {
                    try CommandSupport.requireWholeDay(
                        newEnd,
                        raw: end,
                        label: "End",
                        timeZone: context.formatter.timeZone
                    )
                }
            }
            if allDay, newStart != nil || newEnd != nil {
                let baseStart = newStart ?? event.startDate ?? Date()
                let baseEnd = newEnd ?? baseStart
                (newStart, newEnd) = EventsCommand.normalizeAllDay(
                    start: baseStart,
                    end: baseEnd,
                    timeZone: context.formatter.timeZone
                )
            }

            let targetCalendar = try calendar.map { try service.resolveCalendar($0) }

            if globals.dryRun {
                var fields: [String: JSONValue] = ["id": .string(id), "span": .string(span.rawValue)]
                if let title { fields["title"] = .string(title) }
                if let newStart { fields["start"] = .string(context.formatter.iso(newStart)) }
                if let newEnd { fields["end"] = .string(context.formatter.iso(newEnd)) }
                if let targetCalendar { fields["calendar"] = .string(targetCalendar.title) }
                return CommandSupport.dryRun("events.update", fields)
            }

            let updated = try service.updateEvent(event, span: span) { event in
                if let title { event.title = title }
                if let newStart { event.startDate = newStart }
                if let newEnd { event.endDate = newEnd }
                if allDay { event.isAllDay = true }
                if let targetCalendar { event.calendar = targetCalendar }
                if let notes { event.notes = notes }
                if let location { event.location = location }
                if let url { event.url = URL(string: url) }
            }
            let dto = service.dto(updated)
            return CommandOutput(
                data: AnyEncodable(dto),
                table: EventsCommand.detail(dto),
                plain: EventsCommand.plain([dto])
            )
        }
    }

    // MARK: - delete

    struct Delete: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "delete",
            abstract: "Delete an event. Requires --yes."
        )

        var commandPath: String { "events.delete" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Event id.")
        var id: String

        @Option(name: .long, help: "this (default) or future, for recurring events.")
        var span: EventSpan = .thisEvent

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = CalendarService(formatter: context.formatter)
            try service.ensureAccess()
            let event = try service.event(id: id)

            if globals.dryRun {
                return CommandSupport.dryRun("events.delete", [
                    "id": .string(id),
                    "title": .string(event.title ?? ""),
                    "span": .string(span.rawValue),
                ])
            }

            try CommandSupport.requireConfirmation(
                globals,
                action: "delete this event",
                target: event.title ?? id,
                hint: "Re-run with --yes to confirm."
            )
            try service.deleteEvent(event, span: span)

            struct Deleted: Encodable {
                let deleted = true
                let id: String
            }
            return CommandOutput(data: AnyEncodable(Deleted(id: id)), plain: "deleted \(id)")
        }
    }

    // MARK: - helpers

    static func resolveEnd(
        start: Date,
        end: String?,
        duration: String?,
        allDay: Bool,
        context: OutputContext
    ) throws -> Date {
        if end != nil && duration != nil {
            throw ToolError.invalidArgument("Pass either --end or --duration, not both.")
        }
        if let end {
            let parsed = try CommandSupport.parseDate(end, context: context, default: .endOfDay)
            guard parsed > start else {
                throw ToolError.invalidArgument("--end must be later than --start.")
            }
            return parsed
        }
        if let duration {
            let seconds = try CommandSupport.parseDuration(duration)
            guard seconds > 0 else {
                throw ToolError.invalidArgument("--duration must be positive.")
            }
            return start.addingTimeInterval(seconds)
        }
        // An all-day event with no --end covers exactly its start day, which
        // normalizeAllDay then expands to the exclusive end date.
        return allDay ? start : start.addingTimeInterval(3_600)
    }

    /// EventKit expects an exclusive end date at midnight for all-day events.
    static func normalizeAllDay(start: Date, end: Date, timeZone: TimeZone) -> (Date, Date) {
        let dayStart = CommandSupport.startOfDay(start, timeZone: timeZone)
        let lastDay = CommandSupport.startOfDay(max(end, start), timeZone: timeZone)
        return (dayStart, lastDay.addingTimeInterval(86_400))
    }

    static func table(_ events: [EventDTO]) -> Table {
        Table(
            columns: ["START", "END", "TITLE", "CALENDAR", "ID"],
            rows: events.map { [$0.start, $0.end, $0.title, $0.calendar.title, $0.id] }
        )
    }

    static func detail(_ event: EventDTO) -> Table {
        var rows: [[String]] = [
            ["id", event.id],
            ["title", event.title],
            ["calendar", event.calendar.title],
            ["start", event.start],
            ["end", event.end],
            ["allDay", String(event.allDay)],
            ["status", event.status],
            ["availability", event.availability],
        ]
        if let location = event.location, !location.isEmpty { rows.append(["location", location]) }
        if let notes = event.notes, !notes.isEmpty { rows.append(["notes", notes]) }
        if let url = event.url, !url.isEmpty { rows.append(["url", url]) }
        if let rule = event.recurrenceRule { rows.append(["recurrence", rule]) }
        for attendee in event.attendees {
            rows.append(["attendee", "\(attendee.name ?? attendee.email ?? "?") (\(attendee.status ?? "?"))"])
        }
        for alarm in event.alarms {
            if let seconds = alarm.relativeSeconds {
                rows.append(["alarm", "\(Int(seconds))s"])
            }
        }
        return Table(columns: ["FIELD", "VALUE"], rows: rows)
    }

    static func plain(_ events: [EventDTO]) -> String {
        events
            .map { event in
                "\(event.start)\t\(event.end)\t\(event.title)\t\(event.calendar.title)\t\(event.id)"
            }
            .joined(separator: "\n")
    }
}
