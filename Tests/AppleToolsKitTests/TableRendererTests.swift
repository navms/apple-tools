import XCTest
@testable import AppleToolsKit

final class TableRendererTests: XCTestCase {
    func testRendersHeaderAndRows() {
        let table = Table(columns: ["A", "B"], rows: [["1", "2"], ["3", "4"]])
        let output = TableRenderer.render(table, color: false)
        let lines = output.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0], "A  B")
        XCTAssertEqual(lines[1], "-  -")
        XCTAssertEqual(lines[2], "1  2")
        XCTAssertEqual(lines[3], "3  4")
    }

    func testPadsShortCellsToColumnWidth() {
        let table = Table(columns: ["NAME", "N"], rows: [["ab", "1"], ["longer", "2"]])
        let lines = TableRenderer.render(table, color: false)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(lines[2], "ab      1")
        XCTAssertEqual(lines[3], "longer  2")
    }

    func testEastAsianWidthCountsAsTwoColumns() {
        // Four Chinese characters occupy eight terminal columns.
        XCTAssertEqual(TableRenderer.displayWidth("日历工具"), 8)
        XCTAssertEqual(TableRenderer.displayWidth("abcd"), 4)
        XCTAssertEqual(TableRenderer.displayWidth("日历ab"), 6)
    }

    func testTruncationKeepsWidthBudget() {
        let text = String(repeating: "x", count: 100)
        let truncated = TableRenderer.truncate(text, to: 10)
        XCTAssertEqual(TableRenderer.displayWidth(truncated), 10)
        XCTAssertTrue(truncated.hasSuffix("…"))
    }

    func testColorDisabledProducesNoEscapeCodes() {
        let table = Table(columns: ["A"], rows: [["1"]])
        let output = TableRenderer.render(table, color: false)
        XCTAssertFalse(output.contains("\u{1B}["))
    }
}
