import AppleToolsKit
import ArgumentParser
import Foundation

@main
struct AppleTools: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "apple-tools",
        abstract: "Read and write Apple Calendar, Reminders, and Notes.",
        discussion: """
        Output is JSON whenever stdout is not a terminal, so agents get a stable \
        contract without extra flags. Errors are written to stderr as \
        {"ok":false,"error":{"code":...}} together with a matching exit code. \
        Run `apple-tools doctor` first to check permissions.
        """,
        version: "0.1.0",
        subcommands: [
            DoctorCommand.self,
            PermissionsCommand.self,
            CalendarsCommand.self,
            EventsCommand.self,
            RemindersCommand.self,
            NotesCommand.self,
            SchemaCommand.self,
        ]
    )

    static func main() async {
        // Commands that read Calendar/Reminders through EventKit re-exec
        // themselves so TCC attributes the grant to this binary instead of the
        // host process. Returns only if the relaunch is impossible.
        if Responsibility.needsDisclaim(arguments: CommandLine.arguments) {
            Responsibility.relaunchDisclaimed()
        }

        do {
            var command = try parseAsRoot()
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        } catch let error as ValidationError {
            let context = OutputContext(
                format: .json,
                pretty: false,
                noColor: true,
                verbose: false,
                debugScript: false,
                timeZone: .current
            )
            OutputWriter.writeError(
                ToolError.invalidArgument(
                    error.message,
                    hint: "Run `apple-tools --help` for usage."
                ),
                command: "apple-tools",
                context: context
            )
            Foundation.exit(2)
        } catch {
            AppleTools.exit(withError: error)
        }
    }
}
