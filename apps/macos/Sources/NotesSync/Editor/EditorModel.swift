import AppKit
import Observation
import SwiftUI
import NotesSyncCore

struct FocusTarget: Equatable {
    enum Caret: Equatable {
        case start, end
        case offset(Int)
        /// Keep the horizontal position (window coordinates) when moving between blocks.
        case x(CGFloat, top: Bool)
    }

    /// nil = the title field.
    var blockID: UUID?
    var caret: Caret
    var token = UUID()
    var created = Date()
}

struct SlashState: Equatable {
    var blockID: UUID
    var query: String
    var items: [SlashItem]
    var selected: Int
}

struct TextSelection: Equatable {
    var blockID: UUID
    var range: NSRange
    var text: String
}

struct PagePicker: Identifiable {
    let id = UUID()
    var onPick: @MainActor (LocalPage) -> Void
}

/// The state of the page that is open: its blocks, focus, slash menu and selection. All editing
/// logic lives in `NotesSyncCore.BlockOps`; this class wires it to the text views and to storage.
@MainActor
@Observable
final class EditorModel {
    private(set) var pageID: String?
    var blocks: [Block] = []
    var title = ""
    var readOnly = false
    var pendingFocus: FocusTarget?
    var slash: SlashState?
    var selection: TextSelection?
    /// Bumped when a layout-affecting change happened that SwiftUI cannot see (marker hiding).
    var layoutVersion = 0
    private(set) var focusedBlockID: UUID?
    private(set) var titleFocused = false

    @ObservationIgnored let undoStack = UndoStack()
    /// ⌘Z and ⇧⌘Z from a text view.
    @ObservationIgnored var onUndo: (() -> Void)?
    @ObservationIgnored var onRedo: (() -> Void)?
    /// Opens the page an undo step belongs to.
    @ObservationIgnored var onShowPage: ((String) -> Void)?
    @ObservationIgnored private var typing: Typing?
    /// The text each page had when this window last wrote or showed it. Undo only touches a page that still has it.
    @ObservationIgnored private var known: [String: String] = [:]
    @ObservationIgnored var store: LocalStore?
    @ObservationIgnored var onEdited: (() -> Void)?
    @ObservationIgnored var onOpenPage: ((String) -> Void)?
    @ObservationIgnored var onAskAI: (() -> Void)?
    @ObservationIgnored var onAIAction: ((TransformAction) -> Void)?
    @ObservationIgnored var onPickPage: ((@escaping @MainActor (LocalPage) -> Void) -> Void)?
    /// Slash "Image or PDF" / "Import text": the block id is where the result goes.
    @ObservationIgnored var onUploadFile: ((UUID?) -> Void)?
    @ObservationIgnored var onImportText: ((UUID?) -> Void)?
    @ObservationIgnored var onImportPDF: ((UUID?) -> Void)?
    /// PDFs or pictures dropped on the page.
    @ObservationIgnored var onDropFiles: (([URL], UUID?) -> Void)?
    @ObservationIgnored private var lastSaved = ""
    @ObservationIgnored private var views: [UUID: WeakTextView] = [:]
    @ObservationIgnored private var titleView: WeakTextView?
    @ObservationIgnored let slashPanel = SlashPanelController()
    @ObservationIgnored let formatBar = FormatBarController()

    struct WeakTextView { weak var view: BlockNSTextView? }

    // MARK: Loading

    func load(pageID id: String?) {
        slashCancel()
        formatBar.hide()
        tables.removeAll()
        typing = nil
        selection = nil
        pendingFocus = nil
        typeAhead.removeAll()
        lastFocusedBlockID = nil
        pageID = id
        guard let id, let lp = store?.page(id: id) else {
            blocks = []
            title = ""
            lastSaved = ""
            return
        }
        title = lp.page.title
        blocks = Markdown.parse(lp.page.content)
        BlockOps.ensureTrailingParagraph(&blocks)
        lastSaved = lp.page.content
        if let k = known[id], k != lastSaved { undoStack.dropTextEdits(of: id) }
        known[id] = lastSaved
    }

    /// The stored page changed under us (sync pulled a newer version, or another view edited it).
    func storeChanged(_ lp: LocalPage) {
        guard lp.id == pageID else { return }
        if lp.page.content != lastSaved {
            let focused = focusedBlockID.flatMap(index(of:))
            let offset = focused.flatMap { views[blocks[$0].id]?.view?.selectedRange().location }
            blocks = Markdown.parse(lp.page.content)
            BlockOps.ensureTrailingParagraph(&blocks)
            lastSaved = lp.page.content
            // Undoing what was typed before would throw away the other device's text.
            undoStack.dropTextEdits(of: lp.id)
            known[lp.id] = lastSaved
            typing = nil
            if let focused, let offset, focused < blocks.count {
                requestFocus(FocusTarget(blockID: blocks[focused].id, caret: .offset(min(offset, (blocks[focused].text as NSString).length))))
            }
            layoutVersion += 1
        }
        if lp.page.title != title, !titleFocused { title = lp.page.title }
    }

    // MARK: Saving

    private func save() {
        guard let pageID, !readOnly else { return }
        let md = Markdown.serialize(blocks)
        guard md != lastSaved else { return }
        lastSaved = md
        known[pageID] = md
        store?.setContent(id: pageID, md)
        onEdited?()
    }

    func titleChanged(_ newTitle: String) {
        guard let pageID, !readOnly else { return }
        let t = newTitle.replacingOccurrences(of: "\n", with: " ")
        let old = title
        title = t
        store?.setTitle(id: pageID, t)
        onEdited?()
        guard t != old else { return }
        if continuesTyping(.title, old: old, new: t, caret: nil, pause: 1.5), let box = typing?.title {
            box.after = t
            return
        }
        let box = Change(before: old, after: t)
        let step = UndoStep("Title", pageID: pageID,
                            undo: { [weak self] in self?.showTitle(box.before, of: pageID) ?? false },
                            redo: { [weak self] in self?.showTitle(box.after, of: pageID) ?? false })
        undoStack.push(step)
        typing = Typing(target: .title, step: step, title: box, deleting: t.utf16.count < old.utf16.count, last: Date())
    }

    private func showTitle(_ t: String, of id: String) -> Bool {
        if pageID != id { onShowPage?(id) }
        guard pageID == id, !readOnly else { return false }
        typing = nil
        title = t
        store?.setTitle(id: id, t)
        focusTitle()
        onEdited?()
        return true
    }

    // MARK: Lookups & views

    func index(of id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }

    func register(_ view: BlockNSTextView) {
        if let id = view.blockID { views[id] = WeakTextView(view: view) } else { titleView = WeakTextView(view: view) }
    }

    func unregister(_ view: BlockNSTextView) {
        if let id = view.blockID {
            if views[id]?.view === view { views[id] = nil }
        } else if titleView?.view === view {
            titleView = nil
        }
    }

    func view(for id: UUID?) -> BlockNSTextView? { id.map { views[$0]?.view } ?? titleView?.view }

    func didFocus(_ id: UUID?) {
        if let id { focusedBlockID = id; lastFocusedBlockID = id; titleFocused = false } else { titleFocused = true; focusedBlockID = nil }
    }

    func didBlur(_ id: UUID?) {
        if id == nil { titleFocused = false }
        if id != nil, focusedBlockID == id { focusedBlockID = nil }
        if slash?.blockID == id { slashCancel() }
        if formatBar.target?.blockID == id { formatBar.hide() }
    }

    // MARK: Text edits coming from the text views

    func userChangedText(_ id: UUID, text: String, selection sel: NSRange) {
        guard let i = index(of: id) else { return }
        let before = blocks
        blocks[i].text = text
        recordTyping(.block(id), "Typing", before: before, old: before[i].text, new: text, caret: sel.location)
        let snapshot = blocks
        if let caret = BlockOps.applyShortcut(&blocks, index: i, caret: sel.location) {
            registerUndo("Markdown shortcut", before: snapshot)
            focus(caret)
        }
        updateSlash(blockID: id, selection: sel)
        save()
    }

    func selectionChanged(blockID: UUID?, range: NSRange, text: String) {
        if let blockID, range.length > 0 {
            selection = TextSelection(blockID: blockID, range: range, text: text)
        } else if selection != nil {
            selection = nil
        }
        if let blockID, range.length > 0, !readOnly, let i = index(of: blockID), blocks[i].kind.hasInlineMarkdown,
           let view = views[blockID]?.view, slash == nil {
            formatBar.show(for: view)
        } else {
            formatBar.hide()
        }
        if let blockID, slash?.blockID == blockID, let view = views[blockID]?.view {
            updateSlash(blockID: blockID, selection: view.selectedRange())
        }
    }

    // MARK: Structural editing

    /// What a step puts back. `after` grows while a run of typing goes on.
    final class Change<Value> {
        let before: Value
        var after: Value
        init(before: Value, after: Value) { self.before = before; self.after = after }
    }

    enum TypingTarget: Equatable {
        case title, block(UUID), cell(UUID, row: Int, col: Int), language(UUID)
    }

    /// The run of typing that ⌘Z takes back in one go: one place, no long pause, only adding or only deleting.
    struct Typing {
        var target: TypingTarget
        var step: UndoStep
        var blocks: Change<[Block]>?
        var title: Change<String>?
        var deleting: Bool
        var last: Date
        var count = 1
    }

    /// Does this keystroke belong to the step before it? (Also notes the time when it does.)
    private func continuesTyping(_ target: TypingTarget, old: String, new: String, caret: Int?, pause: TimeInterval) -> Bool {
        let delta = new.utf16.count - old.utf16.count
        // Anything longer than one character (an emoji is two) is a paste, a format or a completion.
        guard delta != 0, abs(delta) <= 2, let t = typing, t.target == target, t.deleting == (delta < 0),
              undoStack.top === t.step, Date().timeIntervalSince(t.last) < pause else { return false }
        // Long runs break at a word.
        if t.count >= 24, delta > 0, let caret, caret >= 2, caret <= new.utf16.count,
           let before = Unicode.Scalar((new as NSString).character(at: caret - 2)), CharacterSet.whitespaces.contains(before) { return false }
        typing?.last = Date()
        typing?.count += 1
        return true
    }

    private func recordTyping(_ target: TypingTarget, _ name: String, before: [Block], old: String, new: String, caret: Int?, pause: TimeInterval = 1.5) {
        guard old != new else { return }
        if continuesTyping(target, old: old, new: new, caret: caret, pause: pause), let box = typing?.blocks {
            box.after = blocks
            return
        }
        let delta = new.utf16.count - old.utf16.count
        guard let (step, box) = registerUndo(name, before: before) else { return }
        if delta != 0, abs(delta) <= 2 {
            typing = Typing(target: target, step: step, blocks: box, deleting: delta < 0, last: Date())
        }
    }

    @discardableResult
    private func registerUndo(_ name: String, before: [Block]) -> (UndoStep, Change<[Block]>)? {
        typing = nil
        guard let pageID else { return nil }
        let box = Change(before: before, after: blocks)
        let step = UndoStep(name, pageID: pageID, isTextEdit: true,
                            undo: { [weak self] in self?.show(box.before, of: pageID) ?? false },
                            redo: { [weak self] in self?.show(box.after, of: pageID) ?? false })
        undoStack.push(step)
        return (step, box)
    }

    /// Puts the blocks of an undo step back, opening their page first when another one is showing.
    private func show(_ target: [Block], of id: String) -> Bool {
        let expected = known[id]
        if pageID != id { onShowPage?(id) }
        guard pageID == id, !readOnly, lastSaved == expected else { return false }
        typing = nil
        slashCancel()
        let old = blocks
        blocks = target
        BlockOps.ensureTrailingParagraph(&blocks)
        layoutVersion += 1
        focusChange(from: old)
        save()
        return true
    }

    /// The caret goes to the end of the text that undo changed.
    private func focusChange(from old: [Block]) {
        func same(_ a: Block, _ b: Block) -> Bool { a.kind == b.kind && a.text == b.text && a.indent == b.indent }
        guard let first = blocks.indices.first(where: { $0 >= old.count || !same(blocks[$0], old[$0]) }) ?? blocks.indices.last,
              blocks[first].takesCaret else { return }
        let new = blocks[first].text as NSString
        let was = (first < old.count ? old[first].text : "") as NSString
        let shared = min(new.length, was.length)
        var head = 0
        while head < shared, new.character(at: head) == was.character(at: head) { head += 1 }
        var tail = 0
        while tail < shared - head, new.character(at: new.length - 1 - tail) == was.character(at: was.length - 1 - tail) { tail += 1 }
        requestFocus(FocusTarget(blockID: blocks[first].id, caret: .offset(new.length - tail)))
    }

    func focus(_ caret: EditorCaret) {
        guard blocks.indices.contains(caret.index) else { return }
        requestFocus(FocusTarget(blockID: blocks[caret.index].id, caret: .offset(caret.offset)))
    }

    func focusTitle() { requestFocus(FocusTarget(blockID: nil, caret: .end)) }

    func focusFirstBlock() {
        if let first = blocks.first { requestFocus(FocusTarget(blockID: first.id, caret: .start)) }
    }

    /// Click in the empty area below the last block.
    func focusEnd() {
        guard !readOnly else { return }
        if let last = blocks.last, last.kind == .paragraph, last.text.isEmpty {
            requestFocus(FocusTarget(blockID: last.id, caret: .end))
        } else if let last = blocks.last, last.kind == .paragraph {
            requestFocus(FocusTarget(blockID: last.id, caret: .end))
        } else {
            let before = blocks
            blocks.append(Block())
            registerUndo("New block", before: before)
            requestFocus(FocusTarget(blockID: blocks.last!.id, caret: .start))
            save()
        }
    }

    /// Return: true when handled here, false to let the text view insert a soft newline.
    func handleReturn(_ id: UUID, selection sel: NSRange) -> Bool {
        guard let i = index(of: id), !readOnly else { return false }
        let before = blocks
        switch BlockOps.returnKey(&blocks, index: i, selection: sel) {
        case .insertNewline:
            blocks = before
            return false
        case .changed(let caret):
            registerUndo("Return", before: before)
            focus(caret)
            slashCancel()
            save()
            return true
        }
    }

    func handleBackspaceAtStart(_ id: UUID) -> Bool {
        guard let i = index(of: id), !readOnly else { return false }
        let before = blocks
        guard let caret = BlockOps.backspaceAtStart(&blocks, index: i) else { return false }
        registerUndo("Delete", before: before)
        focus(caret)
        save()
        return true
    }

    func handleDeleteAtEnd(_ id: UUID) -> Bool {
        guard let i = index(of: id), !readOnly else { return false }
        let before = blocks
        guard let caret = BlockOps.deleteAtEnd(&blocks, index: i) else { return false }
        registerUndo("Delete", before: before)
        focus(caret)
        save()
        return true
    }

    func indent(_ id: UUID, outdent: Bool) -> Bool {
        guard let i = index(of: id), blocks[i].kind.isListItem, !readOnly else { return false }
        let before = blocks
        let changed = outdent ? BlockOps.outdent(&blocks, index: i) : BlockOps.indent(&blocks, index: i)
        if changed {
            registerUndo(outdent ? "Outdent" : "Indent", before: before)
            if let v = views[id]?.view { requestFocus(FocusTarget(blockID: id, caret: .offset(v.selectedRange().location))) }
            save()
        }
        return true  // Tab never types a tab character into a list item
    }

    func toggleTodo(_ id: UUID) {
        guard let i = index(of: id), !readOnly else { return }
        let before = blocks
        BlockOps.toggleTodo(&blocks, index: i)
        registerUndo("Toggle to-do", before: before)
        save()
    }

    func turnInto(_ id: UUID, _ kind: BlockKind) {
        guard let i = index(of: id), !readOnly else { return }
        let before = blocks
        let caret = BlockOps.convert(&blocks, index: i, to: kind)
        BlockOps.ensureTrailingParagraph(&blocks)
        registerUndo("Turn into", before: before)
        focus(caret)
        save()
    }

    func setCodeLanguage(_ id: UUID, _ language: String) {
        guard let i = index(of: id), case .code = blocks[i].kind else { return }
        guard case .code(let old) = blocks[i].kind, old != language else { return }
        let before = blocks
        blocks[i].kind = .code(language: language)
        recordTyping(.language(id), "Code language", before: before, old: "\(old)", new: "\(language)", caret: nil)
        save()
    }

    // MARK: Tables

    /// Tables the user switched to raw Markdown ("Edit as Markdown"). Session-only.
    var rawTables: Set<UUID> = []
    /// The table cell to start editing (row -1 = header), e.g. right after inserting a table.
    var tableEditTarget: TableCellTarget?

    /// The grid of a table block. The last one written is kept as it was typed (spaces at the end of a
    /// cell included), so saving on every keystroke never changes text under the caret.
    func table(of block: Block) -> MarkdownTable? {
        guard block.kind == .table else { return nil }
        if let kept = tables[block.id], kept.text == block.text { return kept.table }
        guard let table = MarkdownTable.parse(block.text) else { return nil }
        tables[block.id] = (block.text, table)
        return table
    }

    func table(_ id: UUID) -> MarkdownTable? { index(of: id).flatMap { table(of: blocks[$0]) } }

    @ObservationIgnored private var tables: [UUID: (text: String, table: MarkdownTable)] = [:]

    func setTable(_ id: UUID, _ table: MarkdownTable, undoName: String) {
        guard let i = index(of: id), blocks[i].kind == .table, !readOnly else { return }
        let text = table.serialize()
        guard text != blocks[i].text else { return }
        let before = blocks
        tables[id] = (text, table)
        blocks[i].text = text
        registerUndo(undoName, before: before)
        save()
    }

    /// Text typed in a cell (row -1 is the header). Saved right away.
    func userChangedCell(_ id: UUID, row: Int, col: Int, text: String) {
        guard let i = index(of: id), !readOnly, var t = table(of: blocks[i]) else { return }
        let old = (row < 0 ? t.header[safe: col] : t.rows[safe: row]?[safe: col]) ?? ""
        t.setCell(row, col, text)
        let md = t.serialize()
        guard t != table(of: blocks[i]) else { return }
        let before = blocks
        tables[id] = (md, t)
        blocks[i].text = md
        recordTyping(.cell(id, row: row, col: col), "Edit Cell", before: before, old: old, new: text, caret: nil, pause: 3)
        save()
    }

    /// The caret left the cell: the next typing is a new undo step.
    func endCellEdit() { typing = nil }

    func toggleRawTable(_ id: UUID) {
        if rawTables.contains(id) {
            rawTables.remove(id)
        } else {
            rawTables.insert(id)
            requestFocus(FocusTarget(blockID: id, caret: .start))
        }
    }

    /// A paragraph after the table to type into (Return or ↓ out of the last row).
    func leaveTable(_ id: UUID) {
        guard let i = index(of: id) else { return }
        if blocks.indices.contains(i + 1), blocks[i + 1].takesCaret {
            requestFocus(FocusTarget(blockID: blocks[i + 1].id, caret: .start))
        } else if !readOnly {
            let before = blocks
            blocks.insert(Block(), at: i + 1)
            registerUndo("New block", before: before)
            requestFocus(FocusTarget(blockID: blocks[i + 1].id, caret: .start))
            save()
        }
    }

    func deleteBlock(_ id: UUID) {
        guard let i = index(of: id), !readOnly else { return }
        let before = blocks
        blocks.remove(at: i)
        BlockOps.ensureTrailingParagraph(&blocks)
        registerUndo("Delete block", before: before)
        save()
    }

    // MARK: Moving the caret between blocks

    enum Direction { case up, down, left, right }

    /// Moves focus out of block `id` (nil = title). Returns false when there is nowhere to go.
    func moveFocus(from id: UUID?, _ direction: Direction, x: CGFloat?) -> Bool {
        func target(_ i: Int, top: Bool, atEnd: Bool) -> FocusTarget {
            let bid = blocks[i].id
            if direction == .up || direction == .down, let x { return FocusTarget(blockID: bid, caret: .x(x, top: top)) }
            return FocusTarget(blockID: bid, caret: atEnd ? .end : .start)
        }
        guard let id else {
            // Title: down/right go to the first block.
            if direction == .down || direction == .right, let first = BlockOps.nextTextBlock(blocks, after: -1) {
                requestFocus(target(first, top: true, atEnd: false))
                return true
            }
            return false
        }
        guard let i = index(of: id) else { return false }
        switch direction {
        case .up, .left:
            if let p = BlockOps.previousTextBlock(blocks, before: i) {
                requestFocus(target(p, top: false, atEnd: true))
                return true
            }
            requestFocus(FocusTarget(blockID: nil, caret: .end))
            return true
        case .down, .right:
            if let n = BlockOps.nextTextBlock(blocks, after: i) {
                requestFocus(target(n, top: true, atEnd: false))
                return true
            }
            return false
        }
    }

    // MARK: Applying focus requests

    enum TypeAhead {
        case text(Any)
        case command(Selector)
    }

    @ObservationIgnored var typeAhead: [TypeAhead] = []
    private static let focusPatience: TimeInterval = 1.0

    /// Sets a focus request. SwiftUI creates or updates the target view a moment later; until the
    /// request is applied, keystrokes are held back (see `shouldHold`) so fast typing after Return
    /// lands in the right block, in order.
    func requestFocus(_ target: FocusTarget) {
        pendingFocus = target
        scheduleWatchdog(target.token, after: 0.12)
    }

    /// Safety net: if no view update applied the request, apply it to whatever view exists.
    private func scheduleWatchdog(_ token: UUID, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let f = self.pendingFocus, f.token == token else { return }
            if let v = self.view(for: f.blockID), v.window != nil {
                self.apply(f, to: v)
            } else if Date().timeIntervalSince(f.created) < Self.focusPatience {
                self.scheduleWatchdog(token, after: 0.08)
            } else {
                self.abandonFocusRequest()
            }
        }
    }

    /// Should the text view hold this keystroke until the pending focus move has happened?
    func shouldHold() -> Bool {
        guard let f = pendingFocus else { return false }
        if Date().timeIntervalSince(f.created) > Self.focusPatience {
            abandonFocusRequest()
            return false
        }
        return true
    }

    func hold(_ event: TypeAhead) { typeAhead.append(event) }

    private func abandonFocusRequest() {
        pendingFocus = nil
        if let target = views.values.compactMap(\.view).first(where: { $0.window?.firstResponder === $0 }) ?? titleView?.view { replayTypeAhead(into: target) }
        typeAhead.removeAll()
    }

    private func replayTypeAhead(into view: BlockNSTextView) {
        let queued = typeAhead
        typeAhead = []
        for e in queued {
            switch e {
            case .text(let s): view.insertText(s, replacementRange: view.selectedRange())
            case .command(let sel): view.doCommand(by: sel)
            }
        }
    }

    /// Called from `updateNSView` and `viewDidMoveToWindow`: if a focus request targets this view,
    /// move the first responder there.
    func applyPendingFocus(to view: BlockNSTextView) {
        guard let f = pendingFocus, f.blockID == view.blockID else { return }
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.pendingFocus?.token == f.token, view.window != nil else { return }
            self.apply(f, to: view)
        }
    }

    private func apply(_ f: FocusTarget, to view: BlockNSTextView) {
        guard pendingFocus?.token == f.token, let window = view.window else { return }
        pendingFocus = nil
        window.makeFirstResponder(view)
        let len = (view.string as NSString).length
        switch f.caret {
        case .start: view.setSelectedRange(NSRange(location: 0, length: 0))
        case .end: view.setSelectedRange(NSRange(location: len, length: 0))
        case .offset(let n): view.setSelectedRange(NSRange(location: max(0, min(n, len)), length: 0))
        case .x(let x, let top):
            let local = view.convert(NSPoint(x: x, y: 0), from: nil).x
            let y = top ? 1 : max(1, view.bounds.height - 1)
            let idx = view.characterIndexForInsertion(at: NSPoint(x: max(0, local), y: y))
            view.setSelectedRange(NSRange(location: max(0, min(idx, len)), length: 0))
        }
        view.scrollRangeToVisible(view.selectedRange())
        replayTypeAhead(into: view)
    }

    // MARK: Slash menu

    private func updateSlash(blockID: UUID, selection sel: NSRange) {
        guard let i = index(of: blockID), blocks[i].kind.hasInlineMarkdown || blocks[i].kind == .paragraph,
              !readOnly else { slashCancel(); return }
        let text = blocks[i].text
        guard text.hasPrefix("/"), !text.contains("\n"), sel.length == 0, sel.location >= 1 else { slashCancel(); return }
        let ns = text as NSString
        let query = ns.substring(with: NSRange(location: 1, length: min(sel.location, ns.length) - 1))
        let items = SlashMenu.items(matching: query)
        if items.isEmpty { slashCancel(); return }
        var selected = 0
        if let s = slash, s.blockID == blockID, s.query == query { selected = min(s.selected, items.count - 1) }
        slash = SlashState(blockID: blockID, query: query, items: items, selected: selected)
        presentSlashPanel()
    }

    func presentSlashPanel() {
        guard let s = slash, let view = views[s.blockID]?.view else { return }
        slashPanel.show(editor: self, near: view)
    }

    func slashMove(_ delta: Int) {
        guard var s = slash, !s.items.isEmpty else { return }
        s.selected = (s.selected + delta + s.items.count) % s.items.count
        slash = s
    }

    func slashCancel() {
        if slash != nil { slash = nil }
        slashPanel.hide()
    }

    func slashCommit(index chosen: Int? = nil) {
        guard let s = slash, let i = index(of: s.blockID) else { slashCancel(); return }
        let item = s.items[min(chosen ?? s.selected, s.items.count - 1)]
        slashCancel()
        // Remove "/query" from the block.
        let ns = blocks[i].text as NSString
        let remaining = ns.substring(from: min(ns.length, 1 + (s.query as NSString).length))
        let before = blocks
        blocks[i].text = remaining
        switch item.action {
        case .turnInto(let kind):
            let caret = BlockOps.convert(&blocks, index: i, to: kind)
            BlockOps.ensureTrailingParagraph(&blocks)
            registerUndo("Turn into \(item.title)", before: before)
            if kind == .table, blocks[i].kind == .table, !blocks[i].takesCaret {
                tableEditTarget = TableCellTarget(blockID: blocks[i].id, row: -1, col: 0)
                if let v = views[blocks[i].id]?.view { v.window?.makeFirstResponder(nil) }
            } else {
                focus(caret)
            }
        case .askAI:
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            onAskAI?()
        case .ai(let action):
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            onAIAction?(action)
        case .linkToPage:
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            let id = blocks[i].id
            onPickPage? { [weak self] page in self?.insertPageLink(into: id, page: page) }
        case .uploadFile:
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            onUploadFile?(blocks[i].id)
        case .importPDF:
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            onImportPDF?(blocks[i].id)
        case .importText:
            registerUndo("Slash", before: before)
            focus(EditorCaret(index: i, offset: 0))
            onImportText?(blocks[i].id)
        }
        save()
    }

    // MARK: Inline helpers

    @ObservationIgnored var onOpenFile: ((String) -> Void)?

    func openLink(_ url: String) {
        if let id = InlineMarkdown.pageID(fromURL: url) {
            onOpenPage?(id)
        } else if let fid = FileLink.fileID(fromURL: url) {
            onOpenFile?(fid)
        } else if let u = URL(string: url) {
            NSWorkspace.shared.open(u)
        }
    }

    func insertPageLink(into blockID: UUID, page: LocalPage) {
        guard let i = index(of: blockID), blocks[i].kind.hasInlineMarkdown else { return }
        let before = blocks
        let link = InlineMarkdown.pageLink(title: page.page.title, id: page.id)
        let loc = views[blockID]?.view?.selectedRange().location ?? (blocks[i].text as NSString).length
        let ns = blocks[i].text as NSString
        blocks[i].text = ns.replacingCharacters(in: NSRange(location: min(loc, ns.length), length: 0), with: link + " ")
        registerUndo("Insert page link", before: before)
        focus(EditorCaret(index: i, offset: min(loc, ns.length) + (link as NSString).length + 1))
        save()
    }

    /// Multi-line paste: Markdown becomes blocks. Returns false when the text view should paste normally.
    func handlePaste(_ id: UUID, selection sel: NSRange, string: String) -> Bool {
        guard let i = index(of: id), !readOnly else { return false }
        let kind = blocks[i].kind
        guard kind.hasInlineMarkdown else { return false }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        // A URL pasted over a selection makes a link.
        if sel.length > 0, !trimmed.contains("\n"), !trimmed.contains(" "),
           trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            let edit = InlineFormat.toggle(.link, in: blocks[i].text, selection: sel, linkURL: trimmed)
            applyTextEdit(blockID: id, edit)
            return true
        }
        guard string.contains("\n") else { return false }
        let parsed = Markdown.parse(string)
        guard !parsed.isEmpty else { return false }
        let ns = blocks[i].text as NSString
        let pre = ns.substring(to: min(sel.location, ns.length))
        let post = ns.substring(from: min(NSMaxRange(sel), ns.length))
        let before = blocks
        var inserted = parsed
        var last = inserted.count - 1
        if pre.isEmpty && kind == .paragraph {
            // Replace the empty paragraph.
            blocks.remove(at: i)
            if !post.isEmpty {
                if inserted[last].kind.hasInlineMarkdown { inserted[last].text += post } else { inserted.append(Block(text: post)); last += 1 }
            }
            blocks.insert(contentsOf: inserted, at: i)
            registerUndo("Paste", before: before)
            focus(EditorCaret(index: i + last, offset: (inserted[last].text as NSString).length - (post as NSString).length))
        } else {
            blocks[i].text = pre
            if !post.isEmpty { inserted.append(Block(kind: .paragraph, text: post)) }
            blocks.insert(contentsOf: inserted, at: i + 1)
            registerUndo("Paste", before: before)
            focus(EditorCaret(index: i + parsed.count, offset: (parsed.last!.text as NSString).length))
        }
        BlockOps.ensureTrailingParagraph(&blocks)
        save()
        return true
    }

    /// Replace the text of a block with the result of `InlineFormat` and select the new range.
    func applyTextEdit(blockID: UUID, _ edit: TextEdit) {
        guard let i = index(of: blockID) else { return }
        let before = blocks
        blocks[i].text = edit.text
        registerUndo("Format", before: before)
        requestFocus(FocusTarget(blockID: blockID, caret: .offset(edit.selection.location)))
        if edit.selection.length > 0, let v = views[blockID]?.view {
            DispatchQueue.main.async { [weak v] in v?.setSelectedRange(edit.selection) }
        }
        save()
    }

    /// Insert Markdown blocks after `blockID` (taking its place when it is an empty paragraph), or
    /// at the end of the page when the block is gone or nil. Used for uploads and text imports.
    func insertBlocks(_ markdown: String, at blockID: UUID?, undoName: String) {
        guard !readOnly, !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let before = blocks
        if blocks.isEmpty { blocks = [Block()] }
        let caret: EditorCaret
        if let id = blockID, let i = index(of: id) {
            caret = BlockOps.insertMarkdown(&blocks, after: i, markdown: markdown, replacing: blocks[i].isEmptyParagraph)
        } else {
            let last = blocks.lastIndex { !$0.isEmptyParagraph }
            if let last {
                caret = BlockOps.insertMarkdown(&blocks, after: last, markdown: markdown)
            } else {
                caret = BlockOps.insertMarkdown(&blocks, after: 0, markdown: markdown, replacing: true)
            }
        }
        registerUndo(undoName, before: before)
        // A PDF or a table has no text of its own: the caret goes to the paragraph after it.
        if blocks.indices.contains(caret.index), !blocks[caret.index].takesCaret, let next = BlockOps.nextTextBlock(blocks, after: caret.index) {
            focus(EditorCaret(index: next, offset: 0))
        } else {
            focus(caret)
        }
        save()
    }

    /// The block the caret is in or was last in (where an inserted file goes).
    @ObservationIgnored private(set) var lastFocusedBlockID: UUID?
    var caretBlockID: UUID? { focusedBlockID ?? lastFocusedBlockID }

    // MARK: AI integration

    /// Plain Markdown of the whole page, or of the selection when there is one.
    var pageMarkdown: String { Markdown.serialize(blocks) }

    /// Puts an older version of the page back (Page History).
    func replacePage(with markdown: String, undoName: String) {
        guard !readOnly else { return }
        let before = blocks
        blocks = Markdown.parse(markdown)
        BlockOps.ensureTrailingParagraph(&blocks)
        registerUndo(undoName, before: before)
        layoutVersion += 1
        save()
    }

    func insertMarkdown(_ markdown: String, replacingSelection: Bool, replacePage: Bool) {
        guard !readOnly else { return }
        let before = blocks
        if replacePage {
            blocks = Markdown.parse(markdown)
            if blocks.isEmpty { blocks = [Block(text: markdown)] }
            BlockOps.ensureTrailingParagraph(&blocks)
            registerUndo("AI replace", before: before)
            save()
            return
        }
        let anchor: Int
        if let sel = selection, let i = index(of: sel.blockID) {
            anchor = i
            if replacingSelection {
                let ns = blocks[i].text as NSString
                let pre = ns.substring(to: min(sel.range.location, ns.length))
                let post = ns.substring(from: min(NSMaxRange(sel.range), ns.length))
                let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.contains("\n") {
                    blocks[i].text = pre + trimmed + post
                } else {
                    blocks[i].text = pre
                    var new = Markdown.parse(markdown)
                    if !post.isEmpty { new.append(Block(text: post)) }
                    if pre.isEmpty && blocks[i].kind == .paragraph { blocks.remove(at: i); blocks.insert(contentsOf: new, at: i) }
                    else { blocks.insert(contentsOf: new, at: i + 1) }
                }
                BlockOps.ensureTrailingParagraph(&blocks)
                registerUndo("AI replace", before: before)
                self.selection = nil
                save()
                return
            }
        } else {
            // No selection: below the last non-empty block.
            anchor = max(0, (blocks.lastIndex { !$0.isEmptyParagraph } ?? -1))
            if blocks.isEmpty { blocks = [Block()] }
        }
        let caret = BlockOps.insertMarkdown(&blocks, after: blocks.isEmpty ? -1 : anchor, markdown: markdown)
        registerUndo("AI insert", before: before)
        focus(caret)
        save()
    }
}

struct TableCellTarget: Equatable {
    var blockID: UUID
    var row: Int
    var col: Int
    var token = UUID()
}
