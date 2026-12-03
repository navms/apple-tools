import XCTest
@testable import AppleToolsKit

/// Asserts the bytes written to stdout/stderr without touching the real file
/// descriptors.
final class OutputPayloadTests: XCTestCase {
    private func decode(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Success

    func testSuccessEnvelopeShape() throws {
        struct Item: Encodable { let id: String }
        let output = CommandOutput.list([Item(id: "a"), Item(id: "b")])
        let data = try OutputWriter.successPayload(output, command: "events.list")
        let json = try decode(data)

        XCTAssertEqual(json["ok"] as? Bool, true)
        XCTAssertEqual(json["command"] as? String, "events.list")
        let meta = try XCTUnwrap(json["meta"] as? [String: Any])
        XCTAssertEqual(meta["count"] as? Int, 2)
        XCTAssertEqual(meta["schemaVersion"] as? Int, 1)
        XCTAssertNil(meta["truncated"], "absent flag must not be encoded as null")

        let items = try XCTUnwrap(json["data"] as? [[String: Any]])
        XCTAssertEqual(items.count, 2)
    }

    func testTruncatedIsReported() throws {
        let output = CommandOutput.list([1, 2], truncated: true)
        let json = try decode(try OutputWriter.successPayload(output, command: "reminders.list"))
        let meta = try XCTUnwrap(json["meta"] as? [String: Any])
        XCTAssertEqual(meta["truncated"] as? Bool, true)
    }

    func testPayloadEndsWithNewline() throws {
        let data = try OutputWriter.successPayload(CommandOutput.single(1), command: "x")
        XCTAssertEqual(data.last, UInt8(ascii: "\n"))
    }

    // MARK: - Failure

    func testErrorEnvelopeCarriesCodeAndHint() throws {
        let error = ToolError.notFound("event", id: "abc", hint: "list first")
        let data = try XCTUnwrap(OutputWriter.errorPayload(error, command: "events.get"))
        let json = try decode(data)

        XCTAssertEqual(json["ok"] as? Bool, false)
        XCTAssertEqual(json["command"] as? String, "events.get")

        let body = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertEqual(body["code"] as? String, "NOT_FOUND")
        XCTAssertEqual(body["message"] as? String, "No event found.")
        XCTAssertEqual(body["hint"] as? String, "list first")

        let details = try XCTUnwrap(body["details"] as? [String: Any])
        XCTAssertEqual(details["id"] as? String, "abc")
    }

    func testErrorEnvelopeOmitsEmptyHintAndDetails() throws {
        let error = ToolError(.internalError, message: "boom")
        let json = try decode(try XCTUnwrap(OutputWriter.errorPayload(error, command: "x")))
        let body = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertNil(body["hint"])
        XCTAssertNil(body["details"])
    }

    func testAmbiguousErrorCarriesCandidateArray() throws {
        let error = ToolError.ambiguous(what: "calendars", query: "Home", candidates: ["Home (1)", "Home (2)"])
        let json = try decode(try XCTUnwrap(OutputWriter.errorPayload(error, command: "events.list")))
        let body = try XCTUnwrap(json["error"] as? [String: Any])
        let details = try XCTUnwrap(body["details"] as? [String: Any])
        XCTAssertEqual(details["candidates"] as? [String], ["Home (1)", "Home (2)"])
    }

    func testPermissionDeniedDetails() throws {
        let error = ToolError.permissionDenied(entity: "calendar", status: "denied", hint: "run request")
        let json = try decode(try XCTUnwrap(OutputWriter.errorPayload(error, command: "events.list")))
        let body = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertEqual(body["code"] as? String, "PERMISSION_DENIED")
        let details = try XCTUnwrap(body["details"] as? [String: Any])
        XCTAssertEqual(details["entity"] as? String, "calendar")
        XCTAssertEqual(details["status"] as? String, "denied")
    }
}
