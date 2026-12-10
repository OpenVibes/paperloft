import AppKit
import SwiftUI
import NotesSyncCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct NotesSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        let m = Snapshot.isActive ? Snapshot.makeModel() : (SelfTest.isActive ? SelfTest.makeModel() : AppModel.live())
        _model = State(initialValue: m)
        if Snapshot.isActive { Snapshot.schedule(m) }
        if SelfTest.isActive { SelfTest.schedule(m) }
    }

    var body: some Scene {
        Window("Paperloft", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands { NotesSyncCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
                .tint(Theme.accent)
        }
    }
}

private struct NotesSyncCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Page") { model.newPage() }.keyboardShortcut("n", modifiers: .command)
            Button("New Sub-page") {
                if let id = model.currentPageID { model.newPage(parent: id) }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model.currentPageID == nil)
        }
        CommandGroup(after: .toolbar) {
            Button("Ask AI Panel") { model.showInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
        }
        CommandMenu("Go") {
            Button("Quick Search…") { quickSearchOrLink() }.keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("Back") { model.goBack() }.keyboardShortcut("[", modifiers: .command).disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }.keyboardShortcut("]", modifiers: .command).disabled(!model.canGoForward)
            Divider()
            Button("Ask AI…") { model.openAsk() }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Sync Now") { model.syncNow() }.keyboardShortcut("r", modifiers: .command)
            Divider()
            Button("Trash") { model.select(.trash) }
        }
        CommandMenu("Insert") {
            Button("Image or PDF…") { model.chooseFilesToUpload(at: model.editor.caretBlockID) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(model.currentPageID == nil || model.editor.readOnly)
            Button("Text from Image or PDF…") { model.chooseFileToImportText(at: model.editor.caretBlockID) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(model.currentPageID == nil || model.editor.readOnly)
        }
        CommandMenu("Format") {
            Button("Bold") { send(#selector(BlockNSTextView.toggleBold(_:))) }.keyboardShortcut("b", modifiers: .command)
            Button("Italic") { send(#selector(BlockNSTextView.toggleItalic(_:))) }.keyboardShortcut("i", modifiers: .command)
            Button("Code") { send(#selector(BlockNSTextView.toggleCode(_:))) }.keyboardShortcut("e", modifiers: .command)
            Button("Strikethrough") { send(#selector(BlockNSTextView.toggleStrike(_:))) }.keyboardShortcut("x", modifiers: [.command, .shift])
            Button("Link…") { send(#selector(BlockNSTextView.promptLink(_:))) }
            Button("Highlight") { send(#selector(BlockNSTextView.toggleHighlight(_:))) }.keyboardShortcut("h", modifiers: [.command, .shift])
            Menu("Text Color") {
                ForEach(NoteColor.allCases, id: \.self) { c in Button(c.title) { colorSelection(c, background: false) } }
                Divider()
                Button("Default") { colorSelection(nil, background: false) }
            }
            Menu("Background Color") {
                ForEach(NoteColor.allCases, id: \.self) { c in Button(c.title) { colorSelection(c, background: true) } }
                Divider()
                Button("None") { colorSelection(nil, background: true) }
            }
        }
    }

    private func send(_ action: Selector) { NSApp.sendAction(action, to: nil, from: nil) }

    private func colorSelection(_ c: NoteColor?, background: Bool) {
        (NSApp.keyWindow?.firstResponder as? BlockNSTextView)?.applyColor(c, background: background)
    }

    /// ⌘K links the selected text when the editor has a selection, otherwise opens search.
    private func quickSearchOrLink() {
        if let tv = NSApp.keyWindow?.firstResponder as? BlockNSTextView, !tv.isTitle, tv.selectedRange().length > 0 {
            tv.promptLink(nil)
        } else {
            model.showQuickSwitcher = true
        }
    }
}
