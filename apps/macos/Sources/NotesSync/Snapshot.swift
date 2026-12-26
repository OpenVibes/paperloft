import AppKit
import SwiftUI
import NotesSyncCore

/// Development aid. `NOTESSYNC_SNAPSHOT=/path/shot.png` starts the app on a throw-away database filled
/// with sample pages, saves a picture of the main window and quits. It draws the app's own window,
/// so it needs no screen-recording permission.
///
/// `NOTESSYNC_SNAPSHOT_SCENE` picks what to show: `page` (default), `ai`, `switcher`, `trash`,
/// `table`, `table-select` (cells selected), `table-check` (a checkbox ticked, a checkbox column made), `login`, `slash`, `mobile` (narrow window), `cover`
/// (a gradient cover), `cover-<preset>`, `cover-photo` (a picture cover), `cover-hover` (the pointer on it), `table-width` (a column dragged
/// wider), `pdf` (a made-up PDF in the page). The scenes of collections are in `SnapshotCollections.swift`.
/// `NOTESSYNC_SNAPSHOT_LOOK=light|dark` doesn't follow the system.
enum Snapshot {
    static var path: String? { ProcessInfo.processInfo.environment["NOTESSYNC_SNAPSHOT"] }
    static var isActive: Bool { path != nil }
    static var scene: String { ProcessInfo.processInfo.environment["NOTESSYNC_SNAPSHOT_SCENE"] ?? "page" }

    @MainActor
    static func makeModel() -> AppModel {
        let store = try! LocalStore.inMemory()
        let model = AppModel(store: store, tokens: InMemoryTokenStore(AuthTokens(access: "demo", refresh: "demo")))
        seed(store)
        if isCollectionScene { seedCollections(store) }
        model.installDemoSession(username: "alice")
        return model
    }

    /// A made-up landscape for the `cover-photo` scene: sky, sun, two hills.
    static func demoPhoto() -> Data {
        let size = NSSize(width: 1600, height: 900)
        let img = NSImage(size: size, flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.80, blue: 0.55, alpha: 1),
                                NSColor(srgbRed: 0.45, green: 0.55, blue: 0.90, alpha: 1)])?.draw(in: r, angle: 90)
            NSColor(srgbRed: 1, green: 0.93, blue: 0.7, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 1050, y: 430, width: 220, height: 220)).fill()
            NSColor(srgbRed: 0.22, green: 0.42, blue: 0.36, alpha: 1).setFill()
            let hill = NSBezierPath()
            hill.move(to: .zero); hill.curve(to: NSPoint(x: 1600, y: 160), controlPoint1: NSPoint(x: 500, y: 520), controlPoint2: NSPoint(x: 1000, y: 40))
            hill.line(to: NSPoint(x: 1600, y: 0)); hill.close(); hill.fill()
            NSColor(srgbRed: 0.13, green: 0.28, blue: 0.25, alpha: 1).setFill()
            let front = NSBezierPath()
            front.move(to: NSPoint(x: 0, y: 120)); front.curve(to: NSPoint(x: 1600, y: 300), controlPoint1: NSPoint(x: 600, y: -60), controlPoint2: NSPoint(x: 1200, y: 420))
            front.line(to: NSPoint(x: 1600, y: 0)); front.line(to: .zero); front.close(); front.fill()
            return true
        }
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    /// A made-up three-page paper for the `pdf` scene.
    static func demoPDF() -> Data {
        let out = NSMutableData(), page = CGRect(x: 0, y: 0, width: 595, height: 842)
        var box = page
        let ctx = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, nil)!
        let words = "Tomatoes grown under a north window ripened eleven days later than the same plants on the roof. We kept a log of light, water and temperature for one summer and compared both groups every Sunday. "
        for n in 1...3 {
            ctx.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let p = NSMutableParagraphStyle(); p.lineSpacing = 2
            if n == 1 {
                NSAttributedString(string: "Light and Tomatoes on a City Roof", attributes: [.font: NSFont(name: "Times New Roman Bold", size: 22)!]).draw(in: CGRect(x: 60, y: 740, width: 475, height: 40))
                NSAttributedString(string: "Maya Lind and Tom Okafor · Garden Notes, 2026", attributes: [.font: NSFont(name: "Times New Roman", size: 12)!, .foregroundColor: NSColor.darkGray]).draw(in: CGRect(x: 60, y: 715, width: 475, height: 20))
            }
            for c in 0..<2 {
                NSAttributedString(string: "\(n * 2 - 1 + c)  " + (c == 0 ? "Setup" : "Results") + "\n" + String(repeating: words, count: n == 1 ? 5 : 6), attributes: [.font: NSFont(name: "Times New Roman", size: 11)!, .paragraphStyle: p])
                    .draw(in: CGRect(x: 60 + CGFloat(c) * 245, y: 60, width: 230, height: n == 1 ? 630 : 720))
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return out as Data
    }

    @MainActor
    static func schedule(_ model: AppModel) {
        Task { @MainActor in
            if let look = ProcessInfo.processInfo.environment["NOTESSYNC_SNAPSHOT_LOOK"] {
                NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            }
            try? await Task.sleep(for: .milliseconds(900))
            model.refreshTree()
            let target = model.tree.pages.values.first { $0.page.title == (scene.hasPrefix("table") ? "Reading plan" : "Getting started") }
            if scene == "pdf", let target {
                let id = "0f0f0f0f-2222-4222-8333-444455556666"
                await FileCache.shared.store(demoPDF(), id: id)
                model.store.setContent(id: target.id, "Notes for the balcony.\n\n[📄 Light and Tomatoes on a City Roof.pdf](nsfile://\(id))\n\n- Ask Tom about the north window\n")
            }
            if scene == "trash" {
                if let t = model.tree.pages.values.first(where: { $0.page.title == "Old draft" }) { model.moveToTrash(t.id) }
                model.select(.trash)
            } else if let target {
                model.open(target.id)
            }
            if scene == "cover-picker", let target {
                model.setCover(target.id, "preset:harbour")
                model.coverPickerFor = .page(target.id)
            } else if scene.hasPrefix("cover"), let target {
                if scene == "cover-photo" || scene == "cover-hover" {
                    let id = "0f0f0f0f-1111-4222-8333-444455556666"
                    await FileCache.shared.store(demoPhoto(), id: id)
                    model.setCover(target.id, "nsfile://\(id)#y=35")
                } else {
                    model.setCover(target.id, "preset:\(scene == "cover" ? "dusk" : String(scene.dropFirst("cover-".count)))")
                }
            }
            if scene == "table" {
                model.showInspector = true
                model.ai.messages = [
                    .init(role: .user, text: "Which book should I start with?", scopeLabel: "This page"),
                    .init(role: .assistant, text: "Start with the shortest one you rated highest [1]:\n\n| Book | Pages | Rating |\n|---|---:|:---:|\n| *The Pragmatic Programmer* | 352 | 5 |\n| *Designing Data-Intensive Applications* | 616 | 5 |\n\nBoth are rated 5, so page count decides.",
                          sources: [AskSource(pageId: target?.id ?? "", title: "Reading plan", headingPath: [], snippet: "Book, pages, rating")], model: "qwen2.5:7b"),
                ]
            }
            if scene == "ai" {
                model.showInspector = true
                model.ai.messages = [
                    .init(role: .user, text: "What are the open tasks in my project notes?", scopeLabel: "All notes"),
                    .init(role: .assistant, text: "You have **two open tasks**:\n\n1. Ship the sync server [1]\n2. Write the macOS README [2]\n\nThe Android build is already marked done [1].",
                          sources: [AskSource(pageId: target?.id ?? "", title: "Getting started", headingPath: ["Tasks"], snippet: "Ship v1, write docs"),
                                    AskSource(pageId: target?.id ?? "", title: "Paperloft", headingPath: [], snippet: "macOS app: README pending")], model: "qwen2.5:7b"),
                ]
                model.ai.related = [
                    SearchResult(pageId: model.tree.pages.values.first { $0.page.title == "Weekly sync" }?.id ?? "", title: "Weekly sync", headingPath: ["Decisions"]),
                    SearchResult(pageId: model.tree.pages.values.first { $0.page.title == "Roadmap" }?.id ?? "", title: "Roadmap", headingPath: []),
                ]
                model.ai.relatedState = .loaded
            }
            if scene == "switcher" { model.showQuickSwitcher = true }
            if scene == "history" { model.historyPageID = target?.id }
            if isCollectionScene, await showCollections(model) { return }
            if scene == "settings" || scene == "settings-ai" {
                // Settings lives in its own scene; show the same view in a plain window to photograph it.
                let host = NSHostingController(rootView: SettingsView().environment(model).tint(Theme.accent))
                let w = NSWindow(contentViewController: host)
                w.setContentSize(NSSize(width: 600, height: 560))
                w.title = "Settings"
                w.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(1200))
                if scene == "settings-ai", let tabs = findTabView(w.contentView!) { tabs.selectTabViewItem(at: 1) }
                try? await Task.sleep(for: .milliseconds(1200))
                capture(w)
                NSApp.terminate(nil)
                return
            }
            if scene == "login" { model.debugLogOut() }
            try? await Task.sleep(for: .milliseconds(1800))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) ?? NSApp.windows.first else { NSApp.terminate(nil); return }
            let size = scene == "mobile" ? NSSize(width: 900, height: 700) : (scene == "tall" || scene == "collections" ? NSSize(width: 1280, height: 1700) : NSSize(width: 1280, height: 820))
            window.setContentSize(size)
            window.center()
            try? await Task.sleep(for: .milliseconds(1200))
            if scene == "table-check", let c = window.contentView.flatMap(findGrid)?.controller {
                // Ticks the third book and makes the Rating column a checkbox column, as clicks would.
                c.toggleCheckbox(CellID(row: 2, col: 4))
                c.checkboxColumn(2)
                try? await Task.sleep(for: .milliseconds(600))
            }
            if scene == "table-width", let g = window.contentView.flatMap(findGrid), let c = g.controller {
                var w = zip(g.xs, g.xs.dropFirst()).map { $1 - $0 }
                w[1] += 260
                c.draftWidths = w
                c.commitWidths()
                try? await Task.sleep(for: .milliseconds(600))
            }
            if scene == "table-select", let c = window.contentView.flatMap(findGrid)?.controller {
                c.select(from: CellID(row: 0, col: 0), to: CellID(row: 1, col: 2))
                try? await Task.sleep(for: .milliseconds(600))
            }
            if scene == "cover-hover" {
                PointerArea.testPointer = window.convertPoint(toScreen: NSPoint(x: window.frame.width * 0.6, y: window.frame.height - 180))
                NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
                try? await Task.sleep(for: .milliseconds(600))
            }
            if scene == "cover-picker" {
                model.coverPickerFor = target.map { .page($0.id) }
                try? await Task.sleep(for: .milliseconds(900))
                if let pop = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") }) { capture(pop) }
                NSApp.terminate(nil)
                return
            }
            if scene == "history" || scene == "collection-delete", let sheet = window.sheets.first { capture(sheet); exit(0) }
            capture(window)
            if let sheet = window.sheets.first, let view = sheet.contentView, let path, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                exit(0)  // an open sheet keeps the app from quitting
            }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private static func findGrid(_ v: NSView) -> TableGridView? {
        if let g = v as? TableGridView { return g }
        for sub in v.subviews { if let g = findGrid(sub) { return g } }
        return nil
    }

    @MainActor
    static func findTabView(_ v: NSView) -> NSTabView? {
        if let t = v as? NSTabView { return t }
        for sub in v.subviews { if let t = findTabView(sub) { return t } }
        return nil
    }

    @MainActor
    static func capture(_ window: NSWindow) {
        // The window as the window server shows it (PDFKit draws outside of the normal view drawing). An app may
        // always take pictures of its own windows; Swift no longer offers the call, so it is looked up.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if scene.hasPrefix("pdf") || scene == "history" || scene == "collection-delete" || scene == "cover-picker", let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let img = unsafeBitCast(f, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0)?.takeRetainedValue(),
           let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path!))
            return
        }
        guard let path, let view = window.contentView?.superview ?? window.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func seed(_ store: LocalStore) {
        let now = Timestamp.now
        func page(_ title: String, icon: String?, parent: String? = nil, content: String = "", fav: Bool = false, order: Double, synced: Bool = true) -> String {
            let id = Page.newID()
            var p = Page(id: id, parentId: parent, title: title, icon: icon, content: content, sortOrder: order, isFavorite: fav, createdAt: now, updatedAt: now, rev: 1, seq: Int(order))
            p.updatedAt = Timestamp(millis: now.millis - Int64(order) * 60_000)
            store.applyPulled([p], cursor: Int(order))
            if !synced { store.update(id: id) { $0.content += "" ; $0.title += " " ; $0.title.removeLast() } ; store.setContent(id: id, content + "\n") }
            return id
        }
        let projects = page("Projects", icon: "🚀", content: "# Projects\n\nEverything in flight.\n", order: 2)
        let nsa = page("Paperloft", icon: "🧠", parent: projects, content: "# Paperloft\n\n- [x] Android app\n- [ ] macOS app\n- [ ] Write the README\n", order: 3)
        _ = page("Website redesign", icon: "🎨", parent: projects, content: "New homepage.\n", order: 4)
        let meetings = page("Meeting notes", icon: "📅", order: 5)
        _ = page("Weekly sync", icon: "🗓", parent: meetings, content: "## Decisions\n\n- Ship v0.1 this week\n", order: 6)
        _ = page("Reading list", icon: "📚", content: "- *Designing Data-Intensive Applications*\n- *The Pragmatic Programmer*\n", fav: true, order: 7)
        _ = page("Recipes", icon: "🍝", order: 8)
        let roadmap = page("Roadmap", icon: "🧭", content: "# Roadmap\n\nQ1: sync. Q2: AI.\n", order: 9)
        _ = page("Roadmap (conflict copy)", icon: "🧭", content: "# Roadmap\n\nQ1: sync. Q3: AI.\n", order: 10)
        _ = page("Old draft", icon: "🗑", content: "scratch\n", order: 11)
        _ = roadmap
        _ = page("Reading plan", icon: "📊", content: """
        Books for this quarter, with a target week for each.

        | Book | Pages | Rating | Status | Owned |
        |---|---:|:---:|---|---|
        | *Designing Data-Intensive Applications* | 616 | 5 | Reading, chapter 5 of 12 | [x] |
        | *The Pragmatic Programmer* | 352 | 5 | ==✅ Done== | [x] borrowed |
        | **A Philosophy of Software Design** | 190 | 4 | [Next: start week 3]{.blue} → | [ ] |
        | `Crafting Interpreters` | 640 | 4 | Later | [ ] free online |

        Type `/table` for a new one, or ask AI to make one.

        """, order: 12)

        let id = Page.newID()
        let content = """
        Welcome to **Paperloft**: notes that work offline, sync to your own server, and can be searched and edited by AI. Type `/` for commands, or select text and press ⌘B, ⌘I or ⌘K.

        ## What you can write

        - Plain paragraphs with **bold**, *italic*, ~~strike~~ and `inline code`
        - Lists that nest
          - like this one
            - and this one
        - A [link to the project page](page://\(nsa)) and a [web link](https://example.com)

        ### Tasks

        - [x] Install the app
        - [x] Log in to your server
        - [ ] Create a personal API token for Claude
        - [ ] Try ⌘K to jump between pages

        1. Numbered items renumber themselves
        2. Even after you move them
           1. and nest

        > Calm tools are the ones you forget you are using.

        > [!TIP]
        > Drag pages in the sidebar to reorder or nest them.

        ```swift
        let notes = Notes(offlineFirst: true)
        notes.sync()
        ```

        ---

        Select any text and use the sparkles button to summarize, improve or translate it.

        """
        let p = Page(id: id, title: "Getting started", icon: "👋", content: content, sortOrder: 1, isFavorite: true, createdAt: now, updatedAt: now, rev: 1, seq: 1)
        store.applyPulled([p], cursor: 20)
        if scene == "workspaces" {
            let wsProduct = Workspace(id: Page.newID(), name: "Product", icon: "🚀", sortOrder: 1024, createdAt: now, updatedAt: now, rev: 1, seq: 21)
            let wsResearch = Workspace(id: Page.newID(), name: "Research", icon: "🔬", sortOrder: 2048, createdAt: now, updatedAt: now, rev: 1, seq: 22)
            let wsLife = Workspace(id: Page.newID(), name: "Life", icon: "🌿", sortOrder: 3072, createdAt: now, updatedAt: now, rev: 1, seq: 23)
            let wp1 = Page(id: Page.newID(), workspaceId: wsProduct.id, title: "Paperloft 0.5", icon: "🗂️", content: "# Paperloft 0.5\n\nWorkspaces and sleek sidebar.\n", sortOrder: 1024, isFavorite: true, createdAt: now, updatedAt: now, rev: 1, seq: 24)
            let wp2 = Page(id: Page.newID(), parentId: wp1.id, workspaceId: wsProduct.id, title: "Sidebar polish", icon: "✨", content: "- Icons for each workspace\n- Personal section\n", sortOrder: 1024, createdAt: now, updatedAt: now, rev: 1, seq: 25)
            let wp3 = Page(id: Page.newID(), workspaceId: wsProduct.id, title: "Launch checklist", icon: "✅", content: "- [x] Server migration\n- [ ] Release\n", sortOrder: 2048, createdAt: now, updatedAt: now, rev: 1, seq: 26)
            let wr1 = Page(id: Page.newID(), workspaceId: wsResearch.id, title: "Reading notes", icon: "📑", content: "Paper notes.\n", sortOrder: 1024, createdAt: now, updatedAt: now, rev: 1, seq: 27)
            let wl1 = Page(id: Page.newID(), workspaceId: wsLife.id, title: "Weekend trips", icon: "⛰️", content: "Mountain trails.\n", sortOrder: 1024, createdAt: now, updatedAt: now, rev: 1, seq: 28)
            store.applyPulled([wp1, wp2, wp3, wr1, wl1], workspaces: [wsProduct, wsResearch, wsLife], cursor: 30)
            store.setValue(wp1.id, for: "last_page")
        } else {
            store.setValue(id, for: "last_page")
        }
        store.username = "alice"
        store.serverURL = "http://my-server:8800"
        // One page waiting to sync, so the sidebar shows a pending count.
        store.setContent(id: nsa, "# Paperloft\n\n- [x] Android app\n- [ ] macOS app\n- [ ] Write the README\n- [ ] Ship v0.1\n")
    }
}
