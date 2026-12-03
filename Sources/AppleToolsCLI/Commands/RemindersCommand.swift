import AppleToolsKit
import ArgumentParser
import EventKit
import Foundation

enum ReminderStatusOption: String, ExpressibleByArgument, CaseIterable {
    case incomplete
    case completed
    case all
}

struct RemindersCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reminders",
        abstract: "List, create, update, complete, and delete reminders.",
        subcommands: [
            Lists.self,
            List.self,
            Get.self,
            Create.self,
            Update.self,
            Complete.self,
            Delete.self,
        ]
    )

    // MARK: - lists

    struct Lists: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "lists",
            abstract: "List reminder lists."
        )

        var commandPath: String { "reminders.lists" }

        @OptionGroup var options: GlobalOptions

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()
            let lists = service.lists()
            return CommandOutput(
                data: AnyEncodable(lists),
                meta: Meta(count: lists.count),
                table: Table(
                    columns: ["TITLE", "SOURCE", "ID"],
                    rows: lists.map { [$0.title, $0.source ?? "", $0.id] }
                ),
                plain: lists.map { "\($0.title)\t\($0.id)" }.joined(separator: "\n")
            )
        }
    }

    // MARK: - list

    struct List: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List reminders."
        )

        var commandPath: String { "reminders.list" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Reminder list id or title.")
        var list: String?

        @Option(name: .long, help: "incomplete (default), completed, or all.")
        var status: ReminderStatusOption = .incomplete

        @Option(name: .customLong("due-before"), help: "Only reminders due before this time.")
        var dueBefore: String?

        @Option(name: .customLong("due-after"), help: "Only reminders due after this time.")
        var dueAfter: String?

        @Option(name: .long, help: "Case-insensitive match on title or notes.")
        var search: String?

        @Option(name: .long, help: "Maximum number of reminders (default 100, max 1000).")
        var limit: Int?

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()

            let targetList = try list.map { try service.resolveList($0) }
            let before = try dueBefore.map {
                try CommandSupport.parseDate($0, context: context, default: .endOfDay)
            }
            let after = try dueAfter.map {
                try CommandSupport.parseDate($0, context: context, default: .startOfDay)
            }
            if let after, let before, before < after {
                throw ToolError.invalidArgument("--due-before must be later than --due-after.")
            }

            let filter: ReminderStatusFilter
            switch status {
            case .incomplete: filter = .incomplete
            case .completed: filter = .completed
            case .all: filter = .all
            }

            let reminders = await service.reminders(
                list: targetList,
                status: filter,
                dueAfter: after,
                dueBefore: before,
                search: search
            )
            let maxCount = min(max(limit ?? 100, 1), 1_000)
            let page = Array(reminders.prefix(maxCount)).map(service.dto)

            return CommandOutput(
                data: AnyEncodable(page),
                meta: Meta(count: page.count, truncated: reminders.count > page.count),
                table: RemindersCommand.table(page),
                plain: RemindersCommand.plain(page)
            )
        }
    }

    // MARK: - get

    struct Get: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one reminder by id.")

        var commandPath: String { "reminders.get" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Reminder id.")
        var id: String

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()
            let reminder = service.dto(try service.reminder(id: id))
            return CommandOutput(
                data: AnyEncodable(reminder),
                table: RemindersCommand.detail(reminder),
                plain: RemindersCommand.plain([reminder])
            )
        }
    }

    // MARK: - create

    struct Create: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "create", abstract: "Create a reminder.")

        var commandPath: String { "reminders.create" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Reminder title.")
        var title: String

        @Option(name: .long, help: "Reminder list id or title.")
        var list: String?

        @Option(name: .long, help: "Due date or time.")
        var due: String?

        @Flag(name: .long, help: "Due date has no time component.")
        var allDay = false

        @Option(name: .long, help: "Reminder notes.")
        var notes: String?

        @Option(name: .long, help: "Reminder URL.")
        var url: String?

        @Option(name: .long, help: "Priority 0 (none) to 9 (lowest); 1 is highest.")
        var priority: Int?

        @Option(name: .customLong("alarm-before"), help: "Alarm before due, e.g. 15m. Repeatable.")
        var alarmBefore: [String] = []

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()

            let targetList = try service.resolveList(list)
            let dueDate = try due.map { try CommandSupport.parseDate($0, context: context) }
            let effectiveAllDay = allDay || (due.map(CommandSupport.isDateOnly) ?? false)
            if allDay, let due, let dueDate {
                try CommandSupport.requireWholeDay(
                    dueDate,
                    raw: due,
                    label: "Due",
                    timeZone: context.formatter.timeZone
                )
            }
            let alarms = try CommandSupport.eventAlarms(before: alarmBefore, after: [])
            let resolvedPriority = try RemindersCommand.validatePriority(priority)

            if globals.dryRun {
                var fields: [String: JSONValue] = [
                    "title": .string(title),
                    "list": .string(targetList.title),
                    "allDay": .bool(effectiveAllDay),
                ]
                if let dueDate { fields["due"] = .string(context.formatter.iso(dueDate)) }
                return CommandSupport.dryRun("reminders.create", fields)
            }

            let reminder = try service.createReminder(
                list: targetList,
                title: title,
                notes: notes,
                url: url,
                priority: resolvedPriority,
                due: dueDate,
                dueAllDay: effectiveAllDay,
                alarms: alarms
            )
            let dto = service.dto(reminder)
            return CommandOutput(
                data: AnyEncodable(dto),
                table: RemindersCommand.detail(dto),
                plain: RemindersCommand.plain([dto])
            )
        }
    }

    // MARK: - update

    struct Update: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "update", abstract: "Update fields on a reminder.")

        var commandPath: String { "reminders.update" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Reminder id.")
        var id: String

        @Option(name: .long, help: "New title.")
        var title: String?

        @Option(name: .long, help: "New due date or time.")
        var due: String?

        @Flag(name: .customLong("clear-due"), help: "Remove the due date.")
        var clearDue = false

        @Option(name: .long, help: "New notes.")
        var notes: String?

        @Option(name: .long, help: "New URL.")
        var url: String?

        @Option(name: .long, help: "Priority 0-9.")
        var priority: Int?

        @Option(name: .long, help: "Move to another list (id or title).")
        var list: String?

        @Flag(name: .long, help: "Due date has no time component.")
        var allDay = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()
            let reminder = try service.reminder(id: id)

            let dueDate = try due.map { try CommandSupport.parseDate($0, context: context) }
            if allDay, let due, let dueDate {
                try CommandSupport.requireWholeDay(
                    dueDate,
                    raw: due,
                    label: "Due",
                    timeZone: context.formatter.timeZone
                )
            }
            let targetList = try list.map { try service.resolveList($0) }
            let resolvedPriority = try priority.map { try RemindersCommand.validatePriority($0) }

            if globals.dryRun {
                var fields: [String: JSONValue] = ["id": .string(id)]
                if let title { fields["title"] = .string(title) }
                if let dueDate { fields["due"] = .string(context.formatter.iso(dueDate)) }
                if clearDue { fields["due"] = .null }
                if let targetList { fields["list"] = .string(targetList.title) }
                return CommandSupport.dryRun("reminders.update", fields)
            }

            let updated = try service.save(reminder) { reminder in
                if let title { reminder.title = title }
                if let dueDate {
                    let effectiveAllDay = allDay || (due.map(CommandSupport.isDateOnly) ?? false)
                    reminder.dueDateComponents = RemindersService.dueComponents(dueDate, allDay: effectiveAllDay)
                } else if clearDue {
                    reminder.dueDateComponents = nil
                }
                if let notes { reminder.notes = notes }
                if let url { reminder.url = URL(string: url) }
                if let resolvedPriority { reminder.priority = resolvedPriority }
                if let targetList { reminder.calendar = targetList }
            }
            let dto = service.dto(updated)
            return CommandOutput(
                data: AnyEncodable(dto),
                table: RemindersCommand.detail(dto),
                plain: RemindersCommand.plain([dto])
            )
        }
    }

    // MARK: - complete

    struct Complete: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "complete",
            abstract: "Mark a reminder complete, or undo completion with --undo."
        )

        var commandPath: String { "reminders.complete" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Reminder id.")
        var id: String

        @Option(name: .long, help: "Completion time. Defaults to now.")
        var at: String?

        @Flag(name: .long, help: "Mark the reminder incomplete again.")
        var undo = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()
            let reminder = try service.reminder(id: id)

            if globals.dryRun {
                return CommandSupport.dryRun(undo ? "reminders.uncomplete" : "reminders.complete", [
                    "id": .string(id),
                    "title": .string(reminder.title),
                ])
            }

            let completionDate = try at.map { try CommandSupport.parseDate($0, context: context) } ?? Date()
            let updated = try service.save(reminder) { reminder in
                reminder.isCompleted = !undo
                reminder.completionDate = undo ? nil : completionDate
            }
            let dto = service.dto(updated)
            return CommandOutput(
                data: AnyEncodable(dto),
                table: RemindersCommand.detail(dto),
                plain: RemindersCommand.plain([dto])
            )
        }
    }

    // MARK: - delete

    struct Delete: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "delete",
            abstract: "Delete a reminder. Requires --yes."
        )

        var commandPath: String { "reminders.delete" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Reminder id.")
        var id: String

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = RemindersService(formatter: context.formatter)
            try service.ensureAccess()
            let reminder = try service.reminder(id: id)

            if globals.dryRun {
                return CommandSupport.dryRun("reminders.delete", [
                    "id": .string(id),
                    "title": .string(reminder.title),
                ])
            }

            try CommandSupport.requireConfirmation(
                globals,
                action: "delete this reminder",
                target: reminder.title,
                hint: "Re-run with --yes to confirm."
            )
            try service.delete(reminder)

            struct Deleted: Encodable {
                let deleted = true
                let id: String
            }
            return CommandOutput(data: AnyEncodable(Deleted(id: id)), plain: "deleted \(id)")
        }
    }

    // MARK: - helpers

    static func validatePriority(_ priority: Int?) throws -> Int {
        guard let priority else { return 0 }
        guard (0...9).contains(priority) else {
            throw ToolError.invalidArgument("--priority must be between 0 and 9.")
        }
        return priority
    }

    static func table(_ reminders: [ReminderDTO]) -> Table {
        Table(
            columns: ["DUE", "TITLE", "LIST", "DONE", "ID"],
            rows: reminders.map { [
                $0.due ?? "",
                $0.title,
                $0.list.title,
                $0.completed ? "yes" : "no",
                $0.id,
            ] }
        )
    }

    static func detail(_ reminder: ReminderDTO) -> Table {
        var rows: [[String]] = [
            ["id", reminder.id],
            ["title", reminder.title],
            ["list", reminder.list.title],
            ["completed", String(reminder.completed)],
            ["priority", String(reminder.priority)],
        ]
        if let due = reminder.due { rows.append(["due", due]) }
        if let completionDate = reminder.completionDate { rows.append(["completionDate", completionDate]) }
        if let notes = reminder.notes, !notes.isEmpty { rows.append(["notes", notes]) }
        if let url = reminder.url, !url.isEmpty { rows.append(["url", url]) }
        return Table(columns: ["FIELD", "VALUE"], rows: rows)
    }

    static func plain(_ reminders: [ReminderDTO]) -> String {
        reminders
            .map { "\($0.due ?? "no-due")\t\($0.completed ? "done" : "open")\t\($0.title)\t\($0.list.title)\t\($0.id)" }
            .joined(separator: "\n")
    }
}
