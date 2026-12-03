import Foundation

/// Stable, machine-readable error codes. Agents should branch on `code`,
/// never on the human-readable message.
public enum ErrorCode: String, Sendable, CaseIterable {
    case invalidArgument = "INVALID_ARGUMENT"
    case permissionDenied = "PERMISSION_DENIED"
    case notFound = "NOT_FOUND"
    case ambiguous = "AMBIGUOUS"
    case confirmationRequired = "CONFIRMATION_REQUIRED"
    case unsupported = "UNSUPPORTED"
    case automationFailed = "AUTOMATION_FAILED"
    case ioError = "IO_ERROR"
    case internalError = "INTERNAL_ERROR"

    public var exitCode: Int32 {
        switch self {
        case .invalidArgument: return 2
        case .permissionDenied: return 3
        case .notFound: return 4
        case .confirmationRequired: return 5
        case .ambiguous: return 6
        case .unsupported, .automationFailed, .ioError, .internalError: return 1
        }
    }
}

public struct ToolError: Error, Sendable {
    public let code: ErrorCode
    public let message: String
    public let hint: String?
    public let details: [String: JSONValue]

    public init(
        _ code: ErrorCode,
        message: String,
        hint: String? = nil,
        details: [String: JSONValue] = [:]
    ) {
        self.code = code
        self.message = message
        self.hint = hint
        self.details = details
    }
}

public extension ToolError {
    static func invalidArgument(_ message: String, hint: String? = nil) -> ToolError {
        ToolError(.invalidArgument, message: message, hint: hint)
    }

    static func notFound(
        _ what: String,
        id: String? = nil,
        hint: String? = nil
    ) -> ToolError {
        var details: [String: JSONValue] = [:]
        if let id { details["id"] = .string(id) }
        return ToolError(.notFound, message: "No \(what) found.", hint: hint, details: details)
    }

    static func permissionDenied(
        entity: String,
        status: String,
        hint: String
    ) -> ToolError {
        ToolError(
            .permissionDenied,
            message: "\(entity.capitalized) access was not granted.",
            hint: hint,
            details: ["entity": .string(entity), "status": .string(status)]
        )
    }

    static func ambiguous(
        what: String,
        query: String,
        candidates: [String]
    ) -> ToolError {
        ToolError(
            .ambiguous,
            message: "Multiple \(what) match \"\(query)\".",
            hint: "Pass a unique id instead of a name.",
            details: [
                "query": .string(query),
                "candidates": .array(candidates.map { .string($0) }),
            ]
        )
    }

    static func confirmationRequired(
        action: String,
        target: String,
        hint: String
    ) -> ToolError {
        ToolError(
            .confirmationRequired,
            message: "Refusing to \(action) without confirmation.",
            hint: hint,
            details: ["action": .string(action), "target": .string(target)]
        )
    }

    static func io(_ message: String, hint: String? = nil) -> ToolError {
        ToolError(.ioError, message: message, hint: hint)
    }
}
