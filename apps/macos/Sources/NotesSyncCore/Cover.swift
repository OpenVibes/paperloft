import Foundation

/// A page's cover: the banner across the top of the page (CONTRACT §2.1 `cover`).
///
/// On the wire it is one string: `preset:<name>` (a built-in colour or gradient), `nsfile://<id>`
/// (an uploaded picture) or an `http(s)://` image URL, optionally followed by `#y=<0-100>`, the
/// part of a picture that shows (0 = top, 50 = middle, 100 = bottom).
public struct Cover: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case preset(String)
        case file(String)
        case url(String)
    }

    public var source: Source
    /// Vertical position of a picture, 0...100.
    public var y: Double

    public init(source: Source, y: Double = 50) {
        self.source = source
        self.y = min(max(y, 0), 100)
    }

    public init?(_ raw: String?) {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        var y = 50.0
        if let r = s.range(of: "#y=", options: .backwards), let v = Double(s[r.upperBound...]) {
            y = v
            s = String(s[..<r.lowerBound])
        }
        if s.hasPrefix("preset:") {
            self.init(source: .preset(String(s.dropFirst("preset:".count))), y: y)
        } else if let id = FileLink.fileID(fromURL: s) {
            self.init(source: .file(id), y: y)
        } else if s.hasPrefix("https://") || s.hasPrefix("http://") {
            self.init(source: .url(s), y: y)
        } else {
            return nil
        }
    }

    public var raw: String {
        let base: String
        switch source {
        case .preset(let n): base = "preset:\(n)"
        case .file(let id): base = FileLink.scheme + id
        case .url(let u): base = u
        }
        let rounded = Int(y.rounded())
        return isPicture && rounded != 50 ? "\(base)#y=\(rounded)" : base
    }

    public var isPicture: Bool {
        if case .preset = source { return false }
        return true
    }

    public var preset: CoverPreset? {
        guard case .preset(let name) = source else { return nil }
        return CoverPreset.named(name)
    }
}

/// Built-in covers: colours, gradients, and artwork (pictures drawn by brand/make-covers.py that ship
/// with the app). The same names and colours are in the Android app and docs/CONTRACT.md §2.1.
/// A name this app does not know is drawn as `gray`.
public struct CoverPreset: Hashable, Sendable, Identifiable {
    public var name: String
    public var label: String
    /// One colour = solid; two = a gradient from the top-left corner to the bottom-right one.
    public var colors: [UInt32]
    /// Set for artwork; its one colour then only fills in while the picture loads.
    public var artwork: Artwork?
    public var id: String { name }
    public var isGradient: Bool { colors.count > 1 }

    public enum Section: String, CaseIterable, Sendable {
        case geometric = "Geometric", nature = "Nature", space = "Space"
    }

    public struct Artwork: Hashable, Sendable {
        public var section: Section
        /// The height of the picture kept in view when it is cropped (0 = top, 100 = bottom).
        public var focus: Double
    }

    public init(name: String, label: String, colors: [UInt32]) {
        self.name = name
        self.label = label
        self.colors = colors
    }

    init(name: String, label: String, color: UInt32, _ section: Section, focus: Double) {
        self.init(name: name, label: label, colors: [color])
        artwork = Artwork(section: section, focus: focus)
    }

    public static let all: [CoverPreset] = [
        .init(name: "gray", label: "Gray", colors: [0xE4E3E0]),
        .init(name: "brown", label: "Brown", colors: [0xEADBD1]),
        .init(name: "orange", label: "Orange", colors: [0xF8DCC4]),
        .init(name: "yellow", label: "Yellow", colors: [0xFBEBB8]),
        .init(name: "green", label: "Green", colors: [0xD5EAD6]),
        .init(name: "blue", label: "Blue", colors: [0xD2E3F1]),
        .init(name: "purple", label: "Purple", colors: [0xE3D9F0]),
        .init(name: "pink", label: "Pink", colors: [0xF4DCE6]),
        .init(name: "red", label: "Red", colors: [0xF6D6D2]),
        .init(name: "loft", label: "Loft", colors: [0x2A3BD6, 0x5B7CF5]),
        .init(name: "highlighter", label: "Highlighter", colors: [0xFFE14D, 0xFFB648]),
        .init(name: "dusk", label: "Dusk", colors: [0x2A3BD6, 0xD14D8A]),
        .init(name: "sea", label: "Sea", colors: [0x0F7C8C, 0x3B5BDB]),
        .init(name: "meadow", label: "Meadow", colors: [0x2F9E6B, 0xB8D96A]),
        .init(name: "ember", label: "Ember", colors: [0xD9482B, 0xF2A93B]),
        .init(name: "night", label: "Night", colors: [0x14182B, 0x2E3560]),
        .init(name: "sand", label: "Sand", colors: [0xEFE6D2, 0xD9C7A3]),
        .init(name: "tiles", label: "Tiles", color: 0xE9D9C0, .geometric, focus: 50),
        .init(name: "ribbons", label: "Ribbons", color: 0x0F3B2E, .geometric, focus: 50),
        .init(name: "facets", label: "Facets", color: 0x8E2F28, .geometric, focus: 50),
        .init(name: "blocks", label: "Blocks", color: 0x8FA6C6, .geometric, focus: 50),
        .init(name: "overprint", label: "Overprint", color: 0xF5EFE3, .geometric, focus: 50),
        .init(name: "arches", label: "Arches", color: 0xC8506A, .geometric, focus: 50),
        .init(name: "ridges", label: "Ridges", color: 0xA9BFC0, .nature, focus: 45),
        .init(name: "dunes", label: "Dunes", color: 0xEDB97F, .nature, focus: 46),
        .init(name: "pines", label: "Pines", color: 0x3F6671, .nature, focus: 86),
        .init(name: "harbour", label: "Harbour", color: 0x2F6069, .nature, focus: 50),
        .init(name: "valley", label: "Valley", color: 0x20695A, .nature, focus: 50),
        .init(name: "poppies", label: "Poppies", color: 0xEFE3C8, .nature, focus: 54),
        .init(name: "saturn", label: "Saturn", color: 0x0B0D14, .space, focus: 50),
        .init(name: "eclipse", label: "Eclipse", color: 0x0D111C, .space, focus: 50),
        .init(name: "earthrise", label: "Earthrise", color: 0x06080D, .space, focus: 43),
        .init(name: "nebula", label: "Nebula", color: 0x1A1216, .space, focus: 45),
        .init(name: "spiral", label: "Spiral", color: 0x070910, .space, focus: 50),
        .init(name: "starchart", label: "Star chart", color: 0x14213F, .space, focus: 50),
    ]

    public static func named(_ name: String) -> CoverPreset {
        all.first { $0.name == name } ?? all[0]
    }

    public static var solids: [CoverPreset] { all.filter { $0.artwork == nil && !$0.isGradient } }
    public static var gradients: [CoverPreset] { all.filter(\.isGradient) }
    public static func artwork(_ section: Section) -> [CoverPreset] { all.filter { $0.artwork?.section == section } }

    /// What "Add cover" picks: any of the geometric pictures (same rule on Android and the web).
    public static func random() -> CoverPreset {
        artwork(.geometric).randomElement() ?? all[0]
    }
}
