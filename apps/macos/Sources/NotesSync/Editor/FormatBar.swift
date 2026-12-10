import AppKit
import SwiftUI
import NotesSyncCore

/// The bar that floats over selected text: bold, italic, strike, code, link, highlighter, colors.
/// Like the slash menu it is a non-activating panel, so the selection stays in the text view.
@MainActor
final class FormatBarController {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: Panel?
    private var host: NSHostingView<FormatBarView>?
    private weak var parent: NSWindow?
    private(set) weak var target: BlockNSTextView?
    var showColors = false { didSet { if showColors != oldValue { relayout() } } }

    static let barSize = NSSize(width: 286, height: 36)
    static let colorsHeight: CGFloat = 92

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(for view: BlockNSTextView) {
        guard let window = view.window else { return }
        if target !== view { showColors = false }
        target = view
        if panel == nil {
            let p = Panel(contentRect: NSRect(origin: .zero, size: Self.barSize),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = true
            let h = NSHostingView(rootView: FormatBarView(controller: self, showColors: showColors))
            h.sizingOptions = []
            p.contentView = h
            panel = p
            host = h
        }
        if parent !== window {
            if let panel { parent?.removeChildWindow(panel); window.addChildWindow(panel, ordered: .above) }
            parent = window
        }
        relayout()
        panel?.orderFront(nil)
    }

    private func relayout() {
        guard let panel, let view = target else { return }
        let size = NSSize(width: Self.barSize.width, height: Self.barSize.height + (showColors ? Self.colorsHeight : 0))
        let sel = view.selectionScreenRect()
        var origin = NSPoint(x: sel.minX, y: sel.maxY + 8)
        if let screen = view.window?.screen ?? NSScreen.main {
            if origin.y + size.height > screen.visibleFrame.maxY { origin.y = sel.minY - size.height - 8 }
            origin.x = max(screen.visibleFrame.minX + 8, min(origin.x, screen.visibleFrame.maxX - size.width - 8))
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        host?.frame = NSRect(origin: .zero, size: size)
        host?.rootView = FormatBarView(controller: self, showColors: showColors)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        showColors = false
        parent?.removeChildWindow(panel)
        parent = nil
        panel.orderOut(nil)
    }
}

struct FormatBarView: View {
    let controller: FormatBarController
    /// A value (not read from the controller) so SwiftUI redraws when it flips.
    let showColors: Bool

    private func act(_ sel: Selector) {
        guard let tv = controller.target else { return }
        NSApp.sendAction(sel, to: tv, from: nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                button("bold", help: "Bold (⌘B)") { act(#selector(BlockNSTextView.toggleBold(_:))) }
                button("italic", help: "Italic (⌘I)") { act(#selector(BlockNSTextView.toggleItalic(_:))) }
                button("strikethrough", help: "Strikethrough (⇧⌘X)") { act(#selector(BlockNSTextView.toggleStrike(_:))) }
                button("chevron.left.forwardslash.chevron.right", help: "Code (⌘E)") { act(#selector(BlockNSTextView.toggleCode(_:))) }
                divider
                button("link", help: "Link (⌘K)") {
                    let tv = controller.target
                    controller.hide()
                    tv?.promptLink(nil)
                }
                button("highlighter", help: "Highlight (⇧⌘H)") { act(#selector(BlockNSTextView.toggleHighlight(_:))) }
                divider
                Button { controller.showColors.toggle() } label: {
                    HStack(spacing: 3) {
                        Text("A").font(.system(size: 14, weight: .semibold)).underline(true, color: Color(nsColor: Theme.noteText(.red)))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                    .frame(width: 40, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BarButtonStyle(active: showColors))
                .help("Text and background color")
            }
            .padding(.horizontal, 4)
            .frame(height: FormatBarController.barSize.height)
            if showColors {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    swatchRow("Text", background: false)
                    swatchRow("Background", background: true)
                }
                .padding(8)
            }
        }
        .frame(width: FormatBarController.barSize.width, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 18).padding(.horizontal, 3)
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle(active: false))
        .help(help)
    }

    private func swatchRow(_ label: String, background: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                swatch(nil, background: background)
                ForEach(NoteColor.allCases, id: \.self) { c in swatch(c, background: background) }
            }
        }
    }

    private func swatch(_ c: NoteColor?, background: Bool) -> some View {
        Button { controller.target?.applyColor(c, background: background) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(background ? Color(nsColor: c.map(Theme.noteBackground) ?? .textBackgroundColor) : Color(nsColor: .textBackgroundColor))
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15))
                if c == nil {
                    Image(systemName: "slash.circle").font(.system(size: 10)).foregroundStyle(.secondary)
                } else if !background {
                    Text("A").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(nsColor: Theme.noteText(c!)))
                }
            }
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help(c.map { "\($0.title) \(background ? "background" : "text")" } ?? (background ? "No background" : "Default color"))
    }
}

private struct BarButtonStyle: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed || active ? 0.12 : 0.0001)))
    }
}
