import AppKit
import Observation
import SwiftUI

/// Whether the pointer is over a page's header (the cover, the icon or the title), so its buttons show.
/// They stay for a moment after the pointer leaves.
@MainActor
@Observable
final class HeaderHover {
    enum Part: Hashable { case cover, title }

    private(set) var visible = false
    @ObservationIgnored private var inside: Set<Part> = []
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored var grace: Duration = .milliseconds(1500)

    func set(_ part: Part, _ isInside: Bool) {
        let before = inside.isEmpty
        if isInside { inside.insert(part) } else { inside.remove(part) }
        if !inside.isEmpty {
            hiding?.cancel()
            hiding = nil
            if !visible { visible = true }
        } else if !before {
            hiding?.cancel()
            hiding = Task { [weak self, grace] in
                try? await Task.sleep(for: grace)
                guard !Task.isCancelled else { return }
                self?.visible = false
            }
        }
    }
}

/// Reports whether the pointer is over the view it sits behind.
///
/// SwiftUI's `onHover` only hears "enter" and "leave" events. It misses them when the page scrolls under a
/// still pointer and after a popover closes, so this asks where the pointer is each time one of those happens.
struct PointerArea: NSViewRepresentable {
    /// Changing this checks the pointer again (a popover that closed).
    var recheck: Bool = false
    let onChange: @MainActor (Bool) -> Void

    /// Where the pointer is on the screen. The self-test puts its own point here.
    @MainActor static var testPointer: NSPoint?

    func makeNSView(context: Context) -> PointerAreaView {
        let v = PointerAreaView()
        v.onChange = onChange
        return v
    }

    func updateNSView(_ v: PointerAreaView, context: Context) {
        v.onChange = onChange
        if v.lastRecheck != recheck {
            v.lastRecheck = recheck
            v.checkSoon()
        }
    }

    static func dismantleNSView(_ v: PointerAreaView, coordinator: ()) { v.stop() }
}

final class PointerAreaView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    var lastRecheck = false
    private(set) var isInside = false
    private var observers: [NSObjectProtocol] = []

    /// Clicks go to what is drawn in front or below, never to this view.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
        checkSoon()
    }

    override func mouseEntered(with event: NSEvent) { check() }
    override func mouseExited(with event: NSEvent) { check() }
    override func mouseMoved(with event: NSEvent) { check() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        let center = NotificationCenter.default
        func listen(_ name: Notification.Name, _ object: Any?) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            })
        }
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            listen(NSView.boundsDidChangeNotification, clip)
        }
        listen(NSWindow.didBecomeKeyNotification, window)
        listen(NSWindow.didResignKeyNotification, window)
        checkSoon()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// After the current layout pass, when the frames are final.
    func checkSoon() {
        DispatchQueue.main.async { [weak self] in self?.check() }
    }

    func check() {
        let now = pointerIsHere()
        guard now != isInside else { return }
        isInside = now
        onChange?(now)
    }

    private func pointerIsHere() -> Bool {
        guard let window, window.isVisible else { return false }
        let screen = PointerArea.testPointer ?? NSEvent.mouseLocation
        let p = convert(window.convertPoint(fromScreen: screen), from: nil)
        // `visibleRect` can reach past the view itself (views no longer clip by default), so check both.
        guard bounds.contains(p), visibleRect.contains(p) else { return false }
        if PointerArea.testPointer != nil { return true }
        // Another window (or another app) may be on top at this point.
        return NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber
    }
}
