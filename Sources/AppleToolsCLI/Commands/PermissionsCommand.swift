import AppleToolsKit
import ArgumentParser
import Foundation

struct PermissionsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "permissions",
        abstract: "Inspect or request access to Calendar, Reminders, and Notes.",
        discussion: """
        Calendar and Reminders use EventKit and are reported from a disclaimed child \
        process, so the grant belongs to this binary. Notes uses Apple Events and is \
        reported in the caller's identity; pass --notes for that.
        """,
        subcommands: [Status.self, Request.self, Reset.self]
    )

    // MARK: - status

    struct Status: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "status",
            abstract: "Show current permission state."
        )

        var commandPath: String { "permissions.status" }

        @OptionGroup var options: GlobalOptions

        @Flag(name: .customLong("notes"), help: "Report Notes Automation instead of EventKit.")
        var notes = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = PermissionService(debug: context.debugScript)
            let report: PermissionReport

            if notes {
                report = PermissionReport(service.notesAutomation())
            } else {
                report = PermissionReport(service.eventKitStatus)
            }

            return CommandOutput(
                data: AnyEncodable(report),
                table: report.table,
                plain: report.plain
            )
        }
    }

    // MARK: - request

    struct Request: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "request",
            abstract: "Request access. Defaults to EventKit; pass --notes for Notes Automation."
        )

        var commandPath: String { "permissions.request" }

        @OptionGroup var options: GlobalOptions

        @Flag(name: .long, help: "Request Calendar access.")
        var calendar = false

        @Flag(name: .long, help: "Request Reminders access.")
        var reminders = false

        @Flag(name: .customLong("notes"), help: "Request Notes Automation access.")
        var notes = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = PermissionService(debug: context.debugScript)

            if notes {
                if calendar || reminders {
                    throw ToolError.invalidArgument(
                        "--notes cannot be combined with --calendar or --reminders.",
                        hint: "Notes Automation is granted to the calling host; EventKit is granted to this binary."
                    )
                }
                let automation = service.notesAutomation()
                guard automation.state == .fullAccess else {
                    throw ToolError(
                        .permissionDenied,
                        message: "Automation access to Notes was not granted.",
                        hint: """
                        This grant belongs to the app that launched the command, not to apple-tools. \
                        Open System Settings > Privacy & Security > Automation and enable the calling \
                        app (your terminal or agent host) for Notes.
                        """,
                        details: ["notes": .string(automation.state.rawValue)]
                    )
                }
                let report = PermissionReport(automation)
                return CommandOutput(data: AnyEncodable(report), table: report.table, plain: report.plain)
            }

            let wantsAll = !calendar && !reminders
            var calendarState = PermissionService.state(for: .event)
            var remindersState = PermissionService.state(for: .reminder)

            if wantsAll || calendar {
                calendarState = try await service.requestCalendarAccess()
            }
            if wantsAll || reminders {
                remindersState = try await service.requestRemindersAccess()
            }

            let report = PermissionReport(
                EventKitStatus(calendar: calendarState, reminders: remindersState)
            )

            if !calendarState.isGranted || !remindersState.isGranted {
                throw ToolError(
                    .permissionDenied,
                    message: "EventKit access was not granted.",
                    hint: "Approve the dialog, or enable apple-tools under System Settings > Privacy & Security > Calendars and Reminders.",
                    details: [
                        "calendar": .string(calendarState.rawValue),
                        "reminders": .string(remindersState.rawValue),
                    ]
                )
            }

            return CommandOutput(data: AnyEncodable(report), table: report.table, plain: report.plain)
        }
    }

    // MARK: - reset

    struct Reset: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "reset",
            abstract: "Clear this binary's Calendar/Reminders TCC record, then request again.",
            discussion: "Useful when a stale denial is recorded against the bundle identifier."
        )

        var commandPath: String { "permissions.reset" }

        @OptionGroup var options: GlobalOptions

        @Flag(name: .customLong("register-only"), help: "Only register the app bundle; do not reset or request.")
        var registerOnly = false

        var globals: GlobalOptions { options }

        struct Report: Encodable {
            var registered: Bool
            var registrationOutput: String?
            var resetCalendar: String?
            var resetReminders: String?
            var calendar: String
            var reminders: String
        }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = PermissionService(debug: context.debugScript)
            let (registered, registrationOutput) = Self.registerBundle()

            if registerOnly {
                let status = service.eventKitStatus
                let report = Report(
                    registered: registered,
                    registrationOutput: registrationOutput,
                    resetCalendar: nil,
                    resetReminders: nil,
                    calendar: status.calendar.rawValue,
                    reminders: status.reminders.rawValue
                )
                return CommandOutput(data: AnyEncodable(report), table: Self.table(report), plain: nil)
            }

            let resetCalendar = Self.run(
                "/usr/bin/tccutil",
                ["reset", "Calendar", PermissionService.bundleIdentifier]
            )
            let resetReminders = Self.run(
                "/usr/bin/tccutil",
                ["reset", "Reminders", PermissionService.bundleIdentifier]
            )

            var calendarState = PermissionService.state(for: .event)
            var remindersState = PermissionService.state(for: .reminder)
            if !globals.dryRun {
                calendarState = try await service.requestCalendarAccess()
                remindersState = try await service.requestRemindersAccess()
            }

            let report = Report(
                registered: registered,
                registrationOutput: registrationOutput,
                resetCalendar: resetCalendar,
                resetReminders: resetReminders,
                calendar: calendarState.rawValue,
                reminders: remindersState.rawValue
            )
            return CommandOutput(data: AnyEncodable(report), table: Self.table(report), plain: nil)
        }

        /// Registers a minimal .app bundle so `tccutil` can resolve the
        /// identifier. The bundle is never used at runtime.
        static func registerBundle() -> (Bool, String?) {
            let executablePath = Responsibility.executablePath
                ?? CommandLine.arguments.first
                ?? ""
            let directory = URL(fileURLWithPath: executablePath)
                .standardizedFileURL
                .deletingLastPathComponent()
            let bundle = directory.appendingPathComponent("AppleTools.app")
            guard FileManager.default.fileExists(atPath: bundle.path) else {
                return (false, "AppleTools.app not found next to the binary; run scripts/register-app.sh")
            }
            let output = run(
                "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                ["-f", bundle.path]
            )
            return (true, output)
        }

        static func run(_ path: String, _ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = pipe
            do {
                try process.run()
            } catch {
                return "failed to launch \(path): \(error.localizedDescription)"
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        static func table(_ report: Report) -> Table {
            Table(
                columns: ["STEP", "RESULT"],
                rows: [
                    ["register", report.registered ? "ok" : (report.registrationOutput ?? "skipped")],
                    ["tccutil Calendar", report.resetCalendar ?? "-"],
                    ["tccutil Reminders", report.resetReminders ?? "-"],
                    ["calendar", report.calendar],
                    ["reminders", report.reminders],
                ]
            )
        }
    }
}

/// Uniform permission payload. Services that were not queried are reported as
/// `unknown`, so the shape never changes.
struct PermissionReport: Encodable {
    var calendar: PermissionState
    var reminders: PermissionState
    var notes: PermissionState
    var notesApp: String?
    var notesFolders: Int?

    init(
        calendar: PermissionState = .unknown,
        reminders: PermissionState = .unknown,
        notes: PermissionState = .unknown,
        notesApp: String? = nil,
        notesFolders: Int? = nil
    ) {
        self.calendar = calendar
        self.reminders = reminders
        self.notes = notes
        self.notesApp = notesApp
        self.notesFolders = notesFolders
    }

    init(_ status: EventKitStatus) {
        self.init(calendar: status.calendar, reminders: status.reminders)
    }

    init(_ automation: NotesAutomationStatus) {
        self.init(
            notes: automation.state,
            notesApp: automation.app,
            notesFolders: automation.folderCount
        )
    }

    var table: Table {
        var rows: [[String]] = [
            ["calendar", calendar.rawValue],
            ["reminders", reminders.rawValue],
            ["notes", notes.rawValue],
        ]
        if let notesApp { rows.append(["notes app", notesApp]) }
        if let notesFolders { rows.append(["notes folders", String(notesFolders)]) }
        return Table(columns: ["SERVICE", "STATE"], rows: rows)
    }

    var plain: String {
        [
            "calendar\t\(calendar.rawValue)",
            "reminders\t\(reminders.rawValue)",
            "notes\t\(notes.rawValue)",
        ].joined(separator: "\n")
    }
}
