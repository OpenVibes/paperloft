import AppKit
import SwiftUI
import NotesSyncCore

/// A `.table` block shown as a grid (`TableGridView`). Select, highlight and color a cell's text as in a
/// paragraph, or drag across cells to select several. Drag a column's edge in the header to resize it. Tab / Shift-Tab and the arrow keys move
/// between cells, Return goes down a row, Escape stops editing. Edits rewrite the block as canonical
/// Markdown (`MarkdownTable.serialize`).
struct TableBlockView: View {
    let editor: EditorModel
    let block: Block
    let table: MarkdownTable
    /// Width of the text column.
    let width: CGFloat

    @State private var controller: TableController
    @State private var hovering = false

    init(editor: EditorModel, block: Block, table: MarkdownTable, width: CGFloat) {
        self.width = width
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
                // Always in a scroll view, so a column growing past the edge doesn't rebuild the grid.
                ScrollView(.horizontal, showsIndicators: true) {
                    TableGrid(controller: controller, table: table, widths: w, editable: editable)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollDisabled(w.reduce(0, +) <= room)
                .frame(width: min(room, w.reduce(0, +)))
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
        .onHover { hovering = $0 }
        .onAppear { takeEditTarget(editor.tableEditTarget) }
        .onChange(of: editor.tableEditTarget) { _, t in takeEditTarget(t) }
    }

    // MARK: Grid

    /// What the grid may use: the "add column" button sits beside it.
    private var room: CGFloat { max(120, width - (editable ? 30 : 2)) }

    private var widths: [CGFloat] {
        if let draft = controller.draftWidths, draft.count == table.columnCount { return draft }
        if table.widths.contains(where: { $0 != nil }) {
            return table.widths.enumerated().map { c, w in
                w.map { CGFloat($0) } ?? Self.naturalWidth(table, c, size: Self.fontSize, padding: Self.cellPadH, min: Self.minColumn, max: Self.maxColumn)
            }
        }
        return Self.columnWidths(table, size: Self.fontSize, padding: Self.cellPadH, min: Self.minColumn, max: Self.maxColumn, available: room)
    }

    /// The width of a column's widest cell on one line, clamped.
    @MainActor
    static func naturalWidth(_ table: MarkdownTable, _ c: Int, size: CGFloat, padding: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        var w = TableMetrics.lineWidth(table.header[c], header: true, size: size, limit: hi)
        for r in table.rows where w < hi {
            if let box = CellCheckbox.parse(r[c]) {
                w = Swift.max(w, TableMetrics.lineWidth(box.label, header: false, size: size, limit: hi) + checkboxWidth(size) + padding)
            } else {
                w = Swift.max(w, TableMetrics.lineWidth(r[c], header: false, size: size, limit: hi))
            }
        }
        return Swift.min(hi, Swift.max(lo, ceil(w) + padding * 2 + 2))
    }

    /// One width per column: its widest cell on one line, clamped, so long cells wrap. When the table
    /// is wider than `available`, the widest columns give up width first (their text wraps) until it
    /// fits; it only scrolls sideways when every column is already at `lo`.
    @MainActor
    static func columnWidths(_ table: MarkdownTable, size: CGFloat, padding: CGFloat, min lo: CGFloat, max hi: CGFloat, available: CGFloat? = nil) -> [CGFloat] {
        let natural = (0..<table.columnCount).map { naturalWidth(table, $0, size: size, padding: padding, min: lo, max: hi) }
        guard let available, available > 0, natural.reduce(0, +) > available else { return natural }
        // Find the cap c with sum(min(w, c)) == available.
        var low = lo, high = natural.max() ?? hi
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if natural.reduce(0, { $0 + Swift.min($1, mid) }) > available { high = mid } else { low = mid }
        }
        return natural.map { Swift.min($0, Swift.max(lo, floor(low))) }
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
            if controller.hasWidths { Button("Reset Column Widths") { controller.resetWidths() } }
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
