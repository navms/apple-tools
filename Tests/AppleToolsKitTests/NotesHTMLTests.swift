import XCTest
@testable import AppleToolsKit

final class NotesHTMLTests: XCTestCase {
    func testEscapeHandlesMarkupCharacters() {
        XCTAssertEqual(NotesHTML.escape("<b>&\"</b>"), "&lt;b&gt;&amp;&quot;&lt;/b&gt;")
    }

    func testComposePutsTitleOnFirstLine() {
        let html = NotesHTML.compose(title: "Groceries", body: "Milk\nEggs")
        XCTAssertEqual(html, "<div>Groceries</div><div>Milk<br>Eggs</div>")
    }

    func testComposeSeparatesParagraphsOnBlankLines() {
        let html = NotesHTML.compose(title: "T", body: "one\n\ntwo")
        XCTAssertEqual(html, "<div>T</div><div>one</div><div>two</div>")
    }

    func testComposeWithEmptyBody() {
        XCTAssertEqual(NotesHTML.compose(title: "T", body: ""), "<div>T</div>")
    }

    func testAppendBlockReturnsOnlyNewParagraphs() {
        XCTAssertEqual(NotesHTML.appendBlock("a\n\nb"), "<div>a</div><div>b</div>")
    }

    func testComposeNormalizesCRLF() {
        XCTAssertEqual(NotesHTML.compose(title: "T", body: "a\r\nb"), "<div>T</div><div>a<br>b</div>")
    }
}
