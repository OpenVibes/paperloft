import AppKit
import SwiftUI
import NotesSyncCore

/// A `.table` block shown as a grid. Every cell is a text view: select, highlight and color its text as
/// in a paragraph, or drag across cells to select several. Tab / Shift-Tab and the arrow keys move
/// between cells, Return goes down a row, Escape stops editing. Edits rewrite the block as canonical
/// Markdown (`MarkdownTable.serialize`).
struct TableBlockView: View {
    let editor: EditorModel
    let block: Block
    let table: MarkdownTable

    @State private var controller: TableController
    @State private var hovering = false
    @State private var available: CGFloat = 0

    init(editor: EditorModel, block: Block, table: MarkdownTable) {
        self.editor = editor
        self.block = block
        self.table = table
        _controller = State(initialValue: TableController(editor: editor, blockID: block.id))
    }

    static let fontSize: CGFloat = 14.5
    static let cellPadH: CGFloat = 11
    static let cellPadV: CGFloat = 7
    private static let minColumn: CGFloat = 72
    private static let maxColumn: CGFloat = 340

    private var editable: Bool { !editor.readOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                let w = widths
                if available <= 0 {
                    // One frame, until the width is known: building the cells twice is slow.
                    Color.clear.frame(height: CGFloat(table.rows.count + 1) * 32)
                } else if w.reduce(0, +) > available - (editable ? 30 : 2) {
                    ScrollView(.horizontal, showsIndicators: true) {
                        grid(w).padding(1)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                } else {
                    grid(w).padding(1)
                }
                if editable {
                    Button { controller.mutate("Add Column") { $0.insertColumn(at: $0.columnCount) } } label: {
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
                    addButton("Add row", systemImage: "plus") { controller.mutate("Add Row") { $0.insertRow(at: $0.rows.count) } }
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
    }

    // MARK: Grid

    private var widths: [CGFloat] {
        Self.columnWidths(table, size: Self.fontSize, padding: Self.cellPadH, min: Self.minColumn, max: Self.maxColumn,
                          available: available > 0 ? available - (editable ? 30 : 2) : nil)
    }

    /// One width per column: its widest cell on one line, clamped, so long cells wrap. When the table
    /// is wider than `available`, the widest columns give up width first (their text wraps) until it
    /// fits; it only scrolls sideways when every column is already at `lo`.
    @MainActor
    static func columnWidths(_ table: MarkdownTable, size: CGFloat, padding: CGFloat, min lo: CGFloat, max hi: CGFloat, available: CGFloat? = nil) -> [CGFloat] {
        let natural: [CGFloat] = (0..<table.columnCount).map { c in
            var w = measure(table.header[c], header: true, size: size)
            for r in table.rows {
                if let box = CellCheckbox.parse(r[c]) {
                    w = Swift.max(w, measure(box.label, header: false, size: size) + checkboxWidth(size) + padding)
                } else {
                    w = Swift.max(w, measure(r[c], header: false, size: size))
                }
            }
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

    private func cell(_ id: CellID, width: CGFloat) -> some View {
        TableCellView(
            controller: controller, id: id, text: table.cell(id.row, id.col), align: table.align[id.col], width: width,
            lastCol: id.col == table.columnCount - 1, lastRow: id.row == table.rows.count - 1, editable: editable)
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
    private var tableMenu: some View {
        Button("Copy as Markdown") { controller.copyTable() }
        if editable {
            Button("Edit as Markdown") { controller.endEditing(); editor.toggleRawTable(block.id) }
            Button("Delete table", role: .destructive) { editor.deleteBlock(block.id) }
        }
    }

    private func takeEditTarget(_ t: TableCellTarget?) {
        guard let t, t.blockID == block.id else { return }
        editor.tableEditTarget = nil
        controller.focus(CellID(row: t.row, col: t.col))
    }

    // MARK: Helpers

    static func attributes(header: Bool, align: MarkdownTable.Align = .none, size: CGFloat = fontSize) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = nsAlign(align)
        p.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: size, weight: header ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
    }

    /// The checkbox in front of a checkbox cell's label.
    static func checkboxWidth(_ size: CGFloat = fontSize) -> CGFloat { ceil(size * 1.15) }

    /// A checkbox cell's box: tappable when the table is editable.
    @ViewBuilder
    static func checkboxImage(_ checked: Bool, size: CGFloat = fontSize) -> some View {
        Image(systemName: checked ? "checkmark.square.fill" : "square")
            .font(.system(size: size * 1.05))
            .foregroundStyle(checked ? Theme.accent : Color.secondary)
            .frame(width: checkboxWidth(size), height: ceil(size * 1.25))
            .contentShape(Rectangle())
    }

    private static let measured = NSCache<NSString, NSNumber>()

    /// Width of the cell's text on one line.
    @MainActor
    static func measure(_ s: String, header: Bool, size: CGFloat = fontSize) -> CGFloat {
        let key = "\(header) \(size) \(s)" as NSString
        if let w = measured.object(forKey: key) { return CGFloat(w.doubleValue) }
        let text = NSTextStorage(string: s, attributes: attributes(header: header, size: size))
        for span in InlineMarkdown.spans(in: s) { BlockStyle.apply(span, to: text, hideMarkers: true) }
        let w = text.size().width
        measured.setObject(NSNumber(value: Double(w)), forKey: key)
        return w
    }

    static func nsAlign(_ a: MarkdownTable.Align) -> NSTextAlignment {
        switch a {
        case .center: return .center
        case .right: return .right
        default: return .natural
        }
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

/// One cell: its text, the lines of the grid, and a tint while it holds the caret or is selected.
private struct TableCellView: View {
    let controller: TableController
    let id: CellID
    let text: String
    let align: MarkdownTable.Align
    let width: CGFloat
    let lastCol: Bool
    let lastRow: Bool
    let editable: Bool

    private var tint: Color {
        if controller.range?.contains(id) == true { return Theme.accent.opacity(0.28) }
        return editable && controller.active == id ? Theme.accent.opacity(0.08) : .clear
    }

    private var box: CellCheckbox? { id.row < 0 ? nil : CellCheckbox.parse(text) }

    var body: some View {
        let box = box
        // The text view stays in the same place in this stack, so typing `[ ]` into a cell turns it
        // into a checkbox without taking the caret away.
        HStack(alignment: .top, spacing: 0) {
            if let box {
                Button { controller.toggleCheckbox(id) } label: { TableBlockView.checkboxImage(box.checked) }
                    .buttonStyle(.plain)
                    .disabled(!editable)
                    .padding(.leading, TableBlockView.cellPadH)
                    .padding(.top, TableBlockView.cellPadV)
                    .help(box.checked ? "Mark as not done" : "Mark as done")
                    .accessibilityLabel(box.checked ? "Checked" : "Not checked")
            }
            TableCellText(controller: controller, id: id, text: box?.label ?? text, marker: box.map { $0.checked ? "[x]" : "[ ]" },
                          align: align, editable: editable)
        }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(tint)
            .background(id.row < 0 ? Color(nsColor: Theme.codeBackground) : .clear)
            .overlay(alignment: .trailing) { if !lastCol { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(width: 1) } }
            .overlay(alignment: .bottom) { if !lastRow { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(height: 1) } }
    }
}
