import AppKit
import Observation
import SwiftUI
import NotesSyncCore

/// Which blocks of a long page exist as views: those near the part on screen. The others are left out,
/// and exactly their height is kept free, so a page of 700 blocks opens and scrolls like a short one.
/// Tables, pictures and PDFs always exist (they draw only what shows, and keep their own state).
@MainActor
@Observable
final class BlockWindow {
    /// The stretch of the block list (points from its top) that must exist. Moves in steps, so the page is
    /// not worked out again on every scrolled point.
    private(set) var shown: ClosedRange<CGFloat> = 0...2000
    /// Bumped when a table or picture reports its real height.
    private var measured = 0

    @ObservationIgnored private var actual: [UUID: CGFloat] = [:]
    private static let step: CGFloat = 200
    private static let margin: CGFloat = 900

    struct Item: Identifiable {
        var index: Int
        var block: Block
        /// Height of the blocks left out just above this one.
        var gap: CGFloat
        /// Its exact height, or nil when only its view knows (the caret's block, tables, pictures).
        var height: CGFloat?
        /// Whether a PDF should be loaded.
        var near = true
        var id: UUID { block.id }
    }

    struct Plan {
        var items: [Item] = []
        /// Height of the blocks left out at the end.
        var tail: CGFloat = 0
    }

    func scrolled(to visible: NSRect) {
        guard visible.height > 0 else { return }
        let lo = max(0, ((visible.minY - Self.margin) / Self.step).rounded(.down) * Self.step)
        let hi = max(lo, ((visible.maxY + Self.margin) / Self.step).rounded(.up) * Self.step)
        if lo...hi != shown { shown = lo...hi }
    }

    func report(_ id: UUID, height: CGFloat) {
        guard abs((actual[id] ?? 0) - height) > 0.5 else { return }
        actual[id] = height
        measured += 1
    }

    /// `keep`: blocks that exist wherever the page is scrolled to (the one with the caret and its neighbours).
    func plan(_ blocks: [Block], keep: Set<Int>, raw: Set<UUID>, width: CGFloat) -> Plan {
        _ = measured
        var p = Plan(), y: CGFloat = 0, gap: CGFloat = 0
        for (i, b) in blocks.enumerated() {
            let always = b.kind == .table || b.kind == .image || b.kind == .pdf || raw.contains(b.id)
            let own = always || keep.contains(i)
            // A block with its own height is asked, not measured: the text being typed changes with every key.
            let h = (own ? actual[b.id] : nil) ?? (b.kind == .pdf ? PDFBlockView.barHeight + PDFBlockView.readerHeight + 13 : always ? 120 : BlockRow.height(of: b, first: i == 0, width: width))
            let near = y <= shown.upperBound && y + h >= shown.lowerBound
            if own || near {
                p.items.append(Item(index: i, block: b, gap: gap, height: own ? nil : h, near: b.kind != .pdf || near))
                gap = 0
            } else {
                gap += h
            }
            y += h
        }
        p.tail = gap
        return p
    }
}

/// Watches the scroll view around the block list and tells which part of the list is on screen.
struct ViewportReader: NSViewRepresentable {
    let window: BlockWindow

    func makeNSView(context: Context) -> Reader {
        let v = Reader()
        v.changed = { [weak window] r in window?.scrolled(to: r) }
        return v
    }

    func updateNSView(_ nsView: Reader, context: Context) {}

    final class Reader: NSView {
        var changed: ((NSRect) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for o in observers { NotificationCenter.default.removeObserver(o) }
            observers = []
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            changed?(convert(clip.bounds, from: clip))
        }
    }
}
