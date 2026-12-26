import SwiftUI
import UniformTypeIdentifiers
import NotesSyncCore

private let workspaceDragPrefix = "ws:"

/// Workspaces or collections in the sidebar, each with its pages below when it is open.
struct WorkspaceList: View {
    @Environment(AppModel.self) private var app
    let workspaces: [LocalWorkspace]

    var body: some View {
        ForEach(workspaces) { ws in
            WorkspaceSection(ws: ws, expanded: !app.collapsedWorkspaces.contains(ws.id))
        }
    }
}

/// A click on the name opens and closes it.
private struct WorkspaceSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let ws: LocalWorkspace
    let expanded: Bool

    @State private var hovering = false
    @State private var pageDropTargeted = false
    @State private var wsDropBefore = false
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool

    private var isRenaming: Bool { app.renamingWorkspaceID == ws.id }
    private var isShown: Bool { app.destination == .workspace(ws.id) }

    var body: some View {
        let outline = app.tree.outline(inWorkspace: ws.id, expanded: app.expanded)
        let count = app.tree.pageCount(inWorkspace: ws.id)

        VStack(alignment: .leading, spacing: 1) {
            // Workspace header row
            HStack(spacing: SidebarMetrics.iconSpacing) {
                Button {
                    app.workspaceIconPickerFor = ws.id
                } label: {
                    Group {
                        if let icon = ws.workspace.icon, !icon.isEmpty {
                            Text(icon).font(.system(size: 14))
                        } else {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: SidebarMetrics.iconWidth, height: SidebarMetrics.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Change icon")
                .popover(
                    isPresented: Binding(
                        get: { app.workspaceIconPickerFor == ws.id },
                        set: { if !$0 { app.workspaceIconPickerFor = nil } }
                    ),
                    arrowEdge: .trailing
                ) {
                    EmojiPicker(current: ws.workspace.icon) { icon in
                        app.setWorkspaceIcon(ws.id, icon)
                        app.workspaceIconPickerFor = nil
                    }
                }

                if isRenaming {
                    TextField("Name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .focused($renameFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { app.renamingWorkspaceID = nil }
                        .onAppear { renameText = ws.workspace.name; renameFocused = true }
                        .onChange(of: renameFocused) { _, f in
                            if !f, app.renamingWorkspaceID == ws.id { commitRename() }
                        }
                } else {
                    Text(ws.workspace.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if hovering && !isRenaming {
                    RowIconButton(symbol: "arrow.up.forward.square", help: "Open \(ws.workspace.displayName) as a page") {
                        app.openWorkspace(ws.id)
                        app.leaveText()
                    }
                    Menu {
                        WorkspaceMenu(ws: ws, inSidebar: true)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(.secondary)
                    .fixedSize()
                    .help("Options for \(ws.workspace.displayName)")

                    RowIconButton(symbol: "plus", help: "New page in \(ws.workspace.displayName)") {
                        app.newPage(workspace: ws.id)
                    }
                } else if !expanded, count > 0 {
                    CountLabel(count: count)
                }
            }
            .sidebarHeaderRow(selected: isShown, hovering: hovering, dropTargeted: pageDropTargeted)
            .overlay(alignment: .top) {
                if wsDropBefore {
                    Rectangle().fill(Theme.accent).frame(height: 2).padding(.horizontal, 6)
                }
            }
            .onTapGesture {
                guard !isRenaming else { return }
                toggle()
            }
            .onHover { h in
                if reduceMotion { hovering = h }
                else { withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { hovering = h } }
            }
            .contextMenu { WorkspaceMenu(ws: ws, inSidebar: true) }
            .onDrag {
                app.draggingWorkspaceID = ws.id
                app.draggingPageID = nil
                return NSItemProvider(object: (workspaceDragPrefix + ws.id) as NSString)
            }
            .onDrop(of: [.plainText], delegate: WorkspaceHeaderDropDelegate(
                app: app,
                target: ws,
                pageTargeted: $pageDropTargeted,
                wsDropBefore: $wsDropBefore
            ))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(ws.workspace.displayName)
            .accessibilityValue(expanded ? "Open" : "Closed, \(count) pages")
            .accessibilityAction(named: expanded ? "Close" : "Open", toggle)
            .accessibilityAction(named: "Open as a page") { app.openWorkspace(ws.id) }

            if expanded {
                if outline.isEmpty {
                    AddRow(title: "Add a page", depth: 1) { app.newPage(workspace: ws.id) }
                } else {
                    ForEach(outline, id: \.page.id) { row in
                        PageRow(
                            page: row.page,
                            depth: row.depth + 1,
                            workspaceID: ws.id,
                            hasChildren: row.hasChildren
                        )
                    }
                }
            }
        }
    }

    private func toggle() {
        let anim: Animation? = reduceMotion ? nil : .easeOut(duration: 0.18)
        withAnimation(anim) {
            if app.collapsedWorkspaces.contains(ws.id) {
                app.collapsedWorkspaces.remove(ws.id)
            } else {
                app.collapsedWorkspaces.insert(ws.id)
            }
        }
    }

    private func commitRename() {
        guard app.renamingWorkspaceID == ws.id else { return }
        app.renamingWorkspaceID = nil
        let clean = renameText.trimmingCharacters(in: .whitespaces)
        if !clean.isEmpty, clean != ws.workspace.name {
            app.renameWorkspace(ws.id, to: clean)
        }
    }
}

private struct WorkspaceHeaderDropDelegate: DropDelegate {
    let app: AppModel
    let target: LocalWorkspace
    @Binding var pageTargeted: Bool
    @Binding var wsDropBefore: Bool

    func validateDrop(info: DropInfo) -> Bool {
        if let draggedWS = app.draggingWorkspaceID {
            // Workspaces and collections are two lists.
            return draggedWS != target.id && app.tree.workspace(draggedWS)?.workspace.kind == target.workspace.kind
        }
        return app.draggingPageID != nil
    }

    func dropEntered(info: DropInfo) {
        if app.draggingWorkspaceID != nil { wsDropBefore = true; pageTargeted = false }
        else if app.draggingPageID != nil { pageTargeted = true; wsDropBefore = false }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        pageTargeted = false
        wsDropBefore = false
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            pageTargeted = false
            wsDropBefore = false
            app.draggingPageID = nil
            app.draggingWorkspaceID = nil
        }
        if let draggedWS = app.draggingWorkspaceID, draggedWS != target.id {
            app.moveWorkspace(draggedWS, before: target.id)
            return true
        }
        if let draggedPage = app.draggingPageID {
            app.movePage(draggedPage, toParent: nil, workspace: target.id)
            return true
        }
        return false
    }
}
