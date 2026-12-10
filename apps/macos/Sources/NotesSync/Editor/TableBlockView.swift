import AppKit
import SwiftUI
import NotesSyncCore

/// A `.table` block shown as a grid. Click a cell to edit it; Tab / Shift-Tab and the arrow keys move
/// between cells, Return goes down a row, Escape stops editing. Each finished cell edit is one undo
/// step and rewrites the block as canonical Markdown (`MarkdownTable.serialize`).
struct TableBlockView: View {
    let editor: EditorModel
    let block: Block
    let table: MarkdownTable

    struct CellID: Hashable { var row: Int; var col: Int }

    @State private var editing: CellID?
    @State private var draft = ""
    @FocusState private var focus: CellID?
    @State private var hovering = false
    @State private var available: CGFloat = 0

    static let fontSize: CGFloat = 14.5
    private static let minColumn: CGFloat = 72
    private static let maxColumn: CGFloat = 340
    private static let cellPadH: CGFloat = 11
    private static let cellPadV: CGFloat = 7

    private var editable: Bool { !editor.readOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                let w = widths
                if available <= 0 || w.reduce(0, +) > available - (editable ? 30 : 2) {
                    ScrollView(.horizontal, showsIndicators: true) {
                        grid(w).padding(1)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                } else {
                    grid(w).padding(1)
                }
                if editable {
                    Button { mutate("Add column") { $0.insertColumn(at: $0.columnCount) } } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: Theme.codeBackground)))
                    }
                    .buttonStyle(.plain)
                    .help("Add column")
                    .padding(.top, 6)
                    .opacity(hovering ? 1 : 0)
                }
            }
            if editable {
                HStack(spacing: 10) {
                    addButton("Add row", systemImage: "plus") { mutate("Add row") { $0.insertRow(at: $0.rows.count) } }
                    Spacer()
                    Menu {
                        tableMenu
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Table options")
                }
                .opacity(hovering ? 1 : 0)
            }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { available = g.size.width }
                .onChange(of: g.size.width) { _, w in available = w }
        })
        .onHover { hovering = $0 }
        .onAppear { takeEditTarget(editor.tableEditTarget) }
        .onChange(of: editor.tableEditTarget) { _, t in takeEditTarget(t) }
        .onChange(of: focus) { _, now in
            if now == nil, editing != nil { commit(); editing = nil }
        }
    }

    // MARK: Grid

    private var widths: [CGFloat] {
        Self.columnWidths(table, size: Self.fontSize, padding: Self.cellPadH, min: Self.minColumn, max: Self.maxColumn,
                          available: available > 0 ? available - (editable ? 30 : 2) : nil)
    }

    /// One width per column: its widest cell on one line, clamped, so long cells wrap. When the table
    /// is wider than `available`, the widest columns give up width first (their text wraps) until it
    /// fits; it only scrolls sideways when every column is already at `lo`.
    static func columnWidths(_ table: MarkdownTable, size: CGFloat, padding: CGFloat, min lo: CGFloat, max hi: CGFloat, available: CGFloat? = nil) -> [CGFloat] {
        let natural: [CGFloat] = (0..<table.columnCount).map { c in
            var w = measure(table.header[c], header: true, size: size)
            for r in table.rows { w = Swift.max(w, measure(r[c], header: false, size: size)) }
            return Swift.min(hi, Swift.max(lo, ceil(w) + padding * 2 + 2))
        }
        guard let available, available > 0, natural.reduce(0, +) > available else { return natural }
        // Find the cap c with sum(min(w, c)) == available.
        var low = lo, high = natural.max() ?? hi
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if natural.reduce(0, { $0 + Swift.min($1, mid) }) > available { high = mid } else { low = mid }
        }
        return natural.map { Swift.min($0, Swift.max(lo, floor(low))) }
    }

    private func grid(_ w: [CGFloat]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(0..<table.columnCount, id: \.self) { c in
                    cell(CellID(row: -1, col: c), width: w[c])
                }
            }
            ForEach(table.rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(0..<table.columnCount, id: \.self) { c in
                        cell(CellID(row: r, col: c), width: w[c])
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: Theme.hairline)))
    }

    @ViewBuilder
    private func cell(_ id: CellID, width: CGFloat) -> some View {
        let isHeader = id.row < 0
        let align = table.align[id.col]
        let lastCol = id.col == table.columnCount - 1
        let lastRow = id.row == table.rows.count - 1
        Group {
            if editing == id {
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: Self.fontSize, weight: isHeader ? .semibold : .regular))
                    .multilineTextAlignment(Self.textAlign(align))
                    .focused($focus, equals: id)
                    .onSubmit { move(from: id, dRow: 1, dCol: 0, wrap: false, leaveAtEdge: true) }
                    .onKeyPress(.tab, phases: .down) { press in
                        move(from: id, dRow: 0, dCol: press.modifiers.contains(.shift) ? -1 : 1, wrap: true, leaveAtEdge: false)
                        return .handled
                    }
                    .onKeyPress(.upArrow) { move(from: id, dRow: -1, dCol: 0, wrap: false, leaveAtEdge: false); return .handled }
                    .onKeyPress(.downArrow) { move(from: id, dRow: 1, dCol: 0, wrap: false, leaveAtEdge: true); return .handled }
                    .onKeyPress(.escape) { commit(); editing = nil; focus = nil; return .handled }
            } else {
                Text(Self.rendered(table.cell(id.row, id.col)))
                    .font(.system(size: Self.fontSize, weight: isHeader ? .semibold : .regular))
                    .multilineTextAlignment(Self.textAlign(align))
                    .textSelection(.disabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: Self.frameAlign(align))
            }
        }
        .padding(.horizontal, Self.cellPadH)
        .padding(.vertical, Self.cellPadV)
        .frame(width: width, alignment: Self.frameAlign(align))
        .frame(maxHeight: .infinity, alignment: .top)
        .background(isHeader ? Color(nsColor: Theme.codeBackground) : Color.clear)
        .background(editing == id ? Theme.accent.opacity(0.08) : Color.clear)
        .overlay(alignment: .trailing) { if !lastCol { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(width: 1) } }
        .overlay(alignment: .bottom) { if !lastRow { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(height: 1) } }
        .contentShape(Rectangle())
        .onTapGesture { begin(id) }
        .contextMenu { cellMenu(id) }
    }

    private func addButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(title)
    }

    // MARK: Menus

    @ViewBuilder
    private func cellMenu(_ id: CellID) -> some View {
        if editable {
            if id.row >= 0 {
                Button("Insert row above") { mutate("Insert row") { $0.insertRow(at: id.row) } }
            }
            Button("Insert row below") { mutate("Insert row") { $0.insertRow(at: id.row + 1) } }
            if id.row >= 0 {
                Button("Delete row", role: .destructive) { mutate("Delete row") { $0.removeRow(id.row) } }
            }
            Divider()
            Button("Insert column left") { mutate("Insert column") { $0.insertColumn(at: id.col) } }
            Button("Insert column right") { mutate("Insert column") { $0.insertColumn(at: id.col + 1) } }
            if table.columnCount > 1 {
                Button("Delete column", role: .destructive) { mutate("Delete column") { $0.removeColumn(id.col) } }
            }
            Menu("Align column") {
                ForEach(MarkdownTable.Align.allCases, id: \.self) { a in
                    Button(a == .none ? "Default" : a.rawValue.capitalized) { mutate("Align column") { $0.setAlign(id.col, a) } }
                }
            }
            Divider()
        }
        tableMenu
    }

    @ViewBuilder
    private var tableMenu: some View {
        Button("Copy as Markdown") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(block.text, forType: .string)
        }
        if editable {
            Button("Edit as Markdown") { commit(); editing = nil; editor.toggleRawTable(block.id) }
            Button("Delete table", role: .destructive) { editor.deleteBlock(block.id) }
        }
    }

    // MARK: Editing

    private func takeEditTarget(_ t: TableCellTarget?) {
        guard let t, t.blockID == block.id else { return }
        editor.tableEditTarget = nil
        begin(CellID(row: t.row, col: t.col))
    }

    private func begin(_ id: CellID) {
        guard editable else { return }
        if editing != nil, editing != id { commit() }
        draft = table.cell(id.row, id.col)
        editing = id
        DispatchQueue.main.async { focus = id }
    }

    private func commit() {
        guard let e = editing, editable else { return }
        var t = table
        guard t.cell(e.row, e.col) != draft else { return }
        t.setCell(e.row, e.col, draft)
        editor.setTable(block.id, t, undoName: "Edit cell")
    }

    private func mutate(_ name: String, _ change: (inout MarkdownTable) -> Void) {
        commit()
        editing = nil
        var t = MarkdownTable.parse(editor.blocks.first { $0.id == block.id }?.text ?? block.text) ?? table
        change(&t)
        editor.setTable(block.id, t, undoName: name)
    }

    /// Moves the editing cell. Rows run from -1 (header) to `rows.count - 1`.
    private func move(from id: CellID, dRow: Int, dCol: Int, wrap: Bool, leaveAtEdge: Bool) {
        commit()
        var t = MarkdownTable.parse(editor.blocks.first { $0.id == block.id }?.text ?? block.text) ?? table
        var r = id.row, c = id.col + dCol
        if wrap {
            if c >= t.columnCount { c = 0; r += 1 }
            if c < 0 { c = t.columnCount - 1; r -= 1 }
        } else {
            c = min(max(0, c), t.columnCount - 1)
        }
        r += dRow
        if r < -1 {
            editing = nil
            focus = nil
            return
        }
        if r >= t.rows.count {
            if wrap {
                // Tab out of the last cell adds a row, like most table editors.
                t.insertRow(at: t.rows.count)
                editor.setTable(block.id, t, undoName: "Add row")
            } else if leaveAtEdge {
                editing = nil
                focus = nil
                editor.leaveTable(block.id)
                return
            } else {
                r = t.rows.count - 1
            }
        }
        let next = CellID(row: r, col: c)
        draft = t.cell(r, c)
        editing = next
        DispatchQueue.main.async { focus = next }
    }

    // MARK: Helpers

    static func rendered(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let cleaned = s.replacingOccurrences(of: "==", with: "")
        return (try? AttributedString(markdown: cleaned, options: opts)) ?? AttributedString(s)
    }

    static func measure(_ s: String, header: Bool, size: CGFloat = fontSize) -> CGFloat {
        let plain = String(rendered(s).characters)
        let font = NSFont.systemFont(ofSize: size, weight: header ? .semibold : .regular)
        return (plain as NSString).size(withAttributes: [.font: font]).width
    }

    static func textAlign(_ a: MarkdownTable.Align) -> TextAlignment {
        switch a {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }

    static func frameAlign(_ a: MarkdownTable.Align) -> Alignment {
        switch a {
        case .center: return .top
        case .right: return .topTrailing
        default: return .topLeading
        }
    }
}
