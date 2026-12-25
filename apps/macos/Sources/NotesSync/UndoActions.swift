import AppKit
import NotesSyncCore

/// Undo for what is done to pages and workspaces outside of the text: moving, renaming, icons, the Trash.
extension AppModel {
    func undo() { report(editor.undoStack.undo(), "Undid") }
    func redo() { report(editor.undoStack.redo(), "Redid") }

    private func report(_ outcome: UndoStack.Outcome, _ verb: String) {
        switch outcome {
        case .nothing: NSSound.beep()
        case .done(let step): if !step.isTextEdit, step.name != "Title" { showToast("\(verb): \(step.name)") }
        case .failed(let step): showToast("Can’t do that any more: the page changed since (\(step.name))")
        }
    }

    /// Takes the caret out of the text, so ⌘⌫ means the page.
    func leaveText() {
        AppDelegate.keyWindow?.makeFirstResponder(nil)
    }

    func recordUndo(_ name: String, page: String? = nil, undo: @escaping (AppModel) -> Bool, redo: @escaping (AppModel) -> Bool) {
        editor.undoStack.push(UndoStep(name, pageID: page,
                                       undo: { [weak self] in self.map(undo) ?? false },
                                       redo: { [weak self] in self.map(redo) ?? false }))
    }

    // MARK: Pages

    /// Makes a change to a page's details and remembers how to take it back.
    func undoable(_ name: String, page id: String, _ change: () -> Void) {
        let before = store.page(id: id)?.page
        change()
        refreshTree()
        coordinator?.noteLocalEdit()
        guard let before, let after = store.page(id: id)?.page, before != after else { return }
        recordUndo(name, page: id,
                   undo: { $0.patch(id, from: after, to: before) },
                   redo: { $0.patch(id, from: before, to: after) })
    }

    /// Writes only what differs between two states of a page, so anything changed since stays.
    private func patch(_ id: String, from: Page, to: Page) -> Bool {
        guard let now = store.page(id: id)?.page, !now.purged else { return false }
        let moves = from.parentId != to.parentId || from.workspaceId != to.workspaceId || from.sortOrder != to.sortOrder
        let workspace = currentWorkspaceID(to.workspaceId)
        if moves, let parent = to.parentId {
            guard let p = store.page(id: parent)?.page, !p.purged, parent != id, !store.descendantIDs(of: id).contains(parent) else { return false }
        }
        store.update(id: id) { p in
            if from.title != to.title { p.title = to.title }
            if from.icon != to.icon { p.icon = to.icon }
            if from.cover != to.cover { p.cover = to.cover }
            if from.isFavorite != to.isFavorite { p.isFavorite = to.isFavorite }
            if moves {
                p.parentId = to.parentId
                p.workspaceId = workspace
                p.sortOrder = to.sortOrder
            }
            if (from.deletedAt == nil) != (to.deletedAt == nil) { p.deletedAt = to.deletedAt == nil ? nil : .now }
        }
        if let parent = to.parentId, moves { expanded.insert(parent) }
        refreshTree()
        coordinator?.noteLocalEdit()
        if id == currentPageID, from.title != to.title { editor.title = to.title }
        return true
    }

    // MARK: Workspaces

    /// The id a workspace has now (undoing a delete gives it a new one), nil when it is gone.
    private func currentWorkspaceID(_ id: String?) -> String? {
        var cur = id
        while let c = cur, let next = workspaceAlias[c] { cur = next }
        guard let cur, store.workspace(id: cur)?.workspace.purged == false else { return nil }
        return cur
    }

    func undoable(_ name: String, workspace id: String, _ change: () -> Void) {
        let before = store.workspace(id: id)?.workspace
        change()
        refreshTree()
        coordinator?.noteLocalEdit()
        guard let before, let after = store.workspace(id: id)?.workspace, before != after else { return }
        recordUndo(name, undo: { $0.patchWorkspace(id, from: after, to: before) }, redo: { $0.patchWorkspace(id, from: before, to: after) })
    }

    private func patchWorkspace(_ id: String, from: Workspace, to: Workspace) -> Bool {
        guard let id = currentWorkspaceID(id) else { return false }
        store.updateWorkspace(id: id) { w in
            if from.name != to.name { w.name = to.name }
            if from.icon != to.icon { w.icon = to.icon }
            if from.sortOrder != to.sortOrder { w.sortOrder = to.sortOrder }
        }
        refreshTree()
        coordinator?.noteLocalEdit()
        return true
    }

    /// Deletes a workspace and returns the pages that were in it, or nil when there is no such workspace.
    func removeWorkspace(_ id: String) -> [String]? {
        guard let id = currentWorkspaceID(id) else { return nil }
        let pages = store.allPagesMeta().filter { $0.page.workspaceId == id && !$0.page.purged }.map(\.id)
        store.deleteWorkspace(id: id)
        collapsedWorkspaces.remove(id)
        refreshTree()
        coordinator?.noteLocalEdit()
        return pages
    }

    func bringBackWorkspace(_ ws: Workspace, pages: [String]) {
        var old = ws.id
        while let next = workspaceAlias[old] { old = next }
        let new = store.createWorkspace(name: ws.name, icon: ws.icon, sortOrder: ws.sortOrder)
        workspaceAlias[old] = new.id
        for id in pages where store.page(id: id)?.page.workspaceId == nil {
            store.update(id: id) { $0.workspaceId = new.id }
        }
        refreshTree()
        coordinator?.noteLocalEdit()
    }
}
