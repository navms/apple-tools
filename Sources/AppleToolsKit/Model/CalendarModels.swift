import Foundation

public struct AttendeeDTO: Codable, Sendable, Equatable {
    public var name: String?
    public var email: String?
    public var role: String?
    public var status: String?
    public var isCurrentUser: Bool

    public init(
        name: String? = nil,
        email: String? = nil,
        role: String? = nil,
        status: String? = nil,
        isCurrentUser: Bool
    ) {
        self.name = name
        self.email = email
        self.role = role
        self.status = status
        self.isCurrentUser = isCurrentUser
    }
}

public struct EventDTO: Codable, Sendable, Equatable {
    public var id: String
    public var externalId: String?
    public var calendar: ContainerRef
    public var title: String
    public var notes: String?
    public var location: String?
    public var url: String?
    /// ISO 8601 with offset, or `yyyy-MM-dd` for all-day events.
    public var start: String
    public var end: String
    public var allDay: Bool
    public var timeZone: String?
    public var status: String
    public var availability: String
    public var isRecurring: Bool
    public var recurrenceRule: String?
    public var organizer: String?
    public var attendees: [AttendeeDTO]
    public var alarms: [AlarmDTO]
    public var created: String?
    public var modified: String?

    public init(
        id: String,
        externalId: String? = nil,
        calendar: ContainerRef,
        title: String,
        notes: String? = nil,
        location: String? = nil,
        url: String? = nil,
        start: String,
        end: String,
        allDay: Bool,
        timeZone: String? = nil,
        status: String,
        availability: String,
        isRecurring: Bool = false,
        recurrenceRule: String? = nil,
        organizer: String? = nil,
        attendees: [AttendeeDTO] = [],
        alarms: [AlarmDTO] = [],
        created: String? = nil,
        modified: String? = nil
    ) {
        self.id = id
        self.externalId = externalId
        self.calendar = calendar
        self.title = title
        self.notes = notes
        self.location = location
        self.url = url
        self.start = start
        self.end = end
        self.allDay = allDay
        self.timeZone = timeZone
        self.status = status
        self.availability = availability
        self.isRecurring = isRecurring
        self.recurrenceRule = recurrenceRule
        self.organizer = organizer
        self.attendees = attendees
        self.alarms = alarms
        self.created = created
        self.modified = modified
    }
}
