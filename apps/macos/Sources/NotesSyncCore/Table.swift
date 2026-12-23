import Foundation

/// A GFM pipe table, parsed from a `.table` block's text so the editor can show it as a grid.
///
/// The block keeps the raw Markdown: a table the user never touches round-trips byte for byte. Once a
/// cell, row or column is edited, the block's text becomes `serialize()`, the canonical form (cells
/// padded so the columns line up, one space inside each pipe). Cell text is inline Markdown; a `|`
/// inside a cell is stored unescaped here and written as `\|`.
public struct MarkdownTable: Equatable, Sendable {
    public enum Align: String, Sendable, CaseIterable { case none, left, center, right }

    public var header: [String]
    public var align: [Align]
    public var rows: [[String]]
    /// Column widths the user set by dragging, in points; nil = automatic.
    public var widths: [Int?]

    public var columnCount: Int { header.count }

    public init(header: [String], align: [Align]? = nil, rows: [[String]], widths: [Int?]? = nil) {
        let n = max(1, header.count, rows.map(\.count).max() ?? 0)
        self.header = Self.pad(header, n)
        self.align = Self.pad(align ?? [], n, with: .none)
        self.rows = rows.map { Self.pad($0, n) }
        self.widths = Array(Self.pad(widths ?? [], n, with: nil).prefix(n))
    }

    /// An empty table with `columns` columns and `rows` body rows.
    public static func blank(columns: Int = 3, rows: Int = 2) -> MarkdownTable {
        MarkdownTable(header: (1...max(1, columns)).map { "Column \($0)" },
                      rows: Array(repeating: Array(repeating: "", count: max(1, columns)), count: max(1, rows)))
    }

    // MARK: Parsing

    /// Nil when the text isn't a GFM table (no delimiter row under the header), so the editor falls
    /// back to showing the raw text.
    public static func parse(_ text: String) -> MarkdownTable? {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count >= 2, let aligns = delimiter(lines[1]) else { return nil }
        let header = splitRow(lines[0])
        guard !header.isEmpty else { return nil }
        var body = lines.dropFirst(2)
        let widths = body.last.flatMap(widths(inLine:))
        if widths != nil { body.removeLast() }
        return MarkdownTable(header: header, align: aligns, rows: body.map(splitRow), widths: widths)
    }

    /// Whether `parse` would find a table, without reading its rows.
    public static func isTable(_ text: String) -> Bool {
        var lines: [Substring] = []
        for l in text.split(separator: "\n", omittingEmptySubsequences: true) where !l.allSatisfy({ $0 == " " || $0 == "\t" }) {
            lines.append(l)
            if lines.count == 2 { break }
        }
        return lines.count == 2 && delimiter(String(lines[1])) != nil
    }

    // MARK: Column widths (CONTRACT §3)

    public static let widthRange = 40...2000

    /// `<!-- widths: 120 - 340 -->`, the line right under a table: one number (points) or `-` (automatic)
    /// per column. Markdown elsewhere treats it as a comment. Nil for any other line.
    public static func widths(inLine line: String) -> [Int?]? {
        guard line.hasPrefix("<!-- widths:") else { return nil }
        let t = line.trimmingTrailingWhitespace()
        guard t.hasSuffix("-->"), t.count > 15 else { return nil }
        let parts = t.dropFirst(12).dropLast(3).split(separator: " ")
        guard !parts.isEmpty else { return nil }
        var out: [Int?] = []
        for p in parts {
            if p == "-" { out.append(nil); continue }
            guard p.count <= 5, p.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(p) else { return nil }
            out.append(min(max(n, widthRange.lowerBound), widthRange.upperBound))
        }
        return out
    }

    /// The table as other apps should get it: without the widths line.
    public static func withoutWidths(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { widths(inLine: $0) == nil }.joined(separator: "\n")
    }

    public mutating func setWidth(_ col: Int, _ width: Int?) {
        guard widths.indices.contains(col) else { return }
        widths[col] = width.map { min(max($0, Self.widthRange.lowerBound), Self.widthRange.upperBound) }
    }

    private static func delimiter(_ line: String) -> [Align]? {
        let cells = splitRow(line)
        guard !cells.isEmpty else { return nil }
        var out: [Align] = []
        for c in cells {
            let s = c.trimmingCharacters(in: .whitespaces)
            let left = s.hasPrefix(":"), right = s.hasSuffix(":")
            let dashes = s.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            out.append(left && right ? .center : left ? .left : right ? .right : .none)
        }
        return out
    }

    /// Splits `| a | b \| c |` into `["a", "b | c"]`. Pipes inside backtick code spans don't split.
    static func splitRow(_ line: String) -> [String] {
        var s = Substring(line.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|"), !s.hasSuffix("\\|") { s = s.dropLast() }
        var cells: [String] = []
        var cur = ""
        var inCode = 0  // length of the backtick run that opened the current code span
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count, chars[i + 1] == "|" {
                cur.append("|")
                i += 2
                continue
            }
            if ch == "\\", inCode == 0, i + 1 < chars.count, chars[i + 1] == "`" {
                cur.append("\\`")  // a literal backtick: opens nothing
                i += 2
                continue
            }
            if ch == "`" {
                var run = 0
                while i < chars.count, chars[i] == "`" { run += 1; i += 1 }
                cur.append(String(repeating: "`", count: run))
                if inCode == 0 { inCode = run } else if inCode == run { inCode = 0 }
                continue
            }
            if ch == "|", inCode == 0 {
                cells.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            } else {
                cur.append(ch)
            }
            i += 1
        }
        cells.append(cur.trimmingCharacters(in: .whitespaces))
        return cells
    }

    // MARK: Writing

    /// Canonical Markdown: `| a | b |` rows, columns padded to the same width.
    public func serialize() -> String {
        let n = columnCount
        let esc: (String) -> String = {
            Self.escapeLoneBackticks($0.replacingOccurrences(of: "\n", with: " ")).replacingOccurrences(of: "|", with: "\\|")
        }
        let head = header.map(esc)
        let body = rows.map { $0.map(esc) }
        var width = Array(repeating: 3, count: n)
        // Widths count Unicode scalars, like the Android and server serializers, so every client
        // writes the same bytes for the same table.
        func len(_ s: String) -> Int { s.unicodeScalars.count }
        for c in 0..<n {
            width[c] = max(width[c], len(head[c]), body.map { len($0[c]) }.max() ?? 0)
        }
        func line(_ cells: [String]) -> String {
            "| " + (0..<n).map { c in cells[c] + String(repeating: " ", count: width[c] - len(cells[c])) }.joined(separator: " | ") + " |"
        }
        let delim = "| " + (0..<n).map { c -> String in
            let w = width[c]
            switch align[c] {
            case .none: return String(repeating: "-", count: w)
            case .left: return ":" + String(repeating: "-", count: w - 1)
            case .right: return String(repeating: "-", count: w - 1) + ":"
            case .center: return ":" + String(repeating: "-", count: w - 2) + ":"
            }
        }.joined(separator: " | ") + " |"
        var out = [line(head), delim] + body.map(line)
        if widths.contains(where: { $0 != nil }) {
            out.append("<!-- widths: " + widths.map { $0.map(String.init) ?? "-" }.joined(separator: " ") + " -->")
        }
        return out.joined(separator: "\n")
    }

    /// Backticks that open no code span are written as `` \` ``; a bare one would make `splitRow` read
    /// the cells after it as one code span.
    private static func escapeLoneBackticks(_ cell: String) -> String {
        guard cell.contains("`") else { return cell }
        let chars = Array(cell)
        func run(at i: Int) -> Int {
            var n = 0
            while i + n < chars.count, chars[i + n] == "`" { n += 1 }
            return n
        }
        func closing(_ n: Int, from start: Int) -> Int? {
            var j = start
            while j < chars.count {
                let m = run(at: j)
                if m == n { return j }
                j += max(1, m)
            }
            return nil
        }
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "`" {
                out += "\\`"
                i += 2
                continue
            }
            let n = run(at: i)
            if n == 0 {
                out.append(chars[i])
                i += 1
            } else if let end = closing(n, from: i + n) {
                out += String(chars[i..<(end + n)])
                i = end + n
            } else {
                out += String(repeating: "\\`", count: n)
                i += n
            }
        }
        return out
    }

    // MARK: Editing (row -1 is the header row)

    public func cell(_ row: Int, _ col: Int) -> String {
        guard col >= 0, col < columnCount else { return "" }
        if row < 0 { return header[col] }
        return rows.indices.contains(row) ? rows[row][col] : ""
    }

    public mutating func setCell(_ row: Int, _ col: Int, _ text: String) {
        guard col >= 0, col < columnCount else { return }
        let t = text.replacingOccurrences(of: "\n", with: " ")
        if row < 0 { header[col] = t } else if rows.indices.contains(row) { rows[row][col] = t }
    }

    /// The checkbox in a body cell, or nil (the header never has one).
    public func checkbox(_ row: Int, _ col: Int) -> CellCheckbox? {
        row < 0 ? nil : CellCheckbox.parse(cell(row, col))
    }

    /// Ticks or unticks a checkbox cell; other cells stay as they are.
    public mutating func toggleCheckbox(_ row: Int, _ col: Int) {
        guard var box = checkbox(row, col) else { return }
        box.checked.toggle()
        setCell(row, col, box.text)
    }

    /// Puts an unticked checkbox in front of a body cell's text, or takes it away (keeping the label).
    public mutating func setHasCheckbox(_ row: Int, _ col: Int, _ on: Bool) {
        guard row >= 0 else { return }
        let box = checkbox(row, col)
        if on, box == nil {
            setCell(row, col, CellCheckbox(checked: false, label: cell(row, col)).text)
        } else if !on, let box {
            setCell(row, col, box.label)
        }
    }

    public mutating func insertRow(at index: Int) {
        rows.insert(Array(repeating: "", count: columnCount), at: min(max(0, index), rows.count))
    }

    public mutating func removeRow(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    public mutating func insertColumn(at index: Int) {
        let i = min(max(0, index), columnCount)
        header.insert("", at: i)
        align.insert(.none, at: i)
        widths.insert(nil, at: i)
        for r in rows.indices { rows[r].insert("", at: i) }
    }

    public mutating func removeColumn(_ index: Int) {
        guard columnCount > 1, index >= 0, index < columnCount else { return }
        header.remove(at: index)
        align.remove(at: index)
        widths.remove(at: index)
        for r in rows.indices { rows[r].remove(at: index) }
    }

    public mutating func setAlign(_ col: Int, _ a: Align) {
        guard col >= 0, col < columnCount else { return }
        align[col] = a
    }

    // MARK: Pasting

    /// Writes `grid` with its top left corner at (`row`, `col`), adding rows and columns as needed.
    public mutating func paste(_ grid: [[String]], row: Int, col: Int) {
        guard row >= -1, col >= 0, col < columnCount, let widest = grid.map(\.count).max() else { return }
        while columnCount < col + widest { insertColumn(at: columnCount) }
        while rows.count < row + grid.count { insertRow(at: rows.count) }
        for (r, cells) in grid.enumerated() {
            for (c, text) in cells.enumerated() { setCell(row + r, col + c, text) }
        }
    }

    /// Cells copied from a spreadsheet (tabs between cells) or a Markdown table. Nil for ordinary text.
    public static func grid(fromText text: String) -> [[String]]? {
        if let t = parse(text) { return [t.header] + t.rows }
        guard text.contains("\t") else { return nil }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.count > 1, lines.last == "" { lines.removeLast() }
        return lines.map { $0.components(separatedBy: "\t") }
    }

    private static func pad<T>(_ a: [T], _ n: Int, with fill: T) -> [T] {
        a.count >= n ? a : a + Array(repeating: fill, count: n - a.count)
    }

    private static func pad(_ a: [String], _ n: Int) -> [String] { pad(a, n, with: "") }
}

/// A table cell that starts with `[ ]` or `[x]` is a checkbox, with the rest of the cell as its label.
/// Same rule as Android's `CellCheckbox` and CONTRACT §3. Only the label's leading spaces are
/// dropped, so a label being typed keeps its trailing space.
public struct CellCheckbox: Equatable, Sendable {
    public var checked: Bool
    public var label: String

    public init(checked: Bool, label: String) {
        self.checked = checked
        self.label = label
    }

    public static func parse(_ cell: String) -> CellCheckbox? {
        let s = cell.drop(while: { $0 == " " || $0 == "\t" })
        let checked: Bool
        if s.hasPrefix("[ ]") { checked = false } else if s.hasPrefix("[x]") || s.hasPrefix("[X]") { checked = true } else { return nil }
        let rest = s.dropFirst(3)
        if let first = rest.first, first != " ", first != "\t" { return nil }
        return CellCheckbox(checked: checked, label: String(rest.drop(while: { $0 == " " || $0 == "\t" })))
    }

    /// The cell's text: `[x] label`, or just `[ ]` without a label.
    public var text: String { (checked ? "[x]" : "[ ]") + (label.isEmpty ? "" : " " + label) }
}
