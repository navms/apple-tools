import Foundation

public struct NoteFolderDTO: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var account: String?
    public var parentId: String?
    public var shared: Bool

    public init(id: String, name: String, account: String? = nil, parentId: String? = nil, shared: Bool = false) {
        self.id = id
        self.name = name
        self.account = account
        self.parentId = parentId
        self.shared = shared
    }
}

public struct NoteSummaryDTO: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var folder: ContainerRef
    public var created: String?
    public var modified: String?
    public var locked: Bool
    public var shared: Bool
    /// Deep link that opens the note in Notes.app.
    public var url: String

    public init(
        id: String,
        title: String,
        folder: ContainerRef,
        created: String? = nil,
        modified: String? = nil,
        locked: Bool = false,
        shared: Bool = false,
        url: String
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.created = created
        self.modified = modified
        self.locked = locked
        self.shared = shared
        self.url = url
    }
}

public struct NoteAttachmentDTO: Codable, Sendable, Equatable {
    public var name: String
    public var id: String?
    public var url: String?

    public init(name: String, id: String? = nil, url: String? = nil) {
        self.name = name
        self.id = id
        self.url = url
    }
}

public struct NoteDetailDTO: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var folder: ContainerRef
    public var created: String?
    public var modified: String?
    public var locked: Bool
    public var shared: Bool
    public var url: String
    /// `plain` or `html`, matching the requested `--body-format`.
    public var bodyFormat: String
    public var body: String?
    public var attachments: [NoteAttachmentDTO]

    public init(
        id: String,
        title: String,
        folder: ContainerRef,
        created: String? = nil,
        modified: String? = nil,
        locked: Bool = false,
        shared: Bool = false,
        url: String,
        bodyFormat: String,
        body: String? = nil,
        attachments: [NoteAttachmentDTO] = []
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.created = created
        self.modified = modified
        self.locked = locked
        self.shared = shared
        self.url = url
        self.bodyFormat = bodyFormat
        self.body = body
        self.attachments = attachments
    }
}
