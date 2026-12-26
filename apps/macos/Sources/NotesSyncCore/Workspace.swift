import Foundation

// MARK: - Workspace (CONTRACT §2.2)

/// Pages can be grouped in workspaces. A workspace of kind `app` is a *collection* (§2.3): the place for
/// what one app writes. In every other way the two are the same.
public struct Workspace: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case own, app }

    /// The fields that came with 0.9.0 and that this Mac may not know the value of: a workspace stored by an
    /// older version, or one an older server answered with. They are left out of a push until known, so
    /// the server keeps what it has.
    public struct Look: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let color = Look(rawValue: 1)
        public static let cover = Look(rawValue: 2)
        public static let all: Look = [.color, .cover]
    }

    public var id: String
    public var name: String
    public var icon: String?
    public var sortOrder: Double
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var purged: Bool
    public var rev: Int
    public var seq: Int
    /// Set when the workspace is made, never changed later. An answer without it is an ordinary workspace.
    public var kind: Kind
    /// The app a collection is for.
    public var appName: String?
    /// One of the `NoteColor` names.
    public var color: String? { didSet { known.insert(.color) } }
    /// The same values as a page's cover (see `Cover`).
    public var cover: String? { didSet { known.insert(.cover) } }
    public internal(set) var known: Look

    public init(
        id: String = Page.newID(),
        name: String,
        icon: String? = nil,
        sortOrder: Double = 0,
        createdAt: Timestamp = .now,
        updatedAt: Timestamp? = nil,
        purged: Bool = false,
        rev: Int = 0,
        seq: Int = 0,
        kind: Kind = .own,
        appName: String? = nil,
        color: String? = nil,
        cover: String? = nil,
        known: Look = .all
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
        self.kind = kind
        self.appName = appName
        self.color = color
        self.cover = cover
        self.known = known
    }

    enum CodingKeys: String, CodingKey {
        case id, name, icon, sortOrder, createdAt, updatedAt, purged, rev, seq, kind, appName, color, cover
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
        kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "") ?? .own
        appName = try c.decodeIfPresent(String.self, forKey: .appName)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        var known: Look = []
        if c.contains(.color) { known.insert(.color) }
        if c.contains(.cover) { known.insert(.cover) }
        self.known = known
    }

    public var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : name }
    public var isCollection: Bool { kind == .app }

    /// Compared as the server does: case and outer spaces don't count.
    public func isCollection(of app: String) -> Bool {
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return isCollection && key(appName ?? "") == key(app)
    }

    /// What the server says about the fields nobody edited here: the kind always, the look where it isn't known yet.
    mutating func learn(from server: Workspace) {
        kind = server.kind
        appName = server.appName
        if !known.contains(.color), server.known.contains(.color) { color = server.color }
        if !known.contains(.cover), server.known.contains(.cover) { cover = server.cover }
    }

    /// The server's version of this workspace, with what an older server doesn't say taken from here.
    func adopting(_ server: Workspace) -> Workspace {
        var w = server
        if !server.known.contains(.color), known.contains(.color) { w.color = color }
        if !server.known.contains(.cover), known.contains(.cover) { w.cover = cover }
        return w
    }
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

// MARK: - Sync (CONTRACT §5.2)

public struct WorkspacePushChange: Encodable, Sendable, Equatable {
    public var id: String
    public var baseRev: Int
    public var name: String
    public var icon: String?
    public var sortOrder: Double
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var purged: Bool
    public var kind: Workspace.Kind
    public var appName: String?
    public var color: String?
    public var cover: String?
    /// Which of `color` and `cover` go along.
    public var known: Workspace.Look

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
        kind = w.kind
        appName = w.appName
        color = w.color
        cover = w.cover
        known = w.known
    }

    enum CodingKeys: String, CodingKey {
        case id, baseRev, name, icon, sortOrder, createdAt, updatedAt, purged, kind, appName, color, cover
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
        // They count only in the push that makes the workspace (§2.3).
        if baseRev == 0 {
            try c.encode(kind, forKey: .kind)
            try c.encode(appName, forKey: .appName)
        }
        if known.contains(.color) { try c.encode(color, forKey: .color) }
        if known.contains(.cover) { try c.encode(cover, forKey: .cover) }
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
