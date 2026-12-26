import SwiftUI
import NotesSyncCore

/// What you can do to a workspace or a collection, for its row in the sidebar and for its own page.
struct WorkspaceMenu: View {
    @Environment(AppModel.self) private var app
    let ws: LocalWorkspace
    var inSidebar = false

    var body: some View {
        if inSidebar { Button("Open as a page") { app.openWorkspace(ws.id) } }
        Button("New page") { app.newPage(workspace: ws.id) }
        Button("Rename") { if inSidebar { app.renamingWorkspaceID = ws.id } else { app.workspacePageRequest = .rename } }
        Button("Change icon…") { if inSidebar { app.workspaceIconPickerFor = ws.id } else { app.workspacePageRequest = .icon } }
        if !app.serverIsOld {
            Menu("Color") {
                item("No color", nil)
                ForEach(NoteColor.allCases, id: \.self) { item($0.title, $0) }
            }
            if !inSidebar {
                if ws.workspace.cover == nil {
                    Button("Add cover") { app.addCover(.workspace(ws.id)) }
                } else {
                    Button("Remove cover") { app.setCover(.workspace(ws.id), nil) }
                }
            }
        }
        if inSidebar { places }
        Divider()
        Button("Delete \(ws.workspace.noun)…", role: .destructive) { app.workspaceToDelete = ws }
    }

    private func item(_ title: String, _ color: NoteColor?) -> some View {
        Toggle(title, isOn: Binding(get: { ws.workspace.tint == color }, set: { _ in app.setWorkspaceColor(ws.id, color) }))
    }

    @ViewBuilder
    private var places: some View {
        let list = app.neighbours(of: ws.workspace)
        if list.count > 1, let i = list.firstIndex(where: { $0.id == ws.id }) {
            Divider()
            if i > 0 { Button("Move up") { app.moveWorkspaceByOffset(ws.id, delta: -1) } }
            if i < list.count - 1 { Button("Move down") { app.moveWorkspaceByOffset(ws.id, delta: 1) } }
        }
    }
}

/// Asks where the pages go, then deletes. Whatever is chosen is one step to undo.
struct DeleteWorkspaceSheet: View {
    @Environment(AppModel.self) private var app
    let workspace: Workspace
    let count: Int
    let done: () -> Void
    @State private var trash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Delete “\(workspace.displayName)”?").font(.system(size: 15, weight: .semibold))
            if count > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    choice(false, "Move its pages to Personal", "\(pagesCounted(count)), nothing is deleted.")
                    choice(true, "Move its pages to the Trash", "You can restore them from there.")
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Its pages")
            } else {
                Text("There are no pages in it.")
            }
            if let app = workspace.appName, workspace.isCollection {
                Text("It comes back, empty, the next time \(app) writes a page.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: done).keyboardShortcut(.cancelAction)
                Button("Delete \(workspace.noun)", role: .destructive) {
                    done()
                    app.deleteWorkspace(workspace.id, trash: trash)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 400)
    }

    private func choice(_ value: Bool, _ title: String, _ hint: String) -> some View {
        Button { trash = value } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: trash == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(trash == value ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(hint).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(trash == value ? [.isSelected] : [])
    }
}
