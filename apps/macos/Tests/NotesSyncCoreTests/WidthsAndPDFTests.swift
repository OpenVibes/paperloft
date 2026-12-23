import XCTest
@testable import NotesSyncCore

final class WidthsAndPDFTests: XCTestCase {
    // Same strings in the Android and server tests.
    static let sized = "| a   | b   |\n| --- | --- |\n| 1   | 2   |\n<!-- widths: 120 - -->"

    func testWidthsRoundTrip() throws {
        let t = try XCTUnwrap(MarkdownTable.parse(Self.sized))
        XCTAssertEqual(t.widths, [120, nil])
        XCTAssertEqual(t.rows, [["1", "2"]])
        XCTAssertEqual(t.serialize(), Self.sized)
        XCTAssertEqual(MarkdownTable.withoutWidths(Self.sized), "| a   | b   |\n| --- | --- |\n| 1   | 2   |")
    }

    func testWidthsBelongToTheTableBlock() {
        let page = "Before\n\n" + Self.sized + "\n\nAfter\n"
        let blocks = Markdown.parse(page)
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .table, .paragraph])
        XCTAssertEqual(blocks[1].text, Self.sized)
        XCTAssertEqual(Markdown.serialize(blocks), page)
    }

    func testWidthsFollowTheirColumns() throws {
        var t = try XCTUnwrap(MarkdownTable.parse(Self.sized))
        t.insertColumn(at: 0)
        XCTAssertEqual(t.widths, [nil, 120, nil])
        t.setWidth(2, 5)
        XCTAssertEqual(t.widths, [nil, 120, 40])
        t.removeColumn(1)
        XCTAssertEqual(t.widths, [nil, 40])
        t.setWidth(1, nil)
        XCTAssertFalse(t.serialize().contains("widths"))
    }

    func testOddWidthLines() {
        XCTAssertNil(MarkdownTable.widths(inLine: "<!-- widths: -->"))
        XCTAssertNil(MarkdownTable.widths(inLine: "<!-- widths: 12px -->"))
        XCTAssertNil(MarkdownTable.widths(inLine: "<!-- note -->"))
        XCTAssertEqual(MarkdownTable.widths(inLine: "<!-- widths: 9 99999 -->"), [40, 2000])
        // Too few or too many numbers: the rest is automatic, the extra ones are dropped.
        XCTAssertEqual(MarkdownTable.parse("| a | b |\n|---|---|\n<!-- widths: 90 -->")?.widths, [90, nil])
        XCTAssertEqual(MarkdownTable.parse("| a |\n|---|\n<!-- widths: 90 80 -->")?.widths, [90])
    }

    func testIsTable() {
        XCTAssertTrue(MarkdownTable.isTable(Self.sized))
        XCTAssertFalse(MarkdownTable.isTable("| a |\n| b |"))
        XCTAssertFalse(MarkdownTable.isTable("| a |"))
    }

    func testPDFBlock() {
        let link = "[📄 Paper one.pdf](nsfile://4cd02d65-ee64-49f3-b7ac-b6947011466f)"
        let page = "Intro\n\n" + link + "\n\nSee " + link + " too.\n"
        let blocks = Markdown.parse(page)
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .pdf, .paragraph])
        XCTAssertEqual(Markdown.serialize(blocks), page)
        XCTAssertEqual(FileLink.pdf(inLine: blocks[1].text)?.name, "Paper one.pdf")
        XCTAssertFalse(blocks[1].takesCaret)
        XCTAssertNil(FileLink.pdf(inLine: "[a](https://example.com/x.pdf)"))
        // Text right under it: an ordinary paragraph, so the page's text stays as it was.
        XCTAssertEqual(Markdown.parse(link + "\nmore\n").map(\.kind), [.paragraph])
    }
}
