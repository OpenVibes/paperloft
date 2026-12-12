import Foundation

/// A styled run found in a block's inline Markdown. All ranges are UTF-16 based (`NSRange`) so the
/// editor can apply them to an `NSTextStorage` directly. The editor keeps the source text exactly
/// as typed and only *styles* it, so inline Markdown always round-trips byte for byte.
public struct InlineSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case bold, italic, strike, code
        case link(String)
        /// `[text]{.red}`, `[text]{.bg-yellow}`, `[text]{.red .bg-yellow}`, and `==text==` (= bg yellow).
        case colored(text: NoteColor?, background: NoteColor?)
    }

    public var kind: Kind
    /// The whole span including markers.
    public var range: NSRange
    public var open: NSRange
    public var close: NSRange
    public var content: NSRange

    public var isPageLink: Bool {
        if case let .link(url) = kind { return InlineMarkdown.pageID(fromURL: url) != nil }
        return false
    }
}

/// The note colors (CONTRACT §3): text colors `{.red}` and backgrounds `{.bg-red}`.
public enum NoteColor: String, CaseIterable, Sendable, Equatable {
    case gray, brown, orange, yellow, green, blue, purple, pink, red

    public var title: String { rawValue.capitalized }

    /// Parses `{.red .bg-yellow}` (the text between the braces). nil when any token is unknown or
    /// nothing is set, so the braces stay plain text.
    public static func parseClasses(_ inner: String) -> (text: NoteColor?, background: NoteColor?)? {
        var text: NoteColor?, bg: NoteColor?
        let tokens = inner.split(whereSeparator: { $0 == " " })
        guard !tokens.isEmpty, tokens.count <= 2 else { return nil }
        for t in tokens {
            guard t.hasPrefix(".") else { return nil }
            let name = t.dropFirst()
            if name.hasPrefix("bg-"), let c = NoteColor(rawValue: String(name.dropFirst(3))), bg == nil { bg = c }
            else if let c = NoteColor(rawValue: String(name)), text == nil { text = c }
            else { return nil }
        }
        return (text, bg)
    }

    public static func classes(text: NoteColor?, background: NoteColor?) -> String {
        [text.map { "." + $0.rawValue }, background.map { ".bg-" + $0.rawValue }].compactMap { $0 }.joined(separator: " ")
    }
}

public enum InlineMarkdown {
    public static let maxDepth = 6

    public static func pageID(fromURL url: String) -> String? {
        let prefix = "page://"
        guard url.lowercased().hasPrefix(prefix) else { return nil }
        var id = String(url.dropFirst(prefix.count))
        while id.hasSuffix("/") { id.removeLast() }
        return id.isEmpty ? nil : id.lowercased()
    }

    public static func pageLink(title: String, id: String) -> String {
        let safe = title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        return "[\(safe.isEmpty ? "Untitled" : safe)](page://\(id))"
    }

    /// Every styled span in `text`, outer spans before the spans nested in them.
    public static func spans(in text: String) -> [InlineSpan] {
        var parser = Parser(u: Array(text.utf16))
        parser.parse(0, parser.u.count, depth: 0)
        return parser.out
    }

    /// The text as it is read: markers (`**`, `==`, `[`, `](url)`…) left out.
    public static func plainText(_ text: String) -> String {
        let out = NSMutableString(string: text)
        let markers = spans(in: text).flatMap { [$0.open, $0.close] }.sorted { $0.location > $1.location }
        for m in markers { out.deleteCharacters(in: m) }
        return out as String
    }

    // MARK: - Parser

    private struct Parser {
        let u: [UInt16]
        var out: [InlineSpan] = []

        init(u: [UInt16]) { self.u = u }

        static let star: UInt16 = 42, tilde: UInt16 = 126, tick: UInt16 = 96, lbr: UInt16 = 91, rbr: UInt16 = 93
        static let lpar: UInt16 = 40, rpar: UInt16 = 41, bslash: UInt16 = 92, space: UInt16 = 32
        static let lbrace: UInt16 = 123, rbrace: UInt16 = 125, equals: UInt16 = 61

        func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

        func run(_ ch: UInt16, at i: Int, hi: Int) -> Int {
            var n = 0
            while i + n < hi, u[i + n] == ch { n += 1 }
            return n
        }

        /// End (exclusive) of a code span starting at `i` (backtick run), or nil.
        func codeEnd(at i: Int, hi: Int) -> (open: Int, closeStart: Int, end: Int)? {
            let n = run(Parser.tick, at: i, hi: hi)
            var j = i + n
            while j < hi {
                if u[j] == Parser.tick {
                    let m = run(Parser.tick, at: j, hi: hi)
                    if m == n { return (n, j, j + n) }
                    j += m
                } else {
                    j += 1
                }
            }
            return nil
        }

        /// `]` matching the `[` at `i` (code spans and escapes skipped), or nil.
        func closingBracket(_ i: Int, hi: Int) -> Int? {
            guard u[i] == Parser.lbr else { return nil }
            var depth = 1
            var j = i + 1
            while j < hi {
                let c = u[j]
                if c == Parser.bslash { j += 2; continue }
                if c == Parser.tick, let code = codeEnd(at: j, hi: hi) { j = code.end; continue }
                if c == Parser.lbr { depth += 1 }
                if c == Parser.rbr {
                    depth -= 1
                    if depth == 0 { return j }
                }
                j += 1
            }
            return nil
        }

        /// `[text]{.red .bg-yellow}` starting at `i`: (index of `]`, end exclusive, colors).
        func colorSpanAt(_ i: Int, hi: Int) -> (rb: Int, end: Int, text: NoteColor?, bg: NoteColor?)? {
            guard let j = closingBracket(i, hi: hi), j > i + 1, j + 1 < hi, u[j + 1] == Parser.lbrace else { return nil }
            var k = j + 2
            while k < hi, u[k] != Parser.rbrace, u[k] != 10, k - j < 40 { k += 1 }
            guard k < hi, u[k] == Parser.rbrace else { return nil }
            let inner = String(decoding: u[(j + 2)..<k], as: UTF16.self)
            guard let colors = NoteColor.parseClasses(inner) else { return nil }
            return (j, k + 1, colors.text, colors.background)
        }

        /// `[text](url)` starting at `i`: (index of `]`, end exclusive, url).
        func linkAt(_ i: Int, hi: Int) -> (rb: Int, end: Int, url: String)? {
            guard u[i] == Parser.lbr else { return nil }
            var depth = 1
            var j = i + 1
            while j < hi {
                let c = u[j]
                if c == Parser.bslash { j += 2; continue }
                if c == Parser.tick, let code = codeEnd(at: j, hi: hi) { j = code.end; continue }
                if c == Parser.lbr { depth += 1 }
                if c == Parser.rbr {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }
            guard j < hi, depth == 0, j + 1 < hi, u[j + 1] == Parser.lpar else { return nil }
            var k = j + 2
            var pdepth = 1
            while k < hi {
                let c = u[k]
                if c == 10 { return nil }
                if c == Parser.lpar { pdepth += 1 }
                if c == Parser.rpar {
                    pdepth -= 1
                    if pdepth == 0 { break }
                }
                k += 1
            }
            guard k < hi, pdepth == 0 else { return nil }
            let inner = String(decoding: u[(j + 2)..<k], as: UTF16.self).trimmingCharacters(in: .whitespaces)
            let url = inner.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            guard !url.isEmpty else { return nil }
            return (j, k + 1, url)
        }

        /// Closing run for `**` / `~~` / `*` starting the search at `from`.
        func closer(for ch: UInt16, length: Int, from: Int, hi: Int, openEnd: Int) -> (start: Int, end: Int)? {
            var j = from
            while j < hi {
                let c = u[j]
                if c == Parser.bslash { j += 2; continue }
                if c == Parser.tick, let code = codeEnd(at: j, hi: hi) { j = code.end; continue }
                if c == ch {
                    let m = run(ch, at: j, hi: hi)
                    let prevOK = j > openEnd && !isSpace(u[j - 1])
                    if prevOK {
                        if length == 1 {
                            if m == 1 { return (j, j + 1) }
                            if m % 2 == 1 { return (j + m - 1, j + m) }
                        } else if m >= length {
                            return (j + m - length, j + m)
                        }
                    }
                    j += m
                    continue
                }
                j += 1
            }
            return nil
        }

        mutating func emit(_ kind: InlineSpan.Kind, open: Range<Int>, close: Range<Int>) {
            out.append(
                InlineSpan(
                    kind: kind,
                    range: NSRange(location: open.lowerBound, length: close.upperBound - open.lowerBound),
                    open: NSRange(location: open.lowerBound, length: open.count),
                    close: NSRange(location: close.lowerBound, length: close.count),
                    content: NSRange(location: open.upperBound, length: close.lowerBound - open.upperBound)
                ))
        }

        mutating func parse(_ lo: Int, _ hi: Int, depth: Int) {
            guard depth <= InlineMarkdown.maxDepth else { return }
            var i = lo
            while i < hi {
                let c = u[i]
                switch c {
                case Parser.bslash:
                    i += 2
                case Parser.tick:
                    if let code = codeEnd(at: i, hi: hi) {
                        emit(.code, open: i..<(i + code.open), close: code.closeStart..<code.end)
                        i = code.end
                    } else {
                        i += run(Parser.tick, at: i, hi: hi)
                    }
                case Parser.lbr:
                    if let link = linkAt(i, hi: hi) {
                        emit(.link(link.url), open: i..<(i + 1), close: link.rb..<link.end)
                        parse(i + 1, link.rb, depth: depth + 1)
                        i = link.end
                    } else if let span = colorSpanAt(i, hi: hi) {
                        emit(.colored(text: span.text, background: span.bg), open: i..<(i + 1), close: span.rb..<span.end)
                        parse(i + 1, span.rb, depth: depth + 1)
                        i = span.end
                    } else {
                        i += 1
                    }
                case Parser.equals:
                    let n = run(Parser.equals, at: i, hi: hi)
                    if n == 2, i + 2 < hi, !isSpace(u[i + 2]),
                       let cl = closer(for: Parser.equals, length: 2, from: i + 2, hi: hi, openEnd: i + 2) {
                        emit(.colored(text: nil, background: .yellow), open: i..<(i + 2), close: cl.start..<cl.end)
                        parse(i + 2, cl.start, depth: depth + 1)
                        i = cl.end
                    } else {
                        i += n
                    }
                case Parser.tilde:
                    let n = run(Parser.tilde, at: i, hi: hi)
                    if n >= 2, i + 2 < hi, !isSpace(u[i + 2]),
                       let cl = closer(for: Parser.tilde, length: 2, from: i + 2, hi: hi, openEnd: i + 2) {
                        emit(.strike, open: i..<(i + 2), close: cl.start..<cl.end)
                        parse(i + 2, cl.start, depth: depth + 1)
                        i = cl.end
                    } else {
                        i += n
                    }
                case Parser.star:
                    let n = run(Parser.star, at: i, hi: hi)
                    guard i + n < hi, !isSpace(u[i + n]) else { i += n; continue }
                    if n >= 3,
                       let cl = closer(for: Parser.star, length: 3, from: i + 3, hi: hi, openEnd: i + 3) {
                        // ***text***: italic around bold
                        emit(.italic, open: i..<(i + 1), close: (cl.end - 1)..<cl.end)
                        emit(.bold, open: (i + 1)..<(i + 3), close: cl.start..<(cl.start + 2))
                        parse(i + 3, cl.start, depth: depth + 1)
                        i = cl.end
                    } else if n >= 2,
                              let cl = closer(for: Parser.star, length: 2, from: i + 2, hi: hi, openEnd: i + 2) {
                        emit(.bold, open: i..<(i + 2), close: cl.start..<cl.end)
                        parse(i + 2, cl.start, depth: depth + 1)
                        i = cl.end
                    } else if let cl = closer(for: Parser.star, length: 1, from: i + 1, hi: hi, openEnd: i + 1) {
                        emit(.italic, open: i..<(i + 1), close: cl.start..<cl.end)
                        parse(i + 1, cl.start, depth: depth + 1)
                        i = cl.end
                    } else {
                        i += n
                    }
                default:
                    i += 1
                }
            }
        }
    }
}

// MARK: - Toggle formatting on a selection

public enum InlineStyle: Sendable {
    case bold, italic, code, strike, link

    var marker: String {
        switch self {
        case .bold: return "**"
        case .italic: return "*"
        case .code: return "`"
        case .strike: return "~~"
        case .link: return ""
        }
    }

    func matches(_ k: InlineSpan.Kind) -> Bool {
        switch (self, k) {
        case (.bold, .bold), (.italic, .italic), (.code, .code), (.strike, .strike): return true
        case (.link, .link): return true
        default: return false
        }
    }
}

public struct TextEdit: Equatable, Sendable {
    public var text: String
    public var selection: NSRange
}

public enum InlineFormat {
    /// ⌘B / ⌘I / ⌘E / ⇧⌘X / ⌘K: wrap the selection in the style's markers, or unwrap it when it is
    /// already styled. With an empty selection inside a styled span the span is unwrapped; otherwise
    /// an empty marker pair is inserted with the caret between.
    public static func toggle(_ style: InlineStyle, in text: String, selection: NSRange, linkURL: String? = nil) -> TextEdit {
        let ns = text as NSString
        let sel = NSRange(location: min(selection.location, ns.length), length: min(selection.length, max(0, ns.length - selection.location)))
        let spans = InlineMarkdown.spans(in: text)

        // Unwrap: the selection sits inside (or is) a span of this style.
        let candidates = spans.filter { style.matches($0.kind) }
        let hit = candidates.last { span in
            if sel.length == 0 {
                return span.content.length > 0 && sel.location >= span.content.location
                    && sel.location <= NSMaxRange(span.content)
            }
            return sel.location >= span.range.location && NSMaxRange(sel) <= NSMaxRange(span.range)
        }
        if let span = hit {
            let inner = ns.substring(with: span.content)
            let out = ns.replacingCharacters(in: span.range, with: inner)
            var newSel: NSRange
            if sel.length == 0 {
                newSel = NSRange(location: span.range.location + max(0, sel.location - span.content.location), length: 0)
            } else {
                newSel = NSRange(location: span.range.location, length: (inner as NSString).length)
            }
            return TextEdit(text: out, selection: newSel)
        }

        if style == .link {
            let label = sel.length > 0 ? ns.substring(with: sel) : "link"
            let url = linkURL ?? ""
            let replacement = "[\(label)](\(url))"
            let out = ns.replacingCharacters(in: sel, with: replacement)
            let base = sel.location
            if url.isEmpty {
                // Caret between the parentheses so the user can type the address.
                return TextEdit(text: out, selection: NSRange(location: base + (label as NSString).length + 3, length: 0))
            }
            return TextEdit(text: out, selection: NSRange(location: base + 1, length: (label as NSString).length))
        }

        let m = style.marker
        let mLen = (m as NSString).length
        if sel.length == 0 {
            let out = ns.replacingCharacters(in: sel, with: m + m)
            return TextEdit(text: out, selection: NSRange(location: sel.location + mLen, length: 0))
        }
        // Whitespace stays outside the markers (`** a **` would not render).
        var inner = sel
        while inner.length > 0, isSpace(ns.character(at: inner.location)) { inner.location += 1; inner.length -= 1 }
        while inner.length > 0, isSpace(ns.character(at: NSMaxRange(inner) - 1)) { inner.length -= 1 }
        if inner.length == 0 { inner = sel }
        let body = ns.substring(with: inner)
        let out = ns.replacingCharacters(in: inner, with: m + body + m)
        return TextEdit(text: out, selection: NSRange(location: inner.location + mLen, length: inner.length))
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 10 }

    /// Color the selection: `[sel]{.red}` (text) or `[sel]{.bg-red}` (background). Inside an existing
    /// color span the span is changed instead; `nil` removes that color (and the span when nothing is
    /// left). With `highlight`, `==text==` spans count as a yellow background.
    public static func setColor(_ color: NoteColor?, background: Bool, in text: String, selection: NSRange) -> TextEdit {
        let ns = text as NSString
        let sel = NSRange(location: min(selection.location, ns.length), length: min(selection.length, max(0, ns.length - selection.location)))
        let spans = InlineMarkdown.spans(in: text)
        let hit = spans.last { span in
            guard case .colored = span.kind else { return false }
            if sel.length == 0 { return sel.location >= span.content.location && sel.location <= NSMaxRange(span.content) }
            return sel.location >= span.range.location && NSMaxRange(sel) <= NSMaxRange(span.range)
        }
        if let span = hit, case let .colored(t0, b0) = span.kind {
            var t = t0, b = b0
            if background { b = color } else { t = color }
            let inner = ns.substring(with: span.content)
            let replacement: String
            if t == nil && b == nil {
                replacement = inner
            } else if t == nil, b == .yellow, ns.substring(with: span.open) == "==" {
                replacement = "==" + inner + "=="
            } else {
                replacement = "[" + inner + "]{" + NoteColor.classes(text: t, background: b) + "}"
            }
            let out = ns.replacingCharacters(in: span.range, with: replacement)
            let lead = replacement.hasPrefix("==") ? 2 : (t == nil && b == nil ? 0 : 1)
            return TextEdit(text: out, selection: NSRange(location: span.range.location + lead, length: (inner as NSString).length))
        }
        guard let color, sel.length > 0 else { return TextEdit(text: text, selection: sel) }
        var inner = sel
        while inner.length > 0, isSpace(ns.character(at: inner.location)) { inner.location += 1; inner.length -= 1 }
        while inner.length > 0, isSpace(ns.character(at: NSMaxRange(inner) - 1)) { inner.length -= 1 }
        if inner.length == 0 { return TextEdit(text: text, selection: sel) }
        let body = ns.substring(with: inner)
        let cls = NoteColor.classes(text: background ? nil : color, background: background ? color : nil)
        let out = ns.replacingCharacters(in: inner, with: "[" + body + "]{" + cls + "}")
        return TextEdit(text: out, selection: NSRange(location: inner.location + 1, length: inner.length))
    }

    /// The highlighter: `==text==` on the selection, or removes the highlight the caret is in.
    public static func toggleHighlight(in text: String, selection: NSRange) -> TextEdit {
        let ns = text as NSString
        let sel = NSRange(location: min(selection.location, ns.length), length: min(selection.length, max(0, ns.length - selection.location)))
        let spans = InlineMarkdown.spans(in: text)
        if let span = spans.last(where: { span in
            guard case let .colored(_, b) = span.kind, b != nil else { return false }
            if sel.length == 0 { return sel.location >= span.content.location && sel.location <= NSMaxRange(span.content) }
            return sel.location >= span.range.location && NSMaxRange(sel) <= NSMaxRange(span.range)
        }) {
            _ = span
            return setColor(nil, background: true, in: text, selection: sel)
        }
        if sel.length == 0 {
            let out = ns.replacingCharacters(in: sel, with: "====")
            return TextEdit(text: out, selection: NSRange(location: sel.location + 2, length: 0))
        }
        var inner = sel
        while inner.length > 0, isSpace(ns.character(at: inner.location)) { inner.location += 1; inner.length -= 1 }
        while inner.length > 0, isSpace(ns.character(at: NSMaxRange(inner) - 1)) { inner.length -= 1 }
        if inner.length == 0 { inner = sel }
        let body = ns.substring(with: inner)
        let out = ns.replacingCharacters(in: inner, with: "==" + body + "==")
        return TextEdit(text: out, selection: NSRange(location: inner.location + 2, length: inner.length))
    }
}

// MARK: - Formatting a whole text (selected table cells)

extension InlineFormat {
    /// Is all of the text (spaces aside) highlighted or on a background color?
    public static func isHighlighted(_ text: String) -> Bool {
        covers(text, by: { if case let .colored(_, background) = $0 { return background != nil } else { return false } })
    }

    public static func isStyled(_ text: String, _ style: InlineStyle) -> Bool { covers(text, by: style.matches) }

    /// The whole text highlighted, or with every highlight and background removed.
    public static func highlighted(_ text: String, on: Bool) -> String {
        let s = colored(text, nil, background: true)
        return on ? wrapped(s) { toggleHighlight(in: s, selection: $0).text } : s
    }

    /// The whole text in one color (`nil` removes it), whatever parts of it were colored before.
    public static func colored(_ text: String, _ color: NoteColor?, background: Bool) -> String {
        let s = strip(text) { kind in
            guard case let .colored(t, bg) = kind, (background ? bg : t) != nil else { return nil }
            let rest = Colors(text: background ? t : nil, background: background ? nil : bg)
            return .some(rest.isEmpty ? nil : rest)
        }
        guard let color else { return s }
        return wrapped(s) { setColor(color, background: background, in: s, selection: $0).text }
    }

    /// The whole text bold (italic…), or with that style removed everywhere. Links can't be set this way.
    public static func styled(_ text: String, _ style: InlineStyle, on: Bool) -> String {
        guard style != .link else { return text }
        let s = strip(text) { style.matches($0) ? .some(nil) : nil }
        guard on else { return s }
        if style == .code, s.contains("`") { return text }
        return wrapped(s) { NSMutableString(string: s).wrapping($0, in: style.marker) }
    }

    // MARK: Helpers

    private struct Colors {
        var text: NoteColor?
        var background: NoteColor?
        var isEmpty: Bool { text == nil && background == nil }
    }

    /// Runs `body` on the range of `s` without its outer spaces; text with nothing in it stays as it is.
    private static func wrapped(_ s: String, _ body: (NSRange) -> String) -> String {
        let ns = s as NSString
        var r = NSRange(location: 0, length: ns.length)
        while r.length > 0, isSpace(ns.character(at: r.location)) { r.location += 1; r.length -= 1 }
        while r.length > 0, isSpace(ns.character(at: NSMaxRange(r) - 1)) { r.length -= 1 }
        return r.length == 0 ? s : body(r)
    }

    /// Takes away every span `match` returns a value for. The value is what is left of it: nil for just
    /// the text, or the colors it keeps.
    private static func strip(_ text: String, _ match: (InlineSpan.Kind) -> Colors??) -> String {
        var s = text
        for _ in 0..<200 {
            guard let (span, rest) = InlineMarkdown.spans(in: s).compactMap({ sp in match(sp.kind).map { (sp, $0) } }).first else { break }
            let ns = s as NSString
            var inner = ns.substring(with: span.content)
            if let rest { inner = "[" + inner + "]{" + NoteColor.classes(text: rest.text, background: rest.background) + "}" }
            s = ns.replacingCharacters(in: span.range, with: inner)
        }
        return s
    }

    /// Is every visible, non-space character inside a span `match` accepts?
    private static func covers(_ text: String, by match: (InlineSpan.Kind) -> Bool) -> Bool {
        let ns = text as NSString
        var inside = [Bool](repeating: false, count: ns.length), marker = inside
        func fill(_ a: inout [Bool], _ r: NSRange) { for i in r.location..<NSMaxRange(r) { a[i] = true } }
        for span in InlineMarkdown.spans(in: text) {
            fill(&marker, span.open)
            fill(&marker, span.close)
            if match(span.kind) { fill(&inside, span.content) }
        }
        var any = false
        for i in 0..<ns.length where !marker[i] && !isSpace(ns.character(at: i)) {
            guard inside[i] else { return false }
            any = true
        }
        return any
    }
}

private extension NSMutableString {
    func wrapping(_ r: NSRange, in marker: String) -> String {
        insert(marker, at: NSMaxRange(r))
        insert(marker, at: r.location)
        return self as String
    }
}
