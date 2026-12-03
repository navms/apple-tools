import XCTest
@testable import AppleToolsKit

/// Small building blocks used by the envelopes and the table renderer.
final class SupportPrimitivesTests: XCTestCase {
    private func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(data: try encoder.encode(value), encoding: .utf8)!
    }

    // MARK: - JSONValue

    func testJSONValueScalars() throws {
        XCTAssertEqual(try encode(JSONValue.null), "null")
        XCTAssertEqual(try encode(JSONValue.bool(true)), "true")
        XCTAssertEqual(try encode(JSONValue.int(7)), "7")
        XCTAssertEqual(try encode(JSONValue.double(2.5)), "2.5")
        XCTAssertEqual(try encode(JSONValue.string("a")), #""a""#)
    }

    func testJSONValueCollections() throws {
        XCTAssertEqual(try encode(JSONValue.array([.int(1), .string("b")])), #"[1,"b"]"#)
        XCTAssertEqual(
            try encode(JSONValue.object(["z": .int(1), "a": .bool(false)])),
            #"{"a":false,"z":1}"#,
            "keys are emitted in sorted order"
        )
    }

    func testJSONValueOptionalHelpers() throws {
        XCTAssertEqual(try encode(JSONValue.optional(Optional<String>.none)), "null")
        XCTAssertEqual(try encode(JSONValue.optional("x")), #""x""#)
        XCTAssertEqual(try encode(JSONValue.optional(Optional<Int>.none)), "null")
        XCTAssertEqual(try encode(JSONValue.optional(3)), "3")
        XCTAssertEqual(try encode(JSONValue.optional(Optional<Bool>.none)), "null")
        XCTAssertEqual(try encode(JSONValue.optional(true)), "true")
    }

    // MARK: - ANSI

    func testAnsiOnlyColorsWhenEnabled() {
        XCTAssertEqual(ANSI.bold("x", enabled: true), "\u{1B}[1mx\u{1B}[0m")
        XCTAssertEqual(ANSI.bold("x", enabled: false), "x")
        XCTAssertEqual(ANSI.dim("x", enabled: true), "\u{1B}[2mx\u{1B}[0m")
        XCTAssertEqual(ANSI.red("x", enabled: true), "\u{1B}[31mx\u{1B}[0m")
    }

    // MARK: - DateFormatting

    func testDateFormatting() {
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let formatting = DateFormatting(timeZone: zone)
        let date = try! DateInput.parse("2026-12-03 15:04", timeZone: zone)

        XCTAssertEqual(formatting.iso(date), "2026-12-03T15:04:00+08:00")
        XCTAssertEqual(formatting.dateOnly(date), "2026-12-03")
        XCTAssertEqual(formatting.friendly(date), "2026-12-03 15:04")
    }

    // MARK: - ToolError factories

    func testErrorFactories() {
        let io = ToolError.io("broken")
        XCTAssertEqual(io.code, .ioError)
        XCTAssertEqual(io.message, "broken")

        let confirm = ToolError.confirmationRequired(
            action: "delete this event",
            target: "Standup",
            hint: "Re-run with --yes"
        )
        XCTAssertEqual(confirm.code, .confirmationRequired)
        XCTAssertEqual(confirm.exitCode, 5)
        XCTAssertEqual(confirm.details["action"], .string("delete this event"))
        XCTAssertEqual(confirm.details["target"], .string("Standup"))

        let invalid = ToolError.invalidArgument("bad", hint: "fix it")
        XCTAssertEqual(invalid.code, .invalidArgument)
        XCTAssertEqual(invalid.exitCode, 2)
        XCTAssertEqual(invalid.hint, "fix it")
    }
}

private extension ToolError {
    var exitCode: Int32 { code.exitCode }
}
