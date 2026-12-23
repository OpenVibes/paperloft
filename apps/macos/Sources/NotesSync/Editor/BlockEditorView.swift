import AppKit
import SwiftUI
import NotesSyncCore

/// The block list: one `BlockRow` per block that is on screen or near it (`BlockWindow`).
struct BlockEditorView: View {
    let editor: EditorModel
    /// Width of the text column.
    let width: CGFloat
    @State private var window = BlockWindow()

    var body: some View {
        let blocks = editor.blocks
        let labels = Markdown.numberLabels(blocks)
        let focus = editor.pendingFocus
        let version = editor.layoutVersion
        let plan = window.plan(blocks, keep: keep(blocks, focus), raw: editor.rawTables, width: width)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(plan.items) { item in
                let block = item.block
                BlockRow(
                    editor: editor, block: block, number: labels[item.index], isOnlyBlock: blocks.count == 1, isFirst: item.index == 0,
                    focusToken: focus?.blockID == block.id ? focus?.token : nil, layoutVersion: version, width: width, near: item.near)
                    .equatable()
                    // With a fixed size SwiftUI has nothing to measure inside the row.
                    .frame(width: width, height: item.height, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [window] h in
                        if item.height == nil { window.report(block.id, height: h) }
                    }
                    .padding(.top, item.gap)
            }
            Color.clear.frame(height: plan.tail)
        }
        .background { ViewportReader(window: window) }
    }

    /// The caret's block and its neighbours stay, so typing and the arrow keys work after scrolling away.
    private func keep(_ blocks: [Block], _ focus: FocusTarget?) -> Set<Int> {
        var out: Set<Int> = []
        for id in [editor.focusedBlockID, focus?.blockID, editor.slash?.blockID].compactMap({ $0 }) {
            if let i = editor.index(of: id) { out.formUnion(max(0, i - 2)...min(blocks.count - 1, i + 2)) }
        }
        return out
    }
}

struct BlockRow: View, Equatable {
    let editor: EditorModel
    let block: Block
    let number: Int?
    let isOnlyBlock: Bool
    let isFirst: Bool
    let focusToken: UUID?
    let layoutVersion: Int
    /// Width of the text column.
    let width: CGFloat
    /// On screen or close to it (only PDFs care).
    let near: Bool

    nonisolated static func == (a: BlockRow, b: BlockRow) -> Bool {
        a.editor === b.editor && a.block == b.block && a.number == b.number && a.isOnlyBlock == b.isOnlyBlock && a.isFirst == b.isFirst
            && a.focusToken == b.focusToken && a.layoutVersion == b.layoutVersion && a.width == b.width && a.near == b.near
    }

    // MARK: Height without a view

    /// How high the row of a text block is, from the same numbers `body` uses.
    @MainActor
    static func height(of b: Block, first: Bool, width: CGFloat) -> CGFloat {
        let pads = (first ? 0 : topPadding(b.kind)) + bottomPadding(b.kind)
        if b.kind == .divider { return pads + 21 }
        let boxed = isBoxed(b.kind), side = decorationWidth(b.kind)
        let text = TextLayout.height(of: b.kind, b.text, width: width - CGFloat(b.indent) * indentStep - side - (boxed ? 28 : 0))
        var h = max(text, decorationHeight(b.kind))
        if case .code = b.kind { h += languageHeight + 6 }
        return pads + h + (boxed ? 20 : b.kind == .quote ? 4 : 0)
    }

    private static let indentStep: CGFloat = 26
    fileprivate static let languageHeight: CGFloat = 14

    private static func decorationWidth(_ k: BlockKind) -> CGFloat {
        switch k {
        case .bullet: return 24
        case .numbered: return 30
        case .todo: return 28
        case .quote: return 15
        case .callout: return 32
        default: return 0
        }
    }

    private static func decorationHeight(_ k: BlockKind) -> CGFloat {
        switch k {
        case .bullet: return 23
        case .numbered, .todo, .callout: return 24
        default: return 0
        }
    }

    private static func topPadding(_ kind: BlockKind) -> CGFloat {
        switch kind {
        case .heading(1): return 22
        case .heading(2): return 16
        case .heading: return 10
        case .divider: return 4
        case .code, .callout, .table, .image, .pdf, .quote: return 6
        default: return 2
        }
    }

    private static func bottomPadding(_ kind: BlockKind) -> CGFloat {
        switch kind {
        case .heading: return 3
        case .code, .callout, .table, .image, .pdf, .quote: return 6
        default: return 1
        }
    }

    private static func isBoxed(_ kind: BlockKind) -> Bool {
        switch kind {
        case .code, .callout, .image, .table: return true
        default: return false
        }
    }

    private var indentWidth: CGFloat { CGFloat(block.indent) * Self.indentStep }

    private var isBoxed: Bool { Self.isBoxed(block.kind) }

    private func textView(kind: BlockKind? = nil) -> BlockTextView {
        let k = kind ?? block.kind
        let showAlways = !(k == .paragraph) || isOnlyBlock
        return BlockTextView(
            editor: editor, blockID: block.id, kind: k, text: block.text,
            placeholder: BlockStyle.placeholder(for: k, onlyBlock: isOnlyBlock),
            alwaysShowPlaceholder: showAlways, editable: !editor.readOnly,
            focusToken: focusToken, layoutVersion: layoutVersion)
    }

    /// The text view sits at the same place in the view tree whatever the block's kind, so turning a
    /// paragraph into a heading or a list item (`# `, `- `, the slash menu) keeps the same NSTextView
    /// and the caret stays where it was.
    var body: some View {
        Group {
            if block.kind == .table, !editor.rawTables.contains(block.id), let table = editor.table(of: block) {
                TableBlockView(editor: editor, block: block, table: table, width: width - indentWidth)
                    .padding(.leading, indentWidth)
            } else if block.kind == .pdf, let file = FileLink.pdf(inLine: block.text) {
                PDFBlockView(editor: editor, blockID: block.id, name: file.name, fileID: file.id, near: near)
            } else if block.kind == .divider {
                Divider()
                    .padding(.vertical, 10)
                    .padding(.leading, indentWidth)
                    .contextMenu { Button("Delete divider", role: .destructive) { editor.deleteBlock(block.id) } }
            } else {
                textRow
            }
        }
        .padding(.top, isFirst ? 0 : Self.topPadding(block.kind))
        .padding(.bottom, Self.bottomPadding(block.kind))
        .contextMenu { menu }
    }

    private var textRow: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: indentWidth, height: 1)
            VStack(alignment: .leading, spacing: 6) {
                header
                HStack(alignment: .top, spacing: 0) {
                    decoration
                    textView()
                }
                .fixedSize(horizontal: false, vertical: block.kind == .quote)
            }
            .padding(.horizontal, isBoxed ? 14 : 0)
            .padding(.vertical, isBoxed ? 10 : (block.kind == .quote ? 2 : 0))
            .background { boxBackground }
            .overlay { boxBorder }
        }
    }

    /// Above the text: the code language field, or an image preview.
    @ViewBuilder
    private var header: some View {
        if case .code(let language) = block.kind {
            CodeLanguageField(language: language) { editor.setCodeLanguage(block.id, $0) }
                .frame(height: Self.languageHeight)
        }
        if block.kind == .image {
            BlockImage(markdown: block.text)
        }
        if block.kind == .table, editor.rawTables.contains(block.id) {
            Button(MarkdownTable.parse(block.text) == nil ? "Not a table yet: add a | --- | row under the header" : "Show as table") {
                editor.toggleRawTable(block.id)
            }
            .buttonStyle(.link)
            .font(.system(size: 11.5))
            .disabled(MarkdownTable.parse(block.text) == nil)
        }
    }

    /// Left of the text: bullet, number, checkbox, quote bar, callout icon.
    @ViewBuilder
    private var decoration: some View {
        switch block.kind {
        case .bullet:
            Group {
                switch block.indent % 3 {
                case 0: Circle().fill(Color.primary.opacity(0.85))
                case 1: Circle().strokeBorder(Color.primary.opacity(0.85), lineWidth: 1.4)
                default: Rectangle().fill(Color.primary.opacity(0.85))
                }
            }
            .frame(width: 5.5, height: 5.5)
            .frame(width: 24, height: 23)
        case .numbered:
            Text("\(number ?? 1).")
                .font(.system(size: 15, weight: .regular).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24, alignment: .trailing)
                .padding(.trailing, 4)
        case .todo(let checked):
            Button { editor.toggleTodo(block.id) } label: {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundStyle(checked ? Theme.accent : Color.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(editor.readOnly)
            .help(checked ? "Mark as not done" : "Mark as done")
            .padding(.trailing, 4)
        case .quote:
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: Theme.quoteBar))
                .frame(width: 3)
                .padding(.trailing, 12)
        case .callout(let kind):
            let tint = Theme.calloutTint(kind)
            Image(systemName: tint.symbol)
                .font(.system(size: 16))
                .foregroundStyle(tint.color)
                .frame(width: 22, height: 24)
                .padding(.trailing, 10)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var boxBackground: some View {
        switch block.kind {
        case .callout(let kind):
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.calloutTint(kind).color.opacity(0.10))
        case .code, .image, .table:
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: Theme.codeBackground))
        default:
            Color.clear
        }
    }

    @ViewBuilder
    private var boxBorder: some View {
        if case .callout(let kind) = block.kind {
            RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.calloutTint(kind).color.opacity(0.22))
        }
    }

    @ViewBuilder
    private var menu: some View {
        if !editor.readOnly {
            Menu("Turn into") {
                ForEach(SlashMenu.all.filter { if case .turnInto = $0.action { return true } else { return false } }) { item in
                    if case .turnInto(let kind) = item.action {
                        Button(item.title) { editor.turnInto(block.id, kind) }
                    }
                }
            }
            Button("Delete block", role: .destructive) { editor.deleteBlock(block.id) }
        }
    }
}

private struct CodeLanguageField: View {
    let language: String
    let onChange: (String) -> Void
    @State private var text: String = ""

    var body: some View {
        TextField("language", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 110)
            .onAppear { text = language }
            .onChange(of: text) { _, new in if new != language { onChange(new.trimmingCharacters(in: .whitespaces)) } }
    }
}
