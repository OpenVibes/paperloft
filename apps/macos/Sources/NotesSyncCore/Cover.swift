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

/// Built-in covers. The same names and colours are in the Android app and docs/CONTRACT.md §2.1.
/// A name this app does not know is drawn as `gray`.
public struct CoverPreset: Hashable, Sendable, Identifiable {
    public var name: String
    public var label: String
    /// One colour = solid; two = a gradient from the top-left corner to the bottom-right one.
    public var colors: [UInt32]
    public var id: String { name }
    public var isGradient: Bool { colors.count > 1 }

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
    ]

    public static func named(_ name: String) -> CoverPreset {
        all.first { $0.name == name } ?? all[0]
    }

    public static var solids: [CoverPreset] { all.filter { !$0.isGradient } }
    public static var gradients: [CoverPreset] { all.filter(\.isGradient) }

    /// What "Add cover" picks: one of the gradients, varying by page so new covers are not all alike.
    public static func suggested(for pageID: String) -> CoverPreset {
        let g = gradients
        let h = pageID.unicodeScalars.reduce(UInt32(0)) { ($0 &* 31) &+ $1.value }
        return g[Int(h % UInt32(g.count))]
    }
}
