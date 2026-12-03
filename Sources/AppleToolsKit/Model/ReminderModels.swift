import Foundation

public struct ReminderDTO: Codable, Sendable, Equatable {
    public var id: String
    public var externalId: String?
    public var list: ContainerRef
    public var title: String
    public var notes: String?
    public var url: String?
    public var completed: Bool
    public var completionDate: String?
    /// Due date. ISO 8601 with offset, or `yyyy-MM-dd` when due-precision is day-only.
    public var due: String?
    public var dueAllDay: Bool?
    public var startDate: String?
    /// 0 = none, 1 = highest … 9 = lowest (EventKit convention).
    public var priority: Int
    public var alarms: [AlarmDTO]
    public var created: String?
    public var modified: String?

    public init(
        id: String,
        externalId: String? = nil,
        list: ContainerRef,
        title: String,
        notes: String? = nil,
        url: String? = nil,
        completed: Bool,
        completionDate: String? = nil,
        due: String? = nil,
        dueAllDay: Bool? = nil,
        startDate: String? = nil,
        priority: Int = 0,
        alarms: [AlarmDTO] = [],
        created: String? = nil,
        modified: String? = nil
    ) {
        self.id = id
        self.externalId = externalId
        self.list = list
        self.title = title
        self.notes = notes
        self.url = url
        self.completed = completed
        self.completionDate = completionDate
        self.due = due
        self.dueAllDay = dueAllDay
        self.startDate = startDate
        self.priority = priority
        self.alarms = alarms
        self.created = created
        self.modified = modified
    }
}
