import SwiftUI
import UniformTypeIdentifiers
import NotesSyncCore

private let workspaceDragPrefix = "ws:"
private let pageDragPrefix = "pg:"

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @State private var personalDropTargeted = false

    var body: some View {
        @Bindable var app = app
        let favorites = app.tree.favorites()
        let workspaces = app.tree.workspaces
        let personalOutline = app.tree.outline(inWorkspace: nil, expanded: app.expanded)

        VStack(spacing: 0) {
            // Top bar: brand + quick add
            HStack(spacing: 8) {
                Text("Paperloft")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    app.showNewWorkspaceSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SidebarIconButtonStyle())
                .help("New workspace (⌥⌘N)")
                .popover(isPresented: $app.showNewWorkspaceSheet, arrowEdge: .bottom) {
                    NewWorkspacePopover { name, icon in
                        app.newWorkspace(name: name, icon: icon)
                        app.showNewWorkspaceSheet = false
                    } onCancel: {
                        app.showNewWorkspaceSheet = false
                    }
                }

                Button {
                    app.newPage()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SidebarIconButtonStyle())
                .help("New page (⌘N)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Search trigger pill
            Button { app.showQuickSwitcher = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Search")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Favorites
                    if !favorites.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            SectionHeader(title: "Favorites")
                            ForEach(favorites) { lp in
                                let ws = app.tree.effectiveWorkspaceId(of: lp.id).flatMap { app.tree.workspace($0) }
                                PageRow(
                                    page: lp,
                                    depth: 0,
                                    workspaceID: ws?.id,
                                    hasChildren: false,
                                    workspaceBadge: workspaces.isEmpty ? nil : ws
                                )
                            }
                        }
                    }

                    // Workspaces
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeader(title: "Workspaces")
                        if workspaces.isEmpty {
                            AddRow(title: "New workspace") { app.showNewWorkspaceSheet = true }
                        }
                        ForEach(Array(workspaces.enumerated()), id: \.element.id) { idx, ws in
                            WorkspaceSection(
                                ws: ws,
                                index: idx,
                                total: workspaces.count,
                                expanded: !app.collapsedWorkspaces.contains(ws.id)
                            )
                        }
                    }

                    // Personal: pages in no workspace. A plain section, always open.
                    VStack(alignment: .leading, spacing: 1) {
                        PersonalHeader(dropTargeted: $personalDropTargeted) { app.newPage(workspace: nil) }
                        if personalOutline.isEmpty {
                            AddRow(title: "Add a page") { app.newPage(workspace: nil) }
                        } else {
                            ForEach(personalOutline, id: \.page.id) { row in
                                PageRow(
                                    page: row.page,
                                    depth: row.depth,
                                    workspaceID: nil,
                                    hasChildren: row.hasChildren
                                )
                            }
                        }
                    }

                    // Trash
                    TrashRow()
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }

            HStack(spacing: 6) {
                SyncStatusButton()
                Spacer(minLength: 0)
                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SidebarIconButtonStyle())
                .help("Settings (⌘,)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        .alert(
            "Delete workspace “\(app.workspaceToDelete?.workspace.displayName ?? "")”?",
            isPresented: Binding(
                get: { app.workspaceToDelete != nil },
                set: { if !$0 { app.workspaceToDelete = nil } }
            ),
            presenting: app.workspaceToDelete
        ) { ws in
            Button("Delete workspace", role: .destructive) {
                app.deleteWorkspace(ws.id)
                app.workspaceToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                app.workspaceToDelete = nil
            }
        } message: { ws in
            Text("All pages in “\(ws.workspace.displayName)” will move to Personal. No pages will be deleted.")
        }
    }
}

// MARK: - Section Headers

private struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, SidebarMetrics.padding)
            .frame(height: 20)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Measures every sidebar row shares, so icons and titles line up in one column.
private enum SidebarMetrics {
    static let rowHeight: CGFloat = 28
    static let iconWidth: CGFloat = 20
    static let iconSpacing: CGFloat = 7
    static let indent: CGFloat = 14
    static let padding: CGFloat = 8
    static let corner: CGFloat = 6
}

private extension View {
    /// The row's shape: hover and drop highlight, for the workspace headers.
    func sidebarHeaderRow(hovering: Bool, dropTargeted: Bool) -> some View {
        self
            .padding(.horizontal, SidebarMetrics.padding)
            .frame(height: SidebarMetrics.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                    .fill(dropTargeted ? Theme.accent.opacity(0.16) : (hovering ? Color.primary.opacity(0.045) : .clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                    .strokeBorder(dropTargeted ? Theme.accent.opacity(0.5) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
}

/// How many pages a closed workspace holds. An open one shows its pages instead.
private struct CountLabel: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
    }
}

private struct RowIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(SidebarIconButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct AddRow: View {
    let title: String
    var depth = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconSpacing) {
                Image(systemName: "plus")
                    .font(.system(size: 11))
                    .frame(width: SidebarMetrics.iconWidth)
                Text(title).font(.system(size: 13))
                Spacer()
            }
            .foregroundStyle(.tertiary)
            .padding(.leading, SidebarMetrics.padding + CGFloat(depth) * SidebarMetrics.indent)
            .padding(.trailing, SidebarMetrics.padding)
            .frame(height: SidebarMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
    }
}

/// The title above the pages that belong to no workspace. Drop a page on it to take it out of one.
private struct PersonalHeader: View {
    @Environment(AppModel.self) private var app
    @Binding var dropTargeted: Bool
    let onAddPage: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text("Personal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(dropTargeted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            RowIconButton(symbol: "plus", help: "New page in Personal", action: onAddPage)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, SidebarMetrics.padding)
        .frame(height: 20)
        .background(
            RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                .fill(dropTargeted ? Theme.accent.opacity(0.16) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { Button("New page", action: onAddPage) }
        .onDrop(of: [.plainText], isTargeted: $dropTargeted) { _ in
            guard let pageID = app.draggingPageID else { return false }
            app.draggingPageID = nil
            app.movePage(pageID, toParent: nil, workspace: nil)
            return true
        }
    }
}

// MARK: - Workspace Section

private struct WorkspaceSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let ws: LocalWorkspace
    let index: Int
    let total: Int
    let expanded: Bool

    @State private var hovering = false
    @State private var pageDropTargeted = false
    @State private var wsDropBefore = false
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool

    private var isRenaming: Bool { app.renamingWorkspaceID == ws.id }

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
                .help("Change workspace icon")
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
                    TextField("Workspace name", text: $renameText)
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
                    Menu {
                        workspaceMenu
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
                    .help("Workspace options")

                    RowIconButton(symbol: "plus", help: "New page in \(ws.workspace.displayName)") {
                        app.newPage(workspace: ws.id)
                    }
                } else if !expanded, count > 0 {
                    CountLabel(count: count)
                }
            }
            .sidebarHeaderRow(hovering: hovering, dropTargeted: pageDropTargeted)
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
            .contextMenu { workspaceMenu }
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

    @ViewBuilder
    private var workspaceMenu: some View {
        Button("New page") { app.newPage(workspace: ws.id) }
        Button("Rename") { app.renamingWorkspaceID = ws.id }
        Button("Change icon…") { app.workspaceIconPickerFor = ws.id }
        if total > 1 {
            Divider()
            if index > 0 {
                Button("Move up") { app.moveWorkspaceByOffset(ws.id, delta: -1) }
            }
            if index < total - 1 {
                Button("Move down") { app.moveWorkspaceByOffset(ws.id, delta: 1) }
            }
        }
        Divider()
        Button("Delete workspace…", role: .destructive) { app.workspaceToDelete = ws }
    }
}

private struct WorkspaceHeaderDropDelegate: DropDelegate {
    let app: AppModel
    let target: LocalWorkspace
    @Binding var pageTargeted: Bool
    @Binding var wsDropBefore: Bool

    func validateDrop(info: DropInfo) -> Bool {
        if let draggedWS = app.draggingWorkspaceID { return draggedWS != target.id }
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

// MARK: - New Workspace Popover

private struct NewWorkspacePopover: View {
    let onCreate: (String, String?) -> Void
    let onCancel: () -> Void
    @State private var name = ""
    @State private var icon: String? = "📁"
    @State private var showEmoji = false
    @FocusState private var nameFocused: Bool

    private let quickIcons = ["📁", "💼", "🚀", "📚", "🧠", "🔬", "🎨", "🏠", "🌿", "🎯", "🛠️", "💡"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New workspace")
                .font(.system(size: 13.5, weight: .semibold))

            HStack(spacing: 8) {
                Button { showEmoji = true } label: {
                    Text(icon ?? "📁")
                        .font(.system(size: 18))
                        .frame(width: 36, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showEmoji, arrowEdge: .bottom) {
                    EmojiPicker(current: icon) { picked in
                        icon = picked
                        showEmoji = false
                    }
                }

                TextField("Workspace name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(submit)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(quickIcons, id: \.self) { emoji in
                    Button { icon = emoji } label: {
                        Text(emoji)
                            .font(.system(size: 16))
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(icon == emoji ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.04))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 268)
        .onAppear { nameFocused = true }
    }

    private func submit() {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        onCreate(clean, icon)
    }
}

// MARK: - Page Rows

private enum DropZone { case before, into, after }

private struct PageRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let page: LocalPage
    let depth: Int
    let workspaceID: String?
    let hasChildren: Bool
    var workspaceBadge: LocalWorkspace? = nil

    @State private var hovering = false
    @State private var zone: DropZone?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool

    private var isSelected: Bool { app.currentPageID == page.id }
    private var isRenaming: Bool { app.renamingID == page.id }
    private let rowHeight = SidebarMetrics.rowHeight

    private func toggleExpanded() {
        let anim: Animation? = reduceMotion ? nil : .easeOut(duration: 0.16)
        withAnimation(anim) {
            if app.expanded.contains(page.id) { app.expanded.remove(page.id) } else { app.expanded.insert(page.id) }
        }
    }

    var body: some View {
        HStack(spacing: SidebarMetrics.iconSpacing) {
            // A page with sub-pages turns its icon into the open/close control under the pointer.
            Group {
                if hasChildren && hovering && !isRenaming {
                    Button(action: toggleExpanded) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(app.expanded.contains(page.id) ? 90 : 0))
                            .foregroundStyle(.secondary)
                            .frame(width: SidebarMetrics.iconWidth, height: rowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(app.expanded.contains(page.id) ? "Hide sub-pages" : "Show sub-pages")
                } else if let icon = page.page.icon, !icon.isEmpty {
                    Text(icon).font(.system(size: 14))
                } else {
                    Image(systemName: "doc.text")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: SidebarMetrics.iconWidth)
            .popover(
                isPresented: Binding(
                    get: { app.iconPickerFor == page.id },
                    set: { if !$0 { app.iconPickerFor = nil } }
                ),
                arrowEdge: .trailing
            ) {
                EmojiPicker(current: page.page.icon) { app.setIcon(page.id, $0); app.iconPickerFor = nil }
            }

            if isRenaming {
                TextField("Untitled", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($renameFocused)
                    .onSubmit(commitRename)
                    .onExitCommand { app.renamingID = nil }
                    .onAppear { renameText = page.page.title; renameFocused = true }
                    .onChange(of: renameFocused) { _, f in if !f, app.renamingID == page.id { commitRename() } }
            } else {
                Text(page.page.displayTitle)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                    .foregroundStyle(page.page.title.isEmpty ? .secondary : .primary)
            }

            Spacer(minLength: 2)

            if let badge = workspaceBadge, !hovering {
                Text(badge.workspace.icon ?? badge.workspace.displayName.prefix(1).uppercased())
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .opacity(0.75)
                    .help("In workspace: \(badge.workspace.displayName)")
            }

            if page.page.isConflictCopy {
                Text("Conflict")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.orange.opacity(0.22)))
                    .foregroundStyle(Color.orange)
                    .help("Both devices edited this page. This copy holds the changes that could not be merged.")
            }

            if let err = page.syncErrorDisplay {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.system(size: 11))
                    .help("The server rejected this page: \(err)")
            } else if page.dirty && !hovering {
                Circle().fill(Color.secondary.opacity(0.45)).frame(width: 5, height: 5).help("Waiting to sync")
            }

            if hovering && !isRenaming {
                RowIconButton(symbol: "plus", help: "Add a sub-page") { app.newPage(parent: page.id) }
            }
        }
        .padding(.leading, SidebarMetrics.padding + CGFloat(depth) * SidebarMetrics.indent)
        .padding(.trailing, SidebarMetrics.padding)
        .frame(height: rowHeight)
        .background(
            RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                .fill(rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                .strokeBorder(zone == .into ? Theme.accent.opacity(0.55) : .clear, lineWidth: 1)
        )
        .overlay(alignment: .top) { if zone == .before { dropLine } }
        .overlay(alignment: .bottom) { if zone == .after { dropLine } }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isRenaming else { return }
            app.open(page.id)
            app.leaveText()
        }
        .onHover { h in
            if reduceMotion { hovering = h }
            else { withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { hovering = h } }
        }
        .contextMenu { menu }
        .onDrag {
            app.draggingPageID = page.id
            app.draggingWorkspaceID = nil
            return NSItemProvider(object: (pageDragPrefix + page.id) as NSString)
        }
        .onDrop(of: [.plainText], delegate: PageDropDelegate(
            app: app,
            target: page,
            targetWorkspaceID: workspaceID,
            zone: $zone,
            rowHeight: rowHeight
        ))
        .accessibilityLabel(page.page.displayTitle)
        .accessibilityActions {
            if hasChildren {
                Button(app.expanded.contains(page.id) ? "Hide sub-pages" : "Show sub-pages", action: toggleExpanded)
            }
        }
    }

    private var rowBackground: Color {
        if zone == .into { return Theme.accent.opacity(0.18) }
        if isSelected { return Color.primary.opacity(0.095) }
        if hovering { return Color.primary.opacity(0.045) }
        return .clear
    }

    private var dropLine: some View {
        Rectangle().fill(Theme.accent).frame(height: 2).padding(.leading, SidebarMetrics.padding + CGFloat(depth) * SidebarMetrics.indent)
    }

    private func commitRename() {
        guard app.renamingID == page.id else { return }
        app.renamingID = nil
        let t = renameText.trimmingCharacters(in: .whitespaces)
        if t != page.page.title { app.rename(page.id, to: t) }
    }

    @ViewBuilder
    private var menu: some View {
        let currentWS = app.tree.effectiveWorkspaceId(of: page.id)
        Button("New sub-page") { app.newPage(parent: page.id) }
        Button("Rename") { app.renamingID = page.id }
        Button("Change icon…") { app.iconPickerFor = page.id }
        if page.page.cover == nil {
            Button("Add cover") { app.addCover(page.id) }
        } else {
            Button("Change cover…") { app.open(page.id); app.coverPickerFor = page.id }
            Button("Remove cover") { app.setCover(page.id, nil) }
        }
        Button(page.page.isFavorite ? "Remove from Favorites" : "Add to Favorites") { app.toggleFavorite(page.id) }
        Button("Duplicate") { app.duplicate(page.id) }

        Menu("Move to") {
            Button {
                app.movePage(page.id, toParent: nil, workspace: nil)
            } label: {
                Label("Personal", systemImage: (currentWS == nil && page.page.parentId == nil) ? "checkmark" : "person")
            }
            if !app.tree.workspaces.isEmpty {
                Divider()
                ForEach(app.tree.workspaces) { ws in
                    Button {
                        app.movePage(page.id, toParent: nil, workspace: ws.id)
                    } label: {
                        let label = "\(ws.workspace.icon.map { "\($0) " } ?? "")\(ws.workspace.displayName)"
                        Label(label, systemImage: (currentWS == ws.id && page.page.parentId == nil) ? "checkmark" : "folder")
                    }
                }
            }
        }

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

private struct PageDropDelegate: DropDelegate {
    let app: AppModel
    let target: LocalPage
    let targetWorkspaceID: String?
    @Binding var zone: DropZone?
    let rowHeight: CGFloat

    private func zone(at y: CGFloat) -> DropZone {
        if y < rowHeight * 0.28 { return .before }
        if y > rowHeight * 0.72 { return .after }
        return .into
    }

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragged = app.draggingPageID, dragged != target.id else { return false }
        return !app.tree.ancestors(of: target.id).contains { $0.id == dragged }
    }

    func dropEntered(info: DropInfo) { zone = zone(at: info.location.y) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        zone = zone(at: info.location.y)
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { zone = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { zone = nil; app.draggingPageID = nil }
        guard let dragged = app.draggingPageID, dragged != target.id else { return false }
        switch zone(at: info.location.y) {
        case .into:
            app.movePage(dragged, toParent: target.id, workspace: targetWorkspaceID, before: nil)
        case .before:
            app.movePage(dragged, toParent: target.page.parentId, workspace: targetWorkspaceID, before: target.id)
        case .after:
            let siblings = target.page.parentId.map { app.tree.children(of: $0) } ?? app.tree.roots(inWorkspace: targetWorkspaceID)
            let idx = siblings.firstIndex { $0.id == target.id }
            var next = idx.flatMap { siblings[safe: $0 + 1] }
            if next?.id == dragged { next = idx.flatMap { siblings[safe: $0 + 2] } }
            app.movePage(dragged, toParent: target.page.parentId, workspace: targetWorkspaceID, before: next?.id)
        }
        return true
    }
}

private struct TrashRow: View {
    @Environment(AppModel.self) private var app
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        let count = app.tree.trashRoots().count
        let isSelected = app.destination == .trash
        HStack(spacing: SidebarMetrics.iconSpacing) {
            Image(systemName: "trash")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: SidebarMetrics.iconWidth)
            Text("Trash")
                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                .foregroundStyle(.secondary)
            Spacer()
            if count > 0 { CountLabel(count: count) }
        }
        .padding(.horizontal, SidebarMetrics.padding)
        .frame(height: SidebarMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                .fill(
                    targeted
                        ? Theme.accent.opacity(0.18)
                        : (isSelected ? Color.primary.opacity(0.095) : (hovering ? Color.primary.opacity(0.045) : .clear))
                )
        )
        .contentShape(Rectangle())
        .onTapGesture { app.select(.trash) }
        .onHover { hovering = $0 }
        .onDrop(of: [.plainText], isTargeted: $targeted) { _ in
            guard let id = app.draggingPageID else { return false }
            app.draggingPageID = nil
            app.moveToTrash(id)
            return true
        }
    }
}

// MARK: - Button Styles

private struct SidebarIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.12) : .clear)
            )
    }
}

private struct SidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: SidebarMetrics.corner, style: .continuous)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.10) : .clear)
            )
    }
}

// MARK: - Sync status

struct SyncStatusButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.syncNow() } label: {
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                HStack(spacing: 7) {
                    icon
                    (Text(title).foregroundStyle(.secondary) + Text("  \(attention.isEmpty ? subtitle : attention)").foregroundStyle(.tertiary))
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .help("\(title), \(subtitle). Click to sync now (⌘R)")
        .accessibilityLabel("Sync status: \(title). \(subtitle)")
    }

    private var status: SyncStatus { app.syncStatus }

    @ViewBuilder
    private var icon: some View {
        switch status.state {
        case .syncing: ProgressView().controlSize(.mini).frame(width: 16, height: 16)
        case .synced: Image(systemName: "checkmark.icloud").foregroundStyle(.secondary).frame(width: 16)
        case .offline: Image(systemName: "icloud.slash").foregroundStyle(.orange).frame(width: 16)
        case .error: Image(systemName: "exclamationmark.icloud").foregroundStyle(.red).frame(width: 16)
        case .needsLogin: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.red).frame(width: 16)
        }
    }

    private var title: String {
        switch status.state {
        case .synced: return status.pending > 0 ? "Saved" : "Synced"
        case .syncing: return "Syncing…"
        case .offline: return "Offline"
        case .error: return "Sync error"
        case .needsLogin: return "Log in again"
        }
    }

    /// What still needs the user or the server; shown before the time, which the tooltip keeps.
    private var attention: String {
        if case .error = status.state { return "" }
        var parts: [String] = []
        if status.pending > 0 { parts.append("\(status.pending) pending") }
        if status.conflicts > 0 { parts.append("\(status.conflicts) conflict\(status.conflicts == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private var subtitle: String {
        var parts: [String] = []
        switch status.state {
        case .error(let m): parts.append(m)
        case .synced:
            if let d = status.lastSync { parts.append(SyncStatusButton.relative(d)) }
        case .offline, .needsLogin, .syncing:
            if let d = status.lastSync { parts.append("last " + SyncStatusButton.relative(d)) }
        }
        if status.pending > 0 { parts.append("\(status.pending) pending") }
        if status.conflicts > 0 { parts.append("\(status.conflicts) conflict\(status.conflicts == 1 ? "" : "s")") }
        return parts.isEmpty ? "Click to sync" : parts.joined(separator: " · ")
    }

    static func relative(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 10 { return "just now" }
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
