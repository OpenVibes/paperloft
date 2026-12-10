import AppKit
import SwiftUI
import NotesSyncCore

/// One accent colour on a calm neutral palette; everything else is the system's.
enum Theme {
    static let accentNS = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.38, green: 0.60, blue: 1.0, alpha: 1)
            : NSColor(srgbRed: 0.16, green: 0.40, blue: 0.88, alpha: 1)
    }
    static let accent = Color(nsColor: accentNS)

    static let editorMaxWidth: CGFloat = 780
    static let bodySize: CGFloat = 16

    static func color(_ name: String, light: (CGFloat, CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: name) { appearance in
            let d = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = d ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        }
    }

    static let codeBackground = color("codeBg", light: (0.95, 0.95, 0.94, 1), dark: (0.17, 0.17, 0.18, 1))
    static let inlineCodeBackground = color("inlineCodeBg", light: (0.0, 0.0, 0.0, 0.06), dark: (1, 1, 1, 0.10))
    static let inlineCodeText = color("inlineCodeText", light: (0.78, 0.22, 0.30, 1), dark: (1.0, 0.55, 0.60, 1))
    static let marker = NSColor.tertiaryLabelColor
    static let quoteBar = color("quoteBar", light: (0, 0, 0, 0.82), dark: (1, 1, 1, 0.75))
    static let hairline = NSColor.separatorColor

    private static func hex(_ v: UInt32) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        (CGFloat((v >> 16) & 0xff) / 255, CGFloat((v >> 8) & 0xff) / 255, CGFloat(v & 0xff) / 255, 1)
    }

    /// Text colors `{.red}` (light, dark).
    private static let textHex: [NoteColor: (UInt32, UInt32)] = [
        .gray: (0x787774, 0x9B9B9B), .brown: (0x9F6B53, 0xBA856F), .orange: (0xD9730D, 0xC77D48),
        .yellow: (0xCB912F, 0xCA9849), .green: (0x448361, 0x529E72), .blue: (0x337EA9, 0x5E87C9),
        .purple: (0x9065B0, 0x9D68D3), .pink: (0xC14C8A, 0xD15796), .red: (0xD44C47, 0xDF5452),
    ]
    /// Backgrounds `{.bg-red}` and the `==highlighter==` (yellow).
    private static let bgHex: [NoteColor: (UInt32, UInt32)] = [
        .gray: (0xF1F1EF, 0x3A3A3A), .brown: (0xF4EEEE, 0x4A3228), .orange: (0xFBECDD, 0x5C3B23),
        .yellow: (0xFBF0C4, 0x5E4A1F), .green: (0xEDF3EC, 0x243D30), .blue: (0xE7F3F8, 0x143A4E),
        .purple: (0xF3EDF8, 0x3C2D49), .pink: (0xF9EEF3, 0x4E2C3C), .red: (0xFDEBEC, 0x522E2A),
    ]

    static func noteText(_ c: NoteColor) -> NSColor {
        let v = textHex[c]!
        return color("text-\(c.rawValue)", light: hex(v.0), dark: hex(v.1))
    }

    static func noteBackground(_ c: NoteColor) -> NSColor {
        let v = bgHex[c]!
        return color("bg-\(c.rawValue)", light: hex(v.0), dark: hex(v.1))
    }

    static func calloutTint(_ k: CalloutKind) -> (symbol: String, color: Color) {
        switch k {
        case .note: ("info.circle.fill", Color(nsColor: .systemBlue))
        case .tip: ("lightbulb.fill", Color(nsColor: .systemGreen))
        case .important: ("exclamationmark.bubble.fill", Color(nsColor: .systemPurple))
        case .warning: ("exclamationmark.triangle.fill", Color(nsColor: .systemOrange))
        case .caution: ("exclamationmark.octagon.fill", Color(nsColor: .systemRed))
        }
    }
}

extension Color {
    static let noteSecondary = Color(nsColor: .secondaryLabelColor)
    static let noteTertiary = Color(nsColor: .tertiaryLabelColor)
}
