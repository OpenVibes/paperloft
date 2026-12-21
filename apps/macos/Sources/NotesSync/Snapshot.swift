import AppKit
import SwiftUI
import NotesSyncCore

/// Development aid. `NOTESSYNC_SNAPSHOT=/path/shot.png` starts the app on a throw-away database filled
/// with sample pages, saves a picture of the main window and quits. It draws the app's own window,
/// so it needs no screen-recording permission.
///
/// `NOTESSYNC_SNAPSHOT_SCENE` picks what to show: `page` (default), `ai`, `switcher`, `trash`,
/// `table`, `table-select` (cells selected), `table-check` (a checkbox ticked, a checkbox column made), `login`, `slash`, `mobile` (narrow window), `cover`
/// (a gradient cover), `cover-<preset>`, `cover-photo` (a picture cover).
enum Snapshot {
    static var path: String? { ProcessInfo.processInfo.environment["NOTESSYNC_SNAPSHOT"] }
    static var isActive: Bool { path != nil }
    static var scene: String { ProcessInfo.processInfo.environment["NOTESSYNC_SNAPSHOT_SCENE"] ?? "page" }

    @MainActor
    static func makeModel() -> AppModel {
        let store = try! LocalStore.inMemory()
        let model = AppModel(store: store, tokens: InMemoryTokenStore(AuthTokens(access: "demo", refresh: "demo")))
        seed(store)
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

    @MainActor
    static func schedule(_ model: AppModel) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            model.refreshTree()
            let target = model.tree.pages.values.first { $0.page.title == (scene.hasPrefix("table") ? "Reading plan" : "Getting started") }
            if scene == "trash" {
                if let t = model.tree.pages.values.first(where: { $0.page.title == "Old draft" }) { model.moveToTrash(t.id) }
                model.select(.trash)
            } else if let target {
                model.open(target.id)
            }
            if scene.hasPrefix("cover"), let target {
                if scene == "cover-photo" {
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
            let size = scene == "mobile" ? NSSize(width: 900, height: 700) : (scene == "tall" ? NSSize(width: 1280, height: 1700) : NSSize(width: 1280, height: 820))
            window.setContentSize(size)
            window.center()
            try? await Task.sleep(for: .milliseconds(1200))
            if scene == "table-check", let view = window.contentView.flatMap(findCell), let c = view.controller {
                // Ticks the third book and makes the Rating column a checkbox column, as clicks would.
                c.toggleCheckbox(CellID(row: 2, col: 4))
                c.checkboxColumn(2)
                try? await Task.sleep(for: .milliseconds(600))
            }
            if scene == "table-select", let view = window.contentView.flatMap(findCell), let c = view.controller {
                c.select(from: CellID(row: 0, col: 0), to: CellID(row: 1, col: 2))
                try? await Task.sleep(for: .milliseconds(600))
            }
            capture(window)
            if let sheet = window.sheets.first, let view = sheet.contentView, let path, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
            }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private static func findCell(_ v: NSView) -> TableCellNSTextView? {
        if let c = v as? TableCellNSTextView { return c }
        for sub in v.subviews { if let c = findCell(sub) { return c } }
        return nil
    }

    @MainActor
    private static func findTabView(_ v: NSView) -> NSTabView? {
        if let t = v as? NSTabView { return t }
        for sub in v.subviews { if let t = findTabView(sub) { return t } }
        return nil
    }

    @MainActor
    private static func capture(_ window: NSWindow) {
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
        store.setValue(id, for: "last_page")
        store.username = "alice"
        store.serverURL = "http://my-server:8800"
        // One page waiting to sync, so the sidebar shows a pending count.
        store.setContent(id: nsa, "# Paperloft\n\n- [x] Android app\n- [ ] macOS app\n- [ ] Write the README\n- [ ] Ship v0.1\n")
    }
}
