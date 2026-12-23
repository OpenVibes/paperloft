import AppKit
import SwiftUI
import NotesSyncCore

/// The grid of a table: one view that draws its cells row by row, and only the rows on screen. A cell
/// becomes a real text view (`TableCellNSTextView`) when the caret goes into it. (A text view for every
/// cell made pages with large tables take seconds to open.) Dragging a column's edge in the header row
/// sets its width.
final class TableGridView: NSView, NSTextViewDelegate {
    weak var controller: TableController?
    private(set) var table = MarkdownTable(header: [""], rows: [])
    private(set) var editable = false
    private var widths: [CGFloat] = []
    /// Left edge of each column, then the right edge of the last one.
    private(set) var xs: [CGFloat] = [0]
    /// Row heights and top edges; index 0 is the header row.
    private var heights: [CGFloat] = []
    private(set) var ys: [CGFloat] = [0]
    private var rowViews: [Int: TableRowView] = [:]
    private var spareRows: [TableRowView] = []
    private var live: [CellID: TableCellNSTextView] = [:]
    private var spareCell: TableCellNSTextView?
    private var observers: [NSObjectProtocol] = []

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    var size: NSSize { NSSize(width: xs.last ?? 0, height: ys.last ?? 0) }
    private var rowCount: Int { table.rows.count + 1 }

    // MARK: Content

    func update(table: MarkdownTable, widths: [CGFloat], editable: Bool) {
        let sameShape = widths == self.widths && editable == self.editable
        let same = sameShape && table == self.table
        self.table = table
        self.widths = widths
        self.editable = editable
        if !same {
            for (id, tv) in live where !has(id) { retire(id, tv) }
            for (id, tv) in live { configure(tv, id) }
            measure()
        }
        if controller?.pending != nil {
            DispatchQueue.main.async { [weak self] in self?.controller?.focusPending() }
        }
    }

    func has(_ id: CellID) -> Bool { id.row >= -1 && id.row < table.rows.count && id.col >= 0 && id.col < table.columnCount }

    /// Works out every row's height, then puts the visible rows in place.
    private func measure() {
        TableMetrics.forgetOld()
        xs = widths.reduce(into: [0]) { $0.append($0.last! + $1) }
        heights = (0..<rowCount).map(height(ofRow:))
        place()
    }

    private func height(ofRow i: Int) -> CGFloat {
        var h: CGFloat = 0
        for c in 0..<table.columnCount {
            let id = CellID(row: i - 1, col: c)
            if let tv = live[id] {
                h = max(h, height(of: tv, id))
            } else {
                h = max(h, TableMetrics.textHeight(label(id), header: i == 0, width: textWidth(id)) + TableBlockView.cellPadV * 2)
            }
        }
        return h
    }

    /// The text of a text view follows the view's width, so the view gets its width first.
    private func height(of tv: TableCellNSTextView, _ id: CellID) -> CGFloat {
        let w = textWidth(id) + TableBlockView.cellPadH * 2
        if abs(tv.frame.width - w) > 0.5 { tv.setFrameSize(NSSize(width: w, height: tv.frame.height)) }
        return tv.height(forWidth: w)
    }

    private func place() {
        ys = heights.reduce(into: [0]) { $0.append($0.last! + $1) }
        for (i, v) in rowViews where i < rowCount { v.frame = rowFrame(i); v.contentChanged() }
        for (id, tv) in live { tv.frame = textFrame(id) }
        invalidateIntrinsicContentSize()
        tile()
        positionHandle()
    }

    /// The caret moved or the text changed in a cell being edited: the marks around the caret show, which
    /// can change where its text wraps.
    func liveCellChanged(_ tv: TableCellNSTextView) {
        guard live[tv.cell] === tv, heights.indices.contains(tv.cell.row + 1) else { return }
        let h = height(ofRow: tv.cell.row + 1)
        guard abs(h - heights[tv.cell.row + 1]) > 0.5 else { return }
        heights[tv.cell.row + 1] = h
        place()
    }

    // MARK: Geometry

    func label(_ id: CellID) -> String { table.checkbox(id.row, id.col)?.label ?? table.cell(id.row, id.col) }

    /// Where the text starts in a cell: after the checkbox when there is one.
    private func textInset(_ id: CellID) -> CGFloat {
        table.checkbox(id.row, id.col) == nil ? 0 : TableBlockView.cellPadH + TableBlockView.checkboxWidth()
    }

    func textWidth(_ id: CellID) -> CGFloat {
        guard widths.indices.contains(id.col) else { return 40 }
        return max(24, widths[id.col] - textInset(id) - TableBlockView.cellPadH * 2)
    }

    func rowFrame(_ i: Int) -> NSRect { NSRect(x: 0, y: ys[i], width: xs.last ?? 0, height: heights[i]) }

    func rect(_ id: CellID) -> NSRect {
        guard has(id), heights.indices.contains(id.row + 1), widths.indices.contains(id.col) else { return .zero }
        return NSRect(x: xs[id.col], y: ys[id.row + 1], width: widths[id.col], height: heights[id.row + 1])
    }

    private func textFrame(_ id: CellID) -> NSRect {
        var r = rect(id)
        let inset = textInset(id)
        r.origin.x += inset
        r.size.width = max(24 + TableBlockView.cellPadH * 2, r.width - inset)
        return r
    }

    func checkboxRect(_ id: CellID) -> NSRect {
        let r = rect(id)
        return NSRect(x: r.minX + TableBlockView.cellPadH, y: r.minY + TableBlockView.cellPadV, width: TableBlockView.checkboxWidth(), height: ceil(TableBlockView.fontSize * 1.25))
    }

    /// The cell at a point, or the one nearest to it.
    func cell(at p: NSPoint) -> CellID {
        func slot(_ v: CGFloat, _ edges: [CGFloat]) -> Int {
            var lo = 0, hi = max(0, edges.count - 2)
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if edges[mid] <= v { lo = mid } else { hi = mid - 1 }
            }
            return lo
        }
        return CellID(row: slot(p.y, ys) - 1, col: slot(p.x, xs))
    }

    // MARK: Rows on screen

    private func tile() {
        guard window != nil, rowCount == heights.count else { return }
        let seen = visibleRect
        var wanted: Range<Int> = 0..<0
        if seen.height > 0 {
            let first = cell(at: NSPoint(x: 0, y: seen.minY - 300)).row + 1
            let last = cell(at: NSPoint(x: 0, y: seen.maxY + 300)).row + 1
            wanted = first..<(last + 1)
        }
        for (i, v) in rowViews where !wanted.contains(i) {
            rowViews[i] = nil
            v.isHidden = true
            spareRows.append(v)
        }
        for i in wanted where rowViews[i] == nil {
            let v = spareRows.popLast() ?? {
                let n = TableRowView()
                n.grid = self
                addSubview(n, positioned: .below, relativeTo: nil)
                return n
            }()
            v.index = i
            v.frame = rowFrame(i)
            v.isHidden = false
            v.contentChanged()
            rowViews[i] = v
        }
    }

    func redraw(rows: ClosedRange<Int>) {
        for i in rows { rowViews[i + 1]?.needsDisplay = true }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        guard window != nil else { return }
        // Scrolling moves a clip view's bounds; text growing above the table moves one of the views around it.
        var v = superview
        while let a = v {
            a.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: a, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.tile() }
            })
            if a is NSClipView {
                a.postsBoundsChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: a, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tile() }
                })
            }
            v = a.superview
        }
        tile()
        if controller?.pending != nil {
            DispatchQueue.main.async { [weak self] in self?.controller?.focusPending() }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        tile()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        for v in rowViews.values { v.needsDisplay = true }
    }

    // MARK: The cell being edited

    func liveCell(_ id: CellID) -> TableCellNSTextView? { live[id] }

    /// The text view of a cell, made now if the cell was only drawn.
    @discardableResult
    func makeLive(_ id: CellID) -> TableCellNSTextView? {
        if let tv = live[id] { return tv }
        guard has(id), let controller else { return nil }
        let tv = spareCell ?? TableCellNSTextView.makeCell()
        spareCell = nil
        tv.controller = controller
        tv.editor = controller.editor
        tv.blockID = controller.blockID
        tv.blockKind = .paragraph
        tv.delegate = self
        tv.cell = id
        tv.frame = textFrame(id)
        live[id] = tv
        configure(tv, id, force: true)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.frame = textFrame(id)
        addSubview(tv)
        rowViews[id.row + 1]?.needsDisplay = true
        return tv
    }

    private func configure(_ tv: TableCellNSTextView, _ id: CellID, force: Bool = false) {
        let box = table.checkbox(id.row, id.col), text = box?.label ?? table.cell(id.row, id.col)
        var changed = force || tv.align != table.align[id.col]
        tv.align = table.align[id.col]
        tv.marker = box.map { $0.checked ? "[x]" : "[ ]" }
        tv.isEditable = editable
        tv.setAccessibilityLabel(id.row < 0 ? "Header, column \(id.col + 1)" : "Row \(id.row + 1), column \(id.col + 1)")
        if tv.string != text {
            let at = tv.selectedRange().location
            tv.string = text
            tv.setSelectedRange(NSRange(location: min(at, (text as NSString).length), length: 0))
            changed = true
        }
        if changed { tv.restyle() }
    }

    /// Called when a cell lost the caret: it goes back to being drawn.
    func retireIdleCells() {
        for (id, tv) in live where controller?.active != id && window?.firstResponder !== tv && controller?.range?.anchor != id {
            retire(id, tv)
            if heights.indices.contains(id.row + 1) {
                let h = height(ofRow: id.row + 1)
                if abs(h - heights[id.row + 1]) > 0.5 { heights[id.row + 1] = h; place() }
            }
        }
    }

    private func retire(_ id: CellID, _ tv: TableCellNSTextView) {
        live[id] = nil
        tv.delegate = nil
        tv.controller = nil
        tv.removeFromSuperview()
        spareCell = tv
        rowViews[id.row + 1]?.contentChanged()
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        // A column edge wins over the cell being edited under it.
        if resizeColumn(at: convert(point, from: superview)) != nil { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let c = resizeColumn(at: p) {
            if event.clickCount == 2 { controller.fitColumn(c) } else { beginResize(c, event) }
            return
        }
        guard bounds.contains(p) else { return }
        let id = cell(at: p)
        if table.checkbox(id.row, id.col) != nil, checkboxRect(id).insetBy(dx: -3, dy: -3).contains(p) {
            if editable, let up = window?.nextEvent(matching: .leftMouseUp), checkboxRect(id).insetBy(dx: -6, dy: -6).contains(convert(up.locationInWindow, from: nil)) {
                controller.toggleCheckbox(id)
            }
            return
        }
        if event.modifierFlags.contains(.shift), let from = controller.range?.anchor ?? controller.active, from != id {
            controller.select(from: from, to: id)
            controller.showFormatBar()
            return
        }
        guard let tv = makeLive(id) else { return }
        tv.mouseDown(with: event)
        DispatchQueue.main.async { [weak self] in self?.retireIdleCells() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller else { return nil }
        let id = cell(at: convert(event.locationInWindow, from: nil))
        // A right click outside the selection moves the caret there, as everywhere else.
        if controller.range?.contains(id) != true { controller.focus(id) }
        return controller.menu(for: id)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { pointer(event) }
    override func cursorUpdate(with event: NSEvent) { pointer(event) }
    override func mouseExited(with event: NSEvent) { if resizing == nil { hoverColumn = nil } }

    private func pointer(_ event: NSEvent) {
        guard resizing == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        hoverColumn = resizeColumn(at: p)
        if hoverColumn != nil { NSCursor.resizeLeftRight.set(); return }
        guard bounds.contains(p) else { return }
        let id = cell(at: p)
        if table.checkbox(id.row, id.col) != nil, checkboxRect(id).contains(p) { NSCursor.arrow.set(); return }
        if live[id] == nil, let row = rowViews[id.row + 1], row.link(at: convert(p, to: row), col: id.col) != nil { NSCursor.pointingHand.set(); return }
        NSCursor.iBeam.set()
    }

    // MARK: Column widths

    private var resizing: (col: Int, startX: CGFloat, width: CGFloat, all: [CGFloat], moved: Bool)?
    private var hoverColumn: Int? { didSet { if hoverColumn != oldValue { positionHandle() } } }
    private var handle: NSView?

    /// The column whose right edge is under a point of the header row.
    func resizeColumn(at p: NSPoint) -> Int? {
        guard editable, ys.count > 1, p.y >= 0, p.y <= ys[1] else { return nil }
        for c in widths.indices where abs(p.x - xs[c + 1]) <= 5 { return c }
        return nil
    }

    private func beginResize(_ c: Int, _ event: NSEvent) {
        controller?.endEditing()
        resizing = (c, event.locationInWindow.x, widths[c], widths, false)
        NSCursor.resizeLeftRight.set()
        positionHandle()
    }

    override func mouseDragged(with event: NSEvent) {
        guard var r = resizing else { super.mouseDragged(with: event); return }
        r.moved = true
        resizing = r
        let w = max(CGFloat(MarkdownTable.widthRange.lowerBound), min(CGFloat(MarkdownTable.widthRange.upperBound), (r.width + event.locationInWindow.x - r.startX).rounded()))
        // The other columns stay as wide as they were, so only this one moves under the pointer.
        var all = r.all
        all[r.col] = w
        controller?.draftWidths = all
        NSCursor.resizeLeftRight.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard let r = resizing else { super.mouseUp(with: event); return }
        resizing = nil
        if r.moved { controller?.commitWidths() }
        positionHandle()
        pointer(event)
    }

    /// The accent line on the edge being pointed at or dragged.
    private func positionHandle() {
        guard let c = resizing?.col ?? hoverColumn, xs.indices.contains(c + 1), ys.count > 1 else { handle?.isHidden = true; return }
        let h = handle ?? {
            let v = HandleView()
            handle = v
            addSubview(v)
            return v
        }()
        let x = min(xs[c + 1] - 1.5, (xs.last ?? 0) - 2)
        h.frame = NSRect(x: x, y: 0, width: 2, height: resizing == nil ? ys[1] : ys.last ?? 0)
        h.isHidden = false
        if subviews.last !== h { addSubview(h) }
    }

    private final class HandleView: NSView {
        override var isFlipped: Bool { true }
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { layer?.backgroundColor = Theme.accentNS.cgColor }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    // MARK: Text view delegate (the cell being edited)

    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? TableCellNSTextView, let c = tv.controller else { return }
        c.editor?.userChangedCell(c.blockID, row: tv.cell.row, col: tv.cell.col, text: tv.cellText)
        tv.restyle()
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

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Table, \(table.rows.count) rows, \(table.columnCount) columns: " + table.header.map(InlineMarkdown.plainText).joined(separator: ", ") }
}

/// One row of the grid, drawn.
final class TableRowView: NSView {
    weak var grid: TableGridView?
    /// 0 is the header row.
    var index = 0
    private var texts: [Int: TextLayout] = [:]
    private static let radius: CGFloat = 8

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    func contentChanged() {
        texts.removeAll()
        needsDisplay = true
    }

    private func text(_ id: CellID) -> TextLayout? {
        guard let grid else { return nil }
        if let t = texts[id.col] { return t }
        let base = TableBlockView.attributes(header: id.row < 0, align: grid.table.align[id.col])
        let t = TextLayout(TextLayout.styled(grid.label(id), base: base), width: grid.textWidth(id))
        texts[id.col] = t
        return t
    }

    private func textOrigin(_ id: CellID) -> NSPoint {
        guard let grid else { return .zero }
        let inset = grid.table.checkbox(id.row, id.col) == nil ? 0 : TableBlockView.cellPadH + TableBlockView.checkboxWidth()
        return NSPoint(x: grid.xs[id.col] + inset + TableBlockView.cellPadH, y: TableBlockView.cellPadV)
    }

    func link(at p: NSPoint, col: Int) -> String? {
        let id = CellID(row: index - 1, col: col), o = textOrigin(id)
        return text(id)?.link(at: NSPoint(x: p.x - o.x, y: p.y - o.y))
    }

    /// The outline of the row: round at the top of the header and at the bottom of the last row.
    private func outline(_ r: NSRect, first: Bool, last: Bool, closed: Bool) -> NSBezierPath {
        let k = Self.radius, p = NSBezierPath()
        if first {
            p.move(to: NSPoint(x: r.minX, y: r.maxY - (last ? k : 0)))
            p.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX + k, y: r.minY), radius: k)
            p.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.maxX, y: r.minY + k), radius: k)
            p.line(to: NSPoint(x: r.maxX, y: r.maxY - (last ? k : 0)))
        } else {
            p.move(to: NSPoint(x: r.maxX, y: r.minY))
            p.line(to: NSPoint(x: r.maxX, y: r.maxY - (last ? k : 0)))
        }
        if last {
            p.appendArc(from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX - k, y: r.maxY), radius: k)
            p.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.minX, y: r.maxY - k), radius: k)
        } else if !closed {
            p.move(to: NSPoint(x: r.minX, y: r.maxY))
        } else {
            p.line(to: NSPoint(x: r.minX, y: r.maxY))
        }
        if !first { p.line(to: NSPoint(x: r.minX, y: r.minY)) }
        if closed { p.close() }
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let grid, index <= grid.table.rows.count, let controller = grid.controller else { return }
        let table = grid.table, row = index - 1, h = bounds.height
        let first = index == 0, last = row == table.rows.count - 1
        NSGraphicsContext.saveGraphicsState()
        if first || last { outline(bounds, first: first, last: last, closed: true).addClip() }
        if first { Theme.codeBackground.setFill(); bounds.fill() }
        for c in 0..<table.columnCount {
            let cell = NSRect(x: grid.xs[c], y: 0, width: grid.xs[c + 1] - grid.xs[c], height: h)
            guard cell.intersects(dirtyRect) else { continue }
            let id = CellID(row: row, col: c)
            if controller.range?.contains(id) == true {
                Theme.accentNS.withAlphaComponent(0.28).setFill(); cell.fill(using: .sourceOver)
            } else if grid.editable, controller.active == id {
                Theme.accentNS.withAlphaComponent(0.08).setFill(); cell.fill(using: .sourceOver)
            }
            Theme.hairline.setFill()
            if c < table.columnCount - 1 { NSRect(x: cell.maxX - 1, y: 0, width: 1, height: h).fill(using: .sourceOver) }
            if !last { NSRect(x: cell.minX, y: h - 1, width: cell.width, height: 1).fill(using: .sourceOver) }
            if let box = table.checkbox(row, c) { drawCheckbox(box.checked, in: grid.checkboxRect(id).offsetBy(dx: 0, dy: -grid.ys[index])) }
            if grid.liveCell(id) == nil { text(id)?.draw(at: textOrigin(id)) }
        }
        NSGraphicsContext.restoreGraphicsState()
        Theme.hairline.setStroke()
        let edge = outline(NSRect(x: 0.5, y: first ? 0.5 : 0, width: bounds.width - 1, height: h - (first ? 0.5 : 0) - (last ? 0.5 : 0)), first: first, last: last, closed: false)
        edge.lineWidth = 1
        edge.stroke()
    }

    private func drawCheckbox(_ checked: Bool, in r: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: TableBlockView.fontSize * 1.05, weight: .regular)
        guard let img = NSImage(systemSymbolName: checked ? "checkmark.square.fill" : "square", accessibilityDescription: nil)?.withSymbolConfiguration(config),
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let box = NSRect(x: r.midX - img.size.width / 2, y: r.midY - img.size.height / 2, width: img.size.width, height: img.size.height)
        // One colour with the check cut out, as SwiftUI draws it.
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        img.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        (checked ? Theme.accentNS : NSColor.secondaryLabelColor).setFill()
        box.fill(using: .sourceIn)
        ctx.endTransparencyLayer()
    }
}

/// The grid in SwiftUI.
struct TableGrid: NSViewRepresentable {
    let controller: TableController
    let table: MarkdownTable
    let widths: [CGFloat]
    let editable: Bool

    func makeNSView(context: Context) -> TableGridView {
        let v = TableGridView()
        v.wantsLayer = true
        v.controller = controller
        controller.grid = v
        v.update(table: table, widths: widths, editable: editable)
        return v
    }

    func updateNSView(_ v: TableGridView, context: Context) {
        v.controller = controller
        controller.grid = v
        v.update(table: table, widths: widths, editable: editable)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TableGridView, context: Context) -> CGSize? { nsView.size }
}
