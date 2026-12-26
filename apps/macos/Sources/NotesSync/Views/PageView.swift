import SwiftUI
import NotesSyncCore

/// The open page: notices, the cover, icon + title, the block editor, sub-pages.
struct PageView: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage
    @State private var hover = HeaderHover()

    var body: some View {
        let cover = Cover(page.page.cover)
        // The reader takes the size it is given, so the window never measures the whole page to find its own minimum.
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 0) {
                    if hasNotices {
                        banners
                            .frame(maxWidth: Theme.editorMaxWidth, alignment: .leading)
                            .padding(.horizontal, 48)
                            .padding(.bottom, cover == nil ? 0 : 14)
                    }
                    if let cover {
                        CoverBanner(owner: .page(page.id), cover: cover, readOnly: app.editor.readOnly, hover: hover)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        PageHeader(page: page, hasCover: cover != nil, hover: hover)
                            .padding(.top, cover == nil ? 52 : (page.page.icon == nil ? 22 : -42))
                            .padding(.bottom, 14)
                        BlockEditorView(editor: app.editor, width: Self.columnWidth(area.size.width))
                        SubPagesSection(page: page)
                            .padding(.top, 28)
                        Color.clear
                            .frame(height: 240)
                            .contentShape(Rectangle())
                            .onTapGesture { app.editor.focusEnd() }
                    }
                    .frame(maxWidth: Theme.editorMaxWidth, alignment: .leading)
                    .padding(.horizontal, 48)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .dropDestination(for: URL.self) { urls, _ in
                app.addDroppedFiles(urls, at: app.editor.caretBlockID)
                return true
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// The text column: at most `editorMaxWidth`, with 48 points on each side, beside a scroll bar that
    /// takes room when the system is set to always show it.
    private static func columnWidth(_ area: CGFloat) -> CGFloat {
        let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return max(200, min(Theme.editorMaxWidth, area - bar - 96))
    }

    private var hasNotices: Bool {
        app.editor.readOnly || page.page.isConflictCopy || page.syncErrorDisplay != nil
    }

    @ViewBuilder
    private var banners: some View {
        VStack(spacing: 8) {
            if app.editor.readOnly {
                banner(icon: "trash", tint: .red, text: "This page is in the Trash.", actions: {
                    Button("Restore") { app.restore(page.id) }
                    Button("Delete forever", role: .destructive) { app.deleteForever(page.id) }
                })
            }
            if page.page.isConflictCopy {
                banner(icon: "arrow.triangle.merge", tint: .orange,
                       text: "Conflict copy: this holds changes from another device that could not be merged automatically. Compare it with the original, then delete one.", actions: {
                    if let original = original { Button("Open original") { app.open(original.id) } }
                    Button("Not a conflict anymore") { app.rename(page.id, to: String(page.page.title.dropLast(Page.conflictSuffix.count)).trimmingCharacters(in: .whitespaces)) }
                })
            }
            if let err = page.syncErrorDisplay {
                banner(icon: "exclamationmark.triangle.fill", tint: .red, text: "The server rejected this page: \(err)", actions: {
                    Button("Try again") { app.editor.titleChanged(app.editor.title); app.syncNow() }
                })
            }
        }
        .padding(.top, 14)
    }

    private var original: LocalPage? {
        let base = String(page.page.title.dropLast(Page.conflictSuffix.count)).trimmingCharacters(in: .whitespaces)
        return app.tree.pages.values.first { $0.page.title == base && $0.page.parentId == page.page.parentId && $0.id != page.id }
    }

    private func banner<A: View>(icon: String, tint: Color, text: String, @ViewBuilder actions: () -> A) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).padding(.top, 1)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            HStack { actions() }.controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.25)))
    }
}

private struct PageHeader: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage
    let hasCover: Bool
    let hover: HeaderHover
    @State private var showPicker = false
    @State private var showIconPickerFromRow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let icon = page.page.icon {
                Button { showPicker = true } label: {
                    Text(icon).font(.system(size: 64)).frame(height: 76)
                }
                .buttonStyle(.plain)
                .disabled(app.editor.readOnly)
                .help("Change icon")
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    EmojiPicker(current: page.page.icon) { app.setIcon(page.id, $0); showPicker = false }
                }
                .accessibilityLabel("Page icon")
            }
            if !app.editor.readOnly && (page.page.icon == nil || !hasCover) {
                HStack(spacing: 4) {
                    if page.page.icon == nil {
                        HeaderAction(title: "Add icon", systemImage: "face.smiling") { showIconPickerFromRow = true }
                            .popover(isPresented: $showIconPickerFromRow, arrowEdge: .bottom) {
                                EmojiPicker(current: nil) { app.setIcon(page.id, $0); showIconPickerFromRow = false }
                            }
                    }
                    if !hasCover {
                        HeaderAction(title: "Add cover", systemImage: "photo") {
                            app.addCover(page.id)
                        }
                    }
                }
                .frame(height: 30)
                .opacity(hover.visible || showIconPickerFromRow ? 1 : 0)
                .allowsHitTesting(hover.visible || showIconPickerFromRow)
            }
            BlockTextView(editor: app.editor, blockID: nil, kind: .heading(1), text: app.editor.title,
                          placeholder: "Untitled", alwaysShowPlaceholder: true, editable: !app.editor.readOnly,
                          focusToken: app.editor.pendingFocus?.blockID == nil ? app.editor.pendingFocus?.token : nil,
                          layoutVersion: app.editor.layoutVersion)
                .accessibilityLabel("Page title")
        }
        .background { PointerArea(recheck: showPicker || showIconPickerFromRow) { hover.set(.title, $0) } }
    }
}

struct HeaderAction: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.08 : 0.0001)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct SubPagesSection: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage

    var body: some View {
        let kids = app.tree.children(of: page.id)
        VStack(alignment: .leading, spacing: 4) {
            if !kids.isEmpty {
                Text("Sub-pages").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 2)
                ForEach(kids) { kid in
                    Button { app.open(kid.id) } label: {
                        HStack(spacing: 8) {
                            Text(kid.page.icon ?? "📄").font(.system(size: 16))
                            Text(kid.page.displayTitle).underline(false)
                            if kid.page.isConflictCopy {
                                Text("Conflict").font(.system(size: 9, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.orange.opacity(0.22))).foregroundStyle(Color.orange)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SubPageButtonStyle())
                }
            }
            if !app.editor.readOnly {
                Button { app.newPage(parent: page.id) } label: {
                    Label("Add sub-page", systemImage: "plus")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SubPageButtonStyle())
            }
        }
    }
}

private struct SubPageButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? Color.primary.opacity(0.10) : Color.primary.opacity(0.0001)))
    }
}
