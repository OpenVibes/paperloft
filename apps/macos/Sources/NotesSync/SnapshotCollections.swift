import AppKit
import SwiftUI
import NotesSyncCore

/// Scenes with collections, on made-up notes: `collections` (the sidebar), `collection-cards`,
/// `collection-list`, `collection-one`, `collection-empty`, `collection-300`, `collection-cover`,
/// `workspace-tint` (no icon, a colour), `collection-delete`, `collection-keys` (Settings), `collection-tidy`.
extension Snapshot {
    static var isCollectionScene: Bool { scene.hasPrefix("collection") || scene.hasPrefix("workspace-") }

    static func seedCollections(_ store: LocalStore) {
        let now = Timestamp.now.millis
        func at(_ minutes: Int) -> Timestamp { Timestamp(millis: now - Int64(minutes) * 60_000) }
        var seq = 100
        func space(_ name: String, _ icon: String?, app: String? = nil, color: String? = nil, cover: String? = nil) -> Workspace {
            seq += 1
            return Workspace(name: name, icon: icon, sortOrder: Double(seq), createdAt: at(9000), rev: 1, seq: seq,
                             kind: app == nil ? .own : .app, appName: app, color: color, cover: cover)
        }
        func page(_ w: Workspace, _ title: String, _ icon: String? = nil, _ cover: String? = nil, _ content: String = "", parent: String? = nil, ago: Int = 60) -> Page {
            seq += 1
            return Page(parentId: parent, workspaceId: w.id, title: title, icon: icon, cover: cover, content: content, sortOrder: Double(seq),
                        createdAt: at(ago + 500), updatedAt: at(ago), rev: 1, seq: seq)
        }
        let garden = space("Garden", "🌿", color: "green"), studio = space("Studio", nil, color: "purple")
        let posts = space("Hookmill", "🧵", app: "Hookmill", color: "blue", cover: "preset:harbour")
        let papers = space("Refgrove", nil, app: "Refgrove", color: "orange"), empty = space("Texloft", nil, app: "Texloft")
        let meetings = space("Minuteloft", "🧭", app: "Minuteloft")
        var pages = [
            page(garden, "Spring planting", "🌱", "preset:meadow", "Sow after the last frost.\n\n## Beds\n\nThe north bed gets shade after three.\n"),
            page(garden, "Compost log", nil, nil, "Turned it on Sunday.\n", ago: 2000),
            page(studio, "Poster ideas", "🖼️", "preset:overprint", "# Two inks\n\nTeal over orange. The overlap is the third colour.\n"),
            page(studio, "Paper samples", nil, nil, "Uncoated, 120 g. The grey one takes ink best.\n", ago: 90),
            page(posts, "Launch thread", "🧵", "preset:ribbons", "Seven posts, one idea each.\n\nStart with the drawer that would not close.\n", ago: 4),
            page(posts, "Week 51 ideas", "🗓️", nil, "- A film of the kiln cooling\n- Why the index has no arrows\n", ago: 130),
            page(posts, "Alt text for the harbour set, short and plain, in the order the eye goes", nil, "preset:tiles", "Short, plain, in the order the eye goes. One sentence for each picture and no more than that.\n", ago: 1500),
            page(posts, "Replies worth keeping", "💬", "preset:night", "", ago: 3000),
            page(posts, "", nil, nil, "A page nobody named yet.\n", ago: 9000),
            page(posts, "Post about the greenhouse", "🏡", "preset:poppies", "> [!TIP]\n> Say what broke before what works.\n\nThe door sticks in the rain.\n", ago: 12000),
            page(posts, "Numbers of the year", "📊", nil, "| Month | Posts |\n|---|---|\n| May | 12 |\n\nMost people came for the mistakes.\n", ago: 90000),
            page(meetings, "Glaze tests on Friday", "🧭", nil, "Decided: glaze tests on Friday.\n", ago: 45),
        ]
        pages.append(page(posts, "Second draft", nil, nil, "Shorter.\n", parent: pages[4].id))
        for i in 0..<300 {
            pages.append(page(papers, ["Attention in small rooms", "A quiet index", "Notes on paper folding", "How agents share a desk", "The cost of a long title that goes on for much longer than it should"][i % 5] + " \(i + 1)",
                              i % 3 == 0 ? "📑" : nil, [nil, "preset:dunes", nil, "preset:saturn", "preset:blue", nil, "preset:arches"][i % 7],
                              "The summary of paper \(i + 1), in one plain sentence that is long enough to wrap.\n\n- and a point\n", ago: i * 77))
        }
        store.applyPulled(pages, workspaces: [garden, studio, posts, papers, empty, meetings], cursor: seq)
    }

    /// True when it took the picture itself.
    @MainActor
    static func showCollections(_ model: AppModel) async -> Bool {
        func named(_ n: String) -> LocalWorkspace { (model.tree.collections + model.tree.workspaces).first { $0.workspace.name == n }! }
        for w in ["Refgrove", "Hookmill"] where scene != "collections" { model.collapsedWorkspaces.insert(named(w).id) }
        model.collapsedWorkspaces.insert(named("Refgrove").id)
        let posts = named("Hookmill")
        if scene == "collections" {
            // Few enough rows to see the whole sidebar.
            for t in ["Projects", "Meeting notes", "Recipes", "Roadmap", "Roadmap (conflict copy)", "Old draft"] {
                model.tree.pages.values.filter { $0.page.title == t }.forEach { model.store.trash(id: $0.id) }
            }
            model.collapsedWorkspaces.insert(named("Garden").id)
            model.refreshTree()
        }
        for (i, p) in model.tree.roots(inWorkspace: posts.id).enumerated() {
            model.madeBy[p.id] = i == 2 ? MadeBy(source: "app") : MadeBy(source: "mcp", appName: "Hookmill")
        }
        switch scene {
        case "collection-cards", "collection-cover": model.openWorkspace(posts.id)
        case "collection-list":
            model.store.setLook(SpaceLook(mode: .list, sort: .edited), of: posts.id)
            model.openWorkspace(posts.id)
        case "collection-one": model.openWorkspace(named("Minuteloft").id)
        case "collection-empty": model.openWorkspace(named("Texloft").id)
        case "collection-300": model.openWorkspace(named("Refgrove").id)
        case "workspace-tint": model.openWorkspace(named("Studio").id)
        case "collection-delete":
            model.openWorkspace(posts.id)
            model.workspaceToDelete = posts
        case "collection-keys", "collection-tidy":
            AIAccessView.sample = [
                APIToken(id: "1", name: "Drafts", appName: "Hookmill", createdAt: .now, lastUsedAt: .now),
                APIToken(id: "2", name: "Claude on my laptop", appName: nil, createdAt: .now, lastUsedAt: nil),
            ]
            func row(_ n: Int, _ title: String, _ icon: String?, _ subs: Int = 0) -> TidyGroup.Suggestion {
                .init(id: "\(n)", title: title, icon: icon, updatedAt: Timestamp(millis: Timestamp.now.millis - Int64(n) * 7_000_000), subPages: subs)
            }
            TidyView.sample = [
                TidyGroup(basis: .app, appName: "Hookmill", note: "Made with a key for Hookmill.", pages: [row(1, "Post about the greenhouse", "🏡", 2), row(2, "Alt text for the harbour set", nil)]),
                TidyGroup(basis: .key, keyName: "Claude on my laptop", note: "Made with the key “Claude on my laptop”, which wasn't for a named app at the time.", pages: [row(3, "Kiln wiring notes", nil)]),
                TidyGroup(basis: .unknown, note: "Written by an agent before Paperloft kept track of keys, so it can't know which app they are from.", pages: [row(90, "Meeting summary", "🧭"), row(130, "Soup, scaled for twelve", "🍲")]),
            ]
            let view: AnyView = scene == "collection-keys" ? AnyView(AIAccessView().frame(width: 600, height: 720)) : AnyView(TidyView {})
            let w = NSWindow(contentViewController: NSHostingController(rootView: view.environment(model).tint(Theme.accent)))
            w.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(1500))
            capture(w)
            NSApp.terminate(nil)
            return true
        default: break
        }
        return false
    }
}
