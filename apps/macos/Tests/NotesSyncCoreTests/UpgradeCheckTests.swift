import XCTest
@testable import NotesSyncCore

/// Opening a database of an older version must change no note, push nothing by itself, and send what was
/// waiting exactly once. The same check runs on a made-up database of version 3 (0.5.0 to 0.8.0), and on
/// request on a COPY of a real one. It prints counts and yes or no, never a title or a text:
///
///     sqlite3 notes.sqlite "VACUUM INTO '/tmp/copy.sqlite'"
///     NOTESSYNC_UPGRADE_DB=/tmp/copy.sqlite swift test --filter UpgradeCheckTests/testACopy
///
/// That uses a stand-in for the server, filled from the copy itself. With `NOTESSYNC_LIVE_URL` and the file
/// `<copy>.login` (`{"username": …, "password": …}`) it syncs with that throwaway server instead.
/// `UpgradeMakeTests` makes such a database with the code of an older version.
final class UpgradeCheckTests: XCTestCase {
    func testAMadeUpDatabaseOfVersion3() async throws {
        let path = NSTemporaryDirectory() + "upgrade-\(UUID().uuidString).sqlite"
        defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + end) } }
        try makeVersion3(path)
        let r = try await UpgradeCheck.run(path)
        XCTAssertEqual(r.pages, 340)
        XCTAssertEqual(r.waiting, 13)
        XCTAssertEqual(r.refused, 1)
        XCTAssertTrue(r.allRight, r.lines.joined(separator: "\n"))
    }

    func testACopy() async throws {
        guard let path = ProcessInfo.processInfo.environment["NOTESSYNC_UPGRADE_DB"] else { throw XCTSkip("NOTESSYNC_UPGRADE_DB not set") }
        guard !path.contains("/Application Support/") else { return XCTFail("Give it a copy, not the app's own database.") }
        var api: APIClient?
        if let url = ProcessInfo.processInfo.environment["NOTESSYNC_LIVE_URL"].flatMap(APIClient.normalizeServerURL) {
            let login = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: path + ".login")))
            let client = APIClient(baseURL: url, tokens: InMemoryTokenStore())
            _ = try await client.login(username: login["username"]!, password: login["password"]!, deviceName: "Upgrade check")
            api = client
        }
        let r = try await UpgradeCheck.run(path, api: api)
        print(r.lines.joined(separator: "\n"))
        XCTAssertTrue(r.allRight)
    }

    /// The tables exactly as 0.8.0 made them.
    private func makeVersion3(_ path: String) throws {
        let db = try SQLiteDB(path: path)
        try db.exec("""
            CREATE TABLE pages (n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, parent_id TEXT, workspace_id TEXT, title TEXT NOT NULL DEFAULT '',
              icon TEXT, content TEXT NOT NULL DEFAULT '', cover TEXT, sort_order REAL NOT NULL DEFAULT 0, is_favorite INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER, purged INTEGER NOT NULL DEFAULT 0, rev INTEGER NOT NULL DEFAULT 0,
              seq INTEGER NOT NULL DEFAULT 0, base_rev INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 0, local_version INTEGER NOT NULL DEFAULT 0,
              sync_error TEXT);
            CREATE TABLE workspaces (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL DEFAULT '', icon TEXT, sort_order REAL NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, purged INTEGER NOT NULL DEFAULT 0, rev INTEGER NOT NULL DEFAULT 0,
              seq INTEGER NOT NULL DEFAULT 0, base_rev INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 0,
              local_version INTEGER NOT NULL DEFAULT 0, sync_error TEXT);
            CREATE VIRTUAL TABLE pages_fts USING fts5(title, content, content='pages', content_rowid='n', tokenize='unicode61 remove_diacritics 2');
            CREATE TRIGGER pages_ai AFTER INSERT ON pages BEGIN
              INSERT INTO pages_fts(rowid, title, content) VALUES (new.n, new.title, new.content); END;
            CREATE TRIGGER pages_ad AFTER DELETE ON pages BEGIN
              INSERT INTO pages_fts(pages_fts, rowid, title, content) VALUES ('delete', old.n, old.title, old.content); END;
            CREATE TRIGGER pages_au AFTER UPDATE ON pages WHEN old.title IS NOT new.title OR old.content IS NOT new.content BEGIN
              INSERT INTO pages_fts(pages_fts, rowid, title, content) VALUES ('delete', old.n, old.title, old.content);
              INSERT INTO pages_fts(rowid, title, content) VALUES (new.n, new.title, new.content); END;
            CREATE TABLE kv (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
            INSERT INTO kv VALUES ('cursor', '9000'), ('device_id', 'd'), ('last_page', 'p7');
            PRAGMA user_version = 3;
            """)
        for i in 0..<3 {
            try db.run("INSERT INTO workspaces (id, name, icon, sort_order, created_at, updated_at, rev, seq, base_rev, dirty, local_version) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                       [.text("w\(i)"), .text("Workspace \(i)"), .opt(i == 0 ? "🌿" : nil), .double(Double(i)), .int(1), .int(2), .int(1), .int(Int64(i + 1)), .int(1), .bool(i == 2), .int(1)])
        }
        for i in 0..<340 {
            let new = i >= 336, waiting = i % 40 == 7 || new, refused = i == 50
            try db.run("""
                INSERT INTO pages (id, parent_id, workspace_id, title, icon, content, cover, sort_order, is_favorite, created_at, updated_at, deleted_at,
                                   rev, seq, base_rev, dirty, local_version, sync_error) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [
                .text("p\(i)"), .opt(i % 5 == 0 || new ? nil : "p\(i - i % 5)"), .opt(i / 5 % 4 == 3 ? nil : "w\(i / 5 % 4)"), .text("Page \(i)"), .opt(i % 3 == 0 ? "📄" : nil),
                .text("Text \(i)\n\n- [ ] one\n"), .opt(i % 7 == 0 ? "preset:dunes" : i % 11 == 0 ? "https://example.com/a.png#y=30" : nil), .double(Double(i) * 1.5),
                .bool(i % 50 == 0), .int(Int64(1000 + i)), .int(Int64(2000 + i)), i % 29 == 3 ? .int(5000) : .null,
                .int(new ? 0 : Int64(1 + i % 4)), .int(new ? 0 : Int64(10 + i)), .int(new ? 0 : Int64(1 + i % 4)), .bool(waiting), .int(Int64(i % 6)), .opt(refused ? "too_large: content exceeds 1 MB" : nil),
            ])
        }
    }
}

enum UpgradeCheck {
    struct Result {
        var lines: [String] = []
        var allRight = true
        var pages = 0, waiting = 0, refused = 0
        mutating func say(_ what: String, _ ok: Bool) { lines.append("\(what): \(ok ? "yes" : "NO")"); if !ok { allRight = false } }
    }

    private static let fields = "id, parent_id, workspace_id, title, icon, content, cover, sort_order, is_favorite, created_at, updated_at, deleted_at, purged"

    /// Every note as the file has it, read without the app's own code.
    private static func rows(_ path: String, _ columns: String, _ table: String) throws -> [String: [String]] {
        let db = try SQLiteDB(path: path), n = Int32(columns.split(separator: ",").count)
        let rows = try db.query("SELECT \(columns) FROM \(table)", []) { s in (0..<n).map { s.isNull($0) ? "∅" : "=" + s.text($0) } }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0[0], $0) })
    }

    static func run(_ path: String, api live: APIClient? = nil) async throws -> Result {
        var r = Result()
        let was = try SQLiteDB(path: path).scalarInt("PRAGMA user_version")
        let before = try rows(path, fields, "pages")
        let state = try rows(path, "id, rev, base_rev, dirty, local_version, sync_error", "pages")
        let spaces = try rows(path, "id, name, icon, sort_order, purged, dirty", "workspaces")

        // 1. Opening it.
        let store = try LocalStore(path: path)
        r.pages = before.count
        r.waiting = store.dirtyPages().count
        r.refused = store.allPages().filter { $0.syncError != nil && !$0.dirty }.count
        r.lines.append("schema \(was) -> \(LocalStore.schemaVersion), \(before.count) pages, \(spaces.count) workspaces, \(r.waiting) pages and \(store.dirtyWorkspaces().count) workspaces waiting to be sent, \(r.refused) refused by the server")
        r.say("Opening it changed no page", try rows(path, fields, "pages") == before)
        r.say("Opening it marked nothing as changed", try rows(path, "id, rev, base_rev, dirty, local_version, sync_error", "pages") == state)
        r.say("Opening it changed no workspace", try rows(path, "id, name, icon, sort_order, purged, dirty", "workspaces") == spaces)
        r.say("Everything is pulled once more", store.cursor == 0)
        _ = try LocalStore(path: path)

        // 2. The first sync.
        let waiting = Set(store.dirtyPages().map(\.id)), waitingSpaces = Set(store.dirtyWorkspaces().map(\.id))
        let watch = Watch(live ?? standIn(for: store))
        let engine = SyncEngine(store: store, api: watch)
        let report = await engine.sync()
        r.say("The first sync went through (\(live == nil ? "stand-in" : "real") server)", report.state == .synced)
        r.lines.append("sent \(watch.pages.count) pages and \(watch.spaces.count) workspaces, \(report.merged) merged, \(report.conflicts) conflict copies; received \(report.pulled) pages")
        r.say("Exactly what was waiting was sent, once", watch.pages.sorted() == waiting.sorted() && watch.spaces.sorted() == waitingSpaces.sorted())
        let after = try rows(path, fields, "pages")
        let quiet = before.filter { !waiting.contains(String($0.key.dropFirst())) }
        let same = quiet.filter { after[$0.key] == $0.value }.count
        r.lines.append("\(same) of \(quiet.count) pages with nothing waiting are the same in title, text, place, order, cover and times")
        r.say("All of them", same == quiet.count)
        let texts = Set(after.values.map { $0[5] })
        r.say("Every text that was waiting is still there", waiting.allSatisfy { id in
            // A merge may join it with what another device wrote, line by line.
            guard let mine = before["=" + id] else { return false }
            return texts.contains(mine[5]) || (report.merged > 0 && mine[5].split(separator: "\n").allSatisfy { line in after["=" + id]?[5].contains(line) ?? false })
        })
        r.say("No page is missing", before.allSatisfy { after[$0.key] != nil || $0.value[12] == "=1" })
        r.say("Nothing is left to send", store.pendingCount() == 0)

        // 3. And then nothing more.
        let sent = watch.pages.count + watch.spaces.count
        _ = await engine.sync()
        r.say("The next sync sends nothing", watch.pages.count + watch.spaces.count == sent)
        let twice = try rows(path, fields, "pages")
        r.say("and changes nothing", twice == after)
        let kinds = store.liveWorkspaces()
        r.lines.append("\(kinds.filter { !$0.workspace.isCollection }.count) workspaces and \(kinds.filter { $0.workspace.isCollection }.count) collections now")
        r.lines.append("Everything the same: \(r.allRight ? "yes" : "NO")")
        return r
    }

    /// A server that has what this database last heard from it, and an older text of the pages that wait.
    private static func standIn(for store: LocalStore) -> FakeServer {
        let server = FakeServer()
        for w in store.allWorkspaces() where w.baseRev > 0 {
            var old = w.workspace
            old.purged = false
            if w.dirty { old.name = "Before" }
            old.rev = w.baseRev
            _ = server.seed(old)
        }
        for p in store.allPages() where p.baseRev > 0 {
            var old = p.page
            if p.dirty { old.content = "Before"; old.purged = false }
            if p.syncError != nil { old.content = "What the server kept" }
            old.rev = p.baseRev
            _ = server.seed(old)
        }
        return server
    }

    /// Writes down what goes to the server.
    private final class Watch: SyncAPI, @unchecked Sendable {
        let api: SyncAPI
        var pages: [String] = [], spaces: [String] = []
        init(_ api: SyncAPI) { self.api = api }
        func push(deviceId: String, changes: [PushChange], workspaces: [WorkspacePushChange]) async throws -> PushResponse {
            pages += changes.map(\.id)
            spaces += workspaces.map(\.id)
            return try await api.push(deviceId: deviceId, changes: changes, workspaces: workspaces)
        }
        func pull(since: Int, limit: Int) async throws -> PullResponse { try await api.pull(since: since, limit: limit) }
    }
}
