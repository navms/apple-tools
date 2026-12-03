import XCTest
@testable import AppleToolsKit

final class DateParserTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Shanghai")!

    private func parser() -> DateParser {
        DateParser(timeZone: zone)
    }

    private func local(_ date: Date) -> String {
        DateFormatting(timeZone: zone).iso(date)
    }

    // MARK: - Accepted absolute forms

    func testISODateTimeWithOffset() throws {
        let date = try parser().parse("2026-12-05T09:15:00+08:00")
        XCTAssertEqual(local(date), "2026-12-05T09:15:00+08:00")
    }

    func testISODateTimeWithFractionalSeconds() throws {
        let date = try parser().parse("2026-12-03T10:00:00.500+08:00")
        XCTAssertEqual(local(date), "2026-12-03T10:00:00+08:00")
    }

    func testISODateTimeWithoutOffsetUsesConfiguredZone() throws {
        let date = try parser().parse("2026-12-05T09:15:00")
        XCTAssertEqual(local(date), "2026-12-05T09:15:00+08:00")
    }

    func testLocalWithoutSeconds() throws {
        let date = try parser().parse("2026-12-05T09:15")
        XCTAssertEqual(local(date), "2026-12-05T09:15:00+08:00")
    }

    func testDateOnlyDefaultsToStartOfDay() throws {
        let date = try parser().parse("2026-12-05")
        XCTAssertEqual(local(date), "2026-12-05T00:00:00+08:00")
    }

    func testDateOnlyWithEndOfDayDefault() throws {
        let date = try parser().parse("2026-12-05", dateOnlyDefault: .endOfDay)
        XCTAssertEqual(local(date), "2026-12-05T23:59:59+08:00")
    }

    func testSpaceSeparatedFormat() throws {
        let date = try parser().parse("2026-12-05 18:45")
        XCTAssertEqual(local(date), "2026-12-05T18:45:00+08:00")
    }

    func testSpaceSeparatedWithSeconds() throws {
        let date = try parser().parse("2026-12-05 18:45:30")
        XCTAssertEqual(local(date), "2026-12-05T18:45:30+08:00")
    }

    // MARK: - Durations (the only place units are accepted)

    func testDurationParsing() throws {
        XCTAssertEqual(try parser().parseDuration("90m"), 5_400)
        XCTAssertEqual(try parser().parseDuration("1h30m"), 5_400)
        XCTAssertEqual(try parser().parseDuration("2d"), 172_800)
        XCTAssertEqual(try parser().parseDuration("1.5h"), 5_400)
    }

    func testInvalidDurationThrows() {
        XCTAssertThrowsError(try parser().parseDuration("soon"))
        XCTAssertThrowsError(try parser().parseDuration("1h later"))
        XCTAssertThrowsError(try parser().parseDuration("30"))
    }

    // MARK: - Rejected forms

    func testRelativeWordsAreRejected() {
        for input in ["now", "today", "tomorrow", "yesterday", "tomorrow 10:00", "today+2h"] {
            XCTAssertThrowsError(try parser().parse(input), input)
        }
    }

    func testRelativeOffsetsAreRejected() {
        for input in ["+90m", "-1d", "+2h", "-30m"] {
            XCTAssertThrowsError(try parser().parse(input), input)
        }
    }

    func testTrailingJunkIsRejected() {
        XCTAssertThrowsError(try parser().parse("2026-12-03 10:00 tomorrow"))
        XCTAssertThrowsError(try parser().parse("2026-12-03T10:00:00+08:00 extra"))
    }

    func testUndocumentedSeparatorsAreRejected() {
        XCTAssertThrowsError(try parser().parse("2026/12/03"))
        XCTAssertThrowsError(try parser().parse("2026/12/03 10:00"))
    }

    func testTimeOnlyIsRejected() {
        XCTAssertThrowsError(try parser().parse("10:00"))
    }

    func testNonCanonicalPaddingIsRejected() {
        XCTAssertThrowsError(try parser().parse("2026-1-3"))
        XCTAssertThrowsError(try parser().parse("2026-12-3 9:00"))
    }

    func testOffsetWithoutSecondsIsRejected() {
        XCTAssertThrowsError(try parser().parse("2026-12-03T10:00+08:00"))
    }

    func testEmptyInputThrows() {
        XCTAssertThrowsError(try parser().parse(""))
        XCTAssertThrowsError(try parser().parse("   "))
    }

    // MARK: - Round trip

    func testDateFormattingRoundTrip() {
        let formatting = DateFormatting(timeZone: zone)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let text = formatting.iso(date)
        XCTAssertEqual(try? parser().parse(text), date)
    }
}
