import AppleToolsKit
import ArgumentParser
import Foundation

enum CalendarKindOption: String, ExpressibleByArgument, CaseIterable {
    case event
    case reminder
    case all
}

struct CalendarsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "calendars",
        abstract: "List calendars and reminder lists.",
        subcommands: [List.self]
    )

    struct List: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List every calendar of a given kind."
        )

        var commandPath: String { "calendars.list" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "event, reminder, or all (default: event).")
        var kind: CalendarKindOption = .event

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            var calendars: [CalendarDTO] = []

            if kind == .event || kind == .all {
                let service = CalendarService(formatter: context.formatter)
                try service.ensureAccess()
                calendars += service.calendars()
            }
            if kind == .reminder || kind == .all {
                let service = RemindersService(formatter: context.formatter)
                try service.ensureAccess()
                calendars += service.lists()
            }

            let rows = calendars.map { [$0.kind, $0.title, $0.source ?? "", $0.id] }
            return CommandOutput(
                data: AnyEncodable(calendars),
                meta: Meta(count: calendars.count),
                table: Table(columns: ["KIND", "TITLE", "SOURCE", "ID"], rows: rows),
                plain: calendars.map { "\($0.kind)\t\($0.title)\t\($0.id)" }.joined(separator: "\n")
            )
        }
    }
}
