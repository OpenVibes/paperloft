import Foundation

/// One thing ⌘Z takes back. The closures return false when it can no longer be done (the page was
/// deleted for good, or another device changed its text since).
@MainActor
final class UndoStep {
    let name: String
    let pageID: String?
    /// Holds the text of a page, so it is worthless once that text changed elsewhere.
    let isTextEdit: Bool
    let undo: () -> Bool
    let redo: () -> Bool

    init(_ name: String, pageID: String?, isTextEdit: Bool = false, undo: @escaping () -> Bool, redo: @escaping () -> Bool) {
        self.name = name
        self.pageID = pageID
        self.isTextEdit = isTextEdit
        self.undo = undo
        self.redo = redo
    }
}

/// The app's one undo history: typing, formatting, tables, and what is done in the sidebar, in the order
/// it happened. It outlives the text views (long pages make and drop them while scrolling) and page
/// changes, which is why it isn't an `UndoManager`.
@MainActor
final class UndoStack {
    enum Outcome {
        case nothing
        case done(UndoStep)
        case failed(UndoStep)
    }

    private var done: [UndoStep] = []
    private var undone: [UndoStep] = []
    private let limit = 300

    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var top: UndoStep? { done.last }

    func push(_ step: UndoStep) {
        undone.removeAll()
        done.append(step)
        if done.count > limit { done.removeFirst(done.count - limit) }
    }

    @discardableResult
    func undo() -> Outcome {
        guard let step = done.last else { return .nothing }
        let ok = step.undo()
        done.removeAll { $0 === step }
        guard ok else { return .failed(step) }
        undone.append(step)
        return .done(step)
    }

    @discardableResult
    func redo() -> Outcome {
        guard let step = undone.last else { return .nothing }
        let ok = step.redo()
        undone.removeAll { $0 === step }
        guard ok else { return .failed(step) }
        done.append(step)
        return .done(step)
    }

    /// The text of a page changed outside this window.
    func dropTextEdits(of pageID: String) { drop { $0.isTextEdit && $0.pageID == pageID } }

    /// Pages that were deleted for good.
    func drop(pages: Set<String>) { drop { $0.pageID.map(pages.contains) ?? false } }

    func removeAll() { drop { _ in true } }

    private func drop(_ match: (UndoStep) -> Bool) {
        done.removeAll(where: match)
        undone.removeAll(where: match)
    }
}
