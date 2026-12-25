import AppKit
import Observation
import SwiftUI
import NotesSyncCore

enum Destination: Hashable {
    case page(String)
    case trash
}

struct SwitcherResult: Identifiable, Hashable {
    enum Source { case recent, local, server }
    var pageID: String
    var title: String
    var icon: String?
    var snippet: String
    var path: String
    var source: Source
    var id: String { pageID }
}

/// Everything the window shows: the session, the page tree, the open page, sync status and UI flags.
@MainActor
@Observable
final class AppModel {
    // Services
    let store: LocalStore
    let tokens: TokenStore
    private(set) var api: APIClient?
    private(set) var coordinator: SyncCoordinator?
    let editor = EditorModel()
    let ai = AIModel()
    @ObservationIgnored private var storeObserver: LocalStore.ObserverToken?
    @ObservationIgnored private var refreshScheduled = false
    /// A deleted workspace can't come back under its old id, so undo makes a new one: old id → new id.
    @ObservationIgnored var workspaceAlias: [String: String] = [:]
    @ObservationIgnored private var activationObservers: [NSObjectProtocol] = []

    // Session
    private(set) var isLoggedIn = false
    var sessionExpired = false
    var serverURLString: String
    var knownUsername: String

    // Data
    private(set) var tree = PageTree([])
    var destination: Destination?
    private(set) var history: [Destination] = []
    private(set) var historyIndex = -1
    var expanded: Set<String> = []
    var collapsedWorkspaces: Set<String> = []
    var syncStatus = SyncStatus()

    // UI state
    var showQuickSwitcher = false
    var showInspector = false
    var showNewWorkspaceSheet = false
    var renamingID: String?
    var renamingWorkspaceID: String?
    var iconPickerFor: String?
    var workspaceIconPickerFor: String?
    /// The page whose cover picker should open (from the sidebar's menu).
    var coverPickerFor: String?
    var draggingPageID: String?
    var draggingWorkspaceID: String?
    var workspaceToDelete: LocalWorkspace?
    var pagePicker: PagePicker?
    var transformJob: AIJob?
    /// The page whose older versions are showing.
    var historyPageID: String?
    var confirmLogout = false
    var toast: String?
    /// "Uploading photo.jpg…" while a file upload or text import runs.
    var fileJob: String?
    var focusAskField = 0

    init(store: LocalStore, tokens: TokenStore) {
        self.store = store
        self.tokens = tokens
        serverURLString = store.serverURL ?? ""
        knownUsername = store.username ?? ""
        editor.store = store
        wireEditor()
        ai.app = self
        storeObserver = store.addObserver { [weak self] change in
            Task { @MainActor in self?.storeDidChange(change) }
        }
        refreshTree()
        observeActivation()
    }

    /// Default app model: SQLite file in Application Support, Keychain tokens.
    static func live() -> AppModel {
        let store: LocalStore
        do { store = try LocalStore(path: LocalStore.defaultURL().path) } catch {
            // Never lose the app over a corrupt file: start with a fresh one next to it.
            let url = LocalStore.defaultURL().deletingLastPathComponent().appendingPathComponent("notes-recovered-\(Int(Date().timeIntervalSince1970)).sqlite")
            store = (try? LocalStore(path: url.path)) ?? (try! LocalStore.inMemory())
        }
        return AppModel(store: store, tokens: KeychainTokenStore())
    }

    private func wireEditor() {
        editor.onEdited = { [weak self] in self?.coordinator?.noteLocalEdit() }
        editor.onOpenPage = { [weak self] id in self?.open(id) }
        editor.onAskAI = { [weak self] in self?.openAsk() }
        editor.onAIAction = { [weak self] action in self?.startTransform(action) }
        editor.onPickPage = { [weak self] pick in self?.pagePicker = PagePicker(onPick: pick) }
        editor.onUploadFile = { [weak self] block in self?.chooseFilesToUpload(at: block) }
        editor.onImportPDF = { [weak self] block in self?.choosePDFs(at: block) }
        editor.onDropFiles = { [weak self] urls, block in self?.addDroppedFiles(urls, at: block) }
        editor.onImportText = { [weak self] block in self?.chooseFileToImportText(at: block) }
        editor.onShowPage = { [weak self] id in
            guard let self, self.tree.isLive(id) else { return }
            self.open(id)
        }
        editor.onUndo = { [weak self] in self?.undo() }
        editor.onRedo = { [weak self] in self?.redo() }
        editor.onOpenFile = { [weak self] id in self?.openFile(id) }
    }

    private func observeActivation() {
        let nc = NotificationCenter.default
        activationObservers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.coordinator?.setActive(true) }
        })
        activationObservers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.coordinator?.setActive(false) }
        })
    }

    // MARK: Session

    /// Called once at launch: resumes the stored session (works offline) or leaves the login sheet up.
    func bootstrap() {
        guard !isLoggedIn else { return }
        if let url = store.serverURL.flatMap(APIClient.normalizeServerURL), tokens.load() != nil {
            attach(url: url)
            isLoggedIn = true
            startSync()
            restoreLastPage()
        } else {
            isLoggedIn = false
            if tokens.load() == nil, store.pageCount() > 0, store.username != nil { sessionExpired = true }
        }
    }

    private func attach(url: URL) {
        let client = APIClient(baseURL: url, tokens: tokens)
        api = client
        Task { [weak self] in await client.setSessionLostHandler { Task { @MainActor in self?.sessionLost() } } }
    }

    private func startSync() {
        guard let api else { return }
        coordinator?.stop()
        let engine = SyncEngine(store: store, api: api)
        let c = SyncCoordinator(engine: engine, store: store)
        c.onStatus = { [weak self] status in self?.syncStatus = status }
        coordinator = c
        c.start()
    }

    func sessionLost() {
        coordinator?.stop()
        isLoggedIn = false
        sessionExpired = true
        syncStatus.state = .needsLogin
    }

    /// Log in or register. Throws an `APIError` with a user-presentable message.
    func authenticate(serverURL: String, username: String, password: String, register: Bool) async throws {
        guard let url = APIClient.normalizeServerURL(serverURL) else { throw APIError.badURL }
        let client = APIClient(baseURL: url, tokens: tokens)
        let deviceName = Host.current().localizedName ?? "Mac"
        let user = username.trimmingCharacters(in: .whitespaces).lowercased()
        let response = register
            ? try await client.register(username: user, password: password, deviceName: deviceName)
            : try await client.login(username: user, password: password, deviceName: deviceName)
        // Notes on this Mac belong to someone else: they must not leak into this account.
        if let old = store.username, old != response.user.username { store.wipe() }
        store.serverURL = url.absoluteString
        store.username = response.user.username
        serverURLString = url.absoluteString
        knownUsername = response.user.username
        api = client
        Task { [weak self] in await client.setSessionLostHandler { Task { @MainActor in self?.sessionLost() } } }
        sessionExpired = false
        isLoggedIn = true
        startSync()
        refreshTree()
        restoreLastPage()
    }

    func logout() async {
        coordinator?.stop()
        coordinator = nil
        if let api { await api.logout() }
        tokens.clear()
        store.wipe()
        api = nil
        isLoggedIn = false
        sessionExpired = false
        destination = nil
        history = []
        historyIndex = -1
        editor.load(pageID: nil)
        editor.undoStack.removeAll()
        ai.reset()
        knownUsername = ""
        syncStatus = SyncStatus()
        refreshTree()
    }

    func syncNow() { coordinator?.syncNow() }

    /// Snapshot/self-test only: pretend to be logged in without a server.
    func installDemoSession(username: String) {
        knownUsername = username
        serverURLString = "http://my-server:8800"
        isLoggedIn = true
        syncStatus = SyncStatus(state: .synced, lastSync: Date().addingTimeInterval(-95), pending: store.pendingCount(), conflicts: store.conflictCount())
        refreshTree()
    }

    func debugLogOut() { isLoggedIn = false }

    func updateServerURL(_ raw: String) async -> String? {
        guard let url = APIClient.normalizeServerURL(raw) else { return "That is not a valid server URL." }
        store.serverURL = url.absoluteString
        serverURLString = url.absoluteString
        if let api { await api.setBaseURL(url) }
        do {
            _ = try await (api ?? APIClient(baseURL: url, tokens: tokens)).health()
            syncNow()
            return nil
        } catch let e as APIError {
            return e.localizedDescription
        } catch { return error.localizedDescription }
    }

    // MARK: Store changes

    private func storeDidChange(_ change: StoreChange) {
        if change.source == .reset { refreshTree(); return }
        scheduleRefresh()
        if let id = currentPageID, change.pageIDs.contains(id) {
            if let lp = store.page(id: id) {
                if lp.page.purged { return }
                editor.readOnly = lp.page.deletedAt != nil || !tree.isLive(id) && tree.page(id) != nil
                if change.source == .sync { editor.storeChanged(lp) }
            }
        }
        if change.source == .local { coordinator?.publish() }
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshTree()
        }
    }

    func refreshTree() {
        tree = PageTree(store.allPagesMeta(), workspaces: store.liveWorkspaces())
        if case .page(let id) = destination {
            if tree.page(id) == nil {
                destination = nil
                editor.load(pageID: nil)
            } else {
                editor.readOnly = !tree.isLive(id)
            }
        }
        if syncStatus.pending != store.pendingCount() || syncStatus.conflicts != store.conflictCount() {
            coordinator?.publish()
        }
    }

    // MARK: Navigation

    var currentPageID: String? {
        if case .page(let id) = destination { return id }
        return nil
    }

    var currentPage: LocalPage? { currentPageID.flatMap { tree.page($0) } }
    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }

    func select(_ dest: Destination?) {
        guard let dest else { return }
        switch dest {
        case .page(let id): open(id)
        case .trash: show(.trash, record: true)
        }
    }

    func open(_ id: String, record: Bool = true) {
        guard tree.page(id) != nil || store.page(id: id) != nil else { return }
        if tree.page(id) == nil { refreshTree() }
        show(.page(id), record: record)
    }

    private func show(_ dest: Destination, record: Bool) {
        if destination == dest, record { return }
        destination = dest
        if record {
            if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
            history.append(dest)
            if history.count > 100 { history.removeFirst(history.count - 100) }
            historyIndex = history.count - 1
        }
        switch dest {
        case .page(let id):
            editor.readOnly = !tree.isLive(id)
            editor.load(pageID: id)
            expanded.formUnion(tree.ancestors(of: id).map(\.id))
            if let wsID = tree.effectiveWorkspaceId(of: id) {
                collapsedWorkspaces.remove(wsID)
            }
            store.setValue(id, for: "last_page")
            ai.pageChanged(to: id)
        case .trash:
            editor.load(pageID: nil)
        }
    }

    func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        applyHistory()
    }

    func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        applyHistory()
    }

    private func applyHistory() {
        var i = historyIndex
        // Skip pages that no longer exist.
        while i >= 0, i < history.count, case .page(let id) = history[i], tree.page(id) == nil { history.remove(at: i); if i >= history.count { i -= 1 } }
        historyIndex = max(0, min(i, history.count - 1))
        guard history.indices.contains(historyIndex) else { return }
        show(history[historyIndex], record: false)
    }

    private func restoreLastPage() {
        guard destination == nil else { return }
        if let id = store.value(for: "last_page"), tree.isLive(id) { open(id) }
        else if let first = tree.roots().first { open(first.id) }
    }

    // MARK: Workspace actions

    @discardableResult
    func newWorkspace(name: String, icon: String? = nil) -> String {
        let lw = store.createWorkspace(name: name, icon: icon)
        collapsedWorkspaces.remove(lw.id)
        refreshTree()
        coordinator?.noteLocalEdit()
        recordUndo("New Workspace",
                   undo: { app in app.removeWorkspace(lw.id) != nil },
                   redo: { app in app.bringBackWorkspace(lw.workspace, pages: []); return true })
        return lw.id
    }

    func renameWorkspace(_ id: String, to name: String) {
        undoable("Rename Workspace", workspace: id) { store.renameWorkspace(id: id, to: name) }
    }

    func setWorkspaceIcon(_ id: String, _ icon: String?) {
        undoable("Change Icon", workspace: id) { store.setWorkspaceIcon(id: id, icon) }
    }

    func moveWorkspace(_ id: String, before beforeID: String?) {
        undoable("Move Workspace", workspace: id) { store.moveWorkspace(id: id, before: beforeID) }
    }

    func moveWorkspaceByOffset(_ id: String, delta: Int) {
        let list = tree.workspaces
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + delta
        guard list.indices.contains(target) else { return }
        let beforeID: String?
        if delta < 0 {
            beforeID = list[target].id
        } else {
            beforeID = list.indices.contains(target + 1) ? list[target + 1].id : nil
        }
        moveWorkspace(id, before: beforeID)
    }

    func deleteWorkspace(_ id: String) {
        guard let ws = store.workspace(id: id)?.workspace else { return }
        guard let pages = removeWorkspace(id) else { return }
        recordUndo("Delete Workspace",
                   undo: { app in app.bringBackWorkspace(ws, pages: pages); return true },
                   redo: { app in app.removeWorkspace(id) != nil })
        showToast("Deleted \(ws.displayName) · pages moved to Personal")
    }

    // MARK: Page actions

    @discardableResult
    func newPage(parent: String? = nil, workspace: String? = nil, title: String = "") -> String {
        let effWS = parent != nil ? nil : workspace
        let p = store.createPage(parentId: parent, workspaceId: effWS, title: title)
        if let parent { expanded.insert(parent) }
        if let wsID = p.page.workspaceId {
            collapsedWorkspaces.remove(wsID)
        }
        refreshTree()
        open(p.id)
        editor.focusTitle()
        coordinator?.noteLocalEdit()
        return p.id
    }

    func rename(_ id: String, to title: String) {
        undoable("Rename", page: id) { store.setTitle(id: id, title) }
        if id == currentPageID { editor.title = title }
    }

    func setIcon(_ id: String, _ icon: String?) {
        undoable("Change Icon", page: id) { store.setIcon(id: id, icon) }
    }

    func toggleFavorite(_ id: String) {
        let now = tree.page(id)?.page.isFavorite ?? false
        undoable("Favorite", page: id) { store.setFavorite(id: id, !now) }
    }

    func duplicate(_ id: String) {
        if let copy = store.duplicate(id: id) {
            refreshTree()
            open(copy.id)
            coordinator?.noteLocalEdit()
        }
    }

    func moveToTrash(_ id: String) {
        guard tree.isLive(id) else { return }
        let open = currentPageID
        trash(id)
        let movedAway = currentPageID != open
        recordUndo("Move to Trash", page: id,
                   undo: { app in
                       guard let lp = app.store.page(id: id), !lp.page.purged else { return false }
                       app.store.restore(id: id)
                       app.refreshTree()
                       app.coordinator?.noteLocalEdit()
                       if movedAway, let open { app.open(open) }
                       return true
                   },
                   redo: { app in app.trash(id); return true })
        showToast("Moved to Trash · ⌘Z to undo")
    }

    private func trash(_ id: String) {
        let parent = tree.page(id)?.page.parentId
        store.trash(id: id)
        refreshTree()
        coordinator?.noteLocalEdit()
        if let cur = currentPageID, cur == id || tree.ancestors(of: cur).contains(where: { $0.id == id }) {
            if let parent, tree.isLive(parent) { open(parent) } else if let first = tree.roots().first { open(first.id) } else { destination = nil; editor.load(pageID: nil) }
        }
    }

    func restore(_ id: String) {
        undoable("Restore", page: id) { store.restore(id: id) }
        showToast("Restored")
    }

    func deleteForever(_ id: String) {
        editor.undoStack.drop(pages: Set(store.descendantIDs(of: id) + [id]))
        store.purge(id: id)
        refreshTree()
        coordinator?.noteLocalEdit()
    }

    func emptyTrash() {
        for p in tree.trashRoots() {
            editor.undoStack.drop(pages: Set(store.descendantIDs(of: p.id) + [p.id]))
            store.purge(id: p.id)
        }
        refreshTree()
        coordinator?.noteLocalEdit()
    }

    /// Drag and drop / menu move in the sidebar.
    func movePage(_ id: String, toParent parent: String?, before sibling: String?) {
        undoable("Move Page", page: id) {
            if store.move(id: id, toParent: parent, before: sibling), let parent { expanded.insert(parent) }
        }
    }

    /// Move a page into a workspace (`workspace != nil`) or out to Personal (`workspace == nil`).
    func movePage(_ id: String, toParent parent: String?, workspace: String?, before sibling: String? = nil) {
        var moved = false
        undoable("Move Page", page: id) { moved = store.move(id: id, toParent: parent, workspaceId: workspace, before: sibling) }
        if moved {
            if let parent {
                expanded.insert(parent)
            } else if let workspace {
                collapsedWorkspaces.remove(workspace)
            }
            if parent == nil {
                if let workspace, let ws = tree.workspace(workspace) {
                    let prefix = ws.workspace.icon.map { "\($0) " } ?? ""
                    showToast("Moved to \(prefix)\(ws.workspace.displayName)")
                } else {
                    showToast("Moved to Personal")
                }
            }
        }
    }

    func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }

    // MARK: Search

    func recentResults(limit: Int = 8) -> [SwitcherResult] {
        store.recent(limit: limit).map { result(from: $0, snippet: "", source: .recent) }
    }

    func localResults(_ query: String) -> [SwitcherResult] {
        store.search(query, limit: 20).compactMap { hit in
            guard let lp = tree.page(hit.pageId) else { return nil }
            return SwitcherResult(pageID: hit.pageId, title: lp.page.displayTitle, icon: lp.page.icon, snippet: hit.snippet, path: pathString(hit.pageId), source: .local)
        }
    }

    func serverResults(_ query: String) async -> [SwitcherResult]? {
        guard let api else { return nil }
        do {
            let r = try await api.search(query, mode: "hybrid", limit: 20)
            return r.results.compactMap { hit in
                guard let lp = tree.page(hit.pageId), tree.isLive(hit.pageId) else { return nil }
                let heading = hit.headingPath.joined(separator: " › ")
                let path = pathString(hit.pageId)
                return SwitcherResult(pageID: hit.pageId, title: lp.page.displayTitle, icon: lp.page.icon, snippet: hit.snippet,
                                      path: heading.isEmpty ? path : path + (path.isEmpty ? "" : " · ") + heading, source: .server)
            }
        } catch { return nil }
    }

    private func result(from lp: LocalPage, snippet: String, source: SwitcherResult.Source) -> SwitcherResult {
        SwitcherResult(pageID: lp.id, title: lp.page.displayTitle, icon: lp.page.icon, snippet: snippet, path: pathString(lp.id), source: source)
    }

    func pathString(_ id: String) -> String {
        var parts: [String] = []
        if let wsID = tree.effectiveWorkspaceId(of: id), let ws = tree.workspace(wsID) {
            let label = [ws.workspace.icon, ws.workspace.displayName].compactMap { $0 }.joined(separator: " ")
            parts.append(label)
        }
        parts.append(contentsOf: tree.ancestors(of: id).map { $0.page.displayTitle })
        return parts.joined(separator: " › ")
    }

    // MARK: AI

    /// Snapshot mode has no server; it photographs the panel as it looks when one is reachable.
    var aiAvailable: Bool { Snapshot.path != nil || (api != nil && isLoggedIn && syncStatus.state != .offline) }

    func openAsk() {
        showInspector = true
        focusAskField += 1
    }

    func startTransform(_ action: TransformAction) {
        guard let pageID = currentPageID else { return }
        let target: AIJob.Target = editor.selection.map { .selection($0) } ?? .page
        transformJob = AIJob(action: action, target: target, pageID: pageID)
    }
}
