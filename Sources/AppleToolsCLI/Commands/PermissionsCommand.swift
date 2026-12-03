import AppleToolsKit
import ArgumentParser
import Foundation

struct PermissionsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "permissions",
        abstract: "Inspect or request EventKit access to Calendar and Reminders.",
        discussion: """
        Calendar and Reminders use EventKit. These commands run in a disclaimed child \
        process so the grant belongs to this binary rather than to the calling host.
        """,
        subcommands: [Status.self, Request.self, Reset.self]
    )

    // MARK: - status

    struct Status: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "status",
            abstract: "Show current EventKit permission state."
        )

        var commandPath: String { "permissions.status" }

        @OptionGroup var options: GlobalOptions

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let report = PermissionReport(PermissionService(debug: context.debugScript).eventKitStatus)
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
            abstract: "Request EventKit access. With no flags, requests both services."
        )

        var commandPath: String { "permissions.request" }

        @OptionGroup var options: GlobalOptions

        @Flag(name: .long, help: "Request Calendar access.")
        var calendar = false

        @Flag(name: .long, help: "Request Reminders access.")
        var reminders = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let wantsAll = !calendar && !reminders
            let service = PermissionService(debug: context.debugScript)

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

struct PermissionReport: Encodable {
    var calendar: PermissionState
    var reminders: PermissionState

    init(_ status: EventKitStatus) {
        calendar = status.calendar
        reminders = status.reminders
    }

    var table: Table {
        Table(
            columns: ["SERVICE", "STATE"],
            rows: [
                ["calendar", calendar.rawValue],
                ["reminders", reminders.rawValue],
            ]
        )
    }

    var plain: String {
        "calendar\t\(calendar.rawValue)\nreminders\t\(reminders.rawValue)"
    }
}
