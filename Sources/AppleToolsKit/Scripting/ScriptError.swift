import Foundation

/// One mapping from a program's `{ "error": "<CODE>" }` token to a CLI error.
public struct ScriptErrorRule: Sendable {
    public let code: String
    public let toolCode: ErrorCode
    public let message: String
    public let hint: String?

    public init(code: String, toolCode: ErrorCode, message: String, hint: String? = nil) {
        self.code = code
        self.toolCode = toolCode
        self.message = message
        self.hint = hint
    }
}

/// Central registry of automation error tokens.
///
/// Programs report failures as a stable token plus an optional human message,
/// so the same vocabulary works for every scripted app. Add a rule here when a
/// new app introduces a new token; the fallback keeps unknown tokens safe.
public enum ScriptErrorMap {
    public static let rules: [ScriptErrorRule] = [
        ScriptErrorRule(
            code: "FOLDER_NOT_FOUND",
            toolCode: .notFound,
            message: "No notes folder found.",
            hint: "List folders with `apple-tools notes folders`."
        ),
        ScriptErrorRule(
            code: "NOTE_NOT_FOUND",
            toolCode: .notFound,
            message: "No note found.",
            hint: "List notes with `apple-tools notes list`."
        ),
        ScriptErrorRule(
            code: "NO_FOLDER",
            toolCode: .notFound,
            message: "No notes folder is available.",
            hint: "Create a folder in Notes.app first."
        ),
        ScriptErrorRule(
            code: "CREATE_FAILED",
            toolCode: .automationFailed,
            message: "The application rejected the new item.",
            hint: "The target may be read-only."
        ),
        ScriptErrorRule(
            code: "UPDATE_FAILED",
            toolCode: .automationFailed,
            message: "The application rejected the change.",
            hint: "The item may be locked or read-only."
        ),
        ScriptErrorRule(
            code: "DELETE_FAILED",
            toolCode: .automationFailed,
            message: "The application rejected the delete.",
            hint: "The item may be locked or read-only."
        ),
    ]

    public static func error(for code: String, message: String?) -> ToolError {
        if let rule = rules.first(where: { $0.code == code }) {
            return ToolError(
                rule.toolCode,
                message: message ?? rule.message,
                hint: rule.hint
            )
        }
        return ToolError(
            .automationFailed,
            message: message ?? "Automation failed.",
            details: ["scriptError": .string(code)]
        )
    }

    /// Translates an `osascript` failure into a CLI error.
    public static func processFailure(stderr: String, status: Int32) -> ToolError {
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()

        // -1743 errAEEventNotPermitted, -10004 errAEPrivilegeError. Both mean
        // the calling process has no Automation grant for the target app.
        if trimmed.contains("-1743")
            || trimmed.contains("-10004")
            || lowered.contains("not authorized")
            || lowered.contains("not permitted")
            || lowered.contains("privilege violation")
            || lowered.contains("权限违例") {
            return ToolError(
                .permissionDenied,
                message: "Automation access was not granted to the process that ran this command.",
                hint: """
                This grant belongs to the app that launched the command, not to apple-tools. \
                Open System Settings > Privacy & Security > Automation and enable the calling \
                app (your terminal or agent host) for Notes. Then retry.
                """,
                details: ["stderr": .string(trimmed)]
            )
        }
        if trimmed.contains("-1728") {
            return ToolError(
                .notFound,
                message: "The target application could not find the requested object.",
                details: ["stderr": .string(trimmed)]
            )
        }
        if trimmed.contains("-600") {
            return ToolError(
                .automationFailed,
                message: "The target application is not running and could not be launched.",
                hint: "Open the app once, then retry.",
                details: ["stderr": .string(trimmed)]
            )
        }
        return ToolError(
            .automationFailed,
            message: "Automation failed.",
            hint: "Re-run with --debug-script to inspect the generated script.",
            details: [
                "stderr": .string(trimmed),
                "exitCode": .int(Int(status)),
            ]
        )
    }
}
