import AppKit
import SwiftUI
import NotesSyncCore

struct CellID: Hashable {
    /// -1 is the header row.
    var row: Int
    var col: Int
}

/// A block of selected cells, from the one the drag started in to the one it is over.
struct CellRange: Equatable {
    var anchor: CellID
    var head: CellID

    var rows: ClosedRange<Int> { min(anchor.row, head.row)...max(anchor.row, head.row) }
    var cols: ClosedRange<Int> { min(anchor.col, head.col)...max(anchor.col, head.col) }
    func contains(_ c: CellID) -> Bool { rows.contains(c.row) && cols.contains(c.col) }
    var cells: [CellID] { rows.flatMap { r in cols.map { CellID(row: r, col: $0) } } }
}

/// The caret and the selection of one table: which cell has the caret, and which cells are selected
/// when the selection spans more than one.
@MainActor
@Observable
final class TableController {
    private(set) var active: CellID?
    /// More than one cell, or nil.
    private(set) var range: CellRange? {
        didSet { if (range == nil) != (oldValue == nil), let a = (range ?? oldValue)?.anchor { view(a)?.restyle() } }
    }

    @ObservationIgnored weak var editor: EditorModel?
    @ObservationIgnored let blockID: UUID
    @ObservationIgnored private var views: [CellID: WeakCell] = [:]
    /// A cell that gets the caret as soon as it exists (a row that was just added).
    @ObservationIgnored private var pending: CellID?
    /// The cell that lost the caret, and the event that took it (so ⇧-click knows where to start).
    @ObservationIgnored private var left: (cell: CellID, event: NSEvent?)?

    private struct WeakCell { weak var view: TableCellNSTextView? }

    init(editor: EditorModel, blockID: UUID) {
        self.editor = editor
        self.blockID = blockID
    }

    var table: MarkdownTable? { editor?.table(blockID) }
    var editable: Bool { editor?.readOnly == false }

    // MARK: Cells

    func register(_ view: TableCellNSTextView) {
        for (id, v) in views where v.view === view && id != view.cell { views[id] = nil }
        views[view.cell] = WeakCell(view: view)
    }

    func unregister(_ view: TableCellNSTextView) {
        if views[view.cell]?.view === view { views[view.cell] = nil }
    }

    func view(_ id: CellID) -> TableCellNSTextView? { views[id]?.view }

    /// The cell at a point in the window, or the one nearest to it.
    func cell(nearest p: NSPoint) -> CellID? {
        var best: (CellID, CGFloat)?
        for (id, w) in views {
            guard let v = w.view, v.window != nil else { continue }
            let r = v.convert(v.bounds, to: nil)
            let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
            let d = dx * dx + dy * dy
            if best == nil || d < best!.1 { best = (id, d) }
        }
        return best?.0
    }

    // MARK: Caret

    func focus(_ id: CellID) {
        range = nil
        guard let v = view(id), let window = v.window else { pending = id; return }
        pending = nil
        window.makeFirstResponder(v)
        v.setSelectedRange(NSRange(location: (v.string as NSString).length, length: 0))
        v.scrollToVisible(v.bounds)
    }

    func didAppear(_ view: TableCellNSTextView) {
        guard pending == view.cell else { return }
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.pending == view.cell else { return }
            self.focus(view.cell)
        }
    }

    func didFocus(_ id: CellID) { active = id }

    func didBlur(_ id: CellID) {
        left = (id, NSApp.currentEvent)
        if active == id { active = nil }
        range = nil
        editor?.endCellEdit()
    }

    /// The cell the caret was in until this very click.
    func cellLeft(by event: NSEvent) -> CellID? { left?.event === event ? left?.cell : nil }

    func endEditing() {
        range = nil
        if let active, let v = view(active) { v.window?.makeFirstResponder(nil) }
    }

    /// Moves the caret to another cell. Tab wraps to the next row and adds one after the last.
    func move(from id: CellID, dRow: Int, dCol: Int, wrap: Bool = false, leaveAtEdge: Bool = false) {
        guard var t = table else { return }
        var r = id.row + dRow, c = id.col + dCol
        if wrap {
            if c >= t.columnCount { c = 0; r += 1 }
            if c < 0 { c = t.columnCount - 1; r -= 1 }
        } else {
            c = min(max(0, c), t.columnCount - 1)
        }
        if r < -1 {
            if leaveAtEdge { _ = editor?.moveFocus(from: blockID, .up, x: view(id)?.caretWindowX) }
            return
        }
        if r >= t.rows.count {
            if wrap {
                guard editable else { return }
                t.insertRow(at: t.rows.count)
                editor?.setTable(blockID, t, undoName: "Add Row")
            } else if leaveAtEdge {
                editor?.leaveTable(blockID)
                return
            } else {
                r = t.rows.count - 1
            }
        }
        focus(CellID(row: r, col: c))
    }

    // MARK: Selection

    /// Selects from `anchor` to `head`. The caret stays in `anchor`, so the keyboard still goes there.
    func select(from anchor: CellID, to head: CellID) {
        guard anchor != head, let v = view(anchor) else { range = nil; return }
        if v.window?.firstResponder !== v { v.window?.makeFirstResponder(v) }
        let at = v.selectedRange().location
        if v.selectedRange().length > 0 { v.setSelectedRange(NSRange(location: at, length: 0)) }
        range = CellRange(anchor: anchor, head: head)
    }

    func selectRow(_ r: Int) { selectBox(CellID(row: r, col: 0), CellID(row: r, col: (table?.columnCount ?? 1) - 1)) }
    func selectColumn(_ c: Int) { selectBox(CellID(row: -1, col: c), CellID(row: (table?.rows.count ?? 0) - 1, col: c)) }
    func selectAll() {
        guard let t = table else { return }
        selectBox(CellID(row: -1, col: 0), CellID(row: t.rows.count - 1, col: t.columnCount - 1))
    }

    private func selectBox(_ a: CellID, _ b: CellID) {
        if a == b, let v = view(a) {
            focus(a)
            v.setSelectedRange(NSRange(location: 0, length: (v.string as NSString).length))
        } else {
            select(from: a, to: b)
            showFormatBar()
        }
    }

    func clearRange() {
        guard range != nil else { return }
        range = nil
        editor?.formatBar.hide()
    }

    func extendRange(dRow: Int, dCol: Int) {
        guard let t = table, let r = range else { return }
        let head = CellID(row: min(max(-1, r.head.row + dRow), t.rows.count - 1),
                          col: min(max(0, r.head.col + dCol), t.columnCount - 1))
        if head == r.anchor { clearRange() } else { range = CellRange(anchor: r.anchor, head: head) }
    }

    /// Shows the format bar over the selected text or cells, or hides it when nothing is selected.
    func showFormatBar() {
        guard let editor else { return }
        let target = range.flatMap { view($0.anchor) } ?? active.flatMap { view($0) }
        if editable, let target, range != nil || target.selectedRange().length > 0 {
            editor.formatBar.show(for: target)
        } else {
            editor.formatBar.hide()
        }
    }

    /// Where the selected cells are on screen.
    func rangeScreenRect() -> NSRect? {
        guard let range else { return nil }
        var out = NSRect.null
        for id in range.cells {
            guard let v = view(id), let w = v.window else { continue }
            out = out.union(w.convertToScreen(v.convert(v.bounds, to: nil)))
        }
        return out.isNull ? nil : out
    }

    // MARK: Changing the selected cells

    /// Changes the text of every selected cell; a checkbox cell's change goes to its label, so bold or a
    /// color never swallows the box. `keepCheckbox: false` changes the whole cell.
    private func change(_ name: String, keepCheckbox: Bool = true, _ edit: (String) -> String) {
        guard let range, editable, var t = table else { return }
        for id in range.cells {
            if keepCheckbox, var box = t.checkbox(id.row, id.col) {
                box.label = edit(box.label)
                t.setCell(id.row, id.col, box.text)
            } else {
                t.setCell(id.row, id.col, edit(t.cell(id.row, id.col)))
            }
        }
        editor?.setTable(blockID, t, undoName: name)
    }

    /// The selected cells with something in them.
    private var selectedTexts: [String] {
        guard let range, let t = table else { return [] }
        return range.cells.map { t.checkbox($0.row, $0.col)?.label ?? t.cell($0.row, $0.col) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    func clearCells() { change("Clear Cells", keepCheckbox: false) { _ in "" } }

    // MARK: Checkboxes

    func toggleCheckbox(_ id: CellID) {
        guard editable, table?.checkbox(id.row, id.col) != nil else { return }
        mutate("Check") { $0.toggleCheckbox(id.row, id.col) }
    }

    /// The body cells the checkbox menu item acts on: the selected cells, or the one clicked.
    private func checkboxTargets(_ id: CellID) -> [CellID] {
        (range?.cells ?? [id]).filter { $0.row >= 0 }
    }

    /// Adds a checkbox to each target cell, or takes them all away when every one already has one.
    func toggleHasCheckbox(_ id: CellID) {
        let cells = checkboxTargets(id)
        guard !cells.isEmpty, let t = table else { return }
        let on = !cells.allSatisfy { t.checkbox($0.row, $0.col) != nil }
        mutate(on ? "Add Checkbox" : "Remove Checkbox") { t in for c in cells { t.setHasCheckbox(c.row, c.col, on) } }
    }

    /// Puts a checkbox in every body cell of the column (a to-do column), or takes them all away when
    /// every cell already has one.
    func checkboxColumn(_ col: Int) {
        guard let t = table, !t.rows.isEmpty else { return }
        let on = !t.rows.indices.allSatisfy { t.checkbox($0, col) != nil }
        mutate(on ? "Checkbox Column" : "Remove Checkboxes") { t in
            for r in t.rows.indices { t.setHasCheckbox(r, col, on) }
        }
    }

    func toggleHighlight() {
        let on = !selectedTexts.allSatisfy(InlineFormat.isHighlighted)
        change("Highlight") { InlineFormat.highlighted($0, on: on) }
    }

    func toggle(_ style: InlineStyle) {
        guard style != .link else { NSSound.beep(); return }
        let on = !selectedTexts.allSatisfy { InlineFormat.isStyled($0, style) }
        change("Format") { InlineFormat.styled($0, style, on: on) }
    }

    func applyColor(_ color: NoteColor?, background: Bool) {
        change("Color") { InlineFormat.colored($0, color, background: background) }
    }

    func copyCells() {
        guard let range, let t = table else { return }
        CopiedCells(
            header: range.cols.map { t.cell(-1, $0) },
            rows: range.rows.filter { $0 >= 0 }.map { r in range.cols.map { t.cell(r, $0) } },
            includesHeader: range.rows.contains(-1)
        ).write()
    }

    /// Cells on the clipboard go into this cell and the ones after it. False when it holds ordinary text.
    func pasteCells(at id: CellID) -> Bool {
        guard editable, var t = table else { return false }
        let grid: [[String]]
        if let copied = CopiedCells.fromPasteboard() {
            grid = copied.grid
        } else if let s = NSPasteboard.general.string(forType: .string), let g = MarkdownTable.grid(fromText: s) {
            grid = g
        } else {
            return false
        }
        let start = range.map { CellID(row: $0.rows.lowerBound, col: $0.cols.lowerBound) } ?? id
        clearRange()
        t.paste(grid, row: start.row, col: start.col)
        editor?.setTable(blockID, t, undoName: "Paste")
        return true
    }

    func mutate(_ name: String, _ edit: (inout MarkdownTable) -> Void) {
        guard editable, var t = table else { return }
        clearRange()
        edit(&t)
        editor?.setTable(blockID, t, undoName: name)
    }

    // MARK: Right-click menu

    func menu(for id: CellID) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        func add(_ title: String, to menu: NSMenu? = nil, _ action: @escaping @MainActor () -> Void) { (menu ?? m).addItem(ClosureMenuItem(title, action)) }
        func submenu(_ title: String, _ fill: (NSMenu) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            fill(sub)
            item.submenu = sub
            m.addItem(item)
        }
        let target = view(range?.anchor ?? id)
        let hasSelection = range != nil || (target?.selectedRange().length ?? 0) > 0
        if hasSelection {
            if editable { add("Cut") { target?.cut(nil) } }
            add("Copy") { target?.copy(nil) }
        }
        if editable { add("Paste") { target?.paste(nil) } }
        if editable, hasSelection {
            m.addItem(.separator())
            add("Highlight") { target?.toggleHighlight(nil) }
            for background in [false, true] {
                submenu(background ? "Background Color" : "Text Color") { sub in
                    for c in NoteColor.allCases { add(c.title, to: sub) { target?.applyColor(c, background: background) } }
                    sub.addItem(.separator())
                    add(background ? "None" : "Default", to: sub) { target?.applyColor(nil, background: background) }
                }
            }
        }
        if m.items.count > 0 { m.addItem(.separator()) }
        add("Select Row") { self.selectRow(id.row) }
        add("Select Column") { self.selectColumn(id.col) }
        add("Select Table") { self.selectAll() }
        if editable {
            m.addItem(.separator())
            if id.row >= 0 { add("Insert Row Above") { self.mutate("Insert Row") { $0.insertRow(at: id.row) } } }
            add("Insert Row Below") { self.mutate("Insert Row") { $0.insertRow(at: id.row + 1) } }
            if id.row >= 0 { add("Delete Row") { self.mutate("Delete Row") { $0.removeRow(id.row) } } }
            m.addItem(.separator())
            add("Insert Column Left") { self.mutate("Insert Column") { $0.insertColumn(at: id.col) } }
            add("Insert Column Right") { self.mutate("Insert Column") { $0.insertColumn(at: id.col + 1) } }
            if (table?.columnCount ?? 1) > 1 { add("Delete Column") { self.mutate("Delete Column") { $0.removeColumn(id.col) } } }
            if !checkboxTargets(id).isEmpty, let t = table {
                let cells = checkboxTargets(id)
                let all = cells.allSatisfy { t.checkbox($0.row, $0.col) != nil }
                add(all ? (cells.count > 1 ? "Remove Checkboxes" : "Remove Checkbox") : (cells.count > 1 ? "Add Checkboxes" : "Add Checkbox")) {
                    self.toggleHasCheckbox(id)
                }
            }
            if let t = table, !t.rows.isEmpty {
                let all = t.rows.indices.allSatisfy { t.checkbox($0, id.col) != nil }
                add(all ? "Remove Checkbox Column" : "Make Checkbox Column") { self.checkboxColumn(id.col) }
            }
            submenu("Align Column") { sub in
                for a in MarkdownTable.Align.allCases {
                    add(a == .none ? "Default" : a.rawValue.capitalized, to: sub) { self.mutate("Align Column") { $0.setAlign(id.col, a) } }
                }
            }
        }
        m.addItem(.separator())
        add("Copy Table as Markdown") { self.copyTable() }
        if editable {
            add("Edit as Markdown") { self.endEditing(); self.editor?.toggleRawTable(self.blockID) }
            add("Delete Table") { self.editor?.deleteBlock(self.blockID) }
        }
        return m
    }

    func copyTable() {
        guard let editor, let i = editor.index(of: blockID) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(editor.blocks[i].text, forType: .string)
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() {
        let run = run
        MainActor.assumeIsolated { run() }
    }
}

/// Cells on the clipboard: tab-separated text and an HTML table for other apps, and our own form,
/// which keeps bold, colors and links.
struct CopiedCells: Codable {
    var header: [String]
    var rows: [[String]]
    /// Was the header row part of the selection?
    var includesHeader: Bool

    static let type = NSPasteboard.PasteboardType("com.openvibes.paperloft.cells")

    var grid: [[String]] { (includesHeader ? [header] : []) + rows }
    /// As a table of its own (pasted into a page).
    var table: MarkdownTable { MarkdownTable(header: header, rows: rows) }

    @MainActor
    static func fromPasteboard() -> CopiedCells? {
        NSPasteboard.general.data(forType: type).flatMap { try? JSONDecoder().decode(CopiedCells.self, from: $0) }
    }

    @MainActor
    func write() {
        let plain = grid.map { $0.map(InlineMarkdown.plainText) }
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let html = plain.enumerated().map { r, cells in
            let tag = includesHeader && r == 0 ? "th" : "td"
            return "<tr>" + cells.map { "<\(tag)>\(esc($0))</\(tag)>" }.joined() + "</tr>"
        }.joined()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(plain.map { $0.joined(separator: "\t") }.joined(separator: "\n"), forType: .string)
        pb.setString("<meta charset=\"utf-8\"><table>\(html)</table>", forType: .html)
        if let data = try? JSONEncoder().encode(self) { pb.setData(data, forType: Self.type) }
    }
}

// MARK: - The text view of one cell

/// A cell's text: the same text view as a paragraph (selecting, highlighting, colors, links), plus
/// what a grid needs. Dragging into another cell selects cells.
final class TableCellNSTextView: BlockNSTextView {
    weak var controller: TableController?
    var cell = CellID(row: 0, col: 0)
    var align: MarkdownTable.Align = .none
    /// `[ ]` or `[x]` when the cell is a checkbox: the view holds only the label, and edits put this back in front.
    var marker: String?

    /// The whole cell's text for what the view holds.
    var cellText: String {
        guard let marker else { return string }
        return string.isEmpty ? marker : marker + " " + string
    }

    static func makeCell() -> TableCellNSTextView {
        let tv = withTextContainer { TableCellNSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 32), textContainer: $0) }
        tv.allowsUndo = false
        tv.isContinuousSpellCheckingEnabled = false
        return tv
    }

    override var baseAttributes: [NSAttributedString.Key: Any] { TableBlockView.attributes(header: cell.row < 0, align: align) }

    /// With several cells selected there is no caret to show the marks for.
    override var showsMarkers: Bool { super.showsMarkers && controller?.range == nil }

    override func restyle() {
        super.restyle()
        // Showing or hiding the Markdown marks around the caret can change where the text wraps.
        if bounds.width > 40, abs(height(forWidth: bounds.width) - lastHeight) > 0.5 { invalidateIntrinsicContentSize() }
    }

    // MARK: Undo

    // Undo is the editor's: one step per cell (`EditorModel.userChangedCell`). Typing is recorded by
    // NSTextView even with `allowsUndo` off, so it gets an undo manager that remembers nothing.
    private let noUndo: UndoManager = {
        let u = UndoManager()
        u.disableUndoRegistration()
        return u
    }()

    override var undoManager: UndoManager? { noUndo }

    @objc func undo(_ sender: Any?) { editor?.undoManager.undo() }
    @objc func redo(_ sender: Any?) { editor?.undoManager.redo() }

    // MARK: Focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { controller?.didAppear(self) }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            isContinuousSpellCheckingEnabled = true
            controller?.didFocus(cell)
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            isContinuousSpellCheckingEnabled = false
            if selectedRange().length > 0 { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
            controller?.didBlur(cell)
        }
        return ok
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let controller, let window else { super.mouseDown(with: event); return }
        if openLink(at: event) { return }
        if event.modifierFlags.contains(.shift) {
            if let from = controller.cellLeft(by: event) ?? controller.range?.anchor, from != cell {
                controller.select(from: from, to: cell)
                controller.showFormatBar()
                return
            }
            super.mouseDown(with: event)
            return
        }
        controller.clearRange()
        if window.firstResponder !== self { window.makeFirstResponder(self) }
        if event.clickCount > 1 { super.mouseDown(with: event); return }

        // The text view's own drag loop would keep the selection inside this cell.
        func index(_ e: NSEvent) -> Int { characterIndexForInsertion(at: convert(e.locationInWindow, from: nil)) }
        let start = index(event)
        setSelectedRange(NSRange(location: start, length: 0))
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            autoscroll(with: e)
            if let over = controller.cell(nearest: e.locationInWindow), over != cell {
                controller.select(from: cell, to: over)
            } else {
                controller.clearRange()
                let i = index(e)
                setSelectedRange(NSRange(location: min(start, i), length: abs(i - start)), affinity: .downstream, stillSelecting: true)
            }
        }
        controller.showFormatBar()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller else { return super.menu(for: event) }
        // A right click outside the selection moves the caret there, as everywhere else.
        if let r = controller.range { if !r.contains(cell) { controller.focus(cell) } }
        else if window?.firstResponder !== self { controller.focus(cell) }
        return controller.menu(for: cell)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        // A cell is one paragraph: ⇧Return and ⌥Return act like Return.
        if event.keyCode == 36 || event.keyCode == 76, !event.modifierFlags.isDisjoint(with: [.shift, .option]) { doCommand(by: #selector(insertNewline(_:))); return }
        super.keyDown(with: event)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        controller?.clearRange()
        super.insertText(string, replacementRange: replacementRange)
    }

    override func doCommand(by selector: Selector) {
        if let controller, controller.range != nil {
            switch selector {
            case #selector(deleteBackward(_:)), #selector(deleteForward(_:)), #selector(deleteWordBackward(_:)): controller.clearCells(); return
            case #selector(moveUpAndModifySelection(_:)): controller.extendRange(dRow: -1, dCol: 0); return
            case #selector(moveDownAndModifySelection(_:)): controller.extendRange(dRow: 1, dCol: 0); return
            case #selector(moveLeftAndModifySelection(_:)): controller.extendRange(dRow: 0, dCol: -1); return
            case #selector(moveRightAndModifySelection(_:)): controller.extendRange(dRow: 0, dCol: 1); return
            case #selector(cancelOperation(_:)): controller.clearRange(); return
            default: controller.clearRange()
            }
        }
        super.doCommand(by: selector)
    }

    override func selectAll(_ sender: Any?) {
        // ⌘A selects the cell's text; again, the whole table.
        let len = (string as NSString).length
        if controller?.range == nil, len > 0, selectedRange().length < len {
            super.selectAll(sender)
        } else {
            controller?.selectAll()
        }
    }

    // MARK: Clipboard

    override func copy(_ sender: Any?) {
        if controller?.range != nil { controller?.copyCells() } else { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        guard let controller, controller.range != nil else { super.cut(sender); return }
        controller.copyCells()
        controller.clearCells()
    }

    override func delete(_ sender: Any?) {
        if controller?.range != nil { controller?.clearCells() } else { super.delete(sender) }
    }

    override func paste(_ sender: Any?) {
        if controller?.pasteCells(at: cell) == true { return }
        guard isEditable, let s = NSPasteboard.general.string(forType: .string) else { return }
        controller?.clearRange()
        let line = s.trimmingCharacters(in: .newlines).components(separatedBy: .newlines).joined(separator: " ")
        // A web address pasted over a selection makes a link, as in a paragraph.
        if selectedRange().length > 0, !line.contains(" "), line.hasPrefix("http://") || line.hasPrefix("https://") {
            applyEdit(InlineFormat.toggle(.link, in: string, selection: selectedRange(), linkURL: line))
        } else {
            insertText(line, replacementRange: selectedRange())
        }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return editor?.undoManager.canUndo == true }
        if item.action == #selector(redo(_:)) { return editor?.undoManager.canRedo == true }
        if controller?.range != nil, let a = item.action,
           [#selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:))].contains(a) { return a == #selector(copy(_:)) || isEditable }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: Formatting

    override func selectionScreenRect() -> NSRect { controller?.rangeScreenRect() ?? super.selectionScreenRect() }

    override func toggle(_ style: InlineStyle) {
        if controller?.range != nil { controller?.toggle(style) } else { super.toggle(style) }
    }

    override func toggleHighlight(_ sender: Any?) {
        if controller?.range != nil { controller?.toggleHighlight() } else { super.toggleHighlight(sender) }
    }

    override func applyColor(_ color: NoteColor?, background: Bool) {
        if controller?.range != nil { controller?.applyColor(color, background: background) } else { super.applyColor(color, background: background) }
    }

    override func promptLink(_ sender: Any?) {
        if controller?.range != nil { NSSound.beep() } else { super.promptLink(sender) }
    }
}

struct TableCellText: NSViewRepresentable {
    let controller: TableController
    let id: CellID
    let text: String
    var marker: String? = nil
    let align: MarkdownTable.Align
    let editable: Bool

    func makeNSView(context: Context) -> TableCellNSTextView {
        let tv = TableCellNSTextView.makeCell()
        tv.blockKind = .paragraph
        tv.textContainerInset = NSSize(width: TableBlockView.cellPadH, height: TableBlockView.cellPadV)
        tv.delegate = context.coordinator
        tv.string = text
        update(tv)
        tv.restyle()
        return tv
    }

    func updateNSView(_ tv: TableCellNSTextView, context: Context) {
        var changed = tv.cell != id || tv.align != align
        update(tv)
        if tv.string != text {
            let at = tv.selectedRange().location
            tv.string = text
            tv.setSelectedRange(NSRange(location: min(at, (text as NSString).length), length: 0))
            changed = true
        }
        if changed { tv.restyle() }
    }

    private func update(_ tv: TableCellNSTextView) {
        tv.controller = controller
        tv.editor = controller.editor
        tv.blockID = controller.blockID
        tv.cell = id
        tv.align = align
        tv.marker = marker
        tv.isEditable = editable
        tv.setAccessibilityLabel(id.row < 0 ? "Header, column \(id.col + 1)" : "Row \(id.row + 1), column \(id.col + 1)")
        controller.register(tv)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: TableCellNSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width >= 40, width.isFinite else {
            return CGSize(width: proposal.width.map { max($0, 0) } ?? 120, height: tv.lastHeight)
        }
        let h = tv.height(forWidth: width)
        tv.lastHeight = h
        // Fills its row, so a click anywhere in the cell lands in the text.
        let row = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: width, height: max(h, row))
    }

    static func dismantleNSView(_ tv: TableCellNSTextView, coordinator: Coordinator) {
        tv.controller?.unregister(tv)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? TableCellNSTextView, let c = tv.controller else { return }
            c.editor?.userChangedCell(c.blockID, row: tv.cell.row, col: tv.cell.col, text: tv.cellText)
            tv.restyle()
            tv.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? TableCellNSTextView, tv.window?.firstResponder === tv else { return }
            tv.restyle()
            tv.window?.invalidateCursorRects(for: tv)
            tv.controller?.showFormatBar()
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
            // Dropped or dictated text can bring line breaks; a cell has none.
            guard let s, s.contains(where: \.isNewline) else { return true }
            textView.insertText(s.components(separatedBy: .newlines).joined(separator: " "), replacementRange: range)
            return false
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let tv = textView as? TableCellNSTextView, let c = tv.controller else { return false }
            let range = tv.selectedRange(), length = (tv.string as NSString).length
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): c.move(from: tv.cell, dRow: 1, dCol: 0, leaveAtEdge: true)
            case #selector(NSResponder.insertTab(_:)): c.move(from: tv.cell, dRow: 0, dCol: 1, wrap: true)
            case #selector(NSResponder.insertBacktab(_:)): c.move(from: tv.cell, dRow: 0, dCol: -1, wrap: true)
            case #selector(NSResponder.cancelOperation(_:)): c.endEditing()
            case #selector(NSResponder.deleteBackward(_:)):
                // At the start of a checkbox cell's label, Backspace takes the checkbox away, as in a to-do line.
                guard tv.marker != nil, range.location == 0, range.length == 0 else { return false }
                let cell = tv.cell
                c.mutate("Remove Checkbox") { $0.setHasCheckbox(cell.row, cell.col, false) }
            case #selector(NSResponder.moveUp(_:)):
                guard tv.caretIsOnEdgeLine(first: true) else { return false }
                c.move(from: tv.cell, dRow: -1, dCol: 0, leaveAtEdge: true)
            case #selector(NSResponder.moveDown(_:)):
                guard tv.caretIsOnEdgeLine(first: false) else { return false }
                c.move(from: tv.cell, dRow: 1, dCol: 0, leaveAtEdge: true)
            case #selector(NSResponder.moveLeft(_:)):
                guard range.location == 0, range.length == 0, tv.cell != CellID(row: -1, col: 0) else { return false }
                c.move(from: tv.cell, dRow: 0, dCol: -1, wrap: true)
            case #selector(NSResponder.moveRight(_:)):
                guard range.length == 0, range.location >= length, let t = c.table,
                      tv.cell != CellID(row: t.rows.count - 1, col: t.columnCount - 1) else { return false }
                c.move(from: tv.cell, dRow: 0, dCol: 1, wrap: true)
            default: return false
            }
            return true
        }
    }
}
