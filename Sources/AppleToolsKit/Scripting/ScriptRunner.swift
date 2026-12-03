import Foundation

/// Runs JavaScript for Automation through `/usr/bin/osascript`.
///
/// Arguments are passed positionally after the script and never interpolated
/// into the source, so user text can contain any character. One runner serves
/// every scripted app; apps differ only in their scripts.
public struct ScriptRunner: Sendable {
    public var timeout: TimeInterval
    public var debug: Bool

    public init(timeout: TimeInterval = 60, debug: Bool = false) {
        self.timeout = timeout
        self.debug = debug
    }

    /// # Safety
    /// The script comes from this package, never from user input; user data
    /// always travels in `arguments`.
    @discardableResult
    public func run(_ script: String, arguments: [String] = []) throws -> Data {
        if debug {
            FileHandle.standardError.write(
                Data("--- osascript JXA ---\n\(script)\n--- argv: \(arguments) ---\n".utf8)
            )
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script] + arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw ToolError(
                .internalError,
                message: "Failed to launch osascript: \(error.localizedDescription)",
                hint: "Verify /usr/bin/osascript exists."
            )
        }

        // Drain stdout on a background thread so a large reply cannot deadlock
        // against a full pipe buffer.
        let box = ScriptOutputBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.stdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        let timedOut = process.waitUntilExitWithTimeout(timeout)
        group.wait()

        if timedOut {
            throw ToolError(
                .automationFailed,
                message: "Automation timed out after \(Int(timeout))s.",
                hint: "The target app may be busy or showing a modal dialog."
            )
        }

        guard process.terminationStatus == 0 else {
            throw ScriptErrorMap.processFailure(
                stderr: String(data: stderrData, encoding: .utf8) ?? "",
                status: process.terminationStatus
            )
        }

        return box.stdout
    }
}

private final class ScriptOutputBox: @unchecked Sendable {
    var stdout = Data()
}

private extension Process {
    /// Returns true when the timeout elapsed and the process had to be killed.
    func waitUntilExitWithTimeout(_ seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while isRunning {
            if Date() >= deadline {
                terminate()
                let killDeadline = Date().addingTimeInterval(2)
                while isRunning && Date() < killDeadline {
                    usleep(20_000)
                }
                if isRunning { kill(processIdentifier, SIGKILL) }
                waitUntilExit()
                return true
            }
            usleep(20_000)
        }
        return false
    }
}
