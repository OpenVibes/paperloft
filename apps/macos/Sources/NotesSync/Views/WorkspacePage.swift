import SwiftUI
import NotesSyncCore

/// A workspace or a collection as a page: its cover, icon and name, then its pages as cards or a list.
struct WorkspacePage: View {
    @Environment(AppModel.self) private var app
    let ws: LocalWorkspace
    @State private var hover = HeaderHover()
    @State private var look = SpaceLook()
    @State private var search = ""
    @State private var excerpts: [String: String] = [:]
    @State private var top: String?

    static let maxWidth: CGFloat = 1040

    var body: some View {
        let cover = app.serverIsOld ? nil : Cover(ws.workspace.cover)
        let count = app.tree.pageCount(inWorkspace: ws.id)
        let shown = pages
        ScrollView {
            VStack(spacing: 0) {
                if let cover { CoverBanner(owner: .workspace(ws.id), cover: cover, hover: hover) }
                VStack(alignment: .leading, spacing: 0) {
                    WorkspaceHeader(ws: ws, hasCover: cover != nil, count: count, hover: hover)
                        .padding(.top, cover == nil ? 44 : -40)
                    if count > 0 {
                        tools.padding(.top, 20).padding(.bottom, 16)
                    }
                    if shown.isEmpty {
                        nothing.padding(.top, count > 0 ? 8 : 26)
                    } else if look.mode == .cards {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 216, maximum: 340), spacing: 14)], spacing: 14) {
                            ForEach(shown) { lp in
                                PageCard(page: lp, text: excerpts[lp.id] ?? "", tint: ws.workspace.tint, note: note(lp, time: true))
                            }
                        }
                        .scrollTargetLayout()
                    } else {
                        PageListHead()
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { lp in PageListRow(page: lp, note: note(lp, time: false), maker: app.maker(of: lp)) }
                        }
                        .scrollTargetLayout()
                    }
                }
                .frame(maxWidth: Self.maxWidth, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.bottom, 80)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollPosition(id: $top, anchor: .top)
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            look = app.store.look(of: ws.id)
            if let id = app.spaceScroll[ws.id] { DispatchQueue.main.async { top = id } }
        }
        .onChange(of: look) { app.store.setLook(look, of: ws.id) }
        .onChange(of: top) { app.spaceScroll[ws.id] = top }
        .onChange(of: contentKey(shown), initial: true) { excerpts = look.mode == .cards ? app.store.excerpts(of: shown.map(\.id)) : excerpts }
        .task(id: "\(look.mode == .list) \(app.tree.roots(inWorkspace: ws.id).count)") {
            if look.mode == .list { await app.learnMakers(of: ws.id) }
        }
    }

    // MARK: Which pages, in what order

    private var words: String { search.trimmingCharacters(in: .whitespaces) }

    /// The pages at the top, or with a search every page inside that has the words, titles first.
    private var pages: [LocalPage] {
        let roots = app.tree.roots(inWorkspace: ws.id)
        guard !words.isEmpty else { return look.sorted(roots) }
        var all: [LocalPage] = []
        func visit(_ lp: LocalPage) { all.append(lp); app.tree.children(of: lp.id).forEach(visit) }
        roots.forEach(visit)
        let found = app.store.pages(containing: words)
        let titled = all.filter { found.titled.contains($0.id) || ($0.page.title.isEmpty && "untitled".contains(words.lowercased())) }
        let seen = Set(titled.map(\.id))
        return look.sorted(titled + all.filter { found.written.contains($0.id) && !seen.contains($0.id) })
    }

    /// Changes when a text on the cards may have.
    private func contentKey(_ pages: [LocalPage]) -> Int {
        var h = Hasher()
        h.combine(look.mode)
        for p in pages { h.combine(p.id); h.combine(p.localVersion); h.combine(p.page.rev) }
        return h.finalize()
    }

    /// Where a found page is, or how many pages it holds.
    private func note(_ lp: LocalPage, time: Bool) -> String {
        let path = app.tree.ancestors(of: lp.id).map(\.page.displayTitle).joined(separator: " › ")
        let kids = app.tree.childCount(of: lp.id)
        let place = !path.isEmpty ? path : kids > 0 ? "\(kids) sub-page\(kids == 1 ? "" : "s")" : ""
        return [time ? PageTime.text(lp.page.updatedAt.date) : "", place].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Parts

    private var tools: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Search", text: $search)
                    .textFieldStyle(.plain)
                    .onExitCommand { search = "" }
                    .accessibilityLabel("Search in \(ws.workspace.displayName)")
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: 260)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.055)))
            Spacer(minLength: 0)
            Menu {
                Picker("Sort", selection: $look.sort) { ForEach(SpaceLook.Sort.allCases, id: \.self) { Text($0.label).tag($0) } }
                    .pickerStyle(.inline)
                    .labelsHidden()
            } label: {
                Label(look.sort.label, systemImage: "arrow.up.arrow.down")
            }
            .fixedSize()
            .help("Sorted: \(look.sort.label)")
            Picker("Show pages as", selection: $look.mode) {
                Image(systemName: "square.grid.2x2").accessibilityLabel("Cards").help("Cards").tag(SpaceLook.Mode.cards)
                Image(systemName: "list.bullet").accessibilityLabel("List").help("List").tag(SpaceLook.Mode.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button { app.newPage(workspace: ws.id) } label: { Label("New page", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var nothing: some View {
        if words.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(ws.workspace.isCollection
                     ? "Nothing here yet. The next page \(ws.workspace.appName ?? "the app") writes appears here, and you can move pages in yourself."
                     : "Nothing here yet. Write the first page, or drag pages here in the sidebar.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { app.newPage(workspace: ws.id) } label: { Label("New page", systemImage: "plus") }
            }
            .frame(maxWidth: 460, alignment: .leading)
        } else {
            Text("No page in \(ws.workspace.displayName) has “\(words)” in it.").foregroundStyle(.secondary)
        }
    }
}

/// The icon, the name to edit in place, and a line about it.
private struct WorkspaceHeader: View {
    @Environment(AppModel.self) private var app
    let ws: LocalWorkspace
    let hasCover: Bool
    let count: Int
    let hover: HeaderHover
    @State private var name = ""
    @State private var picking = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 10) {
                Button { picking = true } label: { icon }
                    .buttonStyle(.plain)
                    .help("Change icon")
                    .accessibilityLabel("Icon")
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        EmojiPicker(current: ws.workspace.icon) { app.setWorkspaceIcon(ws.id, $0); picking = false }
                    }
                if !hasCover, !app.serverIsOld {
                    HeaderAction(title: "Add cover", systemImage: "photo") { app.addCover(.workspace(ws.id)) }
                        .padding(.bottom, 8)
                        .opacity(hover.visible ? 1 : 0)
                        .allowsHitTesting(hover.visible)
                }
            }
            TextField("Untitled", text: $name, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 34, weight: .bold))
                .focused($editing)
                .onSubmit { editing = false }
                .onExitCommand { name = ws.workspace.name; editing = false }
                .accessibilityLabel("Name")
            if !about.isEmpty { Text(about).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PointerArea(recheck: picking) { hover.set(.title, $0) } }
        .onAppear { name = ws.workspace.name }
        .onChange(of: ws.workspace.name) { if !editing { name = ws.workspace.name } }
        .onChange(of: name) {
            // Return in a field that can wrap types a line break; here it means done.
            if name.contains("\n") { name = name.replacingOccurrences(of: "\n", with: ""); editing = false }
        }
        .onChange(of: editing) { if !editing { rename() } }
        .onDisappear { if editing { rename() } }
        .onChange(of: app.workspacePageRequest, initial: true) {
            switch app.workspacePageRequest {
            case .rename: editing = true
            case .icon: picking = true
            case nil: return
            }
            app.workspacePageRequest = nil
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let icon = ws.workspace.icon, !icon.isEmpty {
            Text(icon).font(.system(size: 60)).frame(height: 72)
        } else {
            Image(systemName: "folder")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(ws.workspace.tint.map { Color(nsColor: Theme.noteText($0)) } ?? .secondary)
                .padding(.horizontal, hasCover ? 12 : 0)
                .frame(height: 64)
                .background {
                    if hasCover { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .textBackgroundColor)) }
                }
        }
    }

    private var about: String {
        [count > 0 ? pagesCounted(count) : "", ws.workspace.isCollection ? "What \(ws.workspace.appName ?? "the app") writes lands here" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func rename() {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !clean.isEmpty, clean != ws.workspace.name { app.renameWorkspace(ws.id, to: clean) } else { name = ws.workspace.name }
    }
}
