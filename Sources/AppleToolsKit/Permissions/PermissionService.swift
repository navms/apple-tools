import EventKit
import Foundation

public enum PermissionState: String, Codable, Sendable {
    case notDetermined = "not_determined"
    case restricted
    case denied
    case fullAccess = "full_access"
    case writeOnly = "write_only"
    case unknown

    public var isGranted: Bool { self == .fullAccess }
}

public struct EventKitStatus: Codable, Sendable {
    public var calendar: PermissionState
    public var reminders: PermissionState

    public init(calendar: PermissionState, reminders: PermissionState) {
        self.calendar = calendar
        self.reminders = reminders
    }
}

/// Single long-lived event store. EventKit objects must not cross stores, and
/// creating one store per command would re-read the database every time.
public final class EventKitAccess {
    public static let shared = EventKitAccess()
    public let store = EKEventStore()
    private init() {}
}

public struct NotesAutomationStatus: Codable, Sendable {
    public var state: PermissionState
    public var app: String?
    public var folderCount: Int?
    public var message: String?

    public init(state: PermissionState, app: String? = nil, folderCount: Int? = nil, message: String? = nil) {
        self.state = state
        self.app = app
        self.folderCount = folderCount
        self.message = message
    }
}

public struct PermissionService {
    /// Must match `CFBundleIdentifier` in the embedded Info.plist; `tccutil`
    /// and TCC use it to address this binary's record.
    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.hejin.apple-tools"
    }

    private let debug: Bool

    public init(debug: Bool = false) {
        self.debug = debug
    }

    // MARK: - Notes Automation

    /// Automation state cannot be queried; sending one harmless Apple Event is
    /// the only way to learn it. Runs in the caller's identity, which is why
    /// `permissions`/`doctor` skip the disclaim when `--notes` is used.
    public func notesAutomation() -> NotesAutomationStatus {
        let result = AutomationProbe.probe(app: "Notes", collection: "folders", debug: debug)
        return NotesAutomationStatus(
            state: result.state,
            app: result.app,
            folderCount: result.itemCount,
            message: result.message
        )
    }

    // MARK: - EventKit

    public static func state(for entity: EKEntityType) -> PermissionState {
        switch EKEventStore.authorizationStatus(for: entity) {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess: return .fullAccess
        case .writeOnly: return .writeOnly
        default: return .unknown
        }
    }

    public var eventKitStatus: EventKitStatus {
        EventKitStatus(
            calendar: Self.state(for: .event),
            reminders: Self.state(for: .reminder)
        )
    }

    @discardableResult
    public func requestCalendarAccess() async throws -> PermissionState {
        _ = try await Self.request { completion in
            EventKitAccess.shared.store.requestFullAccessToEvents(completion: completion)
        }
        return Self.state(for: .event)
    }

    @discardableResult
    public func requestRemindersAccess() async throws -> PermissionState {
        _ = try await Self.request { completion in
            EventKitAccess.shared.store.requestFullAccessToReminders(completion: completion)
        }
        return Self.state(for: .reminder)
    }

    private static func request(
        _ perform: (@escaping @Sendable (Bool, Error?) -> Void) -> Void
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            perform { granted, error in
                if ProcessInfo.processInfo.environment["APPLE_TOOLS_DEBUG"] != nil {
                    let line = "[debug] permission request granted=\(granted) error=\(String(describing: error))\n"
                    FileHandle.standardError.write(Data(line.utf8))
                }
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }
}
