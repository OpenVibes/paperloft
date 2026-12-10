import SwiftUI
import NotesSyncCore

/// Settings → Note-taking taste: a free-form description of how the user writes notes. It is stored on
/// the server, so the in-app AI and every MCP client (Claude, other LLMs) read the same text.
struct NoteTasteView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var saved = ""
    @State private var state: LoadState = .loading
    @State private var saving = false
    @State private var message: String?

    enum LoadState: Equatable { case loading, ready, failed(String) }

    static let starter = """
    ## How I structure notes
    - 

    ## Formatting I like
    - 

    ## Tone and wording
    - 

    ## How I think
    - 
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Describe how you take notes: how you structure them, the formatting you like, your tone and wording, and how you think things through. The AI in this app and any LLM connected through MCP read this before writing in your notes.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let err):
                VStack(spacing: 8) {
                    Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("e.g. Short bullet points, one idea per line. A summary callout at the top. Dates as 6 Dec. No emojis.")
                                .font(.system(size: 13, design: .monospaced)).foregroundStyle(.tertiary)
                                .padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                        }
                    }
                HStack {
                    if text.isEmpty { Button("Start from a template") { text = Self.starter } }
                    Text("\(text.count) / 20000").font(.caption).foregroundStyle(text.count > 20000 ? .red : .secondary)
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Revert") { text = saved }.disabled(text == saved || saving)
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(text == saved || saving || text.count > 20000)
                }
            }
        }
        .padding(20)
        .task { await load() }
    }

    private func load() async {
        guard let api = app.api, app.isLoggedIn else { state = .failed("Sign in to a server to edit your note-taking taste."); return }
        state = .loading
        do {
            let t = try await api.noteTaste()
            text = t.taste.hasSuffix("\n") ? String(t.taste.dropLast()) : t.taste
            saved = text
            state = .ready
        } catch {
            state = .failed(AppModel.describe(error, verb: "load your note-taking taste"))
        }
    }

    private func save() async {
        guard let api = app.api else { return }
        saving = true
        defer { saving = false }
        do {
            let t = try await api.setNoteTaste(text)
            text = t.taste.hasSuffix("\n") ? String(t.taste.dropLast()) : t.taste
            saved = text
            message = "Saved"
        } catch {
            message = AppModel.describe(error, verb: "save")
        }
    }
}
