import AppKit
import SwiftUI
import NotesSyncCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.quiet { Self.hideWindows(); return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// `NOTESSYNC_QUIET=1` with a development aid (snapshot, self test, benchmark): no Dock icon, no focus
    /// taken, the window behind the others at the edge of the screen, so someone can keep working on the same Mac.
    static let quiet = ProcessInfo.processInfo.environment["NOTESSYNC_QUIET"] != nil

    @MainActor
    static func hideWindows() {
        NSApp.setActivationPolicy(.accessory)
        func away() { for w in NSApp.windows where w.frame.origin.x > -1000 && w.canBecomeMain { w.setFrameOrigin(NSPoint(x: -20_000, y: 200)); w.orderBack(nil) } }
        away()
        _ = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { away() } }
    }

    /// The window the keyboard goes to (the self test's window is never in front).
    @MainActor
    static var keyWindow: NSWindow? { NSApp.keyWindow ?? (quiet ? NSApp.windows.first { $0.isVisible && $0.canBecomeMain } : nil) }

    /// The text the caret is in, if any.
    @MainActor
    static var focusedText: NSTextView? { keyWindow?.firstResponder as? NSTextView }

    /// False while a sheet, the settings window or an alert has the keyboard.
    @MainActor
    static var mainWindowHasKeyboard: Bool {
        guard let w = keyWindow else { return false }
        return w.canBecomeMain && w.sheetParent == nil && w.attachedSheet == nil && w.identifier?.rawValue.hasPrefix("main") == true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct NotesSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        let m = Snapshot.isActive ? Snapshot.makeModel() : SelfTest.isActive ? SelfTest.makeModel() : Perf.isActive ? Perf.makeModel() : AppModel.live()
        _model = State(initialValue: m)
        if Snapshot.isActive { Snapshot.schedule(m) }
        if SelfTest.isActive { SelfTest.schedule(m) }
        if Perf.isActive { Perf.schedule(m) }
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
            Button("New Page") { model.newPage(workspace: model.openWorkspace?.id) }.keyboardShortcut("n", modifiers: .command)
            Button("New Sub-page") {
                if let id = model.currentPageID { model.newPage(parent: id) }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model.currentPageID == nil)
            Divider()
            Button("New Workspace…") { model.showNewWorkspaceSheet = true }
                .keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Page History…") { model.historyPageID = model.currentPageID }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(model.currentPageID == nil)
            Button("Move to Trash") { trashPage() }
                .keyboardShortcut(.delete, modifiers: .command)
        }
        // SwiftUI's own items ask the window for its undo manager, which knows nothing of the editor or the sidebar.
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { undo(redo: false) }.keyboardShortcut("z", modifiers: .command)
            Button("Redo") { undo(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Button("Ask AI Panel") { model.showInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
        }
        CommandMenu("Go") {
            Button("Quick Search…") { quickSearchOrLink() }.keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("Back") { model.goBack() }.keyboardShortcut("[", modifiers: .command).disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }.keyboardShortcut("]", modifiers: .command).disabled(!model.canGoForward)
            Button("Open Workspace as a Page") { model.openWorkspaceOfPage() }.keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
            Button("Ask AI…") { model.openAsk() }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Sync Now") { model.syncNow() }.keyboardShortcut("r", modifiers: .command)
            Divider()
            Button("Trash") { model.select(.trash) }
        }
        CommandMenu("Insert") {
            Button("PDF…") { model.choosePDFs(at: model.editor.caretBlockID) }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(model.currentPageID == nil || model.editor.readOnly)
            Button("Picture or PDF…") { model.chooseFilesToUpload(at: model.editor.caretBlockID) }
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

    private func undo(redo: Bool) {
        // A small field (search, renaming, Ask AI) has its own undo.
        if let field = AppDelegate.focusedText, !(field is BlockNSTextView) {
            guard let u = field.undoManager, redo ? u.canRedo : u.canUndo else { NSSound.beep(); return }
            redo ? u.redo() : u.undo()
            return
        }
        guard AppDelegate.mainWindowHasKeyboard else { NSSound.beep(); return }
        redo ? model.redo() : model.undo()
    }

    /// ⌘⌫ deletes to the start of the line while the caret is in text, as everywhere on the Mac; otherwise the page.
    private func trashPage() {
        if let text = AppDelegate.focusedText, text.isEditable {
            text.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
        } else if AppDelegate.mainWindowHasKeyboard, let id = model.currentPageID, model.tree.isLive(id) {
            model.moveToTrash(id)
        } else {
            NSSound.beep()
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
