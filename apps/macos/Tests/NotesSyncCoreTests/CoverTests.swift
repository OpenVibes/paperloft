import XCTest
@testable import NotesSyncCore

final class CoverTests: XCTestCase {
    /// Every artwork cover has its two pictures, and artwork never mixes with the plain fills.
    func testArtworkCovers() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../brand/covers")
        let art = CoverPreset.all.filter { $0.artwork != nil }
        XCTAssertEqual(CoverPreset.Section.allCases.map { CoverPreset.artwork($0).count }, [6, 6, 6])
        for p in art {
            for f in ["\(p.name).webp", "\(p.name)-thumb.webp"] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(f).path), f)
            }
        }
        XCTAssertEqual(CoverPreset.solids.count, 9)
        XCTAssertEqual(CoverPreset.gradients.count, 8)
        XCTAssertEqual(Set(CoverPreset.all.map(\.name)).count, CoverPreset.all.count)
    }

    func testParsesEveryKind() {
        XCTAssertEqual(Cover("preset:dusk")?.source, .preset("dusk"))
        XCTAssertEqual(Cover("preset:dusk")?.preset?.name, "dusk")
        XCTAssertEqual(Cover("preset:from-the-future")?.preset?.name, "gray")
        let f = Cover("nsfile://3F1B6A52-0A43-4A4B-9A43-1D1E2F3A4B5C#y=30")
        XCTAssertEqual(f?.source, .file("3f1b6a52-0a43-4a4b-9a43-1d1e2f3a4b5c"))
        XCTAssertEqual(f?.y, 30)
        XCTAssertEqual(Cover("https://example.com/a.jpg#top")?.source, .url("https://example.com/a.jpg#top"))
        XCTAssertNil(Cover(nil))
        XCTAssertNil(Cover(""))
        XCTAssertNil(Cover("javascript:alert(1)"))
        XCTAssertNil(Cover("nsfile://not-a-uuid"))
    }

    func testRawRoundTripsAndClamps() {
        XCTAssertEqual(Cover(source: .preset("sea")).raw, "preset:sea")
        XCTAssertEqual(Cover("preset:saturn")?.preset?.artwork?.section, .space)
        XCTAssertEqual(Cover(source: .file("abc"), y: 50).raw, "nsfile://abc")
        XCTAssertEqual(Cover(source: .url("https://x.org/p.png"), y: 12.4).raw, "https://x.org/p.png#y=12")
        XCTAssertEqual(Cover(source: .url("https://x.org/p.png"), y: 140).y, 100)
        for raw in ["preset:loft", "https://x.org/p.png#y=80"] { XCTAssertEqual(Cover(raw)?.raw, raw) }
    }

    func testPresetsAreUniqueAndANewCoverIsGeometric() {
        XCTAssertEqual(Set(CoverPreset.all.map(\.name)).count, CoverPreset.all.count)
        let picks = (0..<300).map { _ in CoverPreset.random() }
        XCTAssertTrue(picks.allSatisfy { $0.artwork?.section == .geometric })
        XCTAssertEqual(Set(picks.map(\.name)).count, 6)
    }

    func testPageCoverOnTheWire() throws {
        var p = Page(title: "T")
        p.cover = "preset:night"
        let data = try JSONCoders.encoder().encode(PushChange(LocalPage(page: p)))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"cover\":\"preset:night\""))
    }
}

final class CoverMigrationTests: XCTestCase {
    /// A database from 0.2.x (schema 1, no cover column) opens, gains the column and pulls again.
    func testUpgradeFromSchema1() throws {
        let path = NSTemporaryDirectory() + "cover-migrate-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {
            let store = try LocalStore(path: path)
            let page = store.createPage(title: "Old page")
            store.cursor = 42
            XCTAssertNotNil(page)
        }
        do {
            let db = try SQLiteDB(path: path)
            try db.exec("ALTER TABLE pages DROP COLUMN cover")
            try db.exec("PRAGMA user_version = 1")
        }
        let store = try LocalStore(path: path)
        XCTAssertEqual(store.cursor, 0)
        let old = try XCTUnwrap(store.allPages().first { $0.page.title == "Old page" })
        XCTAssertNil(old.page.cover)
        store.setCover(id: old.id, "preset:sea")
        XCTAssertEqual(store.page(id: old.id)?.page.cover, "preset:sea")
    }
}
