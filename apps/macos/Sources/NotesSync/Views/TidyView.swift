import SwiftUI
import NotesSyncCore

/// "Tidy up": pages in Personal that agents wrote, grouped by what the page history really knows. Nothing is
/// ticked in advance, and only what is ticked moves, in one step that can be undone.
struct TidyView: View {
    @Environment(AppModel.self) private var app
    let done: () -> Void
    @State private var groups: [TidyGroup]?
    @State private var problem: String?
    @State private var moved: String?
    /// Snapshot mode has no server: it shows these.
    static var sample: [TidyGroup]?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Tidy up Personal").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 20).padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 20)
            }
            Divider()
            HStack {
                if let moved { Text(moved).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 540, height: 500)
        .task { await load(syncFirst: true) }
    }

    @ViewBuilder
    private var content: some View {
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Button("Try again") { Task { await load(syncFirst: true) } }
        } else if let groups {
            if groups.isEmpty {
                Text("Nothing to tidy up. No page in Personal was written by an agent.")
            } else {
                Text("Pages in Personal that agents wrote. Tick the ones to move. The rest stay where they are.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(groups) { g in TidyGroupView(group: g, move: move) }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking through the page history…").foregroundStyle(.secondary)
            }
        }
    }

    private func load(syncFirst: Bool) async {
        if let sample = Self.sample { groups = sample; return }
        guard let api = app.api else { return }
        problem = nil
        // The server has to know where the pages are now.
        if syncFirst, app.store.pendingCount() > 0 { await app.coordinator?.syncAndWait() }
        do { groups = try await api.tidySuggestions() } catch let e as APIError where e.isMissingEndpoint {
            app.serverIsOld = true
            done()
        } catch { problem = error.localizedDescription }
    }

    private func move(_ pages: [String], to name: String) async {
        do {
            let r = try await app.tidy(pages, into: name)
            moved = "\(pagesCounted(r.moved.count)) moved to \(r.workspace.displayName). Undo in the main window takes it back."
            await load(syncFirst: false)
        } catch { problem = error.localizedDescription }
    }
}

private struct TidyGroupView: View {
    @Environment(AppModel.self) private var app
    let group: TidyGroup
    let move: ([String], String) async -> Void
    @State private var ticked: Set<String> = []
    @State private var name = ""
    @State private var moving = false

    /// The app is only certain when the key said so. Otherwise the person says where the pages go.
    private var target: String { group.basis == .app ? group.appName ?? "" : name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title).font(.system(size: 13, weight: .semibold))
            Text(group.note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if group.pages.count > 1 {
                Toggle("All \(pagesCounted(group.pages.count))", isOn: Binding(
                    get: { ticked.count == group.pages.count },
                    set: { ticked = $0 ? Set(group.pages.map(\.id)) : [] }))
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.pages) { p in
                    Toggle(isOn: Binding(get: { ticked.contains(p.id) }, set: { if $0 { ticked.insert(p.id) } else { ticked.remove(p.id) } })) {
                        HStack(spacing: 6) {
                            if let icon = p.icon { Text(icon) }
                            Text(p.title.isEmpty ? "Untitled" : p.title).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(note(p)).font(.callout).foregroundStyle(.tertiary).lineLimit(1).layoutPriority(1)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if group.basis != .app {
                    TextField("App or collection", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .accessibilityLabel("Where these pages go")
                    KnownNames(names: (app.tree.collections + app.tree.workspaces).map(\.workspace.displayName)) { name = $0 }
                }
                if moving { ProgressView().controlSize(.small) }
                Button(ticked.isEmpty ? "Move" : "Move \(pagesCounted(ticked.count))\(target.isEmpty ? "" : " to \(target)")") {
                    moving = true
                    let pages = group.pages.map(\.id).filter(ticked.contains)
                    Task { await move(pages, target); ticked = []; moving = false }
                }
                .disabled(ticked.isEmpty || target.isEmpty || moving)
            }
        }
        .toggleStyle(.checkbox)
    }

    private func note(_ p: TidyGroup.Suggestion) -> String {
        [p.subPages > 0 ? "with \(p.subPages) sub-page\(p.subPages == 1 ? "" : "s")" : "", PageTime.text(p.updatedAt.date)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A small menu beside a text field, with names there are already.
struct KnownNames: View {
    let names: [String]
    let pick: (String) -> Void

    var body: some View {
        if !names.isEmpty {
            Menu { ForEach(Array(Set(names)).sorted(), id: \.self) { n in Button(n) { pick(n) } } } label: { Image(systemName: "chevron.down") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Choose one there is already")
        }
    }
}
