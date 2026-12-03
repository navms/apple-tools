import AppleToolsKit
import ArgumentParser
import EventKit
import Foundation

extension OutputFormat: ExpressibleByArgument {}

struct GlobalOptions: ParsableArguments {
    @Option(name: .long, help: "Output format. Defaults to json when stdout is not a terminal, table otherwise.")
    var format: OutputFormat?

    @Flag(name: .long, help: "Pretty-print JSON output.")
    var pretty = false

    @Flag(name: .customLong("no-color"), help: "Disable ANSI colors in table output.")
    var noColor = false

    @Option(name: .long, help: "IANA time zone used for parsing and formatting dates (default: system).")
    var timezone: String?

    @Flag(name: [.short, .long], help: "Print extra diagnostics to stderr.")
    var verbose = false

    @Flag(name: .long, help: "Report what would change without changing anything.")
    var dryRun = false

    @Flag(name: [.short, .customLong("yes")], help: "Skip confirmation for destructive operations.")
    var yes = false

    @Flag(name: .customLong("debug-script"), help: .hidden)
    var debugScript = false

    func resolveTimeZone() throws -> TimeZone {
        guard let timezone, !timezone.isEmpty else { return .current }
        guard let zone = TimeZone(identifier: timezone) else {
            throw ToolError.invalidArgument(
                "Unknown time zone \"\(timezone)\".",
                hint: "Use an IANA identifier such as Asia/Shanghai or America/Los_Angeles."
            )
        }
        return zone
    }

    func outputContext() throws -> OutputContext {
        OutputContext(
            format: OutputContext.resolveFormat(requested: format),
            pretty: pretty,
            noColor: noColor,
            verbose: verbose,
            debugScript: debugScript,
            timeZone: try resolveTimeZone()
        )
    }
}

/// Every leaf command funnels through this protocol so that success and
/// failure always produce the same envelope and exit code.
protocol ToolCommand: AsyncParsableCommand {
    var globals: GlobalOptions { get }
    var commandPath: String { get }
    func perform(_ context: OutputContext) async throws -> CommandOutput
}

extension ToolCommand {
    func run() async throws {
        let context: OutputContext
        do {
            context = try globals.outputContext()
        } catch let error as ToolError {
            OutputWriter.writeError(error, command: commandPath, context: Self.fallbackContext)
            throw ExitCode(error.code.exitCode)
        }

        do {
            let output = try await perform(context)
            try OutputWriter.write(output, command: commandPath, context: context)
        } catch let error as ToolError {
            OutputWriter.writeError(error, command: commandPath, context: context)
            throw ExitCode(error.code.exitCode)
        } catch {
            let wrapped = ToolError(
                .internalError,
                message: error.localizedDescription,
                hint: "Re-run with --verbose for more detail."
            )
            OutputWriter.writeError(wrapped, command: commandPath, context: context)
            throw ExitCode(wrapped.code.exitCode)
        }
    }

    static var fallbackContext: OutputContext {
        OutputContext(
            format: .json,
            pretty: false,
            noColor: true,
            verbose: false,
            debugScript: false,
            timeZone: .current
        )
    }
}

// MARK: - Shared helpers

enum CommandSupport {
    static func parseDate(
        _ raw: String,
        context: OutputContext,
        default dateOnlyDefault: DateOnlyDefault = .startOfDay
    ) throws -> Date {
        try DateInput.parse(raw, timeZone: context.formatter.timeZone, dateOnlyDefault: dateOnlyDefault)
    }

    static func isDateOnly(_ raw: String) -> Bool {
        DateInput.isDateOnly(raw)
    }

    static func parseDuration(_ raw: String) throws -> TimeInterval {
        try DateInput.duration(raw)
    }

    static func requireConfirmation(
        _ globals: GlobalOptions,
        action: String,
        target: String,
        hint: String
    ) throws {
        guard globals.yes else {
            throw ToolError.confirmationRequired(action: action, target: target, hint: hint)
        }
    }

    static func readText(
        inline: String?,
        file: String?,
        field: String
    ) throws -> String? {
        if inline != nil && file != nil {
            throw ToolError.invalidArgument("Pass either \(field) or \(field)-file, not both.")
        }
        guard let file else { return inline }

        if file == "-" {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let text = String(data: data, encoding: .utf8) else {
                throw ToolError.io("Standard input was not valid UTF-8.")
            }
            return text
        }
        do {
            return try String(contentsOfFile: file, encoding: .utf8)
        } catch {
            throw ToolError.io("Could not read \(file): \(error.localizedDescription)")
        }
    }

    static func dryRun(_ action: String, _ fields: [String: JSONValue]) -> CommandOutput {
        var payload: [String: JSONValue] = [
            "dryRun": .bool(true),
            "action": .string(action),
        ]
        for (key, value) in fields { payload[key] = value }
        return CommandOutput(data: AnyEncodable(payload))
    }

    static func eventAlarms(
        before: [String],
        after: [String]
    ) throws -> [EKAlarm] {
        var alarms: [EKAlarm] = []
        for value in before {
            let seconds = try parseDuration(value)
            alarms.append(EKAlarm(relativeOffset: -seconds))
        }
        for value in after {
            let seconds = try parseDuration(value)
            alarms.append(EKAlarm(relativeOffset: seconds))
        }
        return alarms
    }

    static func requireExplicitTime(_ raw: String, label: String, allDay: Bool) throws {
        try DateInput.requireExplicitTime(raw, label: label, allDay: allDay)
    }

    static func requireWholeDay(
        _ date: Date,
        raw: String,
        label: String,
        timeZone: TimeZone
    ) throws {
        try DateInput.requireWholeDay(date, raw: raw, label: label, timeZone: timeZone)
    }

    static func startOfDay(_ date: Date, timeZone: TimeZone) -> Date {
        DateInput.startOfDay(date, timeZone: timeZone)
    }
}
