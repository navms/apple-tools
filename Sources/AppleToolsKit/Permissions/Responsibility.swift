import Darwin
import Foundation

/// Private libsystem SPI. Present since macOS 13 and still present on 26.6.2.
/// It marks a spawned child as its own TCC "responsible process" instead of
/// inheriting the host's identity.
@_silgen_name("responsibility_spawnattrs_setdisclaim")
private func responsibility_spawnattrs_setdisclaim(
    _ attributes: UnsafeMutablePointer<posix_spawnattr_t?>?,
    _ disclaim: Int32
) -> Int32

/// macOS decides TCC attribution by *responsible process*, not by code
/// signature. A plain CLI inherits the host's grant (an Agent host reports
/// `writeOnly`, a terminal that already has access reports `fullAccess`).
///
/// EventKit only prompts for a process that owns its own identity, so the
/// commands that need Calendar/Reminders re-exec themselves as a disclaimed
/// child.
public enum Responsibility {
    public static let marker = "APPLE_TOOLS_DISCLAIMED"

    // MARK: - Pure decisions (unit tested)

    public static func isDisclaimed(environment: [String: String]) -> Bool {
        environment[marker] == "1"
    }

    /// Converts a `waitpid` status into an exit code.
    ///
    /// `status & 0x7f` is the terminating signal (0 when the child exited
    /// normally); `(status >> 8) & 0xff` is the exit status.
    public static func exitCode(fromWaitStatus status: Int32) -> Int32 {
        let signal = status & 0x7f
        if signal == 0 {
            return (status >> 8) & 0xff
        }
        return 128 + signal
    }

    /// Decides whether this invocation must run as its own TCC client, using
    /// the raw arguments only (parsing has not happened yet).
    public static func needsDisclaim(arguments: [String]) -> Bool {
        let tokens = Array(arguments.dropFirst())
        guard let subcommand = tokens.first(where: { !$0.hasPrefix("-") }) else { return false }

        switch subcommand {
        case "events", "reminders", "calendars":
            return true
        case "notes", "schema", "help", "completion-script":
            // Notes is driven through Apple Events. Disclaiming does not move
            // the Automation grant: TCC keeps attributing it to the app that
            // launched this process, so the child would just inherit the same
            // grant. Verified by resetting the AppleEvents record for this
            // bundle id and watching Notes still work.
            return false
        case "permissions", "doctor":
            return !tokens.contains("--notes")
        default:
            return false
        }
    }

    // MARK: - Relaunch

    public static var isDisclaimedChild: Bool {
        isDisclaimed(environment: ProcessInfo.processInfo.environment)
    }

    /// Absolute path of the running executable.
    ///
    /// `argv[0]` is just `apple-tools` when the binary is invoked through
    /// `PATH`, so it cannot be used to re-launch itself. `_NSGetExecutablePath`
    /// always reports the real file, and resolving symlinks keeps `posix_spawn`
    /// pointed at a concrete binary.
    public static var executablePath: String? {
        var size = UInt32(PATH_MAX)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let raw = String(cString: buffer)
        guard !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
    }

    /// Falls back to `argv[0]` only when it is an absolute-ish path.
    static func launcherPath(arguments: [String]) -> String? {
        if let resolved = executablePath { return resolved }
        guard let first = arguments.first, first.contains("/") else { return nil }
        return URL(fileURLWithPath: first).standardizedFileURL.path
    }

    /// Re-executes the current binary as a disclaimed child and exits with the
    /// child's status.
    ///
    /// Returns normally only when the relaunch is impossible (SPI missing,
    /// `posix_spawn` failed); callers then continue in the current process and
    /// EventKit will fall back to the host's permission state.
    public static func relaunchDisclaimed() {
        guard !isDisclaimedChild else { return }

        let arguments = CommandLine.arguments
        guard let executable = launcherPath(arguments: arguments) else {
            warn("could not resolve the executable path; continuing in the current process")
            return
        }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            warn("could not initialise spawn attributes; continuing in the current process")
            return
        }
        defer { posix_spawnattr_destroy(&attributes) }

        guard responsibility_spawnattrs_setdisclaim(&attributes, 1) == 0 else {
            warn("could not disclaim responsibility; EventKit will use the host's permission state")
            return
        }

        var environment = ProcessInfo.processInfo.environment
        environment[marker] = "1"

        var childArguments = [executable]
        childArguments.append(contentsOf: arguments.dropFirst())
        let childEnvironment = environment.map { "\($0.key)=\($0.value)" }

        guard
            let argv = cStringArray(childArguments),
            let envp = cStringArray(childEnvironment)
        else {
            warn("could not build the relaunch environment; continuing in the current process")
            return
        }

        var pid: pid_t = 0
        let spawnResult = executable.withCString { path in
            posix_spawn(&pid, path, nil, &attributes, argv, envp)
        }
        guard spawnResult == 0 else {
            warn("could not relaunch (spawn error \(spawnResult)); continuing in the current process")
            return
        }

        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {
            // retry
        }
        exit(exitCode(fromWaitStatus: status))
    }

    // MARK: - Helpers

    private static func cStringArray(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?]? {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        guard pointers.allSatisfy({ $0 != nil }) else { return nil }
        pointers.append(nil)
        return pointers
    }

    private static func warn(_ message: String) {
        FileHandle.standardError.write(Data("[apple-tools] \(message)\n".utf8))
    }
}
