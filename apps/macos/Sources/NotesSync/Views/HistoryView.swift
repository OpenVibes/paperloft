import SwiftUI
import NotesSyncCore

/// Older versions of a page, kept by the server: pick one, read it, put it back.
struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let pageID: String

    @State private var versions: [PageRevision] = []
    @State private var selected: Int?
    @State private var content: [Int: String] = [:]
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Page History").font(.headline)
                Text(app.tree.page(pageID)?.page.displayTitle ?? "").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            Divider()
            if versions.isEmpty {
                Group {
                    if loading { ProgressView() }
                    else { Text(problem ?? "No older versions yet.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 250)
                    Divider()
                    preview
                }
            }
            Divider()
            HStack {
                Text("You can undo a restore with ⌘Z.").font(.callout).foregroundStyle(.tertiary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore This Version") { restore() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRestore)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: 860, height: 580)
        .task { await load() }
        .task(id: selected) { await loadSelected() }
    }

    private var list: some View {
        List(selection: $selected) {
            ForEach(days, id: \.day) { group in
                Section(Self.dayName(group.day)) {
                    ForEach(group.versions) { v in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(v.createdAt.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(Color.primary)
                            Text(detail(v)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .tag(v.rev)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var preview: some View {
        if let rev = selected, let text = content[rev] {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    let v = versions.first { $0.rev == rev }
                    Text(v.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? "").font(.title2.weight(.bold))
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("The page was empty.").foregroundStyle(.tertiary)
                    } else {
                        MarkdownView(markdown: text, fontSize: 14)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .id(rev)
        } else {
            Group {
                if let problem { Text(problem).foregroundStyle(.secondary) } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Data

    private var days: [(day: Date, versions: [PageRevision])] {
        let groups = Dictionary(grouping: versions) { Calendar.current.startOfDay(for: $0.createdAt.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.rev > $1.rev }) }
    }

    private static func dayName(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    private func detail(_ v: PageRevision) -> String {
        let who = switch v.source {
        case "mcp": "Agent"
        case "ai": "AI"
        case "api": "Script"
        default: "You"
        }
        let size = "\(v.chars.formatted()) characters"
        return v.rev == versions.first?.rev ? "Latest · \(size)" : "\(who) · \(size)"
    }

    private var canRestore: Bool {
        guard let rev = selected, let text = content[rev], app.tree.isLive(pageID) else { return false }
        return text != app.store.page(id: pageID)?.page.content
    }

    private func load() async {
        defer { loading = false }
        if Snapshot.isActive {
            (versions, content) = Self.demo
        } else {
            guard let api = app.api else { problem = "Sign in to a server to see older versions."; return }
            do { versions = try await api.revisions(pageId: pageID) } catch { problem = Self.describe(error); return }
        }
        selected = versions.first?.rev
    }

    private func loadSelected() async {
        guard let rev = selected, content[rev] == nil, let api = app.api else { return }
        problem = nil
        do { content[rev] = try await api.revision(pageId: pageID, rev: rev).content ?? "" } catch is CancellationError {} catch { problem = Self.describe(error) }
    }

    private func restore() {
        guard let rev = selected, let text = content[rev], let v = versions.first(where: { $0.rev == rev }) else { return }
        app.open(pageID)
        app.editor.replacePage(with: text, undoName: "Restore Version")
        app.showToast("Restored the version from \(v.createdAt.date.formatted(date: .abbreviated, time: .shortened)) · ⌘Z to undo")
        dismiss()
    }

    private static func describe(_ error: Error) -> String {
        if case let .server(status, _, _)? = error as? APIError, status == 404 { return "The server has no history for this page yet." }
        return (error as? APIError)?.localizedDescription ?? error.localizedDescription
    }

    private static var demo: ([PageRevision], [Int: String]) {
        let now = Date()
        let texts = ["Pick **three** plants for the balcony.\n\n- [x] Measure the light\n- [ ] Buy soil\n- [ ] Ask Tom about the north window\n",
                     "Pick plants for the balcony.\n\n- [x] Measure the light\n- [ ] Buy soil\n", "Pick plants for the balcony.\n", "Balcony\n"]
        let ago: [TimeInterval] = [600, 5400, 93_600, 97_200], who = ["app", "mcp", "app", "app"]
        let v = texts.indices.map { PageRevision(rev: 9 - $0, title: "Getting started", source: who[$0], createdAt: Timestamp(date: now.addingTimeInterval(-ago[$0])), chars: texts[$0].count) }
        return (v, Dictionary(uniqueKeysWithValues: zip(v.map(\.rev), texts)))
    }
}
