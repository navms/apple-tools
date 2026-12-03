import XCTest
@testable import AppleToolsKit

/// Covers the rules that decide whether an input is acceptable. These used to
/// live in the executable target and were therefore untestable.
final class DateInputTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Shanghai")!

    private func date(_ text: String) throws -> Date {
        try DateInput.parse(text, timeZone: zone)
    }

    // MARK: - parse

    func testParseAcceptsAbsoluteForms() throws {
        XCTAssertEqual(
            DateFormatting(timeZone: zone).iso(try date("2026-12-03T10:00:00+08:00")),
            "2026-12-03T10:00:00+08:00"
        )
        XCTAssertEqual(
            DateFormatting(timeZone: zone).iso(try date("2026-12-03 10:00")),
            "2026-12-03T10:00:00+08:00"
        )
    }

    func testParseRejectsRelativeFormsWithActionableError() {
        for input in ["today", "tomorrow", "+90m"] {
            XCTAssertThrowsError(try date(input), input) { error in
                guard let toolError = error as? ToolError else {
                    return XCTFail("expected ToolError for \(input)")
                }
                XCTAssertEqual(toolError.code, .invalidArgument)
                XCTAssertTrue(toolError.message.contains(input))
                XCTAssertTrue(toolError.hint?.contains("compute the absolute date") ?? false)
            }
        }
    }

    // MARK: - duration

    func testDurationUsesSuffixes() throws {
        XCTAssertEqual(try DateInput.duration("30m"), 1_800)
        XCTAssertEqual(try DateInput.duration("1h30m"), 5_400)
    }

    func testDurationRejectsBareNumbers() {
        XCTAssertThrowsError(try DateInput.duration("30")) { error in
            XCTAssertEqual((error as? ToolError)?.code, .invalidArgument)
        }
    }

    // MARK: - isDateOnly

    func testIsDateOnly() {
        XCTAssertTrue(DateInput.isDateOnly("2026-12-03"))
        XCTAssertTrue(DateInput.isDateOnly("  2026-12-03  "))
        XCTAssertFalse(DateInput.isDateOnly("2026-12-03 10:00"))
        XCTAssertFalse(DateInput.isDateOnly("2026-12-03T10:00:00"))
        XCTAssertFalse(DateInput.isDateOnly("today"))
        XCTAssertFalse(DateInput.isDateOnly("2026/12/03"))
    }

    // MARK: - requireExplicitTime

    func testDateOnlyStartNeedsAllDayOrATime() {
        XCTAssertThrowsError(
            try DateInput.requireExplicitTime("2026-12-03", label: "Start", allDay: false)
        ) { error in
            let toolError = error as? ToolError
            XCTAssertEqual(toolError?.code, .invalidArgument)
            XCTAssertTrue(toolError?.message.contains("names a day") ?? false)
            XCTAssertTrue(toolError?.hint?.contains("--all-day") ?? false)
        }

        XCTAssertNoThrow(
            try DateInput.requireExplicitTime("2026-12-03", label: "Start", allDay: true)
        )
        XCTAssertNoThrow(
            try DateInput.requireExplicitTime("2026-12-03 10:00", label: "Start", allDay: false)
        )
    }

    // MARK: - requireWholeDay

    func testAllDayRejectsATimeButAcceptsADate() throws {
        // `--end` is parsed as end-of-day, so 23:59:59 must be allowed when the
        // raw value was a plain date.
        let endOfDay = try DateInput.parse(
            "2026-12-06",
            timeZone: zone,
            dateOnlyDefault: .endOfDay
        )
        XCTAssertNoThrow(
            try DateInput.requireWholeDay(endOfDay, raw: "2026-12-06", label: "End", timeZone: zone)
        )

        let withTime = try DateInput.parse("2026-12-06 10:00", timeZone: zone)
        XCTAssertThrowsError(
            try DateInput.requireWholeDay(withTime, raw: "2026-12-06 10:00", label: "End", timeZone: zone)
        ) { error in
            let toolError = error as? ToolError
            XCTAssertEqual(toolError?.code, .invalidArgument)
            XCTAssertTrue(toolError?.message.contains("--all-day") ?? false)
        }

        let midnight = try DateInput.parse("2026-12-06 00:00", timeZone: zone)
        XCTAssertNoThrow(
            try DateInput.requireWholeDay(midnight, raw: "2026-12-06 00:00", label: "End", timeZone: zone)
        )
    }

    // MARK: - startOfDay

    func testStartOfDayUsesTheGivenZone() throws {
        let date = try DateInput.parse("2026-12-03 15:30", timeZone: zone)
        let start = DateInput.startOfDay(date, timeZone: zone)
        XCTAssertEqual(DateFormatting(timeZone: zone).iso(start), "2026-12-03T00:00:00+08:00")

        let utcStart = DateInput.startOfDay(date, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertNotEqual(start, utcStart)
    }
}
