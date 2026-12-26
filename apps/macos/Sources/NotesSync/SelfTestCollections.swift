import AppKit
import NotesSyncCore

/// The part of the self test about collections, driven through the real menu items.
extension SelfTest {
    typealias Check = (String, Bool, @autoclosure () -> String) -> Void

    /// Presses the menu item with this shortcut. False when there is none, or it is off.
    @MainActor
    static func press(_ key: String, _ mask: NSEvent.ModifierFlags = .command) async -> Bool {
        for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            m.update()
            if let i = m.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == mask }) {
                guard m.items[i].isEnabled else { return false }
                m.performActionForItem(at: i)
                try? await Task.sleep(for: .milliseconds(350))
                return true
            }
        }
        return false
    }

    @MainActor
    static func runCollections(_ model: AppModel, check: Check, settle: @MainActor (Int) async -> Void) async {
        let store = model.store
        model.editor.undoStack.removeAll()
        // A collection comes from the server. The app never makes one.
        let c = Workspace(name: "Hookmill", icon: "🧵", sortOrder: 50, rev: 1, seq: 2000, kind: .app, appName: "Hookmill", color: "blue")
        let empty = Workspace(name: "Texloft", sortOrder: 60, rev: 1, seq: 2001, kind: .app, appName: "Texloft")
        let p1 = Page(workspaceId: c.id, title: "Beta post", content: "First line\n", sortOrder: 1, rev: 1, seq: 2002)
        let p2 = Page(workspaceId: c.id, title: "alpha post", icon: "🗓️", cover: "preset:harbour", content: "Kiln\n", sortOrder: 2, rev: 1, seq: 2003)
        let sub = Page(parentId: p1.id, workspaceId: c.id, title: "Below", content: "deep word\n", sortOrder: 1, rev: 1, seq: 2004)
        store.applyPulled([p1, p2, sub], workspaces: [c, empty], cursor: 2004)
        model.refreshTree()
        @MainActor func page(_ id: String) -> Page? { store.page(id: id)?.page }
        @MainActor func same() -> Bool {
            [p1, p2, sub].allSatisfy { o in
                guard let n = page(o.id) else { return false }
                return n.title == o.title && n.content == o.content && n.cover == o.cover && n.icon == o.icon && n.parentId == o.parentId
                    && n.sortOrder == o.sortOrder && n.workspaceId == o.workspaceId && n.deletedAt == nil && n.updatedAt == o.updatedAt
            }
        }
        check("collections are not among the workspaces", model.tree.collections.map(\.id) == [c.id, empty.id] && model.tree.workspaces.allSatisfy { !$0.workspace.isCollection }, "")

        // Open as a page.
        model.open(p2.id)
        await settle(300)
        check("⌥⌘O opens the collection of the open page", await press("o", [.command, .option]) && model.destination == .workspace(c.id), "\(String(describing: model.destination))")
        await settle(300)
        check("and there is no text to type in", model.currentPageID == nil && AppDelegate.focusedText == nil, "")
        check("⌥⌘O without a page does nothing", await press("o", [.command, .option]) && model.destination == .workspace(c.id), "")
        model.store.setLook(SpaceLook(mode: .list, sort: .title), of: c.id)
        check("cards or list is remembered", store.look(of: c.id) == SpaceLook(mode: .list, sort: .title), "")
        check("sorted by title", SpaceLook(mode: .list, sort: .title).sorted(model.tree.roots(inWorkspace: c.id)).map(\.id) == [p2.id, p1.id], "")

        check("⌘N there makes a page in it", await press("n") && model.currentPage?.page.workspaceId == c.id, "\(String(describing: model.currentPage))")
        if let made = model.currentPageID { model.moveToTrash(made) }
        model.openWorkspace(c.id)

        // Its look and its name.
        model.renameWorkspace(c.id, to: "Posts")
        model.setWorkspaceColor(c.id, .green)
        model.setCover(.workspace(c.id), "preset:tiles")
        @MainActor func now() -> Workspace? { model.tree.workspace(c.id)?.workspace }
        check("renamed, coloured, covered", now()?.name == "Posts" && now()?.color == "green" && now()?.cover == "preset:tiles" && now()?.appName == "Hookmill", "\(String(describing: now()))")
        _ = await press("z")
        check("Undo the cover", now()?.cover == nil && now()?.color == "green", "")
        _ = await press("z")
        check("Undo the colour", now()?.color == "blue" && now()?.name == "Posts", "")
        _ = await press("z")
        check("Undo the name", now()?.name == "Hookmill", "")

        // Moving a page in, as a drop or "Move to" does.
        let loose = model.newPage(title: "Loose")
        model.movePage(loose, toParent: nil, workspace: c.id)
        check("a page moves into a collection", page(loose)?.workspaceId == c.id, "")
        _ = await press("z")
        check("and back with Undo", page(loose)?.workspaceId == nil, "")

        // Deleting, both ways, from its own page.
        for trash in [false, true] {
            let way = trash ? "to the Trash" : "to Personal"
            model.openWorkspace(c.id)
            await settle(200)
            model.deleteWorkspace(c.id, trash: trash)
            await settle(300)
            check("deleted, pages \(way)", model.tree.workspace(c.id) == nil && model.destination != .workspace(c.id)
                  && [p1, p2].allSatisfy { page($0.id)?.workspaceId == nil && model.tree.isLive($0.id) == !trash } && page(sub.id)?.parentId == p1.id, "")
            check("Undo brings all of it back", await press("z") && now() != nil && same() && model.destination == .workspace(c.id), "\(String(describing: now())) \(String(describing: model.destination))")
            check("with its look", now()?.color == "blue" && now()?.isCollection == true && store.look(of: c.id).mode == .list, "")
            check("Redo deletes it again", await press("z", [.command, .shift]) && model.tree.workspace(c.id) == nil && model.tree.isLive(p1.id) == !trash, "")
            check("and Undo works once more", await press("z") && now() != nil && same(), "")
        }
        model.deleteWorkspace(empty.id)
        check("an empty one goes too", model.tree.workspace(empty.id) == nil && model.tree.workspace(c.id) != nil, "")

        // A server from before collections.
        check("0.8.0 is old, 0.9.0, 0.10.1 and 1.0.0 are not", !AppModel.knowsCollections("0.8.0") && !AppModel.knowsCollections("0.8.12") && AppModel.knowsCollections("0.9.0")
              && AppModel.knowsCollections("0.10.1") && AppModel.knowsCollections("1.0.0") && AppModel.knowsCollections(nil), "")
        model.serverIsOld = true
        model.openWorkspace(c.id)
        await settle(300)
        check("its page still opens with an old server", model.destination == .workspace(c.id), "")
        model.serverIsOld = false
        model.deleteWorkspace(c.id, trash: true)
        model.moveToTrash(loose)
        model.editor.undoStack.removeAll()
    }

    /// Two clients and one server: an app writes with its key, a second client looks on.
    @MainActor
    static func runLiveCollections(_ model: AppModel, server: String, username: String, password: String, check: (String, Bool, @autoclosure () -> String) -> Void) async {
        do {
            // The second client is a whole one: its own database and its own sync.
            let url = APIClient.normalizeServerURL(server)!
            let api = APIClient(baseURL: url, tokens: InMemoryTokenStore())
            _ = try await api.login(username: username, password: password, deviceName: "devtest second Mac")
            let there = try LocalStore.inMemory()
            let engine = SyncEngine(store: there, api: api)
            func bothSync() async {
                await model.coordinator?.syncAndWait()
                await engine.sync()
                await model.coordinator?.syncAndWait()
                model.refreshTree()
            }
            let key = try await model.api!.createToken(name: "devtest key", app: "Hookmill")
            var tokens = try await model.api!.listTokens()
            check("the list says so", tokens.first { $0.id == key.id }?.appName == "Hookmill", "\(tokens)")
            let plain = try await model.api!.createToken(name: "devtest plain")
            _ = try await model.api!.setTokenApp(id: plain.id, app: "Texloft")
            tokens = try await model.api!.listTokens()
            check("and it can be set later", tokens.first { $0.id == plain.id }?.appName == "Texloft", "")
            _ = try await model.api!.setTokenApp(id: plain.id, app: "")
            tokens = try await model.api!.listTokens()
            check("or taken away", tokens.first { $0.id == plain.id }.map { $0.appName == nil } ?? false, "")

            // The app writes two pages, and an unnamed key one that lands in Personal.
            func write(_ title: String, token: String) async throws -> String {
                let id = Page.newID(), t = Timestamp.now.iso
                var r = URLRequest(url: url.appending(path: "api/v1/sync/push"))
                r.httpMethod = "POST"
                r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject: ["device_id": Page.newID(), "changes": [
                    ["id": id, "base_rev": 0, "title": title, "content": "Made up.\n", "sort_order": 5, "is_favorite": false, "created_at": t, "updated_at": t] as [String: Any]]])
                let (d, resp) = try await URLSession.shared.data(for: r)
                if (resp as? HTTPURLResponse)?.statusCode != 200 { print("note: push answered \(String(data: d, encoding: .utf8) ?? "")") }
                return id
            }
            let a = try await write("From the app", token: key.token), b = try await write("Also from the app", token: key.token)
            let stray = try await write("From an unnamed key", token: plain.token)
            await bothSync()
            let c = model.tree.collections.first
            check("the collection the server made shows here", c?.workspace.appName == "Hookmill" && model.tree.roots(inWorkspace: c!.id).count == 2, "\(model.tree.collections)")
            guard let id = c?.id else { return }
            check("and on the second client", there.liveWorkspaces().contains { $0.id == id && $0.workspace.isCollection }, "")
            await model.learnMakers(of: id)
            check("who made its pages is known", model.madeBy[a]?.name == "Hookmill", "\(model.madeBy)")
            check("nothing waits after only looking", model.store.pendingCount() == 0, "\(model.store.pendingCount())")

            // Renamed, coloured and covered here.
            model.renameWorkspace(id, to: "Posts")
            model.setWorkspaceColor(id, .purple)
            model.setCover(.workspace(id), "preset:tiles")
            await bothSync()
            func other() -> Workspace? { there.liveWorkspaces().first { $0.id == id }?.workspace }
            check("name, colour and cover arrive there", other()?.name == "Posts" && other()?.color == "purple" && other()?.cover == "preset:tiles" && other()?.appName == "Hookmill", "\(String(describing: other()))")
            there.renameWorkspace(id: id, to: "Drafts")
            await engine.sync()
            await bothSync()
            check("a new name from there arrives here, the look stays", model.tree.workspace(id)?.workspace.name == "Drafts" && model.tree.workspace(id)?.workspace.color == "purple", "")

            // Deleted and undone, before and after the server heard of it, with both answers.
            func whole(_ s: LocalStore) -> Bool {
                let w = s.liveWorkspaces().filter { $0.workspace.isCollection(of: "Hookmill") }
                return w.count == 1 && w[0].workspace.name == "Drafts" && w[0].workspace.color == "purple"
                    && [a, b].allSatisfy { p in s.page(id: p).map { $0.page.deletedAt == nil && $0.page.workspaceId == w[0].id && $0.page.content == "Made up.\n" } ?? false }
            }
            for trash in [false, true] {
                for synced in [false, true] {
                    let what = "\(trash ? "Trash" : "Personal"), \(synced ? "after" : "before") the sync"
                    let now = model.tree.collections.first!.id
                    model.deleteWorkspace(now, trash: trash)
                    if synced {
                        await bothSync()
                        check("deleted there too (\(what))", !there.liveWorkspaces().contains { $0.id == now }
                              && [a, b].allSatisfy { p in there.page(id: p).map { ($0.page.deletedAt != nil) == trash && $0.page.workspaceId == nil } ?? false }, "")
                    }
                    model.undo()
                    await bothSync()
                    check("undone on both (\(what))", whole(model.store) && whole(there), "\(model.store.liveWorkspaces()) \(there.liveWorkspaces())")
                }
            }

            // Tidy up.
            let groups = try await model.api!.tidySuggestions()
            check("the stray page is suggested", groups.flatMap(\.pages).map(\.id) == [stray], "\(groups)")
            let before = model.store.page(id: stray)!.page
            let done = try await model.tidy([stray], into: "Texloft")
            check("it moved into a new collection", done.created && model.store.page(id: stray)?.page.workspaceId == done.workspace.id && model.tree.collections.count == 2, "")
            check("and kept its time", model.store.page(id: stray)?.page.updatedAt == before.updatedAt, "")
            func waitFor(_ cond: () -> Bool) async { var n = 0; while !cond(), n < 50 { try? await Task.sleep(for: .milliseconds(100)); n += 1 } }
            model.undo()
            await waitFor { model.store.page(id: stray)?.page.workspaceId == nil && model.tree.collections.count == 1 }
            check("Undo takes it back and the empty collection goes", model.store.page(id: stray)?.page.workspaceId == nil && model.tree.collections.count == 1, "")
            await bothSync()
            check("both have the same pages in the end", Set(model.store.allPages().map(\.page.id)) == Set(there.allPages().map(\.page.id)) && model.store.pendingCount() == 0 && there.pendingCount() == 0, "")
        } catch { check("live collections", false, "\(error)") }
    }
}
