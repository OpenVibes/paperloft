import XCTest
@testable import NotesSyncCore

/// Makes a database for `UpgradeCheckTests` with the code of an OLDER version: copy this one file into a
/// checkout of that version (it only uses what 0.8.0 has) and run it there against a throwaway server:
///
///     git worktree add /tmp/paperloft-0.8.0 v0.8.0
///     cp Tests/NotesSyncCoreTests/UpgradeMakeTests.swift /tmp/paperloft-0.8.0/apps/macos/Tests/NotesSyncCoreTests/
///     cd /tmp/paperloft-0.8.0/apps/macos
///     NOTESSYNC_UPGRADE_MAKE=/tmp/old.sqlite NOTESSYNC_LIVE_URL=http://127.0.0.1:8805 swift test --filter UpgradeMakeTests
final class UpgradeMakeTests: XCTestCase {
    func testMakeADatabase() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["NOTESSYNC_UPGRADE_MAKE"], let url = env["NOTESSYNC_LIVE_URL"].flatMap(APIClient.normalizeServerURL) else {
            throw XCTSkip("NOTESSYNC_UPGRADE_MAKE and NOTESSYNC_LIVE_URL not set")
        }
        let username = "upgrade_" + Page.newID().prefix(8), password = Page.newID()
        let mine = try LocalStore(path: path), other = try LocalStore.inMemory()
        let tokens = InMemoryTokenStore()
        let api = APIClient(baseURL: url, tokens: tokens), otherAPI = APIClient(baseURL: url, tokens: InMemoryTokenStore())
        _ = try await api.register(username: username, password: password, deviceName: "Old Mac")
        _ = try await otherAPI.login(username: username, password: password, deviceName: "Other")
        try JSONEncoder().encode(["username": username, "password": password]).write(to: URL(fileURLWithPath: path + ".login"))
        let me = SyncEngine(store: mine, api: api), them = SyncEngine(store: other, api: otherAPI)

        let spaces = ["Garden", "Studio", "Trips"].map { mine.createWorkspace(name: $0, icon: $0 == "Trips" ? nil : "🌿").id }
        var ids: [String] = []
        for i in 0..<330 {
            let depth = i % 6  // a chain of up to six, then a new top-level page
            let p = mine.createPage(parentId: depth == 0 ? nil : ids[i - 1 - (i % 2 == 0 && depth > 1 ? 1 : 0)], workspaceId: i % 24 < 18 ? spaces[i % 24 / 6] : nil,
                                    title: "Page \(i)", icon: i % 3 == 0 ? "📄" : nil, content: "# Page \(i)\n\nLine one of \(i).\n\nLine two of \(i).\n")
            ids.append(p.id)
            if i % 7 == 0 { mine.setCover(id: p.id, ["preset:dunes", "preset:loft", "https://example.com/a.png#y=20"][i / 7 % 3]) }
            if i % 40 == 0 { mine.setFavorite(id: p.id, true) }
        }
        for i in stride(from: 11, to: 330, by: 37) { mine.trash(id: ids[i]) }
        _ = await me.sync()
        try await writeAsAnApp(url, tokens.load()!.access)
        _ = await them.sync()
        _ = await me.sync()

        // Another device changes two pages, one of them in the same line as this Mac does next.
        other.setContent(id: ids[60], "# Page 60\n\nTheirs.\n\nLine two of 60.\n")
        other.setContent(id: ids[61], "# Page 61\n\nLine one of 61.\n\nLine two of 61.\n\nAdded there.\n")
        _ = await them.sync()

        // Not sent yet when the update comes.
        mine.setContent(id: ids[60], "# Page 60\n\nMine.\n\nLine two of 60.\n")
        mine.setContent(id: ids[61], "Written here.\n\n# Page 61\n\nLine one of 61.\n\nLine two of 61.\n")
        for i in [3, 100, 200] { mine.setContent(id: ids[i], "# Page \(i)\n\nLine one of \(i).\n\nLine two of \(i).\n\nAnd a third.\n") }
        mine.setTitle(id: ids[120], "Another title")
        mine.setCover(id: ids[121], "preset:tiles")
        mine.trash(id: ids[130])
        XCTAssertTrue(mine.move(id: ids[144], toParent: nil, workspaceId: spaces[2]))
        _ = mine.createPage(parentId: ids[5], title: "New below", content: "Written offline.\n")
        _ = mine.createPage(workspaceId: spaces[0], title: "New", content: "Written offline too.\n")
        mine.renameWorkspace(id: spaces[1], to: "Studio, renamed")
        print("made \(mine.pageCount()) pages, \(mine.dirtyPages().count) waiting")
    }

    /// Four pages through a key for an app, which make its collection on a server that has them.
    private func writeAsAnApp(_ url: URL, _ access: String) async throws {
        func post(_ path: String, _ body: [String: Any], _ token: String) async throws -> [String: Any] {
            var r = URLRequest(url: url.appendingPathComponent("api/v1/" + path))
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            return try JSONSerialization.jsonObject(with: await URLSession.shared.data(for: r).0) as? [String: Any] ?? [:]
        }
        let key = try await post("tokens", ["name": "Drafts", "app_name": "Hookmill"], access)["token"] as! String
        let pages: [[String: Any]] = (0..<4).map {
            ["id": Page.newID(), "base_rev": 0, "parent_id": NSNull(), "title": "Post \($0)", "icon": NSNull(), "cover": "preset:tiles", "content": "A post.\n", "sort_order": $0,
             "is_favorite": false, "created_at": "2026-12-20T10:00:00.000Z", "updated_at": "2026-12-20T10:00:00.000Z", "deleted_at": NSNull(), "purged": false]
        }
        _ = try await post("sync/push", ["device_id": Page.newID(), "changes": pages], key)
    }
}
