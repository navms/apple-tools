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

public struct PermissionService {
    /// Must match `CFBundleIdentifier` in the embedded Info.plist; `tccutil`
    /// and TCC use it to address this binary's record.
    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.hejin.apple-tools"
    }

    public init(debug: Bool = false) {
        // `debug` is retained so call sites do not change when diagnostic
        // logging is added around EventKit calls.
        _ = debug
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
