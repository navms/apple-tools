import XCTest
@testable import AppleToolsKit

/// The shared JXA layer: program assembly, option passing, and error mapping.
final class ScriptingTests: XCTestCase {
    // MARK: - Program assembly

    func testProgramIsPreludeThenHelpersThenBody() throws {
        let script = ScriptProgram.build(
            helpers: "function appHelper() {}",
            body: "function run(argv) { return '{}'; }"
        )

        let prelude = try XCTUnwrap(script.range(of: "function safe(fn)"))
        let helper = try XCTUnwrap(script.range(of: "function appHelper()"))
        let body = try XCTUnwrap(script.range(of: "function run(argv)"))

        XCTAssertLessThan(prelude.lowerBound, helper.lowerBound)
        XCTAssertLessThan(helper.lowerBound, body.lowerBound)
    }

    func testProgramWithoutHelpersIsStillValid() {
        let script = ScriptProgram.build(body: "function run(argv) { return '{}'; }")
        XCTAssertTrue(script.contains("function safe(fn)"))
        XCTAssertTrue(script.contains("function run(argv)"))
        XCTAssertFalse(script.contains("\n\n\n"), "no empty helper section")
    }

    func testPreludeProvidesTheSharedHelpers() {
        for name in ["function safe", "function ms", "function parseOptions", "function bulk", "function rgbHex"] {
            XCTAssertTrue(ScriptPrelude.source.contains(name), "missing \(name)")
        }
    }

    // MARK: - Options

    func testEmptyOptionsEncodeToObjectLiteral() throws {
        XCTAssertEqual(try ScriptCaller.encodeOptions([:]), "{}")
    }

    func testOptionsRoundTripThroughJSON() throws {
        let encoded = try ScriptCaller.encodeOptions([
            "id": "x",
            "limit": 5,
            "includeDeleted": true,
        ])
        let decoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any]
        )
        XCTAssertEqual(decoded["id"] as? String, "x")
        XCTAssertEqual(decoded["limit"] as? Int, 5)
        XCTAssertEqual(decoded["includeDeleted"] as? Bool, true)
    }

    // MARK: - Error mapping

    func testKnownTokensMapToTheSameCodesForEveryApp() {
        XCTAssertEqual(ScriptErrorMap.error(for: "NOTE_NOT_FOUND", message: nil).code, .notFound)
        XCTAssertEqual(ScriptErrorMap.error(for: "FOLDER_NOT_FOUND", message: nil).code, .notFound)
        XCTAssertEqual(ScriptErrorMap.error(for: "UPDATE_FAILED", message: nil).code, .automationFailed)
        XCTAssertEqual(ScriptErrorMap.error(for: "DELETE_FAILED", message: nil).code, .automationFailed)
    }

    func testScriptMessageOverridesTheDefaultText() {
        let error = ScriptErrorMap.error(for: "UPDATE_FAILED", message: "note is locked")
        XCTAssertEqual(error.message, "note is locked")
        XCTAssertNotNil(error.hint)
    }

    func testUnknownTokenKeepsItsNameForDiagnostics() {
        let error = ScriptErrorMap.error(for: "SOMETHING_NEW", message: nil)
        XCTAssertEqual(error.code, .automationFailed)
        XCTAssertEqual(error.details["scriptError"], .string("SOMETHING_NEW"))
    }

    func testEveryRuleHasAHintOrMessage() {
        for rule in ScriptErrorMap.rules {
            XCTAssertFalse(rule.code.isEmpty)
            XCTAssertFalse(rule.message.isEmpty)
        }
    }

    // MARK: - osascript process failures

    func testAutomationDenialMapsToPermissionDenied() {
        let error = ScriptErrorMap.processFailure(
            stderr: "0:0: execution error: Not authorized to send Apple events to Notes. (-1743)",
            status: 1
        )
        XCTAssertEqual(error.code, .permissionDenied)
        XCTAssertNotNil(error.hint)
    }

    func testMissingTargetMapsToNotFound() {
        let error = ScriptErrorMap.processFailure(stderr: "execution error: Can't get note. (-1728)", status: 1)
        XCTAssertEqual(error.code, .notFound)
    }

    func testPrivilegeViolationMapsToPermissionDenied() {
        // -10004 errAEPrivilegeError is what a denied Automation grant looks
        // like; it used to fall through to the generic automation failure.
        for stderr in [
            "execution error: An error of type -10004 has occurred. (-10004)",
            "execution error: 权限违例 (-10004)",
            "execution error: A privilege violation occurred. (-10004)",
        ] {
            let error = ScriptErrorMap.processFailure(stderr: stderr, status: 1)
            XCTAssertEqual(error.code, .permissionDenied, stderr)
            XCTAssertNotNil(error.hint)
        }
    }

    // MARK: - Denied access must not look like empty data

    func testNotesProgramsDoNotSwallowAccountAccess() {
        // `Notes.accounts()` must stay unguarded: wrapping it in safe() turned
        // a permission denial into an empty folder list.
        XCTAssertFalse(NotesScripts.folders.contains("safe(function () { return Notes.accounts()"))
        XCTAssertTrue(NotesScripts.folders.contains("var accounts = Notes.accounts();"))
    }

    func testAutomationProbeDoesNotSwallowTheAccessCheck() {
        let script = AutomationProbe.script(app: "Notes", collection: "folders")
        XCTAssertFalse(script.contains("safe(function () { return target.name()"))
        XCTAssertTrue(script.contains("var name = target.name();"))
    }

    // MARK: - Trash folder detection

    func testTrashFolderListIsLowercaseAndUnique() {
        let names = NotesScripts.trashFolderNames
        XCTAssertEqual(Set(names).count, names.count, "duplicate entries")
        XCTAssertTrue(names.allSatisfy { $0 == $0.lowercased() }, "matching is case-insensitive")
    }

    func testTrashFolderListCoversShippedLocales() {
        let names = Set(NotesScripts.trashFolderNames)
        for expected in [
            "recently deleted", "最近删除", "最近刪除", "最近削除した項目", "최근 삭제된 항목",
            "zuletzt gelöscht", "supprimés récemment", "eliminados recientemente",
            "недавно удалённые", "nedávno smazané", "äskettäin poistetut",
            "trash", "papierkorb", "corbeille",
        ] {
            XCTAssertTrue(names.contains(expected), "missing \(expected)")
        }
    }

    func testTrashListIsEmbeddedInTheProgramsThatFilter() {
        XCTAssertTrue(NotesScripts.list.contains("zuletzt gelöscht"))
        XCTAssertTrue(NotesScripts.search.contains("最近削除した項目"))
        XCTAssertTrue(NotesScripts.list.contains("function isTrashFolder"))
    }

    func testUnexpectedFailureCarriesStderrAndStatus() {
        let error = ScriptErrorMap.processFailure(stderr: "boom", status: 3)
        XCTAssertEqual(error.code, .automationFailed)
        XCTAssertEqual(error.details["stderr"], .string("boom"))
        XCTAssertEqual(error.details["exitCode"], .int(3))
    }
}
