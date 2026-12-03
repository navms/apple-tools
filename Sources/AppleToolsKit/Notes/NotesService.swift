import Foundation

public struct NoteSearchResult: Sendable {
    public var results: [NoteSummaryDTO]
    public var scanned: Int
    public var truncated: Bool
}

/// Notes access through the shared scripting layer.
public final class NotesService {
    private let caller: ScriptCaller
    private let formatter: DateFormatting

    public init(formatter: DateFormatting, debug: Bool = false) {
        self.caller = ScriptCaller(runner: ScriptRunner(debug: debug))
        self.formatter = formatter
    }

    // MARK: - Folders

    public func folders() throws -> [NoteFolderDTO] {
        let raw: [RawFolder] = try caller.call([RawFolder].self, script: NotesScripts.folders)
        return raw.compactMap { item in
            guard let id = item.id, !id.isEmpty else { return nil }
            return NoteFolderDTO(
                id: id,
                name: item.name ?? "",
                account: item.account,
                parentId: item.parentId,
                shared: item.shared ?? false
            )
        }
    }

    public func resolveFolderId(_ spec: String?) throws -> String? {
        guard let spec, !spec.isEmpty else { return nil }
        let folders = try folders()
        if let byID = folders.first(where: { $0.id == spec }) { return byID.id }

        let exact = folders.filter { $0.name == spec }
        if exact.count == 1 { return exact[0].id }
        if exact.count > 1 {
            throw ToolError.ambiguous(
                what: "notes folders",
                query: spec,
                candidates: exact.map { "\($0.name) — \($0.account ?? "unknown account") (\($0.id))" }
            )
        }

        let loose = folders.filter { $0.name.caseInsensitiveCompare(spec) == .orderedSame }
        if loose.count == 1 { return loose[0].id }
        if loose.count > 1 {
            throw ToolError.ambiguous(
                what: "notes folders",
                query: spec,
                candidates: loose.map { "\($0.name) — \($0.account ?? "unknown account") (\($0.id))" }
            )
        }

        throw ToolError.notFound(
            "notes folder",
            id: spec,
            hint: "Available folders: \(folders.map(\.name).sorted().joined(separator: ", "))"
        )
    }

    // MARK: - Notes

    public func notes(folderId: String?, limit: Int, includeDeleted: Bool = false) throws -> [NoteSummaryDTO] {
        var options: [String: Any] = ["limit": limit, "includeDeleted": includeDeleted]
        if let folderId { options["folderId"] = folderId }

        let raw: [RawNote] = try caller.call([RawNote].self, script: NotesScripts.list, options: options)
        return raw.map(summary)
    }

    public func note(
        id: String,
        includeBody: Bool,
        bodyFormat: String,
        includeAttachments: Bool
    ) throws -> NoteDetailDTO {
        let raw: RawNote = try caller.call(
            RawNote.self,
            script: NotesScripts.get,
            options: [
                "id": id,
                "includeBody": includeBody,
                "bodyFormat": bodyFormat,
                "includeAttachments": includeAttachments,
            ]
        )
        let base = summary(raw)
        return NoteDetailDTO(
            id: base.id,
            title: base.title,
            folder: base.folder,
            created: base.created,
            modified: base.modified,
            locked: base.locked,
            shared: base.shared,
            url: base.url,
            bodyFormat: raw.bodyFormat ?? bodyFormat,
            body: raw.body,
            attachments: (raw.attachments ?? []).map {
                NoteAttachmentDTO(name: $0.name ?? "", id: $0.id, url: $0.url)
            }
        )
    }

    @discardableResult
    public func create(title: String, body: String, folderId: String?) throws -> NoteDetailDTO {
        var options: [String: Any] = ["html": NotesHTML.compose(title: title, body: body)]
        if let folderId { options["folderId"] = folderId }

        let created: RawCreatedNote = try caller.call(
            RawCreatedNote.self,
            script: NotesScripts.create,
            options: options
        )
        guard let id = created.id, !id.isEmpty else {
            throw ToolError(.automationFailed, message: "Notes created a note but returned no identifier.")
        }
        return try note(id: id, includeBody: true, bodyFormat: "plain", includeAttachments: false)
    }

    @discardableResult
    public func update(
        id: String,
        title: String?,
        body: String?,
        appendBody: String?
    ) throws -> NoteDetailDTO {
        var options: [String: Any] = ["id": id]

        if let body {
            let existingTitle = title
                ?? (try? note(id: id, includeBody: false, bodyFormat: "plain", includeAttachments: false).title)
                ?? ""
            options["html"] = NotesHTML.compose(title: existingTitle, body: body)
            if let title { options["title"] = title }
        } else if let appendBody {
            options["appendHtml"] = NotesHTML.appendBlock(appendBody)
            if let title { options["title"] = title }
        } else if let title {
            options["title"] = title
        } else {
            throw ToolError.invalidArgument(
                "Nothing to update.",
                hint: "Pass --title, --body/--body-file, or --append-body/--append-body-file."
            )
        }

        let updated: RawUpdatedNote = try caller.call(
            RawUpdatedNote.self,
            script: NotesScripts.update,
            options: options
        )
        let updatedID = updated.id ?? id
        guard !updatedID.isEmpty else {
            throw ToolError(.automationFailed, message: "Notes updated a note but returned no identifier.")
        }
        return try note(id: updatedID, includeBody: true, bodyFormat: "plain", includeAttachments: false)
    }

    public func delete(id: String) throws {
        let _: RawDeleted = try caller.call(
            RawDeleted.self,
            script: NotesScripts.delete,
            options: ["id": id]
        )
    }

    public func search(
        query: String,
        folderId: String?,
        limit: Int,
        scanLimit: Int = 2_000,
        includeDeleted: Bool = false
    ) throws -> NoteSearchResult {
        var options: [String: Any] = [
            "query": query,
            "limit": limit,
            "scanLimit": scanLimit,
            "includeDeleted": includeDeleted,
        ]
        if let folderId { options["folderId"] = folderId }

        let raw: RawSearch = try caller.call(
            RawSearch.self,
            script: NotesScripts.search,
            options: options
        )
        return NoteSearchResult(
            results: raw.results.map(summary),
            scanned: raw.scanned ?? 0,
            truncated: raw.truncated ?? false
        )
    }

    // MARK: - Mapping

    private func summary(_ raw: RawNote) -> NoteSummaryDTO {
        let id = raw.id ?? ""
        return NoteSummaryDTO(
            id: id,
            title: raw.title ?? "",
            folder: ContainerRef(id: raw.folderId ?? "", title: raw.folderName ?? ""),
            created: raw.created.map { formatter.iso(Date(timeIntervalSince1970: $0 / 1_000)) },
            modified: raw.modified.map { formatter.iso(Date(timeIntervalSince1970: $0 / 1_000)) },
            locked: raw.locked ?? false,
            shared: raw.shared ?? false,
            url: "applenotes:note/\(id)"
        )
    }
}

// MARK: - Wire types

private struct RawFolder: Decodable {
    let id: String?
    let name: String?
    let account: String?
    let parentId: String?
    let shared: Bool?
}

private struct RawNote: Decodable {
    let id: String?
    let title: String?
    let folderId: String?
    let folderName: String?
    let created: Double?
    let modified: Double?
    let locked: Bool?
    let shared: Bool?
    let body: String?
    let bodyFormat: String?
    let attachments: [RawAttachment]?
}

private struct RawAttachment: Decodable {
    let name: String?
    let id: String?
    let url: String?
}

private struct RawCreatedNote: Decodable {
    let id: String?
    let title: String?
    let folderId: String?
    let folderName: String?
}

private struct RawUpdatedNote: Decodable {
    let id: String?
    let title: String?
}

private struct RawSearch: Decodable {
    let results: [RawNote]
    let scanned: Int?
    let truncated: Bool?
}

/// Shared reply shape for programs that delete an object.
struct RawDeleted: Decodable {
    let deleted: Bool?
    let id: String?
}
