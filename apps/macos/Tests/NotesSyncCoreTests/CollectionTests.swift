import XCTest
@testable import NotesSyncCore

/// Workspaces of kind `app`, their color and cover, and what the upgrade to 0.9.0 does to a database.
final class CollectionTests: XCTestCase {
    var store: LocalStore!
    var server: FakeServer!
    var engine: SyncEngine!

    override func setUp() async throws {
        store = try LocalStore.inMemory()
        server = FakeServer()
        engine = SyncEngine(store: store, api: server)
    }

    private func json(_ v: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONCoders.encoder().encode(v)) as! [String: Any]
    }

    private func decodeWorkspace(_ extra: String) throws -> Workspace {
        try JSONCoders.decoder().decode(Workspace.self, from: Data("""
            {"id":"W1","name":"Garden","icon":null,"sort_order":1024,"created_at":"2026-12-26T02:00:00.000Z","updated_at":"2026-12-26T02:00:00.000Z",
             "purged":false,"rev":2,"seq":9\(extra)}
            """.utf8))
    }

    // MARK: The wire

    func testDecodesACollectionAndAnOlderServersWorkspace() throws {
        let new = try decodeWorkspace(#","kind":"app","app_name":"Hookmill","color":"blue","cover":null"#)
        XCTAssertTrue(new.isCollection)
        XCTAssertEqual(new.appName, "Hookmill")
        XCTAssertEqual(new.color, "blue")
        XCTAssertEqual(new.known, .all, "null is a value too")
        let old = try decodeWorkspace("")
        XCTAssertFalse(old.isCollection)
        XCTAssertEqual(old.known, [])
        XCTAssertFalse(try decodeWorkspace(#","kind":"something new""#).isCollection)
    }

    func testPushSendsColorAndCoverOnlyWhenKnownAndKindOnlyWhenNew() throws {
        var w = try decodeWorkspace("")
        var out = try json(WorkspacePushChange(LocalWorkspace(workspace: w, baseRev: 2)))
        for key in ["color", "cover", "kind", "app_name"] { XCTAssertNil(out[key], "\(key) must be left out") }
        w.color = nil
        out = try json(WorkspacePushChange(LocalWorkspace(workspace: w, baseRev: 2)))
        XCTAssertTrue(out["color"] is NSNull, "set to none here, so it is said")
        XCTAssertNil(out["cover"])
        out = try json(WorkspacePushChange(LocalWorkspace(workspace: Workspace(name: "New"))))
        XCTAssertEqual(out["kind"] as? String, "own")
        XCTAssertTrue(out["app_name"] is NSNull)
    }

    func testFirstLines() {
        XCTAssertEqual(FirstLines.of("# Two inks\n\n| a | b |\n|---|---|\n- [x] Teal **over** [orange](https://example.com)\nThird\n"), "Two inks\nTeal over orange")
        XCTAssertEqual(FirstLines.of("```swift\n---\n![x](https://e.com/a.png)\n> [!NOTE]\n> Read this\n1. One\n", 5), "Read this\nOne")
        XCTAssertEqual(FirstLines.of(""), "")
    }

    // MARK: The tree

    func testCollectionsHaveTheirOwnListAndPagesFallBackToPersonal() async {
        let own = server.seed(Workspace(name: "Garden", sortOrder: 2))
        let app = server.seed(Workspace(name: "Posts", sortOrder: 1, kind: .app, appName: "Hookmill"))
        _ = server.seed(Page(workspaceId: app.id, title: "Thread"))
        _ = server.seed(Page(workspaceId: "gone", title: "Loose"))
        _ = await engine.sync()
        let tree = PageTree(store.allPagesMeta(), workspaces: store.liveWorkspaces())
        XCTAssertEqual(tree.workspaces.map(\.id), [own.id])
        XCTAssertEqual(tree.collections.map(\.id), [app.id])
        XCTAssertEqual(tree.roots(inWorkspace: app.id).map(\.title), ["Thread"])
        XCTAssertEqual(tree.roots(inWorkspace: nil).map(\.title), ["Loose"])
        XCTAssertNotNil(tree.workspace(app.id))
    }

    func testExcerptsSearchAndLook() {
        let a = store.createPage(title: "50% done", content: String(repeating: "x", count: 900) + " Ünder")
        let b = store.createPage(title: "Other", content: "about 50 things")
        XCTAssertEqual(store.excerpts(of: [a.id, b.id])[a.id]?.count, 700)
        XCTAssertEqual(store.pages(containing: "50%").titled, [a.id])
        XCTAssertEqual(store.pages(containing: "THINGS").written, [b.id])
        XCTAssertEqual(store.look(of: "w"), SpaceLook())
        store.setLook(SpaceLook(mode: .list, sort: .title), of: "w")
        XCTAssertEqual(store.look(of: "w"), SpaceLook(mode: .list, sort: .title))
        XCTAssertEqual(store.look(of: "other"), SpaceLook())
    }

    // MARK: Deleting and bringing back

    /// A collection with a page, a sub-page and a page that was in the Trash already.
    private func filled() async -> (space: String, page: String, sub: String, old: String) {
        let w = server.seed(Workspace(name: "Posts", icon: "🧵", kind: .app, appName: "Hookmill", color: "blue", cover: "preset:tiles"))
        let page = server.seed(Page(workspaceId: w.id, title: "Thread", updatedAt: Timestamp(millis: 5000)))
        let sub = server.seed(Page(parentId: page.id, workspaceId: w.id, title: "Draft"))
        let old = server.seed(Page(workspaceId: w.id, title: "Old", deletedAt: Timestamp(millis: 9000)))
        _ = await engine.sync()
        return (w.id, page.id, sub.id, old.id)
    }

    func testDeletingMovesPagesToPersonalAndKeepsTheirTime() async {
        let f = await filled()
        let removed = store.deleteWorkspace(id: f.space)!
        XCTAssertEqual(removed.trashed, [])
        _ = await engine.sync()
        XCTAssertNil(store.workspace(id: f.space))
        let p = store.page(id: f.page)!
        XCTAssertNil(p.workspaceId)
        XCTAssertNil(p.deletedAt)
        XCTAssertEqual(p.updatedAt, Timestamp(millis: 5000))
        XCTAssertEqual(store.page(id: f.old)?.page.deletedAt, Timestamp(millis: 9000))
        XCTAssertEqual(server.workspaces[f.space]?.purged, true)
        XCTAssertEqual(store.pendingCount(), 0)
    }

    func testDeletingIntoTheTrashTrashesOnlyTheTop() async {
        let f = await filled()
        let removed = store.deleteWorkspace(id: f.space, trash: true)!
        XCTAssertEqual(removed.trashed, [f.page])
        XCTAssertNil(store.page(id: f.sub)?.page.deletedAt)
        _ = await engine.sync()
        XCTAssertNotNil(server.pages[f.page]?.deletedAt)
        // Undone after the server knows: a new id, the same collection.
        let new = store.restoreWorkspace(removed, id: f.space)
        XCTAssertNotEqual(new, f.space)
        _ = await engine.sync()
        let w = server.workspaces[new]!
        XCTAssertEqual([w.name, w.icon, w.appName, w.color, w.cover], ["Posts", "🧵", "Hookmill", "blue", "preset:tiles"])
        XCTAssertTrue(w.isCollection)
        XCTAssertEqual(server.pages[f.page]?.workspaceId, new)
        XCTAssertNil(server.pages[f.page]?.deletedAt)
        XCTAssertEqual(server.pages[f.sub]?.workspaceId, new)
        XCTAssertEqual(server.pages[f.old]?.deletedAt, Timestamp(millis: 9000), "it was in the Trash before")
    }

    func testUndoBeforeTheServerKnowsKeepsTheIdAndThePages() async {
        let f = await filled()
        let removed = store.deleteWorkspace(id: f.space, trash: true)!
        XCTAssertEqual(store.restoreWorkspace(removed, id: f.space), f.space)
        _ = await engine.sync()
        XCTAssertEqual(server.workspaces[f.space]?.purged, false)
        XCTAssertEqual(server.workspaces[f.space]?.color, "blue")
        XCTAssertEqual(server.pages[f.page]?.workspaceId, f.space)
        XCTAssertNil(server.pages[f.page]?.deletedAt)
        XCTAssertEqual(server.workspaces.count, 1)
    }

    func testAPageMovedOutBeforeTheDeletionStaysWhereItWent() async {
        let f = await filled()
        let garden = store.createWorkspace(name: "Garden")
        XCTAssertTrue(store.move(id: f.page, toParent: nil, workspaceId: garden.id))
        let removed = store.deleteWorkspace(id: f.space)!
        _ = await engine.sync()
        XCTAssertEqual(server.pages[f.page]?.workspaceId, garden.id)
        XCTAssertEqual(store.page(id: f.page)?.page.workspaceId, garden.id)
        store.restoreWorkspace(removed, id: f.space)
        XCTAssertEqual(store.page(id: f.page)?.page.workspaceId, garden.id)
    }

    func testBroughtBackWhileTheDeletionWasOnItsWay() async {
        let f = await filled()
        let removed = store.deleteWorkspace(id: f.space)!
        let version = store.workspace(id: f.space)!.localVersion
        XCTAssertEqual(store.restoreWorkspace(removed, id: f.space), f.space)
        var tomb = removed.workspace
        tomb.purged = true
        store.applyWorkspacePushResult(WorkspacePushResult(id: f.space, status: .applied, workspace: tomb), pushedVersion: version)
        let live = store.liveWorkspaces()
        XCTAssertEqual(live.count, 1)
        XCTAssertNotEqual(live[0].id, f.space)
        XCTAssertTrue(live[0].workspace.isCollection)
        XCTAssertEqual(store.page(id: f.page)?.page.workspaceId, live[0].id)
        XCTAssertTrue(store.page(id: f.page)!.dirty)
    }

    func testUndoUsesTheCollectionTheAppMadeSince() async {
        let f = await filled()
        let removed = store.deleteWorkspace(id: f.space)!
        _ = await engine.sync()
        let again = server.seed(Workspace(name: "Hookmill", kind: .app, appName: "hookmill "))
        _ = await engine.sync()
        XCTAssertEqual(store.restoreWorkspace(removed, id: f.space), again.id)
        _ = await engine.sync()
        XCTAssertEqual(store.liveWorkspaces().map(\.id), [again.id])
        XCTAssertEqual(server.pages[f.page]?.workspaceId, again.id)
    }

    // MARK: Older servers

    func testAnOldServerNeitherClearsNorBreaksTheLook() async {
        server.isOld = true
        let w = server.seed(Workspace(name: "Garden"))
        _ = await engine.sync()
        XCTAssertFalse(store.workspace(id: w.id)!.workspace.isCollection)
        XCTAssertEqual(store.workspace(id: w.id)?.known, [])
        store.renameWorkspace(id: w.id, to: "Beds")
        _ = await engine.sync()
        XCTAssertEqual(server.workspacePushes.last?.known, [], "nothing said about what isn't known")
        store.updateWorkspace(id: w.id) { $0.color = "green" }
        _ = await engine.sync()
        XCTAssertEqual(store.workspace(id: w.id)?.color, "green", "the answer without a color takes none away")
        XCTAssertEqual(store.pendingCount(), 0)
    }

    func testAnUnsentRenameLearnsTheLookFromThePull() async {
        store.applyPulled([], workspaces: [try! decodeWorkspace("")], cursor: 9)
        store.renameWorkspace(id: "w1", to: "Beds")
        store.applyPulled([], workspaces: [try! decodeWorkspace(#","kind":"app","app_name":"Hookmill","color":"red","cover":"preset:sea""#)], cursor: 10)
        let w = store.workspace(id: "w1")!
        XCTAssertEqual(w.name, "Beds")
        XCTAssertTrue(w.dirty)
        XCTAssertEqual([w.appName, w.color, w.cover], ["Hookmill", "red", "preset:sea"])
        XCTAssertTrue(w.workspace.isCollection)
    }
}
