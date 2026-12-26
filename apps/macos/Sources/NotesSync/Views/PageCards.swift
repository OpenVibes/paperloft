import SwiftUI
import NotesSyncCore

enum PageTime {
    @MainActor private static let format: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.dateTimeStyle = .named
        return f
    }()

    /// "3 hours ago", and the date once that says more.
    @MainActor
    static func text(_ date: Date) -> String {
        let s = Date().timeIntervalSince(date)
        if s < 60 { return "just now" }
        if s < 7 * 86400 { return format.localizedString(for: date, relativeTo: Date()) }
        let thisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(thisYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}

/// A page as a card: its cover, icon, title and first lines. All cards are the same height, so a long
/// collection scrolls evenly.
struct PageCard: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage
    /// The beginning of the page, as Markdown.
    let text: String
    /// Colours the strip of a page without a cover.
    let tint: NoteColor?
    let note: String
    @State private var hovering = false

    private static let height: CGFloat = 178

    var body: some View {
        let cover = Cover(page.page.cover)
        let hasStrip = cover != nil || tint != nil
        let lines = FirstLines.of(text, 2)
        Button { app.open(page.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                if hasStrip { CoverStrip(cover: cover, tint: tint).frame(height: 54) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        PageIcon(page: page)
                        Text(page.page.displayTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(page.page.title.isEmpty ? .secondary : .primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if !lines.isEmpty {
                        Text(lines)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(hasStrip ? 2 : 5)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Text(note).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                }
                .padding(.horizontal, 13).padding(.top, 12).padding(.bottom, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: Self.height)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(hovering ? 0.24 : 0.11)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            PageMoreButton(page: page).padding(8).opacity(hovering ? 1 : 0)
        }
        .onHover { hovering = $0 }
        .contextMenu { PageMenu(page: page) }
        .onDrag { app.dragged(page) }
    }
}

/// The strip of a card: a small version of the page's cover, or the colour of its workspace.
private struct CoverStrip: View {
    @Environment(AppModel.self) private var app
    let cover: Cover?
    let tint: NoteColor?
    @State private var picture: NSImage?

    var body: some View {
        GeometryReader { g in
            if let preset = cover?.preset {
                if let art = CoverArt.image(preset, thumbnail: true) {
                    crop(art, g.size, y: preset.artwork?.focus ?? 50)
                } else {
                    Rectangle().fill(preset.gradient)
                }
            } else if let picture, let cover {
                crop(picture, g.size, y: cover.y)
            } else {
                Rectangle().fill(cover == nil ? tint.map { Color(nsColor: Theme.noteBackground($0)) } ?? .clear : Color.primary.opacity(0.06))
            }
        }
        .task(id: cover) {
            guard let cover, cover.isPicture else { picture = nil; return }
            picture = await CoverImages.shared.load(cover.source, api: app.api)
        }
    }

    private func crop(_ img: NSImage, _ size: CGSize, y: Double) -> some View {
        let ratio = img.size.width > 0 ? img.size.height / img.size.width : 1
        let h = max(size.height, size.width * ratio)
        return Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            .frame(width: max(size.width, size.height / ratio), height: h)
            .offset(y: (h - size.height) * (0.5 - y / 100))
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

private struct PageIcon: View {
    let page: LocalPage
    var body: some View {
        if let icon = page.page.icon, !icon.isEmpty {
            Text(icon).font(.system(size: 14))
        } else {
            Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private struct PageMoreButton: View {
    let page: LocalPage
    var body: some View {
        Menu { PageMenu(page: page) } label: {
            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 20)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.regularMaterial))
        .help("Options for \(page.page.displayTitle)")
    }
}

// MARK: - List

private enum ListColumns {
    static let updated: CGFloat = 120
    static let maker: CGFloat = 130
    static let more: CGFloat = 28
}

struct PageListHead: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
            Text("Updated").frame(width: ListColumns.updated, alignment: .leading)
            Text("Made by").frame(width: ListColumns.maker, alignment: .leading)
            Color.clear.frame(width: ListColumns.more, height: 1)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }
}

struct PageListRow: View {
    @Environment(AppModel.self) private var app
    let page: LocalPage
    let note: String
    let maker: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                PageIcon(page: page).frame(width: 20)
                Text(page.page.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(page.page.title.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if page.page.isConflictCopy { ConflictBadge() }
                if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(PageTime.text(page.page.updatedAt.date)).frame(width: ListColumns.updated, alignment: .leading)
            Text(maker).lineLimit(1).frame(width: ListColumns.maker, alignment: .leading)
            PageMoreButton(page: page).opacity(hovering ? 1 : 0).frame(width: ListColumns.more)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(Color.primary.opacity(hovering ? 0.045 : 0))
        .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: Theme.hairline)).frame(height: 1).opacity(0.6) }
        .contentShape(Rectangle())
        .onTapGesture { app.open(page.id) }
        .onHover { hovering = $0 }
        .contextMenu { PageMenu(page: page) }
        .onDrag { app.dragged(page) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { app.open(page.id) }
    }
}

struct ConflictBadge: View {
    var body: some View {
        Text("Conflict")
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Capsule().fill(Color.orange.opacity(0.22)))
            .foregroundStyle(Color.orange)
    }
}

extension AppModel {
    /// What a page is while it is dragged to a place in the sidebar.
    func dragged(_ page: LocalPage) -> NSItemProvider {
        draggingPageID = page.id
        draggingWorkspaceID = nil
        return NSItemProvider(object: (pageDragPrefix + page.id) as NSString)
    }
}
