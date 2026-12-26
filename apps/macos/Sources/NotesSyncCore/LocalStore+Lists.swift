import Foundation

/// What the page lists show besides the tree: the beginning of each page, and a search over whole pages.
/// Neither hands out a `Page`, so a shortened text can never be written back.
extension LocalStore {
    /// The first characters of each of these pages.
    public func excerpts(of ids: [String], length: Int = 700) -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        return lock.withLock {
            var out: [String: String] = [:]
            for start in stride(from: 0, to: ids.count, by: 500) {
                let part = ids[start..<min(start + 500, ids.count)]
                let marks = repeatElement("?", count: part.count).joined(separator: ",")
                let rows = (try? db.query("SELECT id, substr(content, 1, \(length)) FROM pages WHERE id IN (\(marks))", part.map { .text($0) }) {
                    ($0.text(0), $0.text(1))
                }) ?? []
                for (id, text) in rows { out[id] = text }
            }
            return out
        }
    }

    /// The pages whose title or text has `words` in it, anywhere and in any case.
    public func pages(containing words: String) -> (titled: Set<String>, written: Set<String>) {
        let like = "%" + words.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
        func ids(_ column: String) -> Set<String> {
            Set((try? db.query("SELECT id FROM pages WHERE purged = 0 AND \(column) LIKE ? ESCAPE '\\'", [.text(like)]) { $0.text(0) }) ?? [])
        }
        return lock.withLock { (ids("title"), ids("content")) }
    }
}

/// How the pages of a workspace are shown, remembered on this Mac only.
public struct SpaceLook: Equatable, Sendable {
    public enum Mode: String, Sendable, CaseIterable { case cards, list }
    public enum Sort: String, Sendable, CaseIterable {
        case index, edited, created, title
        public var label: String {
            switch self {
            case .index: "My order"
            case .edited: "Last edited"
            case .created: "Newest first"
            case .title: "Title"
            }
        }
    }

    public var mode: Mode = .cards
    public var sort: Sort = .index
    public init(mode: Mode = .cards, sort: Sort = .index) { self.mode = mode; self.sort = sort }

    public func sorted(_ pages: [LocalPage]) -> [LocalPage] {
        switch sort {
        case .index: pages
        case .edited: pages.sorted { $0.page.updatedAt > $1.page.updatedAt }
        case .created: pages.sorted { $0.page.createdAt > $1.page.createdAt }
        case .title: pages.sorted { $0.page.displayTitle.localizedStandardCompare($1.page.displayTitle) == .orderedAscending }
        }
    }
}

extension LocalStore {
    public func look(of workspace: String) -> SpaceLook {
        let parts = (value(for: "look:\(workspace)") ?? "").split(separator: " ").map(String.init)
        return SpaceLook(mode: parts.first.flatMap(SpaceLook.Mode.init) ?? .cards, sort: parts.last.flatMap(SpaceLook.Sort.init) ?? .index)
    }

    public func setLook(_ look: SpaceLook, of workspace: String) {
        setValue("\(look.mode.rawValue) \(look.sort.rawValue)", for: "look:\(workspace)")
    }
}

/// The first lines of a page as plain text, for its card: without tables, code, pictures and list marks.
public enum FirstLines {
    public static func of(_ content: String, _ n: Int = 2) -> String {
        var out: [String] = []
        for raw in content.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || ["|", "```", "<!--", "---", "![", "[📄"].contains(where: line.hasPrefix) { continue }
            let text = InlineMarkdown.plainText(String(line[(line.firstMatch(of: marks)?.range.upperBound ?? line.startIndex)...]))
                .trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            out.append(text)
            if out.count == n { break }
        }
        return out.joined(separator: "\n")
    }

    nonisolated(unsafe) private static let marks = /^(#{1,3} |[-*] (\[[ xX]\] )?|\d+\. |> ?(\[!\w+\])?)/
}
