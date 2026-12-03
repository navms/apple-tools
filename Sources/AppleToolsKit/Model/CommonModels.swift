import Foundation

/// Minimal reference to a calendar, reminder list, or notes folder.
public struct ContainerRef: Codable, Sendable, Equatable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct AlarmDTO: Codable, Sendable, Equatable {
    /// Seconds relative to the event/reminder start; negative means "before".
    public var relativeSeconds: Double?
    /// Absolute fire time, only present for absolute alarms.
    public var absolute: String?
    public var proximity: String?

    public init(relativeSeconds: Double? = nil, absolute: String? = nil, proximity: String? = nil) {
        self.relativeSeconds = relativeSeconds
        self.absolute = absolute
        self.proximity = proximity
    }
}

public struct CalendarDTO: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// `event` or `reminder`.
    public var kind: String
    public var source: String?
    public var color: String?
    public var allowsModifications: Bool
    public var isSubscribed: Bool
    public var isImmutable: Bool

    public init(
        id: String,
        title: String,
        kind: String,
        source: String? = nil,
        color: String? = nil,
        allowsModifications: Bool,
        isSubscribed: Bool,
        isImmutable: Bool
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.source = source
        self.color = color
        self.allowsModifications = allowsModifications
        self.isSubscribed = isSubscribed
        self.isImmutable = isImmutable
    }
}
