import AppleToolsKit
import ArgumentParser
import Foundation

struct DoctorCommand: ToolCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Report environment, code signature, and permission status."
    )

    var commandPath: String { "doctor" }

    @OptionGroup var options: GlobalOptions

    @Flag(name: .customLong("notes"), help: "Report Notes Automation instead of EventKit.")
    var notes = false

    var globals: GlobalOptions { options }

    struct PermissionsReport: Encodable {
        var calendar: String
        var reminders: String
        var notes: String
    }

    struct Report: Encodable {
        var version: String
        var executable: String
        var bundleIdentifier: String?
        var macOS: String
        var architecture: String
        var timeZone: String
        var signed: Bool
        var signature: String?
        var disclaimed: Bool
        var permissions: PermissionsReport
        var notesApp: String?
        var notesFolders: Int?
        var nextSteps: [String]
    }

    func perform(_ context: OutputContext) async throws -> CommandOutput {
        let service = PermissionService(debug: context.debugScript)
        var permissions: PermissionsReport
        var notesApp: String?
        var notesFolders: Int?

        if notes {
            let automation = service.notesAutomation()
            permissions = PermissionsReport(
                calendar: PermissionState.unknown.rawValue,
                reminders: PermissionState.unknown.rawValue,
                notes: automation.state.rawValue
            )
            notesApp = automation.app
            notesFolders = automation.folderCount
        } else {
            let status = service.eventKitStatus
            permissions = PermissionsReport(
                calendar: status.calendar.rawValue,
                reminders: status.reminders.rawValue,
                notes: PermissionState.unknown.rawValue
            )
        }

        // `argv[0]` is only a bare name when invoked through PATH, so resolve
        // the real file before asking codesign about it.
        let executable = Responsibility.executablePath
            ?? CommandLine.arguments.first
            ?? "apple-tools"
        let (signed, authority) = Self.signatureInfo(path: executable)

        var nextSteps: [String] = []
        if notes {
            if permissions.notes != PermissionState.fullAccess.rawValue {
                nextSteps.append("apple-tools permissions request --notes")
            }
        } else if permissions.calendar != PermissionState.fullAccess.rawValue
            || permissions.reminders != PermissionState.fullAccess.rawValue {
            nextSteps.append("apple-tools permissions request")
        }

        let report = Report(
            version: AppleToolsKitInfo.version,
            executable: executable,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            macOS: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: Self.architecture,
            timeZone: context.formatter.timeZone.identifier,
            signed: signed,
            signature: authority,
            disclaimed: Responsibility.isDisclaimedChild,
            permissions: permissions,
            notesApp: notesApp,
            notesFolders: notesFolders,
            nextSteps: nextSteps
        )

        var rows: [[String]] = [
            ["version", report.version],
            ["executable", report.executable],
            ["bundle", report.bundleIdentifier ?? "<none>"],
            ["macOS", report.macOS],
            ["architecture", report.architecture],
            ["timeZone", report.timeZone],
            ["signature", report.signature ?? "<ad-hoc>"],
            ["disclaimed", String(report.disclaimed)],
            ["calendar", report.permissions.calendar],
            ["reminders", report.permissions.reminders],
            ["notes", report.permissions.notes],
        ]
        if let notesApp { rows.append(["notes app", notesApp]) }
        if let notesFolders { rows.append(["notes folders", String(notesFolders)]) }

        let table = Table(columns: ["KEY", "VALUE"], rows: rows)

        return CommandOutput(
            data: AnyEncodable(report),
            table: table,
            plain: nextSteps.isEmpty
                ? "All permissions look granted."
                : "Next steps:\n" + nextSteps.map { "  " + $0 }.joined(separator: "\n")
        )
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    /// Reads the code signature with `codesign -d --verbose=2`.
    static func signatureInfo(path: String) -> (Bool, String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-d", "--verbose=2", path]

        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = Pipe()
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return (false, nil)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else { return (false, nil) }
        let text = String(data: data, encoding: .utf8) ?? ""
        let authority = text
            .split(separator: "\n")
            .first { $0.hasPrefix("Authority=") }
            .map { String($0.dropFirst("Authority=".count)) }
        return (true, authority)
    }
}
