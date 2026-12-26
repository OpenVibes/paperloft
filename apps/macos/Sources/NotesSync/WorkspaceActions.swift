import AppKit
import NotesSyncCore

extension Workspace {
    /// What the app calls it.
    var noun: String { isCollection ? "collection" : "workspace" }
    var tint: NoteColor? { color.flatMap(NoteColor.init) }
    /// The icon and the name, as menus show them.
    var label: String { [icon, displayName].compactMap { $0 }.joined(separator: " ") }
}

func pagesCounted(_ n: Int) -> String { "\(n) page\(n == 1 ? "" : "s")" }

/// What can be done to workspaces and collections. Every change is one step of the app's own undo.
extension AppModel {
    // MARK: Showing one

    func openWorkspace(_ id: String) {
        guard tree.workspace(id) != nil else { return }
        show(.workspace(id), record: true)
    }

    /// The workspace of the open page, for "Open Workspace as a Page".
    var workspaceOfOpenPage: LocalWorkspace? {
        currentPageID.flatMap { tree.effectiveWorkspaceId(of: $0) }.flatMap { tree.workspace($0) }
    }

    func openWorkspaceOfPage() {
        if let ws = workspaceOfOpenPage {
            openWorkspace(ws.id)
            leaveText()
        } else if currentPageID != nil {
            showToast("This page is in Personal, not in a workspace")
        }
    }

    /// Asks who made the pages of a workspace, when there are some it doesn't know yet.
    func learnMakers(of id: String) async {
        guard let api, isLoggedIn, !serverIsOld else { return }
        guard tree.roots(inWorkspace: id).contains(where: { $0.baseRev > 0 && madeBy[$0.id] == nil }) else { return }
        do { madeBy.merge(try await api.pagesMadeBy(workspace: id)) { $1 } } catch let e as APIError where e.isMissingEndpoint {
            serverIsOld = true
        } catch {}  // offline: the list shows what it knows
    }

    func maker(of lp: LocalPage) -> String { madeBy[lp.id]?.name ?? (lp.baseRev == 0 ? "You" : "") }

    // MARK: The server's age

    /// Collections came with server 0.9.0.
    static func knowsCollections(_ version: String?) -> Bool {
        let n = (version ?? "").split(separator: ".").compactMap { Int($0) }
        return n.count < 2 || n[0] > 0 || n[1] >= 9
    }

    func note(_ health: HealthResponse) { serverIsOld = !Self.knowsCollections(health.version) }

    func askServerVersion() {
        guard let api else { return }
        Task { if let h = try? await api.health() { note(h) } }
    }

    // MARK: Changing one

    @discardableResult
    func newWorkspace(name: String, icon: String? = nil) -> String {
        let made = store.createWorkspace(name: name, icon: icon)
        collapsedWorkspaces.remove(made.id)
        refreshTree()
        coordinator?.noteLocalEdit()
        var removed: RemovedWorkspace?
        recordUndo("New Workspace",
                   undo: { app in removed = app.removeWorkspace(made.id, trash: false); return removed != nil },
                   redo: { app in removed.map { app.bringBack($0) } != nil })
        return made.id
    }

    func renameWorkspace(_ id: String, to name: String) {
        undoable("Rename", workspace: id) { store.renameWorkspace(id: id, to: name) }
    }

    func setWorkspaceIcon(_ id: String, _ icon: String?) {
        undoable("Change Icon", workspace: id) { store.setWorkspaceIcon(id: id, icon) }
    }

    func setWorkspaceColor(_ id: String, _ color: NoteColor?) {
        undoable("Change Color", workspace: id) { store.updateWorkspace(id: id) { $0.color = color?.rawValue } }
    }

    func moveWorkspace(_ id: String, before beforeID: String?) {
        undoable("Move", workspace: id) { store.moveWorkspace(id: id, before: beforeID) }
    }

    /// The list a workspace is in: the user's own ones, or the collections.
    func neighbours(of ws: Workspace) -> [LocalWorkspace] { ws.isCollection ? tree.collections : tree.workspaces }

    func moveWorkspaceByOffset(_ id: String, delta: Int) {
        guard let ws = tree.workspace(id)?.workspace else { return }
        let list = neighbours(of: ws)
        guard let idx = list.firstIndex(where: { $0.id == id }), list.indices.contains(idx + delta) else { return }
        moveWorkspace(id, before: delta < 0 ? list[idx + delta].id : list[safe: idx + delta + 1]?.id)
    }

    // MARK: Deleting one

    /// Deletes a workspace or collection. Its pages go back to Personal, or with `trash` into the Trash.
    func deleteWorkspace(_ id: String, trash: Bool = false) {
        guard let ws = store.workspace(id: id)?.workspace else { return }
        let count = tree.pageCount(inWorkspace: id)
        let shown = destination
        guard var removed = removeWorkspace(id, trash: trash) else { return }
        let movedAway = destination != shown
        recordUndo("Delete \(ws.noun.capitalized)",
                   undo: { app in
                       let now = app.bringBack(removed)
                       if movedAway { if case .page = shown { app.select(shown) } else { app.openWorkspace(now) } }
                       return true
                   },
                   redo: { app in
                       guard let again = app.removeWorkspace(ws.id, trash: trash) else { return false }
                       removed = again
                       return true
                   })
        let pages = count > 0 ? " Its pages are in \(trash ? "the Trash" : "Personal")." : ""
        showToast("“\(ws.displayName)” is gone.\(pages) ⌘Z to undo", for: 4)
    }

    private func removeWorkspace(_ id: String, trash: Bool) -> RemovedWorkspace? {
        guard let id = currentWorkspaceID(id) else { return nil }
        let openPage = currentPageID
        guard let removed = store.deleteWorkspace(id: id, trash: trash) else { return nil }
        collapsedWorkspaces.remove(id)
        let wasOpen = destination == .workspace(id)
        refreshTree()
        coordinator?.noteLocalEdit()
        // The page or the workspace on screen is gone: show another page, as after moving one to the Trash.
        if wasOpen || openPage.map({ !tree.isLive($0) }) ?? false {
            if let first = tree.roots().first { open(first.id) } else { destination = nil; editor.load(pageID: nil) }
        }
        return removed
    }

    /// Returns the id it has now.
    @discardableResult
    private func bringBack(_ removed: RemovedWorkspace) -> String {
        var old = removed.workspace.id
        while let next = workspaceAlias[old] { old = next }
        let look = store.look(of: old)
        let now = store.restoreWorkspace(removed, id: old)
        if now != old {
            workspaceAlias[old] = now
            store.setLook(look, of: now)
        }
        refreshTree()
        coordinator?.noteLocalEdit()
        return now
    }

    // MARK: Tidying up

    /// Moves pages an agent wrote out of Personal. The server does it, all of them or none, so that their
    /// history and times stay; then this Mac fetches the result.
    func tidy(_ pages: [String], into name: String) async throws -> TidyMove {
        guard let api else { throw APIError.notLoggedIn }
        let key = { (s: String) in s.trimmingCharacters(in: .whitespaces).lowercased() }
        let there = (tree.collections + tree.workspaces).first { key($0.workspace.displayName) == key(name) }
        @Sendable func move() async throws -> TidyMove {
            try await api.tidyMove(pages: pages, collection: there?.id, app: there == nil ? name : nil)
        }
        var done = try await move()
        await coordinator?.syncAndWait()
        refreshTree()
        // The server's answer comes later than ⌘Z, so these two say themselves how it went.
        func run(_ work: @escaping @MainActor () async throws -> String) -> Bool {
            Task { @MainActor in
                do {
                    let said = try await work()
                    await self.coordinator?.syncAndWait()
                    self.refreshTree()
                    self.showToast(said, for: 4)
                } catch { self.showToast(error.localizedDescription, for: 5) }
            }
            return true
        }
        recordUndo("Tidy Up", undo: { _ in
            run {
                let r = try await api.tidyUndo(done)
                return "\(pagesCounted(r.returned)) back in Personal" + (r.left > 0 ? ". \(pagesCounted(r.left)) had been moved since and stayed" : "")
            }
        }, redo: { _ in
            run { done = try await move(); return "\(pagesCounted(done.moved.count)) moved to \(done.workspace.displayName)" }
        })
        showToast("\(pagesCounted(done.moved.count)) moved to \(done.workspace.displayName) · ⌘Z to undo", for: 4)
        return done
    }
}
