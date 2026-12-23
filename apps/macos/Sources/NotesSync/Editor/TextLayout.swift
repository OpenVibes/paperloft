import AppKit
import NotesSyncCore

/// Text laid out once for drawing, with the same TextKit 1 set-up as `BlockNSTextView`, so a cell looks
/// exactly the same drawn as it does while it is being edited.
@MainActor
final class TextLayout {
    private let storage: NSTextStorage
    private let layout = NSLayoutManager()
    private let container: NSTextContainer

    init(_ text: NSTextStorage, width: CGFloat) {
        storage = text
        container = NSTextContainer(size: NSSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
    }

    func draw(at p: NSPoint) {
        let glyphs = layout.glyphRange(for: container)
        layout.drawBackground(forGlyphRange: glyphs, at: p)
        layout.drawGlyphs(forGlyphRange: glyphs, at: p)
    }

    /// The link under a point (measured from the text's top left corner).
    func link(at p: NSPoint) -> String? {
        guard storage.length > 0, p.x >= 0, p.y >= 0 else { return nil }
        var fraction: CGFloat = 0
        let i = layout.characterIndex(for: p, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        guard i < storage.length, let url = storage.attribute(.noteLink, at: i, effectiveRange: nil) as? String else { return nil }
        let r = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil), in: container)
        return r.insetBy(dx: -1, dy: -1).contains(p) ? url : nil
    }

    // MARK: Building

    /// `source` styled the way the editor shows it when the caret is elsewhere (Markdown marks hidden).
    static func styled(_ source: String, base: [NSAttributedString.Key: Any], inline: Bool = true) -> NSTextStorage {
        let text = NSTextStorage(string: source, attributes: base)
        if inline, mayHaveSpans(source) {
            text.beginEditing()
            for span in InlineMarkdown.spans(in: source) { BlockStyle.apply(span, to: text, hideMarkers: true) }
            text.endEditing()
        }
        return text
    }

    /// Every inline mark has one of these characters; most text has none, and skips the parser.
    static func mayHaveSpans(_ s: String) -> Bool {
        s.utf8.contains { $0 == 42 || $0 == 91 || $0 == 96 || $0 == 126 || $0 == 61 }  // * [ ` ~ =
    }

    // MARK: Measuring

    private static let ruler: (layout: NSLayoutManager, container: NSTextContainer) = {
        let c = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        c.lineFragmentPadding = 0
        let l = NSLayoutManager()
        l.addTextContainer(c)
        return (l, c)
    }()

    /// The height `text` needs at `width`; never less than one line of the base font.
    static func height(_ text: NSTextStorage, width: CGFloat, base: [NSAttributedString.Key: Any]) -> CGFloat {
        let (l, c) = ruler
        c.containerSize = NSSize(width: max(1, width), height: .greatestFiniteMagnitude)
        text.addLayoutManager(l)
        defer { text.removeLayoutManager(l) }
        l.ensureLayout(for: c)
        let font = (base[.font] as? NSFont) ?? .systemFont(ofSize: 16)
        let spacing = (base[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing ?? 0
        return ceil(max(l.usedRect(for: c).height, l.defaultLineHeight(for: font) + spacing))
    }

    // MARK: Heights of page blocks

    private struct BlockKey: Hashable { var kind: BlockKind, text: String, width: CGFloat }
    private static var blockHeights: [BlockKey: CGFloat] = [:]

    /// The height of a block's text view when it doesn't have the caret, without making the view.
    static func height(of kind: BlockKind, _ text: String, width: CGFloat) -> CGFloat {
        let key = BlockKey(kind: kind, text: text, width: width)
        if let h = blockHeights[key] { return h }
        let base = BlockStyle.attributes(for: kind)
        let h = height(styled(text, base: base, inline: kind.hasInlineMarkdown), width: max(40, width), base: base)
        if blockHeights.count > 20_000 { blockHeights.removeAll() }
        blockHeights[key] = h
        return h
    }
}

/// Sizes of a table's cells. Each text is measured once and remembered, so typing in a big table or
/// opening it again costs next to nothing.
@MainActor
enum TableMetrics {
    private struct WidthKey: Hashable { var text: String, header: Bool, size: CGFloat }
    private struct HeightKey: Hashable { var text: String, header: Bool, width: CGFloat }
    private static var widths: [WidthKey: CGFloat] = [:]
    private static var heights: [HeightKey: CGFloat] = [:]

    static func forgetOld() {
        if widths.count > 40_000 { widths.removeAll() }
        if heights.count > 40_000 { heights.removeAll() }
    }

    /// Width of a text on one line, or `limit` when it is surely wider than that.
    static func lineWidth(_ s: String, header: Bool, size: CGFloat, limit: CGFloat) -> CGFloat {
        // Links and marks are longer in the source than on screen, so only plain text can skip measuring.
        if s.utf8.count > 160, !TextLayout.mayHaveSpans(s) { return limit }
        let key = WidthKey(text: s, header: header, size: size)
        if let w = widths[key] { return w }
        let w = TextLayout.styled(s, base: TableBlockView.attributes(header: header, size: size)).size().width
        widths[key] = w
        return w
    }

    /// Height of a cell's text (without padding) at a text width.
    static func textHeight(_ s: String, header: Bool, width: CGFloat) -> CGFloat {
        let key = HeightKey(text: s, header: header, width: width)
        if let h = heights[key] { return h }
        let base = TableBlockView.attributes(header: header)
        let h = TextLayout.height(TextLayout.styled(s, base: base), width: width, base: base)
        heights[key] = h
        return h
    }
}
