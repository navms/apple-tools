import XCTest
@testable import AppleToolsKit

final class OutputTests: XCTestCase {
    private func encodeToString(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(data: data, encoding: .utf8)!
    }

    func testMetaOmitsAbsentFields() throws {
        let json = try encodeToString(Meta())
        XCTAssertEqual(json, #"{"schemaVersion":1}"#)
    }

    func testMetaIncludesCountAndTruncated() throws {
        let json = try encodeToString(Meta(count: 3, truncated: true))
        XCTAssertEqual(json, #"{"count":3,"schemaVersion":1,"truncated":true}"#)
    }

    func testSuccessEnvelopeShape() throws {
        let envelope = SuccessEnvelope(
            ok: true,
            command: "events.list",
            data: AnyEncodable(["a"]),
            meta: Meta(count: 1)
        )
        let json = try encodeToString(envelope)
        XCTAssertTrue(json.contains(#""ok":true"#))
        XCTAssertTrue(json.contains(#""command":"events.list""#))
        XCTAssertTrue(json.contains(#""data":["a"]"#))
    }

    func testErrorEnvelopeOmitsEmptyDetails() throws {
        let envelope = ErrorEnvelope(
            ok: false,
            command: "events.get",
            error: ErrorBody(code: "NOT_FOUND", message: "No event found.", hint: nil, details: nil)
        )
        let json = try encodeToString(envelope)
        XCTAssertEqual(
            json,
            #"{"command":"events.get","error":{"code":"NOT_FOUND","message":"No event found."},"ok":false}"#
        )
    }

    func testJSONValueObjectIsEncodable() throws {
        let value = JSONValue.object([
            "b": .int(2),
            "a": .string("x"),
            "n": .null,
        ])
        let json = try encodeToString(value)
        XCTAssertEqual(json, #"{"a":"x","b":2,"n":null}"#)
    }

    func testExitCodesMapToErrorCodes() {
        XCTAssertEqual(ErrorCode.invalidArgument.exitCode, 2)
        XCTAssertEqual(ErrorCode.permissionDenied.exitCode, 3)
        XCTAssertEqual(ErrorCode.notFound.exitCode, 4)
        XCTAssertEqual(ErrorCode.confirmationRequired.exitCode, 5)
        XCTAssertEqual(ErrorCode.ambiguous.exitCode, 6)
        XCTAssertEqual(ErrorCode.automationFailed.exitCode, 1)
    }

    func testAmbiguousErrorListsCandidates() {
        let error = ToolError.ambiguous(what: "calendars", query: "Home", candidates: ["Home (1)", "Home (2)"])
        XCTAssertEqual(error.code, .ambiguous)
        XCTAssertEqual(
            error.details["candidates"],
            .array([.string("Home (1)"), .string("Home (2)")])
        )
    }

    func testFormatResolution() {
        XCTAssertEqual(OutputContext.resolveFormat(requested: nil, stdoutIsTTY: false), .json)
        XCTAssertEqual(OutputContext.resolveFormat(requested: nil, stdoutIsTTY: true), .table)
        XCTAssertEqual(OutputContext.resolveFormat(requested: .plain, stdoutIsTTY: true), .plain)
    }
}
