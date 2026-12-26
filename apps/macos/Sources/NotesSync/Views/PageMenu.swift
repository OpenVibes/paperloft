import SwiftUI
import NotesSyncCore

/// Everything you can do to a page: the right-click menu in the sidebar, and the menu of its card or list row.
struct PageMenu: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage
    /// Renaming and the icon picker happen in the page's row in the sidebar.
    var inSidebar = false

    var body: some View {
        Button("New sub-page") { app.newPage(parent: page.id) }
        if inSidebar {
            Button("Rename") { app.renamingID = page.id }
            Button("Change icon…") { app.iconPickerFor = page.id }
        }
        if page.page.cover == nil {
            Button("Add cover") { app.addCover(page.id) }
        } else {
            Button("Change cover…") { app.open(page.id); app.coverPickerFor = .page(page.id) }
            Button("Remove cover") { app.setCover(page.id, nil) }
        }
        Button(page.page.isFavorite ? "Remove from Favorites" : "Add to Favorites") { app.toggleFavorite(page.id) }
        Button("Duplicate") { app.duplicate(page.id) }

        Menu("Move to") { MoveToItems(page: page) }

        if page.page.isConflictCopy, let original = originalOfConflict {
            Divider()
            Button("Open original") { app.open(original.id) }
        }
        Divider()
        Button("Page History…") { app.historyPageID = page.id }
        Button("Move to Trash", role: .destructive) { app.moveToTrash(page.id) }
    }

    private var originalOfConflict: LocalPage? {
        let base = String(page.page.title.dropLast(Page.conflictSuffix.count)).trimmingCharacters(in: .whitespaces)
        return app.tree.pages.values.first { $0.page.title == base && $0.page.parentId == page.page.parentId && $0.id != page.id }
    }
}

/// Personal, the workspaces and the collections, with a tick at the one the page is in.
struct MoveToItems: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage

    var body: some View {
        let here = page.page.parentId == nil ? .some(app.tree.effectiveWorkspaceId(of: page.id)) : String??.none
        Button { app.movePage(page.id, toParent: nil, workspace: nil) } label: {
            Label("Personal", systemImage: here == .some(nil) ? "checkmark" : "person")
        }
        list(app.tree.workspaces, here: here)
        if !app.tree.collections.isEmpty {
            Section("Collections") { list(app.tree.collections, here: here) }
        }
    }

    @ViewBuilder
    private func list(_ all: [LocalWorkspace], here: String??) -> some View {
        if !all.isEmpty { Divider() }
        ForEach(all) { ws in
            Button { app.movePage(page.id, toParent: nil, workspace: ws.id) } label: {
                Label(ws.workspace.label, systemImage: here == .some(ws.id) ? "checkmark" : "folder")
            }
        }
    }
}
