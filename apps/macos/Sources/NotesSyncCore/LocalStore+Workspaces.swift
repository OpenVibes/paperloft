import Foundation

/// What `deleteWorkspace` did, so it can be taken back.
public struct RemovedWorkspace: Sendable, Equatable {
    public var workspace: Workspace
    /// The pages that were in it, with the parent each had.
    public var pages: [String: String?]
    /// Those of them that went to the Trash, at `at`.
    public var trashed: Set<String>
    public var at: Timestamp
}

extension LocalStore {
    // MARK: Table

    static let lookColumns = [("kind", "TEXT NOT NULL DEFAULT 'own'"), ("app_name", "TEXT"), ("color", "TEXT"), ("cover", "TEXT"),
                              ("known", "INTEGER NOT NULL DEFAULT 0")]

    static let workspacesTable = """
        CREATE TABLE IF NOT EXISTS workspaces (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL DEFAULT '',
            icon TEXT,
            sort_order REAL NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            purged INTEGER NOT NULL DEFAULT 0,
            rev INTEGER NOT NULL DEFAULT 0,
            seq INTEGER NOT NULL DEFAULT 0,
            base_rev INTEGER NOT NULL DEFAULT 0,
            dirty INTEGER NOT NULL DEFAULT 0,
            local_version INTEGER NOT NULL DEFAULT 0,
            sync_error TEXT,
            \(lookColumns.map { "\($0.0) \($0.1)" }.joined(separator: ",\n    "))
        );
        CREATE INDEX IF NOT EXISTS workspaces_dirty ON workspaces(dirty);
        """

    private static let workspaceColumns = """
        id, name, icon, sort_order, created_at, updated_at, purged, rev, seq, base_rev, dirty, local_version, sync_error, \
        kind, app_name, color, cover, known
        """

    private static func workspaceRow(_ s: Statement) -> LocalWorkspace {
        let ws = Workspace(
            id: s.text(0), name: s.text(1), icon: s.optText(2), sortOrder: s.double(3),
            createdAt: Timestamp(millis: s.int(4)), updatedAt: Timestamp(millis: s.int(5)),
            purged: s.int(6) != 0, rev: Int(s.int(7)), seq: Int(s.int(8)),
            kind: Workspace.Kind(rawValue: s.text(13)) ?? .own, appName: s.optText(14), color: s.optText(15), cover: s.optText(16),
            known: Workspace.Look(rawValue: Int(s.int(17)))
        )
        return LocalWorkspace(workspace: ws, baseRev: Int(s.int(9)), dirty: s.int(10) != 0, localVersion: Int(s.int(11)), syncError: s.optText(12))
    }

    func upsertWorkspace(_ lw: LocalWorkspace) throws {
        let w = lw.workspace
        try db.run("""
            INSERT INTO workspaces (\(LocalStore.workspaceColumns)) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET
              name = excluded.name, icon = excluded.icon, sort_order = excluded.sort_order,
              created_at = excluded.created_at, updated_at = excluded.updated_at, purged = excluded.purged,
              rev = excluded.rev, seq = excluded.seq, base_rev = excluded.base_rev, dirty = excluded.dirty,
              local_version = excluded.local_version, sync_error = excluded.sync_error, kind = excluded.kind,
              app_name = excluded.app_name, color = excluded.color, cover = excluded.cover, known = excluded.known
            """, [
            .text(w.id), .text(w.name), .opt(w.icon), .double(w.sortOrder),
            .int(w.createdAt.millis), .int(w.updatedAt.millis), .bool(w.purged),
            .int(Int64(w.rev)), .int(Int64(w.seq)), .int(Int64(lw.baseRev)),
            .bool(lw.dirty), .int(Int64(lw.localVersion)), .opt(lw.syncError),
            .text(w.kind.rawValue), .opt(w.appName), .opt(w.color), .opt(w.cover), .int(Int64(w.known.rawValue)),
        ])
    }

    // MARK: Reads

    private func workspaces(where condition: String) -> [LocalWorkspace] {
        lock.withLock {
            (try? db.query("SELECT \(LocalStore.workspaceColumns) FROM workspaces WHERE \(condition) ORDER BY sort_order, created_at, id", [],
                           LocalStore.workspaceRow)) ?? []
        }
    }

    public func allWorkspaces() -> [LocalWorkspace] { workspaces(where: "1") }
    /// Both kinds, in the order of the sidebar.
    public func liveWorkspaces() -> [LocalWorkspace] { workspaces(where: "purged = 0") }
    public func dirtyWorkspaces() -> [LocalWorkspace] { workspaces(where: "dirty = 1") }

    public func workspace(id: String) -> LocalWorkspace? {
        lock.withLock {
            try? db.query("SELECT \(LocalStore.workspaceColumns) FROM workspaces WHERE id = ?", [.text(id)], LocalStore.workspaceRow).first
        }
    }

    // MARK: Local edits

    /// `like` gives a workspace that comes back its kind, app, color and cover.
    @discardableResult
    public func createWorkspace(
        id: String = Page.newID(), name: String, icon: String? = nil, sortOrder: Double? = nil, createdAt: Timestamp = .now, like: Workspace? = nil
    ) -> LocalWorkspace {
        let lw: LocalWorkspace = lock.withLock {
            let order = sortOrder ?? SortOrder.after(liveWorkspaces().last?.sortOrder)
            let cleanName = String(name.trimmingCharacters(in: .whitespaces).prefix(120))
            let ws = Workspace(id: id, name: cleanName.isEmpty ? "Untitled" : cleanName, icon: icon, sortOrder: order,
                               createdAt: createdAt, updatedAt: createdAt, purged: false, rev: 0, seq: 0,
                               kind: like?.kind ?? .own, appName: like?.appName, color: like?.color, cover: like?.cover)
            let lw = LocalWorkspace(workspace: ws, baseRev: 0, dirty: true, localVersion: 1)
            try? upsertWorkspace(lw)
            return lw
        }
        notify(StoreChange(source: .local, pageIDs: []))
        return lw
    }

    @discardableResult
    public func updateWorkspace(id: String, now: Timestamp = .now, _ mutate: (inout Workspace) -> Void) -> LocalWorkspace? {
        let result: LocalWorkspace? = lock.withLock {
            guard var lw = workspace(id: id), !lw.workspace.purged else { return nil }
            let before = lw.workspace
            mutate(&lw.workspace)
            lw.workspace.id = before.id
            guard lw.workspace != before else { return lw }
            lw.workspace.updatedAt = max(now, before.updatedAt)
            lw.dirty = true
            lw.localVersion += 1
            try? upsertWorkspace(lw)
            return lw
        }
        if result != nil { notify(StoreChange(source: .local, pageIDs: [])) }
        return result
    }

    @discardableResult
    public func renameWorkspace(id: String, to name: String) -> LocalWorkspace? {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(120))
        guard !clean.isEmpty else { return workspace(id: id) }
        return updateWorkspace(id: id) { $0.name = clean }
    }

    @discardableResult
    public func setWorkspaceIcon(id: String, _ icon: String?) -> LocalWorkspace? {
        updateWorkspace(id: id) { $0.icon = icon }
    }

    @discardableResult
    public func moveWorkspace(id: String, before beforeID: String? = nil) -> Bool {
        let order: Double? = lock.withLock {
            guard workspace(id: id) != nil else { return nil }
            let siblings = liveWorkspaces().filter { $0.id != id }
            if let beforeID, let idx = siblings.firstIndex(where: { $0.id == beforeID }) {
                return SortOrder.between(idx > 0 ? siblings[idx - 1].sortOrder : nil, siblings[idx].sortOrder)
            }
            return SortOrder.after(siblings.last?.sortOrder)
        }
        guard let order else { return false }
        updateWorkspace(id: id) { $0.sortOrder = order }
        return true
    }

    /// Deletes a workspace or collection, never a page: its pages go back to Personal, or with `trash` into the
    /// Trash. That isn't editing them, so they keep their `updated_at`.
    @discardableResult
    public func deleteWorkspace(id: String, trash: Bool = false) -> RemovedWorkspace? {
        var removed: RemovedWorkspace?
        lock.withLock {
            try? db.transaction {
                guard var lw = workspace(id: id), !lw.workspace.purged else { return }
                let now = Timestamp.now
                var done = RemovedWorkspace(workspace: lw.workspace, pages: [:], trashed: [], at: now)
                let inside = try db.query("SELECT \(LocalStore.columns) FROM pages WHERE workspace_id = ? AND purged = 0", [.text(id)], LocalStore.row)
                for var lp in inside {
                    done.pages[lp.id] = .some(lp.page.parentId)
                    // At the top, as the sidebar sees it: without a parent, or with one this Mac doesn't have.
                    if trash, lp.page.deletedAt == nil, lp.page.parentId.map({ page(id: $0) == nil }) ?? true {
                        lp.page.deletedAt = now
                        done.trashed.insert(lp.id)
                    }
                    lp.page.workspaceId = nil
                    lp.dirty = true
                    lp.localVersion += 1
                    try upsert(lp)
                }
                if lw.baseRev == 0 && lw.workspace.rev == 0 {
                    try db.run("DELETE FROM workspaces WHERE id = ?", [.text(id)])
                } else {
                    lw.workspace.purged = true
                    lw.workspace.updatedAt = max(now, lw.workspace.updatedAt)
                    lw.dirty = true
                    lw.localVersion += 1
                    try upsertWorkspace(lw)
                }
                removed = done
            }
        }
        if let removed { notify(StoreChange(source: .local, pageIDs: Set(removed.pages.keys))) }
        return removed
    }

    /// Takes `deleteWorkspace` back and returns the id the workspace has now. The server never brings a deleted
    /// id back, so once it knows, this makes a new one, or uses the collection the app has made since.
    /// Pages that went elsewhere meanwhile stay there.
    @discardableResult
    public func restoreWorkspace(_ removed: RemovedWorkspace, id: String) -> String {
        let old = removed.workspace
        var home = id
        var touched: Set<String> = []
        lock.withLock {
            if var lw = workspace(id: id) {
                if lw.workspace.purged {  // not sent yet
                    lw.workspace.purged = false
                    lw.workspace.updatedAt = max(.now, lw.workspace.updatedAt)
                    lw.dirty = true
                    lw.localVersion += 1
                    try? upsertWorkspace(lw)
                }
            } else if let app = old.appName, let there = liveWorkspaces().first(where: { $0.workspace.isCollection(of: app) }) {
                home = there.id
            } else {
                if old.rev > 0 { home = Page.newID() }
                createWorkspace(id: home, name: old.name, icon: old.icon, sortOrder: old.sortOrder, like: old)
            }
            let live = Set(liveWorkspaces().map(\.id))
            for (pid, parent) in removed.pages {
                guard var lp = page(id: pid), !lp.page.purged, lp.page.parentId == parent,
                      lp.page.workspaceId.map({ !live.contains($0) }) ?? true else { continue }
                lp.page.workspaceId = home
                if removed.trashed.contains(pid), lp.page.deletedAt == removed.at { lp.page.deletedAt = nil }
                lp.dirty = true
                lp.localVersion += 1
                try? upsert(lp)
                touched.insert(pid)
            }
        }
        notify(StoreChange(source: .local, pageIDs: touched))
        return home
    }

    // MARK: Sync

    @discardableResult
    public func applyWorkspacePushResult(_ result: WorkspacePushResult, pushedVersion: Int) -> PushApplyOutcome {
        let outcome: PushApplyOutcome = lock.withLock {
            var outcome = PushApplyOutcome.ignored
            try? db.transaction {
                guard var local = workspace(id: result.id) else { return }
                switch result.status {
                case .applied, .merged, .conflict:
                    guard let sw = result.workspace else { return }
                    if sw.purged {
                        try db.run("DELETE FROM workspaces WHERE id = ?", [.text(sw.id)])
                        if !local.workspace.purged {
                            // Brought back while its deletion was on the way: it needs a new id now.
                            let old = local.workspace
                            let new = createWorkspace(name: old.name, icon: old.icon, sortOrder: old.sortOrder, like: old)
                            try db.run("UPDATE pages SET workspace_id = ?, dirty = 1, local_version = local_version + 1 WHERE workspace_id = ?",
                                       [.text(new.id), .text(sw.id)])
                            outcome = .keptLocalEdits
                            return
                        }
                        try db.run("UPDATE pages SET workspace_id = NULL WHERE workspace_id = ?", [.text(sw.id)])
                        outcome = .removed
                        return
                    }
                    if local.localVersion == pushedVersion {
                        local.workspace = local.workspace.adopting(sw)
                        local.baseRev = sw.rev
                        local.dirty = false
                        local.syncError = nil
                        outcome = .adopted
                    } else {
                        local.baseRev = sw.rev
                        local.workspace.rev = sw.rev
                        local.workspace.seq = sw.seq
                        local.workspace.learn(from: sw)
                        local.dirty = true
                        outcome = .keptLocalEdits
                    }
                    try upsertWorkspace(local)
                case .rejected:
                    local.syncError = result.error ?? "The server rejected this workspace."
                    if local.localVersion == pushedVersion { local.dirty = false }
                    try upsertWorkspace(local)
                    outcome = .rejected
                }
            }
            return outcome
        }
        notify(StoreChange(source: .sync, pageIDs: []))
        return outcome
    }
}
