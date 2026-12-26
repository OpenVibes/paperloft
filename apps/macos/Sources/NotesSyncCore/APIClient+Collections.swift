import Foundation

/// Who wrote the first version of a page (CONTRACT §6.4).
public struct MadeBy: Codable, Hashable, Sendable {
    /// `app`, `mcp`, `ai` or `api`.
    public var source: String
    public var appName: String?
    public var keyName: String?

    public init(source: String, appName: String? = nil, keyName: String? = nil) {
        self.source = source
        self.appName = appName
        self.keyName = keyName
    }

    public var name: String { appName ?? keyName ?? (source == "app" ? "You" : "An agent") }
}

/// Pages in Personal that an agent wrote, as far as the history knows who.
public struct TidyGroup: Codable, Hashable, Sendable, Identifiable {
    public enum Basis: String, Codable, Sendable { case app, key, unknown }
    public struct Suggestion: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var icon: String?
        public var updatedAt: Timestamp
        public var subPages: Int

        public init(id: String, title: String, icon: String? = nil, updatedAt: Timestamp, subPages: Int = 0) {
            self.id = id
            self.title = title
            self.icon = icon
            self.updatedAt = updatedAt
            self.subPages = subPages
        }
    }

    public var basis: Basis
    public var appName: String?
    public var keyName: String?
    /// Says in a sentence what is known.
    public var note: String
    public var pages: [Suggestion]

    public init(basis: Basis, appName: String? = nil, keyName: String? = nil, note: String, pages: [Suggestion]) {
        self.basis = basis
        self.appName = appName
        self.keyName = keyName
        self.note = note
        self.pages = pages
    }

    public var id: String { "\(basis.rawValue) \(appName ?? "") \(keyName ?? "")" }
    public var title: String {
        switch basis {
        case .app: appName ?? "An app"
        case .key: "Key “\(keyName ?? "")”"
        case .unknown: "Not known which app"
        }
    }
}

/// The answer to a move, which is also what taking it back needs.
public struct TidyMove: Codable, Sendable {
    public struct Spot: Codable, Sendable { public var id: String; public var sortOrder: Double }
    public var workspace: Workspace
    public var created: Bool
    public var moved: [Spot]
}

public struct TidyUndo: Codable, Sendable {
    public var returned: Int
    public var left: Int
}

extension APIError {
    /// The server is older than this and has no such address.
    public var isMissingEndpoint: Bool {
        if case let .server(status, _, _) = self { return status == 404 || status == 405 }
        return false
    }

    /// The address is there, but not for this kind of request.
    public var isWrongMethod: Bool {
        if case .server(405, _, _) = self { return true }
        return false
    }
}

/// Everything here came with server 0.9.0.
extension APIClient {
    public func setTokenApp(id: String, app: String?) async throws -> APIToken {
        struct Body: Encodable { var appName: String }
        return try await send("PATCH", "tokens/\(id)", Body(appName: app ?? ""), as: APIToken.self)
    }

    /// By page id, for the pages at the top of a workspace.
    public func pagesMadeBy(workspace: String) async throws -> [String: MadeBy] {
        struct R: Decodable { var madeBy: [String: MadeBy] }
        return try await get("pages-made-by", query: [URLQueryItem(name: "workspace_id", value: workspace)], as: R.self).madeBy
    }

    public func tidySuggestions() async throws -> [TidyGroup] {
        struct R: Decodable { var groups: [TidyGroup] }
        return try await get("collections/suggestions", as: R.self).groups
    }

    /// Moves these pages out of Personal, all or none, into `collection` (an id) or the collection of `app`.
    public func tidyMove(pages: [String], collection: String?, app: String?) async throws -> TidyMove {
        struct Body: Encodable { var pageIds: [String]; var collection: String?; var appName: String? }
        return try await send("POST", "collections/suggestions/move", Body(pageIds: pages, collection: collection, appName: app), as: TidyMove.self)
    }

    public func tidyUndo(_ move: TidyMove) async throws -> TidyUndo {
        struct Body: Encodable { var workspaceId: String; var created: Bool; var moved: [TidyMove.Spot] }
        return try await send("POST", "collections/suggestions/undo", Body(workspaceId: move.workspace.id, created: move.created, moved: move.moved),
                              as: TidyUndo.self)
    }
}
