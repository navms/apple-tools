import AppleToolsKit
import ArgumentParser
import Foundation

/// Emits a compact, machine-readable description of the CLI contract so an
/// agent can discover the command surface without parsing `--help`.
struct SchemaCommand: ToolCommand {
    static let configuration = CommandConfiguration(
        commandName: "schema",
        abstract: "Print the JSON contract: envelopes, exit codes, commands, and date formats."
    )

    var commandPath: String { "schema" }

    @OptionGroup var options: GlobalOptions

    var globals: GlobalOptions { options }

    func perform(_ context: OutputContext) async throws -> CommandOutput {
        CommandOutput(
            data: AnyEncodable(Self.document),
            plain: Self.commandList
                .map { "\($0.path) — \($0.summary)" }
                .joined(separator: "\n")
        )
    }

    // MARK: - Commands

    private struct CommandEntry {
        let path: String
        let summary: String
        let arguments: [String]
    }

    private static let commandList: [CommandEntry] = [
        .init(path: "doctor", summary: "Environment, signature, and permission status.", arguments: []),
        .init(path: "permissions status", summary: "Current EventKit permission state.", arguments: []),
        .init(path: "permissions request", summary: "Request EventKit access; no flags requests both.", arguments: ["--calendar", "--reminders"]),
        .init(path: "permissions reset", summary: "Clear this binary's TCC record and request again.", arguments: ["--register-only"]),
        .init(path: "calendars list", summary: "List calendars or reminder lists.", arguments: ["--kind event|reminder|all"]),
        .init(path: "events list", summary: "List events in a time range.", arguments: ["--from", "--to", "--calendar", "--search", "--exclude-all-day", "--limit"]),
        .init(path: "events get", summary: "Show one event by id.", arguments: ["<id>"]),
        .init(path: "events create", summary: "Create an event.", arguments: ["--title", "--start", "--end", "--duration", "--calendar", "--all-day", "--notes", "--location", "--url", "--alarm-before", "--alarm-after"]),
        .init(path: "events update", summary: "Update an event.", arguments: ["<id>", "--title", "--start", "--end", "--duration", "--calendar", "--all-day", "--notes", "--location", "--url", "--span this|future"]),
        .init(path: "events delete", summary: "Delete an event; requires --yes.", arguments: ["<id>", "--span this|future", "--yes"]),
        .init(path: "reminders lists", summary: "List reminder lists.", arguments: []),
        .init(path: "reminders list", summary: "List reminders.", arguments: ["--list", "--status incomplete|completed|all", "--due-before", "--due-after", "--search", "--limit"]),
        .init(path: "reminders get", summary: "Show one reminder by id.", arguments: ["<id>"]),
        .init(path: "reminders create", summary: "Create a reminder.", arguments: ["--title", "--list", "--due", "--all-day", "--notes", "--url", "--priority", "--alarm-before"]),
        .init(path: "reminders update", summary: "Update a reminder.", arguments: ["<id>", "--title", "--due", "--clear-due", "--notes", "--url", "--priority", "--list"]),
        .init(path: "reminders complete", summary: "Complete or un-complete a reminder.", arguments: ["<id>", "--at", "--undo"]),
        .init(path: "reminders delete", summary: "Delete a reminder; requires --yes.", arguments: ["<id>", "--yes"]),
    ]

    // MARK: - Document

    private static var document: [String: JSONValue] {
        [
            "name": .string("apple-tools"),
            "version": .string(AppleToolsKitInfo.version),
            "envelope": .object([
                "success": .object([
                    "shape": .string(#"{"ok":true,"command":"events.list","data":...,"meta":{...}}"#),
                    "meta": .array([
                        .string("count: number of records in data (lists only)"),
                        .string("truncated: true when more records exist than were returned"),
                        .string("schemaVersion: envelope version, currently 1"),
                    ]),
                ]),
                "failure": .object([
                    "shape": .string(#"{"ok":false,"command":"events.create","error":{"code":"...","message":"...","hint":"...","details":{...}}}"#),
                    "stream": .string("stderr"),
                ]),
            ]),
            "exitCodes": .object([
                "0": .string("success"),
                "1": .string("runtime error"),
                "2": .string("invalid argument"),
                "3": .string("permission denied"),
                "4": .string("not found"),
                "5": .string("confirmation required"),
                "6": .string("ambiguous name"),
                "64": .string("command-line grammar error reported by the argument parser"),
            ]),
            "dates": .object([
                "strict": .string("Absolute date and time only. The whole string must match one listed form; unrecognised shapes are rejected with INVALID_ARGUMENT instead of being coerced."),
                "input": .array([
                    .string("ISO 8601 with offset and seconds: 2026-12-03T10:00:00+08:00"),
                    .string("Local with seconds omitted: 2026-12-03T10:00"),
                    .string("Local: 2026-12-03 10:00[:SS]"),
                    .string("Date only: 2026-12-03"),
                ]),
                "rejected": .array([
                    .string("Relative words: today, tomorrow, yesterday, now"),
                    .string("Relative offsets: +90m, -1d, today+2h"),
                    .string("Unpadded or alternate separators: 2026-1-3, 2026/12/03"),
                    .string("Time without a date: 10:00"),
                    .string("Offset without seconds: 2026-12-03T10:00+08:00"),
                ]),
                "durations": .string("Units s/m/h/d/w appear only in --duration and --alarm-before/--alarm-after, e.g. 30m, 1h30m, 2d"),
                "dateOnlyRules": .array([
                    .string("events --start/--end: a date without a time is an error unless --all-day is set"),
                    .string("events list --from/--to: date-only is allowed; --to means end of that day; --from defaults to the start of today, computed by the CLI"),
                    .string("reminders --due: date-only means an all-day due date"),
                ]),
                "output": .string("ISO 8601 with an explicit offset; date-only strings for all-day values"),
            ]),
            "identifiers": .object([
                "event": .string("EKEvent.eventIdentifier"),
                "reminder": .string("EKReminder.calendarItemIdentifier"),
                "calendar": .string("EKCalendar.calendarIdentifier"),
            ]),
            "permissions": .object([
                "model": .string("EventKit full access (Calendar and Reminders)."),
                "request": .string("apple-tools permissions request"),
                "note": .string("Calendar/Reminders commands re-exec themselves with responsibility_spawnattrs_setdisclaim so TCC attributes the grant to apple-tools rather than the agent host."),
            ]),
            "commands": .array(commandList.map { entry in
                .object([
                    "path": .string(entry.path),
                    "summary": .string(entry.summary),
                    "arguments": .array(entry.arguments.map { .string($0) }),
                ])
            }),
            "dataShapes": .object([
                "event": .array([
                    .string("id, externalId, calendar{id,title}, title, notes, location, url"),
                    .string("start, end (ISO 8601 or yyyy-MM-dd when allDay), allDay, timeZone"),
                    .string("status, availability, isRecurring, recurrenceRule, organizer"),
                    .string("attendees[], alarms[], created, modified"),
                ]),
                "reminder": .array([
                    .string("id, externalId, list{id,title}, title, notes, url"),
                    .string("completed, completionDate, due, dueAllDay, startDate, priority"),
                    .string("alarms[], created, modified"),
                ]),
            ]),
            "limitations": .array([
                .string("all-day end is the last included day, symmetric with --all-day --end"),
                .string("recurring events default to this occurrence; use --span future for the series"),
                .string("first EventKit call requires a one-time approval dialog"),
            ]),
        ]
    }
}
