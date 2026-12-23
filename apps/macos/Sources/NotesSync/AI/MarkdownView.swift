import SwiftUI
import NotesSyncCore

/// Read-only rendering of Markdown (AI answers and previews), using the same parser as the editor.
struct MarkdownView: View {
    let markdown: String
    var fontSize: CGFloat = 13.5
    /// Called with the 1-based number of a `[n]` citation.
    var onCitation: ((Int) -> Void)?
    var onOpenPage: ((String) -> Void)?

    var body: some View {
        let blocks = Markdown.parse(markdown)
        let labels = Markdown.numberLabels(blocks)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { i, b in
                blockView(b, number: labels[i])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "notessync-source", let n = Int(url.host ?? url.lastPathComponent) {
                onCitation?(n)
                return .handled
            }
            if let id = InlineMarkdown.pageID(fromURL: url.absoluteString) {
                onOpenPage?(id)
                return .handled
            }
            return .systemAction
        })
    }

    @ViewBuilder
    private func blockView(_ b: Block, number: Int?) -> some View {
        let pad = CGFloat(b.indent) * 16
        switch b.kind {
        case .heading(let level):
            text(b.text).font(.system(size: fontSize + (level == 1 ? 5 : level == 2 ? 3 : 1.5), weight: .semibold)).padding(.top, 4)
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); text(b.text) }.padding(.leading, pad)
        case .numbered:
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text("\(number ?? 1).").monospacedDigit().foregroundStyle(.secondary); text(b.text) }.padding(.leading, pad)
        case .todo(let checked):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(checked ? Theme.accent : .secondary)
                text(b.text)
            }.padding(.leading, pad)
        case .quote:
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.5)).frame(width: 3)
                text(b.text).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        case .callout(let k):
            let t = Theme.calloutTint(k)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: t.symbol).foregroundStyle(t.color)
                text(b.text)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(t.color.opacity(0.10)))
        case .code:
            Text(b.text)
                .font(.system(size: fontSize - 1.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: Theme.codeBackground)))
        case .divider:
            Divider()
        case .table:
            if let table = MarkdownTable.parse(b.text) {
                ReadOnlyTable(table: table, fontSize: fontSize)
            } else {
                Text(b.text).font(.system(size: fontSize - 1.5, design: .monospaced)).foregroundStyle(.secondary)
            }
        case .image, .pdf:
            Text(b.text).font(.system(size: fontSize - 1.5, design: .monospaced)).foregroundStyle(.secondary)
        case .paragraph:
            text(b.text)
        }
    }

    private func text(_ source: String) -> some View {
        Text(MarkdownView.attributed(source))
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func attributed(_ source: String) -> AttributedString {
        // [1] -> link to our own scheme, so citations are clickable.
        let cited = source.replacingOccurrences(of: #"\[(\d{1,2})\](?!\()"#, with: #"[\\[$1\\]](notessync-source://$1)"#, options: .regularExpression)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if var a = try? AttributedString(markdown: cited, options: options) {
            for run in a.runs where run.link != nil {
                a[run.range].foregroundColor = Theme.accent
            }
            return a
        }
        return AttributedString(source)
    }
}

/// A table in an AI answer or preview: same look as the editor's grid, not editable.
struct ReadOnlyTable: View {
    let table: MarkdownTable
    var fontSize: CGFloat = 13.5
    @State private var available: CGFloat = 0

    var body: some View {
        let w = TableBlockView.columnWidths(table, size: fontSize, padding: 8, min: 48, max: 260, available: available > 0 ? available - 2 : nil)
        let scrolls = available <= 0 || w.reduce(0, +) > available - 2
        return Group {
            if scrolls {
                ScrollView(.horizontal, showsIndicators: false) { grid(w) }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                grid(w)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { available = g.size.width }
                .onChange(of: g.size.width) { _, v in available = v }
        })
    }

    private func grid(_ w: [CGFloat]) -> some View {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { ForEach(0..<table.columnCount, id: \.self) { c in cell(-1, c, w[c]) } }
                ForEach(table.rows.indices, id: \.self) { r in
                    GridRow { ForEach(0..<table.columnCount, id: \.self) { c in cell(r, c, w[c]) } }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(nsColor: Theme.hairline)))
            .padding(1)
    }

    private func cell(_ r: Int, _ c: Int, _ width: CGFloat) -> some View {
        let header = r < 0
        let a = table.align[c]
        let box = table.checkbox(r, c)
        return HStack(alignment: .top, spacing: 6) {
            if let box { TableBlockView.checkboxImage(box.checked, size: fontSize) }
            Text(MarkdownView.attributed(box?.label ?? table.cell(r, c)))
                .font(.system(size: fontSize, weight: header ? .semibold : .regular))
                .multilineTextAlignment(TableBlockView.textAlign(a))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
            .frame(maxWidth: .infinity, alignment: TableBlockView.frameAlign(a))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(header ? Color(nsColor: Theme.codeBackground) : Color.clear)
            .overlay(alignment: .trailing) { if c < table.columnCount - 1 { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(width: 1) } }
            .overlay(alignment: .bottom) { if r < table.rows.count - 1 { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(height: 1) } }
    }
}
