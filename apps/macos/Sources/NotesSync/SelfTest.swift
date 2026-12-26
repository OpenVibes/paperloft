import AppKit
import SwiftUI
import NotesSyncCore

/// Development aid: `NOTESSYNC_SELFTEST=1` drives the real editor (real text views in the real
/// window) through typing, Return, Backspace, Markdown shortcuts, the slash menu and formatting, and
/// checks what ends up in the local database. Prints PASS/FAIL lines and exits non-zero on failure.
enum SelfTest {
    static var isActive: Bool { ProcessInfo.processInfo.environment["NOTESSYNC_SELFTEST"] != nil }

    /// `NOTESSYNC_SELFTEST=live` + `NOTESSYNC_LIVE_URL=http://host:8800` runs the whole app model against a real server.
    static var isLive: Bool { ProcessInfo.processInfo.environment["NOTESSYNC_SELFTEST"] == "live" }

    @MainActor
    static func makeModel() -> AppModel {
        let store = try! LocalStore.inMemory()
        if isLive { return AppModel(store: store, tokens: InMemoryTokenStore()) }
        let model = AppModel(store: store, tokens: InMemoryTokenStore(AuthTokens(access: "demo", refresh: "demo")))
        model.installDemoSession(username: "selftest")
        return model
    }

    @MainActor
    static func schedule(_ model: AppModel) {
        Task { @MainActor in
            var failures = 0
            func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
                print("\(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : "  " + detail())")
                if !ok { failures += 1 }
            }
            @MainActor func settle(_ ms: Int = 200) async {
                // Undo groups close when an event comes in, so let one through.
                if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(e, atStart: false) }
                try? await Task.sleep(for: .milliseconds(60))
                // wait until every pending focus move has been applied and held keystrokes replayed
                var waited = 0
                while (model.editor.pendingFocus != nil || !model.editor.typeAhead.isEmpty), waited < 3000 {
                    try? await Task.sleep(for: .milliseconds(25)); waited += 25
                }
                try? await Task.sleep(for: .milliseconds(max(0, ms - 140)))
            }
            @MainActor func firstResponder() -> BlockNSTextView? {
                // The window may not be key when the app was started from a script; use the app's own window.
                let w = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
                return w?.firstResponder as? BlockNSTextView
            }
            @MainActor func stored(_ id: String) -> String { model.store.page(id: id)?.page.content ?? "<missing>" }
            @MainActor func type(_ s: String) {
                guard let tv = firstResponder() else { return }
                for ch in s {
                    tv.insertText(String(ch), replacementRange: tv.selectedRange())
                }
            }
            @MainActor func command(_ sel: Selector) { firstResponder()?.doCommand(by: sel) }

            setvbuf(stdout, nil, _IOLBF, 0)
            await settle(1200)
            if !AppDelegate.quiet { NSApp.activate(ignoringOtherApps: true) }
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            await settle(300)
            if isLive { await runLive(model); return }
            model.newPage()
            await settle(600)
            guard let pageID = model.currentPageID else { print("FAIL no page"); NSApp.terminate(nil); return }

            // Title
            check("title focused after New page", firstResponder()?.isTitle == true)
            type("Self test")
            await settle()
            check("title saved", model.store.page(id: pageID)?.page.title == "Self test", model.store.page(id: pageID)?.page.title ?? "")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            check("Return in title focuses first block", firstResponder()?.isTitle == false && firstResponder()?.blockID == model.editor.blocks.first?.id)

            // Heading shortcut, Return, list continuation, ending the list
            type("# ")
            await settle()
            check("'# ' converts to heading", model.editor.blocks.first?.kind == .heading(1), "\(model.editor.blocks)")
            type("Shopping")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            check("Return after heading makes paragraph", model.editor.blocks.count >= 2 && model.editor.blocks[safe: 1]?.kind == .paragraph)
            var waited = 0
            while firstResponder()?.blockID != model.editor.blocks[safe: 1]?.id, waited < 4000 { await settle(50); waited += 50 }
            print("note: focus took \(waited + 200) ms; pendingFocus=\(String(describing: model.editor.pendingFocus))")
            check("focus moved to the new block", firstResponder()?.blockID == model.editor.blocks[safe: 1]?.id)
            type("- ")
            await settle()
            check("'- ' converts to bullet", model.editor.blocks[safe: 1]?.kind == .bullet)
            type("milk")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            type("eggs")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            check("Return continues the list", model.editor.blocks[safe: 3]?.kind == .bullet && model.editor.blocks[safe: 3]?.text == "")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            check("Return on empty item ends the list", model.editor.blocks[safe: 3]?.kind == .paragraph, "\(String(describing: model.editor.blocks[safe: 3]?.kind))")
            check("saved so far", stored(pageID) == "# Shopping\n\n- milk\n- eggs\n", stored(pageID).debugDescription)

            // Tab / Shift-Tab on a list item: go up to "eggs" and indent it
            command(#selector(NSResponder.moveUp(_:)))
            await settle()
            check("Up arrow on first line moves to previous block", firstResponder()?.blockID == model.editor.blocks[safe: 2]?.id, "\(String(describing: firstResponder()?.blockID))")
            command(#selector(NSResponder.insertTab(_:)))
            await settle()
            check("Tab indents list item", model.editor.blocks[safe: 2]?.indent == 1)
            check("indent saved with 2 spaces", stored(pageID) == "# Shopping\n\n- milk\n  - eggs\n", stored(pageID).debugDescription)
            command(#selector(NSResponder.insertBacktab(_:)))
            await settle()
            check("Shift-Tab outdents", model.editor.blocks[safe: 2]?.indent == 0)

            // Backspace at start of a block merges into previous
            command(#selector(NSResponder.moveToBeginningOfLine(_:)))
            command(#selector(NSResponder.deleteBackward(_:)))
            await settle()
            check("Backspace at start of a list item turns it into a paragraph", model.editor.blocks[safe: 2]?.kind == .paragraph, "\(String(describing: model.editor.blocks[safe: 2]?.kind))")
            command(#selector(NSResponder.deleteBackward(_:)))
            await settle()
            check("Backspace at start of paragraph merges into previous", model.editor.blocks[safe: 1]?.text == "milkeggs", "\(model.editor.blocks.map(\.text))")

            // Bold with the Format-menu action, via the real selection
            if let tv = firstResponder() {
                tv.setSelectedRange(NSRange(location: 0, length: 4))
                tv.toggleBold(nil)
            }
            await settle()
            check("toggleBold wraps the selection", model.editor.blocks[safe: 1]?.text == "**milk**eggs", model.editor.blocks[safe: 1]?.text ?? "")
            check("bold saved", stored(pageID) == "# Shopping\n\n- **milk**eggs\n", stored(pageID).debugDescription)
            if let tv = firstResponder() { tv.setSelectedRange(NSRange(location: 2, length: 4)); tv.toggleBold(nil) }
            await settle()
            check("toggleBold again unwraps", model.editor.blocks[safe: 1]?.text == "milkeggs", model.editor.blocks[safe: 1]?.text ?? "")

            // Slash menu: new paragraph at the end, type /todo, Return
            if let last = model.editor.blocks.last { model.editor.focus(EditorCaret(index: model.editor.blocks.count - 1, offset: 0)); _ = last }
            await settle()
            type("/todo")
            await settle()
            check("slash menu opens on '/'", model.editor.slash != nil && model.editor.slash?.items.first?.id == "todo", "\(String(describing: model.editor.slash))")
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            check("slash menu converts block", model.editor.blocks.last(where: { $0.kind != .paragraph || !$0.text.isEmpty })?.kind == .todo(checked: false), "\(model.editor.blocks.map(\.kind))")
            check("slash text removed", !model.editor.blocks.contains { $0.text.contains("/todo") })
            type("pay rent")
            await settle()

            // Toggle the checkbox
            if let i = model.editor.blocks.firstIndex(where: { $0.kind == .todo(checked: false) }) {
                model.editor.toggleTodo(model.editor.blocks[i].id)
            }
            await settle()
            check("to-do toggled and saved", stored(pageID).hasSuffix("- [x] pay rent\n"), stored(pageID).debugDescription)

            // Typing a divider
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            command(#selector(NSResponder.insertNewline(_:)))   // ends the to-do list
            await settle()
            type("---")
            await settle()
            check("'---' makes a divider", model.editor.blocks.contains { $0.kind == .divider }, "\(model.editor.blocks.map { "\($0.kind):\($0.text)" }) focus=\(String(describing: firstResponder()?.blockID))")
            type("after")
            await settle()
            check("content round-trips", Markdown.serialize(Markdown.parse(stored(pageID))) == stored(pageID))

            // Undo a structural change
            let before = model.editor.blocks.count
            command(#selector(NSResponder.insertNewline(_:)))
            await settle()
            model.editor.undoStack.undo()
            await settle()
            check("undo restores block structure", model.editor.blocks.count == before, "\(model.editor.blocks.count) vs \(before)")

            // Multi-line paste turns Markdown into blocks
            model.editor.focus(EditorCaret(index: model.editor.blocks.count - 1, offset: 0))
            await settle()
            if let tv = firstResponder() {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("## Pasted\n\n- a\n- b\n", forType: .string)
                tv.paste(nil)
            }
            await settle()
            check("multi-line paste becomes blocks", model.editor.blocks.contains { $0.kind == .heading(2) && $0.text == "Pasted" } && model.editor.blocks.filter { $0.kind == .bullet }.count >= 3, "\(model.editor.blocks.map(\.kind))")

            await runTable(model, pageID: pageID, check: check, settle: settle)
            await runLongPage(model, check: check, settle: settle)
            await runPDF(model, check: check, settle: settle)
            model.open(pageID)
            await settle()

            // Autosave marked the page dirty and bumped the version
            let lp = model.store.page(id: pageID)!
            check("page is dirty with a bumped local_version", lp.dirty && lp.localVersion > 5, "v\(lp.localVersion)")

            await runUndo(model, check: { check($0, $1, $2()) }, settle: settle)
            await runCover(model, check: { check($0, $1, $2()) }, settle: settle)
            await runCollections(model, check: { check($0, $1, $2()) }, settle: settle)
            // Workspaces: create, move Open -> A -> B -> Open, delete safely
            let wsA = model.newWorkspace(name: "Work", icon: "💼")
            let wsB = model.newWorkspace(name: "Home", icon: "🏠")
            let wp = model.newPage(workspace: nil, title: "Movable")
            check("new page in Personal has nil workspace", model.tree.effectiveWorkspaceId(of: wp) == nil)
            model.movePage(wp, toParent: nil, workspace: wsA)
            check("page moved into workspace A", model.tree.effectiveWorkspaceId(of: wp) == wsA)
            model.movePage(wp, toParent: nil, workspace: wsB)
            check("page moved from A to B", model.tree.effectiveWorkspaceId(of: wp) == wsB)
            model.deleteWorkspace(wsB)
            check("deleting workspace returns page to Personal safely", model.tree.effectiveWorkspaceId(of: wp) == nil && model.tree.isLive(wp))
            model.deleteWorkspace(wsA)
            model.moveToTrash(wp)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// ⌘Z, ⇧⌘Z and ⌘⌫ through the real menu items, in the text and in the sidebar.
    @MainActor
    private static func runUndo(_ model: AppModel, check: (String, Bool, @autoclosure () -> String) -> Void,
                                settle: @MainActor (Int) async -> Void) async {
        @MainActor func menu(_ key: String, _ mask: NSEvent.ModifierFlags = .command) async {
            for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                m.update()
                if let i = m.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == mask }) {
                    if !m.items[i].isEnabled { print("FAIL menu item \(m.items[i].title) is off") }
                    m.performActionForItem(at: i)
                    await settle(350)
                    return
                }
            }
            check("there is a menu item for \(key)", false, "")
        }
        @MainActor func focused() -> BlockNSTextView? { AppDelegate.focusedText as? BlockNSTextView }
        @MainActor func type(_ s: String) { for ch in s { if let tv = focused() { tv.insertText(String(ch), replacementRange: tv.selectedRange()) } } }
        @MainActor func text(_ id: String) -> String { model.store.page(id: id)?.page.content ?? "<missing>" }
        @MainActor func page(_ id: String) -> Page? { model.store.page(id: id)?.page }
        let undoItems = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).filter { $0.keyEquivalent == "z" }.count
        check("one Undo and one Redo in the menus", undoItems == 2, "\(String(describing: undoItems))")

        let a = model.newPage(title: "")
        await settle(500)
        type("Alpha")
        await settle(200)
        focused()?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await settle(300)
        type("hello world")
        await settle(200)
        check("typed", text(a) == "hello world\n", text(a).debugDescription)
        await menu("z")
        check("Undo takes back typing", text(a).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && focused()?.string == "", "\(text(a).debugDescription) \(focused()?.string ?? "-")")
        await menu("z", [.command, .shift])
        check("Redo types it again", text(a) == "hello world\n" && focused()?.string == "hello world", text(a).debugDescription)
        check("the caret is after the text", focused()?.selectedRange().location == 11, "\(String(describing: focused()?.selectedRange()))")

        // A pause makes a new step; deleting is its own step.
        await settle(1900)
        type(" again")
        await settle(200)
        focused()?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        focused()?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        await settle(200)
        check("deleted two letters", text(a) == "hello world aga\n", text(a).debugDescription)
        await menu("z")
        check("Undo brings the deleted letters back", text(a) == "hello world again\n", text(a).debugDescription)
        await menu("z")
        check("Undo stops at the pause", text(a) == "hello world\n", text(a).debugDescription)

        // Syncing the same text back must not cost the history; another device's text must.
        if var p = page(a) { p.rev += 1; model.store.applyPulled([p], cursor: 900) }
        await settle(300)
        await menu("z")
        check("Undo still works after a sync", text(a).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text(a).debugDescription)
        await menu("z", [.command, .shift])

        // Another page, then back through the history.
        let b = model.newPage(title: "Beta")
        await settle(500)
        focused()?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await settle(300)
        type("second page")
        await settle(200)
        await menu("z")
        check("Undo on the second page", text(b).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text(a) == "hello world\n", text(b).debugDescription)
        await menu("z")
        check("Undo goes back to the page it belongs to", model.currentPageID == a && text(a).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(model.currentPageID == a) \(text(a).debugDescription)")
        await menu("z")
        check("Undo takes back the title", page(a)?.title == "" && model.editor.title == "", page(a)?.title ?? "-")
        await menu("z", [.command, .shift])
        await menu("z", [.command, .shift])
        check("Redo brings title and text back", page(a)?.title == "Alpha" && text(a) == "hello world\n", "\(page(a)?.title ?? "-") \(text(a).debugDescription)")

        // ⌘⌫ in text deletes the line, elsewhere the page.
        model.editor.focusEnd()
        await settle(300)
        await menu("\u{8}")
        check("⌘⌫ in text deletes the line, not the page", model.tree.isLive(a) && focused()?.string == "", "\(model.tree.isLive(a)) \(focused()?.string ?? "-")")
        await menu("z")
        check("and Undo brings the line back", text(a) == "hello world\n", text(a).debugDescription)
        model.leaveText()
        check("a click in the sidebar takes the caret out of the text", AppDelegate.focusedText == nil, "")
        await menu("\u{8}")
        check("⌘⌫ moves the page to the Trash", !model.tree.isLive(a) && page(a)?.deletedAt != nil && model.currentPageID != a, "")
        await menu("z")
        check("Undo brings the page back and opens it", model.tree.isLive(a) && model.currentPageID == a, "\(model.tree.isLive(a)) \(String(describing: model.currentPageID))")
        await menu("z", [.command, .shift])
        check("Redo deletes it again", !model.tree.isLive(a), "")
        await menu("z")

        // Sidebar: move, rename, icon, workspaces.
        let ws = model.newWorkspace(name: "Work", icon: "💼")
        model.movePage(b, toParent: nil, workspace: ws)
        model.rename(b, to: "Gamma")
        model.setIcon(b, "🌿")
        await menu("z")
        check("Undo a new icon", page(b)?.icon == nil && page(b)?.title == "Gamma", "")
        await menu("z")
        check("Undo a rename", page(b)?.title == "Beta", page(b)?.title ?? "-")
        await menu("z")
        check("Undo a move", page(b)?.workspaceId == nil, "")
        await menu("z", [.command, .shift])
        check("Redo the move", page(b)?.workspaceId == ws, "")
        model.deleteWorkspace(ws)
        check("the workspace is gone", page(b)?.workspaceId == nil && model.tree.workspaces.isEmpty, "")
        await menu("z")
        let back = model.tree.workspaces.first
        check("Undo brings a workspace back with its pages", back?.workspace.name == "Work" && back?.workspace.icon == "💼" && page(b)?.workspaceId == back?.id, "")
        await menu("z")
        check("Undo reaches past it", page(b)?.workspaceId == nil && model.tree.workspaces.count == 1, "")
        await menu("z", [.command, .shift])
        check("Redo moves into the new workspace", page(b)?.workspaceId == back?.id, "")
        if let id = back?.id { model.deleteWorkspace(id) }

        // Restoring an old version is one step.
        model.open(a)
        await settle(300)
        model.editor.replacePage(with: "# Old\n\nversion\n", undoName: "Restore Version")
        check("an old version can be put back", text(a) == "# Old\n\nversion\n", text(a).debugDescription)
        await menu("z")
        check("and undone", text(a) == "hello world\n", text(a).debugDescription)

        // Another device changed the page: undo must not overwrite that.
        model.editor.focusEnd()
        await settle(300)
        type("!")
        await settle(200)
        if var p = page(a) {
            p.content = "from the phone\n"; p.rev += 5
            model.store.update(id: a) { $0.content = "from the phone\n" }
            model.editor.storeChanged(model.store.page(id: a)!)
        }
        await settle(200)
        await menu("z")
        check("Undo never overwrites another device's text", text(a) == "from the phone\n", text(a).debugDescription)
        model.moveToTrash(a); model.moveToTrash(b)
        model.editor.undoStack.removeAll()
    }

    /// Tables: selecting, highlighting, copying, typing and undo in real cells, with real mouse events.
    @MainActor
    private static func runTable(_ model: AppModel, pageID: String, check: (String, Bool, @autoclosure () -> String) -> Void,
                                 settle wait: @MainActor (Int) async -> Void) async {
        /// Undo groups close when an event comes in, so let one through.
        @MainActor func settle(_ ms: Int) async {
            if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(e, atStart: false) }
            await wait(ms)
        }
        func edit(_ key: String, _ flags: NSEvent.ModifierFlags = .command) {
            guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { m in m.items.contains { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == flags } }),
                  let i = menu.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == flags }) else { print("FAIL no menu item \(key)"); return }
            menu.update()
            if !menu.items[i].isEnabled { print("FAIL menu item \(menu.items[i].title) is off") }
            menu.performActionForItem(at: i)
        }
        let editor = model.editor
        let before = model.store.page(id: pageID)?.page.content ?? ""
        editor.insertBlocks("| # | Name | What |\n|---:|---|---|\n| 1 | Watchkeep ✅ | Keeps things → up |\n| 2 | Voxdrop | Voice memo |\n", at: nil, undoName: "Insert")
        await settle(900)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = window.contentView else { return }
        func gridView() -> TableGridView? {
            var stack: [NSView] = [content]
            while let v = stack.popLast() { if let g = v as? TableGridView { return g }; stack += v.subviews }
            return nil
        }
        /// The text view of a cell, as a click in it makes it.
        func cell(_ r: Int, _ c: Int) -> TableCellNSTextView? { gridView()?.makeLive(CellID(row: r, col: c)) }
        func liveCount() -> Int { gridView()?.subviews.filter { $0 is TableCellNSTextView }.count ?? -1 }
        func grid() -> MarkdownTable? { editor.blocks.first { $0.kind == .table }.flatMap { editor.table(of: $0) } }
        /// A real press, drag and release between two points of two cells.
        func drag(_ a: TableCellNSTextView, _ pa: NSPoint, _ b: TableCellNSTextView, _ pb: NSPoint, clicks: Int = 1) {
            func event(_ t: NSEvent.EventType, _ v: NSView, _ p: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseDragged, b, pb), atStart: false)
            NSApp.postEvent(event(.leftMouseUp, b, pb), atStart: false)
            let down = event(.leftMouseDown, a, pa)
            a.mouseDown(with: down)
        }
        check("an untouched table has no text views", liveCount() == 0 && gridView()?.table.rows.count == 2, "\(liveCount())")
        guard let name = cell(0, 1), let what = cell(0, 2), let vox = cell(1, 1) else { check("cells exist", false, ""); return }
        check("a cell fills its row", abs(name.bounds.height - what.bounds.height) < 1, "\(name.bounds) \(what.bounds)")
        let vis = TextLayout.styled("Keeps **things** up", base: TableBlockView.attributes(header: false))
        check("drawn text hides its marks", vis.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor == .clear, "")

        // Drag over the text of one cell
        let mid = name.bounds.midY
        drag(name, NSPoint(x: 1, y: mid), name, NSPoint(x: name.bounds.width - 1, y: mid))
        await settle(250)
        check("dragging in a cell selects its text, icons included", (name.string as NSString).substring(with: name.selectedRange()) == "Watchkeep ✅", "\(name.selectedRange())")
        check("format bar shows over a cell", editor.formatBar.isVisible && editor.formatBar.target === name, "")
        name.toggleHighlight(nil)
        await settle(250)
        check("highlighting a cell is saved", grid()?.rows[0][1] == "==Watchkeep ✅==", "\(grid()?.rows ?? [])")
        let bg = name.textStorage?.attribute(.backgroundColor, at: 3, effectiveRange: nil) as? NSColor
        check("the highlight is drawn", bg == Theme.noteBackground(.yellow), "\(String(describing: bg))")
        editor.undoStack.undo()
        await settle(250)
        check("undo removes the highlight", grid()?.rows[0][1] == "Watchkeep ✅" && name.string == "Watchkeep ✅", "\(grid()?.rows ?? []) \(name.string)")
        editor.undoStack.redo()
        await settle(250)
        check("redo brings it back", grid()?.rows[0][1] == "==Watchkeep ✅==", "\(grid()?.rows ?? [])")

        // Drag across cells
        drag(name, NSPoint(x: 4, y: mid), cell(1, 2)!, NSPoint(x: 8, y: 8))
        await settle(250)
        check("dragging across cells selects them", name.controller?.range?.cells.count == 4, "\(String(describing: name.controller?.range))")
        check("the marks stay hidden while cells are selected", name.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .clear, "")
        name.copy(nil)
        check("copying cells gives tab-separated text", NSPasteboard.general.string(forType: .string) == "Watchkeep ✅\tKeeps things → up\nVoxdrop\tVoice memo", NSPasteboard.general.string(forType: .string) ?? "nil")
        name.toggleHighlight(nil)
        await settle(250)
        check("highlighting selected cells", grid()?.rows == [["1", "==Watchkeep ✅==", "==Keeps things → up=="], ["2", "==Voxdrop==", "==Voice memo=="]], "\(grid()?.rows ?? [])")
        name.toggleHighlight(nil)
        await settle(250)
        check("highlighting again removes it", grid()?.rows == [["1", "Watchkeep ✅", "Keeps things → up"], ["2", "Voxdrop", "Voice memo"]], "\(grid()?.rows ?? [])")
        name.applyColor(.red, background: false)
        await settle(250)
        check("coloring selected cells", grid()?.rows[1][1] == "[Voxdrop]{.red}", "\(grid()?.rows ?? [])")
        editor.undoStack.undo()
        await settle(250)
        check("one undo takes back all the cells", grid()?.rows == [["1", "Watchkeep ✅", "Keeps things → up"], ["2", "Voxdrop", "Voice memo"]], "\(grid()?.rows ?? [])")
        name.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        check("Escape clears the selection", name.controller?.range == nil, "")

        // Typing: saved at once, spaces and lone backticks kept, undone in one step
        name.controller?.focus(vox.cell)
        for ch in " `x" { vox.insertText(String(ch), replacementRange: vox.selectedRange()); await settle(60) }
        check("typing keeps spaces and backticks", vox.string == "Voxdrop `x" && grid()?.rows[1] == ["2", "Voxdrop `x", "Voice memo"], "\(vox.string) \(grid()?.rows ?? [])")
        check("saved table still has 3 columns", Markdown.parse(model.store.page(id: pageID)?.page.content ?? "").first { $0.kind == .table }.flatMap { MarkdownTable.parse($0.text) }?.columnCount == 3, "")
        edit("z")
        await settle(250)
        check("undo takes back the typing", vox.string == "Voxdrop" && grid()?.rows[1][1] == "Voxdrop", "\(vox.string.debugDescription) \(grid()?.rows ?? [])")

        // Keyboard
        name.controller?.focus(vox.cell)
        vox.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("Tab goes to the next cell", (window.firstResponder as? TableCellNSTextView)?.cell == CellID(row: 1, col: 2), "")
        (window.firstResponder as? TableCellNSTextView)?.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await settle(400)
        check("Tab in the last cell adds a row", grid()?.rows.count == 3 && (window.firstResponder as? TableCellNSTextView)?.cell == CellID(row: 2, col: 0), "\(String(describing: (window.firstResponder as? TableCellNSTextView)?.cell))")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("3\tSafehold\n4\tSeekbay", forType: .string)
        (window.firstResponder as? TableCellNSTextView)?.paste(nil)
        await settle(400)
        check("pasting cells fills the grid", grid()?.rows.suffix(2) == [["3", "Safehold", ""], ["4", "Seekbay", ""]], "\(grid()?.rows ?? [])")
        cell(0, 0)?.selectAll(nil); cell(0, 0)?.controller?.selectAll()
        check("the whole table can be selected", cell(0, 0)?.controller?.range?.cells.count == 15, "\(String(describing: cell(0, 0)?.controller?.range))")
        cell(-1, 0)?.controller?.clearCells()
        await settle(300)
        check("Delete empties the selected cells", grid()?.rows.allSatisfy { $0 == ["", "", ""] } == true && grid()?.header == ["", "", ""], "\(String(describing: grid()))")
        editor.undoStack.undo()
        await settle(300)
        check("and undo brings them back", grid()?.rows[0] == ["1", "Watchkeep ✅", "Keeps things → up"], "\(grid()?.rows ?? [])")
        if let t = editor.blocks.first(where: { $0.kind == .table }) { editor.deleteBlock(t.id) }
        await settle(300)
        check("the rest of the page is untouched", (model.store.page(id: pageID)?.page.content ?? "") == before, "")

        await runGrid(model, window: window, grid: gridView, table: grid, check: check, settle: settle)

        // A big table has to open quickly, and only its visible rows may exist
        let big = MarkdownTable(header: (1...8).map { "Column \($0)" }, rows: (1...100).map { r in (1...8).map { "Row \(r) cell \($0)" } })
        let start = Date()
        editor.insertBlocks(big.serialize() + "\n", at: nil, undoName: "Insert")
        var waited = 0
        while gridView()?.table.rows.count != 100, waited < 8000 { try? await Task.sleep(for: .milliseconds(5)); waited += 5 }
        print("note: 100 x 8 table took \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        await settle(300)
        let shownRows = gridView()?.subviews.filter { $0 is TableRowView && !$0.isHidden }.count ?? 0
        check("100-row table opens with only the rows on screen", shownRows > 5 && shownRows < 60, "\(shownRows)")
        if let c = cell(50, 3) {
            c.controller?.focus(c.cell)
            let t0 = Date()
            for ch in "typing" { c.insertText(String(ch), replacementRange: c.selectedRange()); try? await Task.sleep(for: .milliseconds(1)); content.layoutSubtreeIfNeeded() }
            print("note: a keystroke in it takes \(Int(Date().timeIntervalSince(t0) * 1000) / 6) ms")
        }
        if let t = editor.blocks.first(where: { $0.kind == .table }) { editor.deleteBlock(t.id) }
        await settle(300)
    }

    /// Dragging a column's edge, and a checkbox, with real mouse events.
    @MainActor
    private static func runGrid(_ model: AppModel, window: NSWindow, grid gridView: @escaping () -> TableGridView?, table: @escaping () -> MarkdownTable?,
                                check: (String, Bool, @autoclosure () -> String) -> Void, settle: @MainActor (Int) async -> Void) async {
        let editor = model.editor
        editor.insertBlocks("| Task | Done | Note |\n|---|---|---|\n| One | [ ] | A longer note that has to wrap when its column gets narrow |\n| Two | [x] ok | b |\n", at: nil, undoName: "Insert")
        await settle(700)
        guard let g = gridView() else { check("grid exists", false, ""); return }
        func event(_ t: NSEvent.EventType, _ p: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: g.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let before = zip(g.xs, g.xs.dropFirst()).map { $1 - $0 }, h = g.size.height
        let edge = NSPoint(x: g.xs[1], y: 12)
        check("a column edge is found in the header only", g.resizeColumn(at: edge) == 0 && g.resizeColumn(at: NSPoint(x: g.xs[1], y: g.ys[1] + 6)) == nil, "")
        g.mouseDown(with: event(.leftMouseDown, edge))
        for d in stride(from: 10, through: 90, by: 10) { g.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: edge.x + CGFloat(d), y: 12))); await settle(20) }
        check("the column follows the pointer", abs(g.xs[1] - before[0] - 90) < 1.5, "\(g.xs) \(before)")
        check("nothing is saved while dragging", table()?.widths == [nil, nil, nil], "\(table()?.widths ?? [])")
        g.mouseUp(with: event(.leftMouseUp, NSPoint(x: edge.x + 90, y: 12)))
        await settle(300)
        check("the width is saved, the others keep theirs", table()?.widths == [Int(before[0]) + 90, Int(before[1]), Int(before[2])], "\(table()?.widths ?? []) \(before)")
        // The last column, made narrow: its text wraps and the row grows.
        let last = NSPoint(x: g.xs[3] - 1, y: 12)
        g.mouseDown(with: event(.leftMouseDown, last))
        g.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: last.x - before[2] + 90, y: 12)))
        await settle(60)
        g.mouseUp(with: event(.leftMouseUp, NSPoint(x: last.x - before[2] + 90, y: 12)))
        await settle(300)
        check("a narrow column wraps its text", g.size.height > h + 30 && abs(g.frame.height - g.size.height) < 1, "\(h) \(g.size) \(g.frame)")
        editor.undoStack.undo()
        await settle(300)
        check("undo takes back one resize", table()?.widths.last == Int(before[2]) && abs(g.size.height - h) < 1, "\(table()?.widths ?? []) \(g.size)")
        g.mouseDown(with: event(.leftMouseDown, NSPoint(x: g.xs[1], y: 12), clicks: 2))
        await settle(300)
        check("double-click fits the column to its text", (table()?.widths[0] ?? 999) < Int(before[0]) + 1, "\(table()?.widths ?? [])")
        g.controller?.resetWidths()
        await settle(300)
        check("widths can be reset", table()?.widths == [nil, nil, nil] && (0..<3).allSatisfy { abs(g.xs[$0 + 1] - g.xs[$0] - before[$0]) < 1 }, "\(g.xs)")
        // Tick a box by clicking it
        let box = g.checkboxRect(CellID(row: 0, col: 1))
        NSApp.postEvent(event(.leftMouseUp, NSPoint(x: box.midX, y: box.midY)), atStart: false)
        g.mouseDown(with: event(.leftMouseDown, NSPoint(x: box.midX, y: box.midY)))
        await settle(300)
        check("a click ticks a drawn checkbox", table()?.rows[0][1] == "[x]", "\(table()?.rows ?? [])")
        if let t = editor.blocks.first(where: { $0.kind == .table }) { editor.deleteBlock(t.id) }
        await settle(300)
    }

    /// A long page: only what is near the screen exists, nothing jumps, and the caret survives scrolling.
    @MainActor
    private static func runLongPage(_ model: AppModel, check: (String, Bool, @autoclosure () -> String) -> Void, settle: @MainActor (Int) async -> Void) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = window.contentView else { return }
        var md = ""
        for i in 0..<120 {
            md += "## Part \(i)\n\nSome **bold** words, a [link](https://example.com/\(i)) and enough plain text after them to need a second line on any window this test runs in, whatever its size.\n\n- one\n- two\n  - deeper\n1. first\n\n- [ ] a task\n\n> a quote\n\n> [!NOTE]\n> a note\n\n```swift\nlet x = \(i)\nprint(x)\n```\n\n---\n\n"
        }
        let id = model.newPage(title: "Long page")
        model.store.setContent(id: id, md)
        model.editor.load(pageID: id)
        await settle(900)
        func all() -> [BlockNSTextView] {
            var out: [BlockNSTextView] = [], stack: [NSView] = [content]
            while let v = stack.popLast() { if let t = v as? BlockNSTextView, !t.isTitle { out.append(t) }; stack += v.subviews }
            return out
        }
        func scroller() -> NSScrollView? { all().first?.enclosingScrollView }
        let count = model.editor.blocks.count
        check("a long page makes few text views", all().count > 5 && all().count < 160, "\(all().count) of \(count)")
        guard let sv = scroller(), let doc = sv.documentView else { check("page scrolls", false, ""); return }
        let total = doc.frame.height
        // Caret in the third block, then far away and back
        model.editor.focus(EditorCaret(index: 1, offset: 3))
        await settle(300)
        let caret = window.firstResponder as? BlockNSTextView
        func go(_ y: CGFloat) async { sv.contentView.scroll(to: NSPoint(x: 0, y: y)); sv.reflectScrolledClipView(sv.contentView); await settle(260) }
        var worst: CGFloat = 0
        for f in [0.3, 0.55, 0.8, 1.0, 0.6, 0.2] { await go((doc.frame.height - sv.contentView.bounds.height) * f); worst = max(worst, abs(doc.frame.height - total)) }
        check("the page keeps its height while scrolling", worst < 1.5, "off by \(worst)")
        // Every row that exists must be exactly as high as the room kept for it.
        var wrong = ""
        for tv in all() where tv.window?.firstResponder !== tv {
            let real = tv.height(forWidth: tv.bounds.width), kept = TextLayout.height(of: tv.blockKind, tv.string, width: tv.bounds.width)
            if abs(real - kept) > 0.5 || abs(tv.frame.height - real) > 0.5 { wrong = "\(tv.blockKind) real \(real) kept \(kept) frame \(tv.frame.height)" }
        }
        check("kept heights match the real ones", wrong.isEmpty, wrong)
        check("the caret stays in its block when scrolled away", caret != nil && window.firstResponder === caret && caret?.window != nil, "")
        await go(0)
        caret?.insertText("ok ", replacementRange: caret!.selectedRange())
        await settle(300)
        check("typing still works there", model.editor.blocks[1].text.contains("ok "), model.editor.blocks[1].text)
        let far = model.editor.blocks.lastIndex { $0.kind == .quote } ?? 0
        model.editor.focus(EditorCaret(index: far, offset: 0))
        await settle(500)
        check("a far block can take the caret", (window.firstResponder as? BlockNSTextView)?.blockID == model.editor.blocks[far].id, "")
        model.moveToTrash(id)
        await settle(300)
    }

    /// The cover's buttons: they stay while the pointer is on the header, also after scrolling under a still
    /// pointer and after the picker closes, and go a moment after it leaves.
    @MainActor
    private static func runCover(_ model: AppModel, check: (String, Bool, @autoclosure () -> String) -> Void, settle: @MainActor (Int) async -> Void) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = window.contentView else { return }
        defer { PointerArea.testPointer = nil }
        let page = model.newPage(title: "With a cover")
        model.store.setContent(id: page, String(repeating: "Enough text to scroll.\n\n", count: 120))
        model.editor.load(pageID: page)
        model.setCover(page, "preset:dusk")
        PointerArea.testPointer = NSPoint(x: -5000, y: -5000)
        await settle(700)
        func areas() -> [PointerAreaView] {
            var stack: [NSView] = [content], out: [PointerAreaView] = []
            while let v = stack.popLast() { if let a = v as? PointerAreaView { out.append(a) }; stack += v.subviews }
            return out
        }
        guard let banner = areas().first(where: { abs($0.frame.height - CoverBanner.height) < 1 }), let scroll = banner.enclosingScrollView else {
            check("the cover follows the pointer", false, "\(areas().map(\.frame))"); return
        }
        check("the pointer starts away from the cover", !banner.isInside, "")
        func scrollTo(_ y: CGFloat) async {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            await settle(250)
        }
        // A point on the banner; the pointer never moves again below, only the page does.
        PointerArea.testPointer = window.convertPoint(toScreen: banner.convert(NSPoint(x: banner.bounds.midX, y: banner.bounds.midY), to: nil))
        banner.check()
        check("the cover knows the pointer is on it", banner.isInside, "")
        await scrollTo(900)
        check("scrolled away under a still pointer", !banner.isInside && scroll.contentView.bounds.minY > 400, "at \(scroll.contentView.bounds) of \(scroll.documentView?.frame.height ?? 0), banner \(banner.visibleRect) in window \(banner.window != nil), areas \(areas().map { ($0 === banner, $0.isInside) })")
        await scrollTo(0)
        check("scrolled back under a still pointer", banner.isInside, "")
        model.coverPickerFor = .page(page)
        await settle(700)
        let popover = NSApp.windows.first { $0 !== window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        check("Change cover in the sidebar's menu opens the picker", model.coverPickerFor == nil && popover != nil, "\(NSApp.windows.map { String(describing: type(of: $0)) })")
        popover?.close()
        await settle(500)
        check("still on the cover after the picker closes", banner.isInside, "")

        let hover = HeaderHover()
        hover.grace = .milliseconds(300)
        hover.set(.cover, true)
        hover.set(.title, true)
        hover.set(.cover, false)
        await settle(500)
        check("the buttons stay between the cover and the title", hover.visible, "")
        hover.set(.title, false)
        check("the buttons stay a moment after the pointer leaves", hover.visible, "")
        await settle(700)
        check("then they go", !hover.visible, "")
        hover.set(.cover, true); hover.set(.cover, false); hover.set(.cover, true)
        await settle(600)
        check("coming back in time keeps them", hover.visible, "")
        model.moveToTrash(page)
        await settle(300)
    }

    /// A PDF in the page: loaded, turned with the buttons' page number, and the wheel passes through until it is clicked.
    @MainActor
    private static func runPDF(_ model: AppModel, check: (String, Bool, @autoclosure () -> String) -> Void, settle: @MainActor (Int) async -> Void) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let content = window.contentView else { return }
        check("the slash menu finds PDF import", SlashMenu.items(matching: "pdf").first?.id == "pdf", "")
        let id = "0f0f0f0f-2222-4222-8333-444455556666"
        UserDefaults.standard.removeObject(forKey: "pdf.closed.\(id)")
        await FileCache.shared.store(Snapshot.demoPDF(), id: id)
        let page = model.newPage(title: "With a PDF")
        let link = "[📄 Tomatoes.pdf](nsfile://\(id))"
        model.store.setContent(id: page, "Above\n\n\(link)\n\n" + String(repeating: "Below, enough text to scroll.\n\n", count: 160))
        model.editor.load(pageID: page)
        func find() -> InlinePDFView? {
            var stack: [NSView] = [content]
            while let v = stack.popLast() { if let p = v as? InlinePDFView { return p }; stack += v.subviews }
            return nil
        }
        var waited = 0
        while find()?.document == nil, waited < 4000 { try? await Task.sleep(for: .milliseconds(50)); waited += 50 }
        await settle(500)
        guard let pdf = find(), let outer = pdf.enclosingScrollView else { check("the PDF shows in the page", false, ""); return }
        check("the PDF shows in the page", pdf.document?.pageCount == 3, "")
        func inner(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap { inner($0) }.first }
        func wheel() -> NSEvent { NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0)!)! }
        let y0 = outer.contentView.bounds.minY, p0 = inner(pdf)!.contentView.bounds.minY
        pdf.scrollWheel(with: wheel())
        await settle(300)
        check("the wheel scrolls the page past a PDF", outer.contentView.bounds.minY > y0 + 20 && inner(pdf)!.contentView.bounds.minY == p0, "\(outer.contentView.bounds.minY) \(y0)")
        outer.contentView.scroll(to: .zero); outer.reflectScrolledClipView(outer.contentView)
        await settle(300)
        pdf.go(to: pdf.document!.page(at: 2)!)
        await settle(300)
        check("the PDF can turn to another page", pdf.currentPage === pdf.document?.page(at: 2), "")
        // Far away it is unloaded, and comes back on the same page.
        outer.contentView.scroll(to: NSPoint(x: 0, y: outer.documentView!.frame.height - outer.contentView.bounds.height)); outer.reflectScrolledClipView(outer.contentView)
        await settle(400)
        let gone = find() == nil
        outer.contentView.scroll(to: .zero); outer.reflectScrolledClipView(outer.contentView)
        await settle(600)
        let back = find()
        check("a PDF out of sight is unloaded and remembers its page", gone && back != nil && back?.currentPage === back?.document?.page(at: 2), "gone \(gone) page \(String(describing: back?.currentPage?.label))")
        let other = "[📄 Again.pdf](nsfile://\(id))"
        model.editor.insertBlocks(other + "\n", at: model.editor.blocks.first?.id, undoName: "Upload")
        await settle(400)
        let at = model.editor.blocks.firstIndex { $0.text == other } ?? -9
        check("importing a PDF puts the caret after it", model.editor.blocks[at].kind == .pdf && (window.firstResponder as? BlockNSTextView)?.blockID == model.editor.blocks[safe: at + 2]?.id, "\(at) \(model.editor.blocks.prefix(4).map(\.kind))")
        check("the page's text still has the link", model.store.page(id: page)?.page.content.contains(link) == true, "")
        model.moveToTrash(page)
        await settle(300)
    }

    @MainActor
    private static func runLive(_ model: AppModel) async {
        func wait(_ seconds: Double, until cond: () -> Bool) async {
            var t = 0.0
            while t < seconds, !cond() { try? await Task.sleep(for: .milliseconds(200)); t += 0.2 }
        }
        guard let raw = ProcessInfo.processInfo.environment["NOTESSYNC_LIVE_URL"] else { print("FAIL NOTESSYNC_LIVE_URL missing"); exit(1) }
        let user = "devtest_mac_" + String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(10))
        let password = UUID().uuidString + "Aa1!"
        var ok = true
        func c(_ name: String, _ cond: Bool, _ detail: @autoclosure () -> String = "") {
            print("\(cond ? "PASS" : "FAIL") \(name)\(cond ? "" : "  " + detail())")
            if !cond { ok = false }
        }
        do {
            try await model.authenticate(serverURL: raw, username: user, password: password, register: true)
        } catch {
            print("SKIP could not register: \(error.localizedDescription)")
            exit(0)
        }
        c("logged in", model.isLoggedIn && model.knownUsername == user)
        c("tokens stored", model.tokens.load() != nil)
        await wait(10) { model.syncStatus.state == .synced && model.syncStatus.lastSync != nil }
        c("first sync done", model.syncStatus.state == .synced && model.syncStatus.lastSync != nil, "\(model.syncStatus)")

        // Create and write a page through the UI model, then let autosync (debounced 2 s) push it.
        let id = model.newPage(title: "Live from the app")
        model.editor.userChangedText(model.editor.blocks[0].id, text: "Written offline-first, synced in the background.", selection: NSRange(location: 3, length: 0))
        await wait(12) { model.store.page(id: id)?.dirty == false && model.store.page(id: id)?.page.rev ?? 0 >= 1 }
        let lp = model.store.page(id: id)
        c("autosync pushed the page", lp?.dirty == false && (lp?.page.rev ?? 0) >= 1, "\(String(describing: lp))")
        await wait(10) { model.syncStatus.pending == 0 && model.syncStatus.state == .synced }
        c("status line says synced, nothing pending", model.syncStatus.pending == 0 && model.syncStatus.state == .synced, "\(model.syncStatus)")

        // A second client logs in and sees it.
        let other = APIClient(baseURL: APIClient.normalizeServerURL(raw)!, tokens: InMemoryTokenStore())
        do { _ = try await other.login(username: user, password: password, deviceName: "devtest other") } catch { print("note: other login failed: \(error)") }
        var pulled: PullResponse?
        do { pulled = try await other.pull(since: 0, limit: 100) } catch { print("note: other pull failed: \(error)") }
        c("another client pulls the page", pulled?.pages.contains { $0.id == id && $0.title == "Live from the app" && $0.content.contains("Written offline-first") } == true)

        // Server-side edit shows up on this Mac after a sync.
        if var remote = pulled?.pages.first(where: { $0.id == id }) {
            remote.content = "Edited elsewhere.\n"
            let change = PushChange(LocalPage(page: remote, baseRev: remote.rev, dirty: true))
            do { _ = try await other.push(deviceId: Page.newID(), changes: [change]) } catch { print("note: other push failed: \(error)") }
            model.syncNow()
            await wait(10) { model.store.page(id: id)?.page.content == "Edited elsewhere.\n" }
            c("remote edit pulled into the open page", model.store.page(id: id)?.page.content == "Edited elsewhere.\n")
            await wait(3) { model.editor.blocks.first?.text == "Edited elsewhere." }
            c("open editor reloaded the remote edit", model.editor.blocks.first?.text == "Edited elsewhere.", "\(model.editor.blocks.map(\.text))")
        }

        await runLiveCollections(model, server: raw, username: user, password: password, check: { c($0, $1, $2()) })

        // AI through the app model.
        model.ai.scope = .page
        model.ai.send("What does this page say?")
        await wait(120) { !model.ai.isBusy }
        let last = model.ai.messages.last
        c("AI answered or failed with a clear reason", last?.role == .assistant && (last?.failure != nil || !(last?.text.isEmpty ?? true)), "\(String(describing: last))")
        print("live: AI -> \(last?.failure?.message ?? "answer with \(last?.sources.count ?? 0) sources")")

        // Log out wipes the Mac.
        await model.logout()
        c("log out wipes local data and tokens", model.store.pageCount() == 0 && model.tokens.load() == nil && !model.isLoggedIn)
        print(ok ? "ALL PASSED" : "SOME FAILED")
        fflush(stdout)
        exit(ok ? 0 : 1)
    }
}
