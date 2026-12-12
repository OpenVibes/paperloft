import XCTest
@testable import NotesSyncCore

/// What the grid needs to select, format, copy and paste cells.
final class TableSelectionTests: XCTestCase {
    // MARK: Highlighting whole cells

    func testHighlightWholeCell() {
        XCTAssertEqual(InlineFormat.highlighted("Watchkeep", on: true), "==Watchkeep==")
        XCTAssertEqual(InlineFormat.highlighted("==Watchkeep==", on: false), "Watchkeep")
        XCTAssertEqual(InlineFormat.highlighted("", on: true), "")
    }

    func testHighlightReplacesPartialHighlights() {
        XCTAssertEqual(InlineFormat.highlighted("a ==b== c", on: true), "==a b c==")
        XCTAssertEqual(InlineFormat.highlighted("[a]{.bg-red} ==b==", on: false), "a b")
    }

    func testHighlightKeepsTextColorBoldAndIcons() {
        XCTAssertEqual(InlineFormat.highlighted("[a]{.red .bg-blue}", on: false), "[a]{.red}")
        XCTAssertEqual(InlineFormat.highlighted("**a**", on: true), "==**a**==")
        XCTAssertEqual(InlineFormat.highlighted("✅ Voice → 👩‍👩‍👧", on: true), "==✅ Voice → 👩‍👩‍👧==")
        XCTAssertEqual(InlineFormat.highlighted("==✅ Voice → 👩‍👩‍👧==", on: false), "✅ Voice → 👩‍👩‍👧")
    }

    func testColorWholeCell() {
        XCTAssertEqual(InlineFormat.colored("a", .red, background: false), "[a]{.red}")
        XCTAssertEqual(InlineFormat.colored("[a]{.red}", .blue, background: true), "[a]{.red .bg-blue}")
        XCTAssertEqual(InlineFormat.colored("[==a==]{.red}", nil, background: false), "==a==")
        XCTAssertEqual(InlineFormat.colored("x [a]{.red}", .green, background: false), "[x a]{.green}")
    }

    func testStyleWholeCell() {
        XCTAssertEqual(InlineFormat.styled("a", .bold, on: true), "**a**")
        XCTAssertEqual(InlineFormat.styled("a **b**", .bold, on: true), "**a b**")
        XCTAssertEqual(InlineFormat.styled("***a***", .bold, on: false), "*a*")
        XCTAssertEqual(InlineFormat.styled("a`b", .code, on: true), "a`b", "a backtick inside can't be wrapped")
    }

    func testIsFullyHighlighted() {
        XCTAssertTrue(InlineFormat.isHighlighted("==a==  "))
        XCTAssertTrue(InlineFormat.isHighlighted("**==a==**"))
        XCTAssertFalse(InlineFormat.isHighlighted("a ==b=="))
        XCTAssertFalse(InlineFormat.isHighlighted(""))
        XCTAssertTrue(InlineFormat.isStyled("***a***", .bold))
        XCTAssertFalse(InlineFormat.isStyled("*a*", .bold))
    }

    func testPlainTextDropsMarkers() {
        XCTAssertEqual(InlineMarkdown.plainText("**a** ==b== [c](https://x.y) [d]{.red} `e` → ✅"), "a b c d e → ✅")
    }

    // MARK: Pasting cells

    func testPasteGridGrowsTheTable() {
        var t = MarkdownTable(header: ["A", "B"], rows: [["1", "2"]])
        t.paste([["x", "y"], ["z", "w"]], row: 0, col: 1)
        XCTAssertEqual(t.columnCount, 3)
        XCTAssertEqual(t.header, ["A", "B", ""])
        XCTAssertEqual(t.rows, [["1", "x", "y"], ["", "z", "w"]])
    }

    func testPasteOnTheHeaderRow() {
        var t = MarkdownTable(header: ["A"], rows: [["1"]])
        t.paste([["H"], ["2"]], row: -1, col: 0)
        XCTAssertEqual(t, MarkdownTable(header: ["H"], rows: [["2"]]))
    }

    func testGridFromClipboardText() {
        XCTAssertEqual(MarkdownTable.grid(fromText: "a\tb\r\nc\td\n"), [["a", "b"], ["c", "d"]])
        XCTAssertEqual(MarkdownTable.grid(fromText: "a\tb"), [["a", "b"]])
        XCTAssertEqual(MarkdownTable.grid(fromText: "| a | b |\n| --- | --- |\n| 1 | 2 |"), [["a", "b"], ["1", "2"]])
        XCTAssertNil(MarkdownTable.grid(fromText: "just words\n"))
    }

    // MARK: A lone backtick must not swallow the cells after it

    func testLoneBackticksSurviveSaving() throws {
        for cells in [["`", "b", "c"], ["a`", "`b`", "c"], ["`a", "b`", "c"], ["``", "`", "```x"], ["\\`", "`", "x"]] {
            let t = MarkdownTable(header: ["A", "B", "C"], rows: [cells])
            let back = try XCTUnwrap(MarkdownTable.parse(t.serialize()))
            XCTAssertEqual(back.columnCount, 3, "\(cells)")
            XCTAssertEqual(back.rows[0].map { $0.replacingOccurrences(of: "\\", with: "") }, cells.map { $0.replacingOccurrences(of: "\\", with: "") }, "\(cells)")
            XCTAssertEqual(MarkdownTable.parse(back.serialize()), back, "stable after the first save: \(cells)")
        }
    }

    func testOrdinaryCodeIsWrittenAsBefore() {
        XCTAssertTrue(MarkdownTable(header: ["A"], rows: [["`x` and ``y`z``"]]).serialize().contains("| `x` and ``y`z`` |"))
    }
}
