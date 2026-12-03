import AppleToolsKit
import ArgumentParser
import Foundation

enum NoteBodyFormatOption: String, ExpressibleByArgument, CaseIterable {
    case plain
    case html
}

enum NoteSortOption: String, ExpressibleByArgument, CaseIterable {
    case modified
    case created
    case title
}

struct NotesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "notes",
        abstract: "List, read, create, update, search, and delete Apple Notes.",
        discussion: "Notes is driven through Apple Events, so the first call triggers an Automation prompt.",
        subcommands: [
            Folders.self,
            List.self,
            Get.self,
            Create.self,
            Update.self,
            Search.self,
            Delete.self,
        ]
    )

    // MARK: - folders

    struct Folders: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "folders", abstract: "List note folders.")

        var commandPath: String { "notes.folders" }

        @OptionGroup var options: GlobalOptions

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let folders = try service.folders()
            return CommandOutput(
                data: AnyEncodable(folders),
                meta: Meta(count: folders.count),
                table: Table(
                    columns: ["NAME", "ACCOUNT", "SHARED", "ID"],
                    rows: folders.map { [$0.name, $0.account ?? "", $0.shared ? "yes" : "no", $0.id] }
                ),
                plain: folders.map { "\($0.name)\t\($0.account ?? "")\t\($0.id)" }.joined(separator: "\n")
            )
        }
    }

    // MARK: - list

    struct List: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "List notes.")

        var commandPath: String { "notes.list" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Folder id or name. Defaults to all folders.")
        var folder: String?

        @Option(name: .long, help: "Maximum number of notes (default 100, max 1000).")
        var limit: Int?

        @Option(name: .long, help: "modified (default), created, or title.")
        var sort: NoteSortOption = .modified

        @Flag(name: .customLong("include-deleted"), help: "Include notes in Recently Deleted.")
        var includeDeleted = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let folderId = try service.resolveFolderId(folder)
            let maxCount = min(max(limit ?? 100, 1), 1_000)
            var notes = try service.notes(
                folderId: folderId,
                limit: maxCount * 4,
                includeDeleted: includeDeleted
            )
            notes = NotesCommand.sorted(notes, by: sort)
            let truncated = notes.count > maxCount
            let page = Array(notes.prefix(maxCount))

            return CommandOutput(
                data: AnyEncodable(page),
                meta: Meta(count: page.count, truncated: truncated),
                table: NotesCommand.table(page),
                plain: NotesCommand.plain(page)
            )
        }
    }

    // MARK: - get

    struct Get: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "get", abstract: "Read one note by id.")

        var commandPath: String { "notes.get" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Note id.")
        var id: String

        @Option(name: .long, help: "plain (default) or html.")
        var bodyFormat: NoteBodyFormatOption = .plain

        @Flag(name: .customLong("no-body"), help: "Omit the note body.")
        var noBody = false

        @Flag(name: .long, help: "Include attachments.")
        var includeAttachments = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let note = try service.note(
                id: id,
                includeBody: !noBody,
                bodyFormat: bodyFormat.rawValue,
                includeAttachments: includeAttachments
            )
            return CommandOutput(
                data: AnyEncodable(note),
                table: NotesCommand.detail(note),
                plain: note.body ?? note.title
            )
        }
    }

    // MARK: - create

    struct Create: ToolCommand {
        static let configuration = CommandConfiguration(commandName: "create", abstract: "Create a note.")

        var commandPath: String { "notes.create" }

        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Note title (becomes the first line).")
        var title: String

        @Option(name: .long, help: "Note body as plain text.")
        var body: String?

        @Option(name: .customLong("body-file"), help: "Read the body from a file, or - for stdin.")
        var bodyFile: String?

        @Option(name: .long, help: "Target folder id or name.")
        var folder: String?

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let text = try CommandSupport.readText(inline: body, file: bodyFile, field: "--body") ?? ""

            if globals.dryRun {
                var fields: [String: JSONValue] = [
                    "title": .string(title),
                    "bodyLength": .int(text.count),
                ]
                if let folder { fields["folder"] = .string(folder) }
                return CommandSupport.dryRun("notes.create", fields)
            }

            let folderId = try service.resolveFolderId(folder)
            let note = try service.create(title: title, body: text, folderId: folderId)
            return CommandOutput(
                data: AnyEncodable(note),
                table: NotesCommand.detail(note),
                plain: note.body ?? note.title
            )
        }
    }

    // MARK: - update

    struct Update: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "update",
            abstract: "Update a note's title, replace its body, or append to it."
        )

        var commandPath: String { "notes.update" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Note id.")
        var id: String

        @Option(name: .long, help: "New title.")
        var title: String?

        @Option(name: .long, help: "Replace the body with this plain text.")
        var body: String?

        @Option(name: .customLong("body-file"), help: "Read the replacement body from a file, or - for stdin.")
        var bodyFile: String?

        @Option(name: .customLong("append-body"), help: "Append plain text to the body.")
        var appendBody: String?

        @Option(name: .customLong("append-body-file"), help: "Append text read from a file, or - for stdin.")
        var appendBodyFile: String?

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let newBody = try CommandSupport.readText(inline: body, file: bodyFile, field: "--body")
            let appended = try CommandSupport.readText(
                inline: appendBody,
                file: appendBodyFile,
                field: "--append-body"
            )
            guard title != nil || newBody != nil || appended != nil else {
                throw ToolError.invalidArgument(
                    "Nothing to update.",
                    hint: "Pass --title, --body/--body-file, or --append-body/--append-body-file."
                )
            }
            if newBody != nil && appended != nil {
                throw ToolError.invalidArgument("Pass either --body or --append-body, not both.")
            }

            if globals.dryRun {
                var fields: [String: JSONValue] = ["id": .string(id)]
                if let title { fields["title"] = .string(title) }
                if let newBody { fields["bodyLength"] = .int(newBody.count) }
                if let appended { fields["appendLength"] = .int(appended.count) }
                return CommandSupport.dryRun("notes.update", fields)
            }

            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let note = try service.update(id: id, title: title, body: newBody, appendBody: appended)
            return CommandOutput(
                data: AnyEncodable(note),
                table: NotesCommand.detail(note),
                plain: note.body ?? note.title
            )
        }
    }

    // MARK: - search

    struct Search: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "search",
            abstract: "Search note titles and bodies."
        )

        var commandPath: String { "notes.search" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Text to search for.")
        var query: String

        @Option(name: .long, help: "Restrict to a folder id or name.")
        var folder: String?

        @Option(name: .long, help: "Maximum number of matches (default 20).")
        var limit: Int?

        @Flag(name: .customLong("include-deleted"), help: "Include notes in Recently Deleted.")
        var includeDeleted = false

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)
            let folderId = try service.resolveFolderId(folder)
            let maxCount = min(max(limit ?? 20, 1), 200)
            let result = try service.search(
                query: query,
                folderId: folderId,
                limit: maxCount,
                includeDeleted: includeDeleted
            )

            return CommandOutput(
                data: AnyEncodable(result.results),
                meta: Meta(count: result.results.count, truncated: result.truncated),
                table: NotesCommand.table(result.results),
                plain: NotesCommand.plain(result.results)
            )
        }
    }

    // MARK: - delete

    struct Delete: ToolCommand {
        static let configuration = CommandConfiguration(
            commandName: "delete",
            abstract: "Delete a note. Requires --yes."
        )

        var commandPath: String { "notes.delete" }

        @OptionGroup var options: GlobalOptions

        @Argument(help: "Note id.")
        var id: String

        var globals: GlobalOptions { options }

        func perform(_ context: OutputContext) async throws -> CommandOutput {
            let service = NotesService(formatter: context.formatter, debug: context.debugScript)

            if globals.dryRun {
                return CommandSupport.dryRun("notes.delete", ["id": .string(id)])
            }

            let note = try service.note(id: id, includeBody: false, bodyFormat: "plain", includeAttachments: false)
            try CommandSupport.requireConfirmation(
                globals,
                action: "delete this note",
                target: note.title,
                hint: "Re-run with --yes to confirm."
            )
            try service.delete(id: id)

            struct Deleted: Encodable {
                let deleted = true
                let id: String
            }
            return CommandOutput(data: AnyEncodable(Deleted(id: id)), plain: "deleted \(id)")
        }
    }

    // MARK: - helpers

    static func sorted(_ notes: [NoteSummaryDTO], by sort: NoteSortOption) -> [NoteSummaryDTO] {
        switch sort {
        case .modified:
            return notes.sorted { ($0.modified ?? "") > ($1.modified ?? "") }
        case .created:
            return notes.sorted { ($0.created ?? "") > ($1.created ?? "") }
        case .title:
            return notes.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    static func table(_ notes: [NoteSummaryDTO]) -> Table {
        Table(
            columns: ["MODIFIED", "TITLE", "FOLDER", "ID"],
            rows: notes.map { [$0.modified ?? "", $0.title, $0.folder.title, $0.id] }
        )
    }

    static func detail(_ note: NoteDetailDTO) -> Table {
        var rows: [[String]] = [
            ["id", note.id],
            ["title", note.title],
            ["folder", note.folder.title],
            ["created", note.created ?? ""],
            ["modified", note.modified ?? ""],
            ["locked", String(note.locked)],
            ["url", note.url],
        ]
        if let body = note.body, !body.isEmpty {
            rows.append(["body", body])
        }
        for attachment in note.attachments {
            rows.append(["attachment", attachment.name])
        }
        return Table(columns: ["FIELD", "VALUE"], rows: rows)
    }

    static func plain(_ notes: [NoteSummaryDTO]) -> String {
        notes
            .map { "\($0.modified ?? "")\t\($0.title)\t\($0.folder.title)\t\($0.id)" }
            .joined(separator: "\n")
    }
}
