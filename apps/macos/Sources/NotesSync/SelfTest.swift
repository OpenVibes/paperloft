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
            NSApp.activate(ignoringOtherApps: true)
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
            model.editor.undoManager.undo()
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

            // Autosave marked the page dirty and bumped the version
            let lp = model.store.page(id: pageID)!
            check("page is dirty with a bumped local_version", lp.dirty && lp.localVersion > 5, "v\(lp.localVersion)")

            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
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
        func cells() -> [CellID: TableCellNSTextView] {
            var out: [CellID: TableCellNSTextView] = [:], stack: [NSView] = [content]
            while let v = stack.popLast() {
                if let c = v as? TableCellNSTextView { out[c.cell] = c }
                stack += v.subviews
            }
            return out
        }
        func cell(_ r: Int, _ c: Int) -> TableCellNSTextView? { cells()[CellID(row: r, col: c)] }
        func grid() -> MarkdownTable? { editor.blocks.first { $0.kind == .table }.flatMap { editor.table(of: $0) } }
        /// A real press, drag and release between two points of two cells.
        func drag(_ a: TableCellNSTextView, _ pa: NSPoint, _ b: TableCellNSTextView, _ pb: NSPoint, clicks: Int = 1) {
            func event(_ t: NSEvent.EventType, _ v: NSView, _ p: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseDragged, b, pb), atStart: false)
            NSApp.postEvent(event(.leftMouseUp, b, pb), atStart: false)
            a.mouseDown(with: event(.leftMouseDown, a, pa))
        }
        check("table shows a text view per cell", cells().count == 9, "\(cells().count)")
        guard let name = cell(0, 1), let what = cell(0, 2), let vox = cell(1, 1) else { check("cells exist", false, ""); return }
        check("a cell fills its row", abs(name.bounds.height - what.bounds.height) < 1, "\(name.bounds) \(what.bounds)")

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
        editor.undoManager.undo()
        await settle(250)
        check("undo removes the highlight", grid()?.rows[0][1] == "Watchkeep ✅" && name.string == "Watchkeep ✅", "\(grid()?.rows ?? []) \(name.string)")
        editor.undoManager.redo()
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
        editor.undoManager.undo()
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
        check("undo takes back the typing", vox.string == "Voxdrop" && grid()?.rows[1][1] == "Voxdrop", "\(vox.string.debugDescription) \(grid()?.rows ?? []) \(editor.undoManager.undoMenuItemTitle)")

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
        editor.undoManager.undo()
        await settle(300)
        check("and undo brings them back", grid()?.rows[0] == ["1", "Watchkeep ✅", "Keeps things → up"], "\(grid()?.rows ?? [])")
        if let t = editor.blocks.first(where: { $0.kind == .table }) { editor.deleteBlock(t.id) }
        await settle(300)
        check("the rest of the page is untouched", (model.store.page(id: pageID)?.page.content ?? "") == before, "")

        // A big table has to open quickly
        let big = MarkdownTable(header: (1...8).map { "Column \($0)" }, rows: (1...100).map { r in (1...8).map { "Row \(r) cell \($0)" } })
        let start = Date()
        editor.insertBlocks(big.serialize() + "\n", at: nil, undoName: "Insert")
        var waited = 0
        while cells().count < 808, waited < 8000 { try? await Task.sleep(for: .milliseconds(20)); waited += 20 }
        print("note: 100 x 8 table took \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        check("100-row table opens", cells().count == 808, "\(cells().count)")
        if let c = cell(50, 3) {
            c.controller?.focus(c.cell)
            let t0 = Date()
            for ch in "typing" { c.insertText(String(ch), replacementRange: c.selectedRange()); try? await Task.sleep(for: .milliseconds(1)); content.layoutSubtreeIfNeeded() }
            print("note: a keystroke in it takes \(Int(Date().timeIntervalSince(t0) * 1000) / 6) ms")
        }
        if let t = editor.blocks.first(where: { $0.kind == .table }) { editor.deleteBlock(t.id) }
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
