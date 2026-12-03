import XCTest
@testable import AppleToolsKit

final class ResponsibilityTests: XCTestCase {
    // MARK: - Exit code passthrough

    func testNormalExitCodesRoundTrip() {
        for code: Int32 in [0, 1, 2, 3, 4, 5, 6, 42, 255] {
            XCTAssertEqual(Responsibility.exitCode(fromWaitStatus: code << 8), code)
        }
    }

    func testSignalTerminationMapsTo128PlusSignal() {
        XCTAssertEqual(Responsibility.exitCode(fromWaitStatus: 2), 130)   // SIGINT
        XCTAssertEqual(Responsibility.exitCode(fromWaitStatus: 15), 143)  // SIGTERM
    }

    // MARK: - Executable resolution

    func testExecutablePathIsAbsoluteAndReal() throws {
        let path = try XCTUnwrap(Responsibility.executablePath)
        XCTAssertTrue(path.hasPrefix("/"), "must be absolute, got \(path)")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
    }

    func testLauncherPathIgnoresBareArgv0() throws {
        // Simulates `apple-tools` invoked through PATH: argv[0] has no slash,
        // so it must not be turned into a path relative to the cwd.
        let resolved = try XCTUnwrap(Responsibility.launcherPath(arguments: ["apple-tools", "events"]))
        XCTAssertTrue(resolved.hasPrefix("/"))
        XCTAssertNotEqual(resolved, "apple-tools")
    }

    // MARK: - Recursion guard

    func testMarkerDetectsDisclaimedChild() {
        XCTAssertTrue(Responsibility.isDisclaimed(environment: ["APPLE_TOOLS_DISCLAIMED": "1"]))
        XCTAssertFalse(Responsibility.isDisclaimed(environment: [:]))
        XCTAssertFalse(Responsibility.isDisclaimed(environment: ["APPLE_TOOLS_DISCLAIMED": "0"]))
    }

    // MARK: - Routing

    func testEventKitCommandsDisclaim() {
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "events", "list"]))
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "reminders", "create"]))
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "calendars", "list", "--kind", "all"]))
    }

    func testPermissionCommandsDisclaim() {
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "permissions", "request"]))
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "permissions", "status"]))
        XCTAssertTrue(Responsibility.needsDisclaim(arguments: ["apple-tools", "doctor"]))
    }

    func testNotesModeKeepsTheCallerIdentity() {
        // An Automation grant follows the client, so probing Notes from a
        // disclaimed child would report a different identity than `notes list`.
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "permissions", "request", "--notes"]))
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "permissions", "status", "--notes"]))
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "doctor", "--notes"]))
    }

    func testNotesCommandsNeverDisclaim() {
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "notes", "list"]))
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "notes", "create", "--title", "x"]))
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "notes", "search", "q"]))
    }

    func testSchemaDoesNotDisclaim() {
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "schema"]))
    }

    func testNoSubcommandDoesNotDisclaim() {
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools"]))
        XCTAssertFalse(Responsibility.needsDisclaim(arguments: ["apple-tools", "--help"]))
    }

    func testOptionValuesAreNotMistakenForSubcommands() {
        // The first non-flag token is the subcommand, because global options
        // are declared on the leaf commands.
        XCTAssertTrue(
            Responsibility.needsDisclaim(arguments: ["apple-tools", "events", "create", "--title", "schema"])
        )
    }
}
