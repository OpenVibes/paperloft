import Foundation

// MARK: - Workspace (CONTRACT §2.2)

public struct Workspace: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var icon: String?
    public var sortOrder: Double
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var purged: Bool
    public var rev: Int
    public var seq: Int

    public init(
        id: String = Page.newID(),
        name: String,
        icon: String? = nil,
        sortOrder: Double = 0,
        createdAt: Timestamp = .now,
        updatedAt: Timestamp? = nil,
        purged: Bool = false,
        rev: Int = 0,
        seq: Int = 0
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.purged = purged
        self.rev = rev
        self.seq = seq
    }

    enum CodingKeys: String, CodingKey {
        case id, name, icon, sortOrder, createdAt, updatedAt, purged, rev, seq
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        sortOrder = try c.decodeIfPresent(Double.self, forKey: .sortOrder) ?? 0
        createdAt = try c.decode(Timestamp.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Timestamp.self, forKey: .updatedAt) ?? createdAt
        purged = try c.decodeIfPresent(Bool.self, forKey: .purged) ?? false
        rev = try c.decodeIfPresent(Int.self, forKey: .rev) ?? 0
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
    }

    public var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : name }
}

@dynamicMemberLookup
public struct LocalWorkspace: Hashable, Sendable, Identifiable {
    public var workspace: Workspace
    public var baseRev: Int
    public var dirty: Bool
    public var localVersion: Int
    public var syncError: String?

    public init(workspace: Workspace, baseRev: Int = 0, dirty: Bool = false, localVersion: Int = 0, syncError: String? = nil) {
        self.workspace = workspace
        self.baseRev = baseRev
        self.dirty = dirty
        self.localVersion = localVersion
        self.syncError = syncError
    }

    public var id: String { workspace.id }

    public subscript<T>(dynamicMember keyPath: KeyPath<Workspace, T>) -> T { workspace[keyPath: keyPath] }
}

// MARK: - Page (CONTRACT §2.1)

/// The wire representation of a page. snake_case on the wire; the shared coders map it.
public struct Page: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var parentId: String?
    /// nil = Open (not inside any workspace).
    public var workspaceId: String?
    public var title: String
    public var icon: String?
    /// The banner across the top of the page (see `Cover`), or nil.
    public var cover: String?
    public var content: String
    public var sortOrder: Double
    public var isFavorite: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var purged: Bool
    public var rev: Int
    public var seq: Int

    public init(
        id: String = Page.newID(),
        parentId: String? = nil,
        workspaceId: String? = nil,
        title: String = "",
        icon: String? = nil,
        cover: String? = nil,
        content: String = "",
        sortOrder: Double = 0,
        isFavorite: Bool = false,
        createdAt: Timestamp = .now,
        updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil,
        purged: Bool = false,
        rev: Int = 0,
        seq: Int = 0
    ) {
        self.id = id
        self.parentId = parentId
        self.workspaceId = workspaceId
        self.title = title
        self.icon = icon
        self.cover = cover
        self.content = content
        self.sortOrder = sortOrder
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.purged = purged
        self.rev = rev
        self.seq = seq
    }

    /// New lowercase UUID v4 (clients generate page ids).
    public static func newID() -> String { UUID().uuidString.lowercased() }

    enum CodingKeys: String, CodingKey {
        case id, parentId, workspaceId, title, icon, cover, content, sortOrder, isFavorite, createdAt, updatedAt
        case deletedAt, purged, rev, seq
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)?.lowercased()
        workspaceId = try c.decodeIfPresent(String.self, forKey: .workspaceId)?.lowercased()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        sortOrder = try c.decodeIfPresent(Double.self, forKey: .sortOrder) ?? 0
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        createdAt = try c.decode(Timestamp.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Timestamp.self, forKey: .updatedAt) ?? createdAt
        deletedAt = try c.decodeIfPresent(Timestamp.self, forKey: .deletedAt)
        purged = try c.decodeIfPresent(Bool.self, forKey: .purged) ?? false
        rev = try c.decodeIfPresent(Int.self, forKey: .rev) ?? 0
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(parentId, forKey: .parentId)
        try c.encode(workspaceId, forKey: .workspaceId)
        try c.encode(title, forKey: .title)
        try c.encode(icon, forKey: .icon)
        try c.encode(cover, forKey: .cover)
        try c.encode(content, forKey: .content)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(deletedAt, forKey: .deletedAt)
        try c.encode(purged, forKey: .purged)
        try c.encode(rev, forKey: .rev)
        try c.encode(seq, forKey: .seq)
    }

    public var displayTitle: String { title.isEmpty ? "Untitled" : title }
    public var isConflictCopy: Bool { title.hasSuffix(Page.conflictSuffix) }
    public static let conflictSuffix = "(conflict copy)"
}

/// A page plus the client-side sync state of CONTRACT §5.1. Page fields read straight through
/// (`local.title`, `local.parentId`, …).
@dynamicMemberLookup
public struct LocalPage: Hashable, Sendable, Identifiable {
    public var page: Page
    /// Server `rev` the local edits are based on (0 = created locally, never synced).
    public var baseRev: Int
    /// Local changes not yet accepted by the server.
    public var dirty: Bool
    /// Incremented on every local edit.
    public var localVersion: Int
    /// Set when the server rejected the last push of this page.
    public var syncError: String?

    public init(page: Page, baseRev: Int = 0, dirty: Bool = false, localVersion: Int = 0, syncError: String? = nil) {
        self.page = page
        self.baseRev = baseRev
        self.dirty = dirty
        self.localVersion = localVersion
        self.syncError = syncError
    }

    public var id: String { page.id }

    public subscript<T>(dynamicMember keyPath: KeyPath<Page, T>) -> T { page[keyPath: keyPath] }

    /// The server's rejection reason in words: `"cycle: parent_id creates a cycle"` shows the detail,
    /// a bare code such as `"not_found"` shows as "Not found". Unknown codes are fine.
    public var syncErrorDisplay: String? { syncError.map(SyncErrorText.display) }
}

public enum SyncErrorText {
    public static func display(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: ": ") {
            let detail = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !detail.isEmpty { return detail.prefix(1).uppercased() + detail.dropFirst() }
        }
        let words = trimmed.replacingOccurrences(of: "_", with: " ")
        guard !words.isEmpty else { return "The server rejected this change." }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

// MARK: - Auth (CONTRACT §4)

public struct User: Codable, Hashable, Sendable {
    public var id: String
    public var username: String
    public var createdAt: Timestamp?
}

public struct AuthResponse: Codable, Sendable {
    public var user: User
    public var accessToken: String
    public var refreshToken: String
    public var expiresIn: Int
}

public struct APIToken: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var createdAt: Timestamp?
    public var lastUsedAt: Timestamp?
}

public struct CreatedAPIToken: Codable, Sendable {
    public var id: String
    public var name: String
    public var token: String
    public var createdAt: Timestamp?
}

// MARK: - Sync (CONTRACT §5)

public struct WorkspacePushChange: Codable, Sendable, Equatable {
    public var id: String
    public var baseRev: Int
    public var name: String
    public var icon: String?
    public var sortOrder: Double
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var purged: Bool

    public init(_ local: LocalWorkspace) {
        let w = local.workspace
        id = w.id
        baseRev = local.baseRev
        name = w.name
        icon = w.icon
        sortOrder = w.sortOrder
        createdAt = w.createdAt
        updatedAt = w.updatedAt
        purged = w.purged
    }

    enum CodingKeys: String, CodingKey {
        case id, baseRev, name, icon, sortOrder, createdAt, updatedAt, purged
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(baseRev, forKey: .baseRev)
        try c.encode(name, forKey: .name)
        try c.encode(icon, forKey: .icon)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(purged, forKey: .purged)
    }
}

public struct WorkspacePushResult: Codable, Sendable {
    public var id: String
    public var status: PushStatus
    public var workspace: Workspace?
    public var error: String?

    public init(id: String, status: PushStatus, workspace: Workspace? = nil, error: String? = nil) {
        self.id = id
        self.status = status
        self.workspace = workspace
        self.error = error
    }

    enum CodingKeys: String, CodingKey { case id, status, workspace, error }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        let raw = try c.decode(String.self, forKey: .status)
        status = PushStatus(rawValue: raw) ?? .rejected
        workspace = try c.decodeIfPresent(Workspace.self, forKey: .workspace)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct PushChange: Codable, Sendable, Equatable {
    public var id: String
    public var baseRev: Int
    public var parentId: String?
    public var workspaceId: String?
    public var title: String
    public var icon: String?
    public var cover: String?
    public var content: String
    public var sortOrder: Double
    public var isFavorite: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var purged: Bool

    public init(_ local: LocalPage) {
        let p = local.page
        id = p.id
        baseRev = local.baseRev
        parentId = p.parentId
        workspaceId = p.workspaceId
        title = p.title
        icon = p.icon
        cover = p.cover
        content = p.content
        sortOrder = p.sortOrder
        isFavorite = p.isFavorite
        createdAt = p.createdAt
        updatedAt = p.updatedAt
        deletedAt = p.deletedAt
        purged = p.purged
    }

    enum CodingKeys: String, CodingKey {
        case id, baseRev, parentId, workspaceId, title, icon, cover, content, sortOrder, isFavorite, createdAt, updatedAt
        case deletedAt, purged
    }

    public func encode(to encoder: Encoder) throws {
        // Explicit nulls: the contract shows `"parent_id": null`, not an omitted key.
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(baseRev, forKey: .baseRev)
        try c.encode(parentId, forKey: .parentId)
        try c.encode(workspaceId, forKey: .workspaceId)
        try c.encode(title, forKey: .title)
        try c.encode(icon, forKey: .icon)
        try c.encode(cover, forKey: .cover)
        try c.encode(content, forKey: .content)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(deletedAt, forKey: .deletedAt)
        try c.encode(purged, forKey: .purged)
    }
}

public struct PushRequest: Codable, Sendable {
    public var deviceId: String
    public var changes: [PushChange]
    public var workspaces: [WorkspacePushChange]

    public init(deviceId: String, changes: [PushChange], workspaces: [WorkspacePushChange] = []) {
        self.deviceId = deviceId
        self.changes = changes
        self.workspaces = workspaces
    }
}

public enum PushStatus: String, Codable, Sendable {
    case applied, merged, conflict, rejected
}

public struct PushResult: Codable, Sendable {
    public var id: String
    public var status: PushStatus
    public var page: Page?
    public var conflictCopy: Page?
    public var error: String?

    public init(id: String, status: PushStatus, page: Page? = nil, conflictCopy: Page? = nil, error: String? = nil) {
        self.id = id
        self.status = status
        self.page = page
        self.conflictCopy = conflictCopy
        self.error = error
    }

    enum CodingKeys: String, CodingKey { case id, status, page, conflictCopy, error }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        let raw = try c.decode(String.self, forKey: .status)
        status = PushStatus(rawValue: raw) ?? .rejected
        page = try c.decodeIfPresent(Page.self, forKey: .page)
        conflictCopy = try c.decodeIfPresent(Page.self, forKey: .conflictCopy)
        // `error` is a string in the contract; tolerate `{ "message": … }` too.
        if let s = try? c.decodeIfPresent(String.self, forKey: .error) {
            error = s
        } else if let o = try? c.decodeIfPresent(APIErrorBody.Inner.self, forKey: .error) {
            error = o.message
        } else {
            error = nil
        }
        if PushStatus(rawValue: raw) == nil, error == nil { error = "Unknown status \(raw)" }
    }
}

public struct PushResponse: Codable, Sendable {
    public var results: [PushResult]
    public var workspaceResults: [WorkspacePushResult]
    public var cursor: Int

    public init(results: [PushResult], workspaceResults: [WorkspacePushResult] = [], cursor: Int) {
        self.results = results
        self.workspaceResults = workspaceResults
        self.cursor = cursor
    }

    enum CodingKeys: String, CodingKey { case results, workspaceResults, cursor }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = try c.decodeIfPresent([PushResult].self, forKey: .results) ?? []
        workspaceResults = try c.decodeIfPresent([WorkspacePushResult].self, forKey: .workspaceResults) ?? []
        cursor = try c.decodeIfPresent(Int.self, forKey: .cursor) ?? 0
    }
}

public struct PullResponse: Codable, Sendable {
    public var pages: [Page]
    public var workspaces: [Workspace]
    public var cursor: Int
    public var hasMore: Bool

    public init(pages: [Page], workspaces: [Workspace] = [], cursor: Int, hasMore: Bool) {
        self.pages = pages
        self.workspaces = workspaces
        self.cursor = cursor
        self.hasMore = hasMore
    }

    enum CodingKeys: String, CodingKey { case pages, workspaces, cursor, hasMore }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pages = try c.decodeIfPresent([Page].self, forKey: .pages) ?? []
        workspaces = try c.decodeIfPresent([Workspace].self, forKey: .workspaces) ?? []
        cursor = try c.decodeIfPresent(Int.self, forKey: .cursor) ?? 0
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
    }
}

// MARK: - Search & AI (CONTRACT §6)

public struct SearchResult: Codable, Hashable, Sendable, Identifiable {
    public var pageId: String
    public var title: String
    public var icon: String?
    public var headingPath: [String]
    public var snippet: String
    public var score: Double
    public var chunkId: String?

    public var id: String { pageId + (chunkId ?? "") }

    public init(pageId: String, title: String, icon: String? = nil, headingPath: [String] = [], snippet: String = "", score: Double = 0, chunkId: String? = nil) {
        self.pageId = pageId
        self.title = title
        self.icon = icon
        self.headingPath = headingPath
        self.snippet = snippet
        self.score = score
        self.chunkId = chunkId
    }

    enum CodingKeys: String, CodingKey { case pageId, title, icon, headingPath, snippet, score, chunkId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pageId = try c.decode(String.self, forKey: .pageId).lowercased()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        headingPath = try c.decodeIfPresent([String].self, forKey: .headingPath) ?? []
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
        score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
        chunkId = try c.decodeIfPresent(String.self, forKey: .chunkId)
    }
}

public struct SearchResponse: Codable, Sendable {
    public var results: [SearchResult]
    public var mode: String?
}

public struct AskSource: Codable, Hashable, Sendable, Identifiable {
    public var pageId: String
    public var title: String
    public var headingPath: [String]
    public var snippet: String
    public var id: String { pageId + snippet }

    enum CodingKeys: String, CodingKey { case pageId, title, headingPath, snippet }

    public init(pageId: String, title: String, headingPath: [String] = [], snippet: String = "") {
        self.pageId = pageId
        self.title = title
        self.headingPath = headingPath
        self.snippet = snippet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pageId = try c.decode(String.self, forKey: .pageId).lowercased()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        headingPath = try c.decodeIfPresent([String].self, forKey: .headingPath) ?? []
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
    }
}

public struct AskResponse: Codable, Sendable {
    public var answer: String
    public var sources: [AskSource]
    public var model: String?

    enum CodingKeys: String, CodingKey { case answer, sources, model }

    public init(answer: String, sources: [AskSource] = [], model: String? = nil) {
        self.answer = answer
        self.sources = sources
        self.model = model
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        sources = try c.decodeIfPresent([AskSource].self, forKey: .sources) ?? []
        model = try c.decodeIfPresent(String.self, forKey: .model)
    }
}

public struct TransformResponse: Codable, Sendable {
    public var result: String
    public var model: String?
}

public enum TransformAction: String, Sendable, CaseIterable, Identifiable {
    case summarize, improve, fixGrammar = "fix_grammar", shorter, longer, `continue`
    case actionItems = "action_items", explain, translate, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .summarize: "Summarize"
        case .improve: "Improve writing"
        case .fixGrammar: "Fix spelling & grammar"
        case .shorter: "Make shorter"
        case .longer: "Make longer"
        case .continue: "Continue writing"
        case .actionItems: "Find action items"
        case .explain: "Explain"
        case .translate: "Translate…"
        case .custom: "Custom instruction…"
        }
    }

    public var symbol: String {
        switch self {
        case .summarize: "text.alignleft"
        case .improve: "wand.and.stars"
        case .fixGrammar: "checkmark.seal"
        case .shorter: "arrow.down.right.and.arrow.up.left"
        case .longer: "arrow.up.left.and.arrow.down.right"
        case .continue: "pencil.line"
        case .actionItems: "checklist"
        case .explain: "lightbulb"
        case .translate: "globe"
        case .custom: "sparkles"
        }
    }

    /// Needs the user to type something (a language, an instruction).
    public var needsInstruction: Bool { self == .translate || self == .custom }
}

/// An uploaded image or PDF (CONTRACT §6.6). Pages refer to it as `nsfile://<id>`.
public struct UploadedFile: Codable, Sendable, Equatable {
    public var id: String
    public var filename: String
    public var mimeType: String
    public var size: Int
    public var url: String
    public var markdown: String
}

/// Text pulled out of an image or PDF (CONTRACT §6.6).
public struct TextImport: Codable, Sendable, Equatable {
    public var text: String
    public var method: String
    public var pages: Int
    public var ocrPages: Int
    public var chars: Int
}

/// The user's note-taking taste (CONTRACT §4): how they like notes written; the AI follows it.
/// An older version of a page, as the server's history lists it (CONTRACT §6.4).
public struct PageRevision: Codable, Hashable, Sendable, Identifiable {
    public var rev: Int
    public var title: String
    public var icon: String?
    /// Who wrote it: `app`, `mcp`, `ai` or `api`.
    public var source: String
    public var createdAt: Timestamp
    public var chars: Int
    /// Only when one version was asked for.
    public var content: String?
    public var id: Int { rev }

    public init(rev: Int, title: String, icon: String? = nil, source: String = "app", createdAt: Timestamp, chars: Int, content: String? = nil) {
        self.rev = rev
        self.title = title
        self.icon = icon
        self.source = source
        self.createdAt = createdAt
        self.chars = chars
        self.content = content
    }
}

public struct NoteTaste: Codable, Sendable, Equatable {
    public var taste: String
    public var updatedAt: String?
}

/// `nsfile://<id>` links to uploaded files.
public enum FileLink {
    public static let scheme = "nsfile://"

    public static func fileID(fromURL url: String) -> String? {
        let t = url.trimmingCharacters(in: .whitespaces)
        guard t.lowercased().hasPrefix(scheme) else { return nil }
        let id = String(t.dropFirst(scheme.count)).lowercased()
        return UUID(uuidString: id) != nil ? id : nil
    }

    /// The PDF in a line that is nothing but `[📄 name.pdf](nsfile://<id>)` (CONTRACT §3): its name without
    /// the page symbol, and the file id. Pictures are `![…]`, so any other `nsfile://` link is a PDF.
    public static func pdf(inLine line: String) -> (name: String, id: String)? {
        guard line.hasPrefix("[") else { return nil }
        let t = line.trimmingTrailingWhitespace()
        guard t.hasSuffix(")"), let mid = t.range(of: "](") else { return nil }
        let label = t[t.index(after: t.startIndex)..<mid.lowerBound]
        guard let id = fileID(fromURL: String(t[mid.upperBound..<t.index(before: t.endIndex)])), !label.contains("]") else { return nil }
        let name = label.replacingOccurrences(of: "📄", with: "").trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? "PDF" : name, id)
    }
}

public struct AIStatus: Codable, Sendable {
    public struct Model: Codable, Sendable {
        public var model: String?
        public var ready: Bool
    }
    public struct Index: Codable, Sendable {
        public var pages: Int?
        public var chunks: Int?
        public var pending: Int?
    }
    public var embeddings: Model?
    public var llm: Model?
    public var index: Index?
}

public struct HealthResponse: Codable, Sendable {
    public var status: String
    public var version: String?
    public var db: Bool?
    public var ollama: Bool?
}

// MARK: - Errors

public struct APIErrorBody: Codable, Sendable {
    public struct Inner: Codable, Sendable {
        public var code: String
        public var message: String
    }
    public var error: Inner
}

public enum APIError: Error, Sendable, Equatable, LocalizedError {
    /// The server answered with an error body.
    case server(status: Int, code: String, message: String)
    /// Could not reach the server (no network, host down, timeout, …).
    case offline(String)
    /// The refresh token is no longer valid: the user has to log in again.
    case sessionExpired
    /// Not logged in at all (no tokens).
    case notLoggedIn
    /// The response could not be understood.
    case badResponse(String)
    /// The configured server URL is not usable.
    case badURL

    public var errorDescription: String? {
        switch self {
        case let .server(_, _, message): return message
        case let .offline(m): return m
        case .sessionExpired: return "Your session has expired. Please log in again."
        case .notLoggedIn: return "You are not logged in."
        case let .badResponse(m): return "Unexpected response from the server (\(m))."
        case .badURL: return "The server URL is not valid."
        }
    }

    public var code: String? {
        if case let .server(_, code, _) = self { return code }
        return nil
    }

    public var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }

    public var needsLogin: Bool {
        switch self {
        case .sessionExpired, .notLoggedIn: return true
        default: return false
        }
    }

    public var isAIUnavailable: Bool { code == "ai_unavailable" }

    /// 400 / 413 / 422: this request is wrong, resending it unchanged will not help.
    public var isInvalidRequest: Bool {
        if case let .server(status, _, _) = self { return status == 400 || status == 413 || status == 422 }
        return false
    }
}

// MARK: - JSON coders

public enum JSONCoders {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }
}
