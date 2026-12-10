import XCTest
@testable import NotesSyncCore

final class ColorSpanTests: XCTestCase {
    private func kinds(_ s: String) -> [InlineSpan.Kind] { InlineMarkdown.spans(in: s).map(\.kind) }

    func testParsesColorSpansAndHighlight() {
        XCTAssertEqual(kinds("a [red words]{.red} b"), [.colored(text: .red, background: nil)])
        XCTAssertEqual(kinds("[x]{.bg-blue}"), [.colored(text: nil, background: .blue)])
        XCTAssertEqual(kinds("[x]{.green .bg-yellow}"), [.colored(text: .green, background: .yellow)])
        XCTAssertEqual(kinds("==marked=="), [.colored(text: nil, background: .yellow)])
        XCTAssertEqual(kinds("[**bold**]{.red}"), [.colored(text: .red, background: nil), .bold])
        let s = InlineMarkdown.spans(in: "a [hi]{.red}")[0]
        XCTAssertEqual(s.content, NSRange(location: 3, length: 2))
        XCTAssertEqual(s.close, NSRange(location: 5, length: 7))
    }

    func testPlainTextStaysPlain() {
        XCTAssertTrue(kinds("[x]{.teal}").isEmpty)
        XCTAssertTrue(kinds("[x]{red}").isEmpty)
        XCTAssertTrue(kinds("a == b").isEmpty)
        XCTAssertTrue(kinds("[]{.red}").isEmpty)
        XCTAssertTrue(kinds("x === y ===").isEmpty)
        XCTAssertEqual(kinds("[l](https://e.com)"), [.link("https://e.com")])
    }

    func testSetColorWrapsChangesAndRemoves() {
        var e = InlineFormat.setColor(.red, background: false, in: "say hello now", selection: NSRange(location: 4, length: 5))
        XCTAssertEqual(e.text, "say [hello]{.red} now")
        XCTAssertEqual(e.selection, NSRange(location: 5, length: 5))
        e = InlineFormat.setColor(.yellow, background: true, in: e.text, selection: e.selection)
        XCTAssertEqual(e.text, "say [hello]{.red .bg-yellow} now")
        e = InlineFormat.setColor(nil, background: false, in: e.text, selection: e.selection)
        XCTAssertEqual(e.text, "say [hello]{.bg-yellow} now")
        e = InlineFormat.setColor(nil, background: true, in: e.text, selection: NSRange(location: 6, length: 0))
        XCTAssertEqual(e.text, "say hello now")
    }

    func testHighlightToggle() {
        var e = InlineFormat.toggleHighlight(in: "key point here", selection: NSRange(location: 0, length: 9))
        XCTAssertEqual(e.text, "==key point== here")
        e = InlineFormat.toggleHighlight(in: e.text, selection: NSRange(location: 4, length: 0))
        XCTAssertEqual(e.text, "key point here")
        e = InlineFormat.setColor(.pink, background: true, in: "==a==", selection: NSRange(location: 2, length: 1))
        XCTAssertEqual(e.text, "[a]{.bg-pink}")
    }
}
