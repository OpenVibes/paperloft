import XCTest
@testable import NotesSyncCore

final class TableTests: XCTestCase {
    func testParsesHeaderAlignAndRows() throws {
        let t = try XCTUnwrap(MarkdownTable.parse("| # | Name | Total |\n|---|:---|---:|\n| 1 | **Watchkeep** | 18 |\n| 2 | a \\| b | 17 |"))
        XCTAssertEqual(t.header, ["#", "Name", "Total"])
        XCTAssertEqual(t.align, [.none, .left, .right])
        XCTAssertEqual(t.rows, [["1", "**Watchkeep**", "18"], ["2", "a | b", "17"]])
    }

    func testNotATableWithoutDelimiterRow() {
        XCTAssertNil(MarkdownTable.parse("| just | pipes |\n| more | pipes |"))
        XCTAssertNil(MarkdownTable.parse("| one line |"))
    }

    func testPipesInsideCodeDontSplit() throws {
        let t = try XCTUnwrap(MarkdownTable.parse("| cmd |\n| --- |\n| `a | b` |"))
        XCTAssertEqual(t.rows, [["`a | b`"]])
    }

    func testShortRowsArePaddedAndLongRowsWidenTheTable() throws {
        let t = try XCTUnwrap(MarkdownTable.parse("| a | b |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |"))
        XCTAssertEqual(t.columnCount, 3)
        XCTAssertEqual(t.rows, [["1", "", ""], ["1", "2", "3"]])
    }

    func testSerializeIsAlignedAndRoundTrips() throws {
        var t = MarkdownTable(header: ["Name", "Score"], align: [.none, .right], rows: [["Voxdrop", "18"], ["a|b", "7"]])
        let md = t.serialize()
        XCTAssertEqual(md, """
        | Name    | Score |
        | ------- | ----: |
        | Voxdrop | 18    |
        | a\\|b    | 7     |
        """)
        XCTAssertEqual(MarkdownTable.parse(md), t)
        t.setCell(0, 1, "line\nbreak")
        XCTAssertEqual(t.rows[0][1], "line break")
    }

    func testRowAndColumnEdits() {
        var t = MarkdownTable.blank(columns: 2, rows: 1)
        t.insertRow(at: 0)
        t.insertColumn(at: 1)
        t.setAlign(1, .center)
        XCTAssertEqual(t.columnCount, 3)
        XCTAssertEqual(t.rows.count, 2)
        t.removeColumn(0)
        t.removeRow(0)
        XCTAssertEqual(t.columnCount, 2)
        XCTAssertEqual(t.align, [.center, .none])
        XCTAssertEqual(t.rows.count, 1)
        var one = MarkdownTable.blank(columns: 1, rows: 1)
        one.removeColumn(0)
        XCTAssertEqual(one.columnCount, 1, "the last column stays")
    }

    func testUntouchedTableBlockRoundTripsByteForByte() {
        let md = "|a|b|\n|-|-|\n|1|2|\n"
        XCTAssertEqual(Markdown.serialize(Markdown.parse(md)), md)
    }

    func testSlashTableTurnsWordsIntoFirstHeaderCell() throws {
        var blocks = [Block(kind: .paragraph, text: "Scores")]
        _ = BlockOps.convert(&blocks, index: 0, to: .table)
        let t = try XCTUnwrap(MarkdownTable.parse(blocks[0].text))
        XCTAssertEqual(t.header.first, "Scores")
        XCTAssertFalse(blocks[0].takesCaret)
    }
}
