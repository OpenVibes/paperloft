import AppKit
import SwiftUI
import NotesSyncCore

/// Development aid: `NOTESSYNC_PERF=/path/copy-of-notes.sqlite` opens a *copy* of a notes database (no
/// server, nothing syncs), measures how long the biggest pages take to open, scroll and type in, prints
/// one line per page and quits. `NOTESSYNC_PERF_PAGES=3` limits how many pages, `NOTESSYNC_PERF_MODE=lists`
/// measures the sidebar and a workspace's page instead.
enum Perf {
    static var path: String? { ProcessInfo.processInfo.environment["NOTESSYNC_PERF"] }
    static var isActive: Bool { path != nil }

    @MainActor
    static func makeModel() -> AppModel {
        let store = try! LocalStore(path: path!)
        let model = AppModel(store: store, tokens: InMemoryTokenStore(AuthTokens(access: "demo", refresh: "demo")))
        model.installDemoSession(username: "perf")
        return model
    }

    private static func ms(_ t: CFTimeInterval) -> String { String(format: "%6.1f", t * 1000) }

    @MainActor
    static func schedule(_ model: AppModel) {
        Task { @MainActor in
            setvbuf(stdout, nil, _IOLBF, 0)
            try? await Task.sleep(for: .milliseconds(1500))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { print("no window"); exit(1) }
            window.setContentSize(NSSize(width: 1280, height: 860))
            try? await Task.sleep(for: .milliseconds(400))
            let only = ProcessInfo.processInfo.environment["NOTESSYNC_PERF_ONLY"]
            let limit = Int(ProcessInfo.processInfo.environment["NOTESSYNC_PERF_PAGES"] ?? "") ?? 6
            let big = model.store.allPages().filter { model.tree.isLive($0.id) }.sorted { $0.page.content.count > $1.page.content.count }
            let small = big.last { $0.page.content.count > 400 } ?? big[0]
            /// Lets the run loop draw everything that is waiting, and returns the time the main thread was busy.
            @MainActor func settle(_ idle: CFTimeInterval = 0.15) async {
                var quiet = CACurrentMediaTime(), last = quiet
                while CACurrentMediaTime() - quiet < idle {
                    try? await Task.sleep(for: .milliseconds(4))
                    let now = CACurrentMediaTime()
                    if now - last > 0.012 { quiet = now }
                    last = now
                }
            }
            @MainActor func open(_ id: String) async -> CFTimeInterval {
                let t = CACurrentMediaTime()
                model.open(id)
                CATransaction.flush()
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
                await Task.yield()
                window.displayIfNeeded()
                CATransaction.flush()
                var busy = CACurrentMediaTime() - t
                // Work that arrives in the next few turns of the run loop still belongs to opening.
                let end = CACurrentMediaTime() + 0.4
                var last = CACurrentMediaTime()
                while CACurrentMediaTime() < end {
                    try? await Task.sleep(for: .milliseconds(2))
                    let now = CACurrentMediaTime()
                    if now - last > 0.010 { busy += now - last }
                    last = now
                }
                return busy
            }
            @MainActor func scroller() -> NSScrollView? {
                var best: NSScrollView?, stack = [window.contentView!]
                while let v = stack.popLast() {
                    if v is InlinePDFView { continue }
                    if let s = v as? NSScrollView, let d = s.documentView, s.frame.width > 500, d.frame.height > (best?.documentView?.frame.height ?? 0), !(d is NSTableView) { best = s }
                    stack += v.subviews
                }
                return best
            }
            @MainActor func views(_ v: NSView) -> Int { v.subviews.reduce(1) { $0 + views($1) } }
            if ProcessInfo.processInfo.environment["NOTESSYNC_PERF_MODE"] == "open" {
                // Only page switches, for a profiler.
                let pair = big.filter { only == nil || $0.page.title.contains(only!) }[0]
                var a = 0.0, b = 0.0
                for _ in 0..<15 { a += await open(pair.id); b += await open(small.id) }
                print("open \(pair.page.displayTitle): \(ms(a / 15)) ms, small page: \(ms(b / 15)) ms")
                exit(0)
            }
            if ProcessInfo.processInfo.environment["NOTESSYNC_PERF_MODE"] == "lists" { await runLists(model, window: window) { await settle($0) } }
            if ProcessInfo.processInfo.environment["NOTESSYNC_PERF_MODE"] == "type" {
                _ = await open(big.filter { only == nil || $0.page.title.contains(only!) }[0].id)
                await settle()
                if let i = model.editor.blocks.firstIndex(where: { $0.kind == .paragraph && !$0.text.isEmpty }) { model.editor.focus(EditorCaret(index: i, offset: 0)) }
                await settle()
                guard let tv = window.firstResponder as? BlockNSTextView else { print("no caret"); exit(1) }
                var t = 0.0
                for i in 0..<200 {
                    let a = CACurrentMediaTime()
                    tv.insertText(i % 6 == 5 ? " " : "x", replacementRange: tv.selectedRange())
                    await Task.yield(); window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded(); CATransaction.flush()
                    t += CACurrentMediaTime() - a
                    try? await Task.sleep(for: .milliseconds(5))
                }
                print("a keystroke: \(ms(t / 200)) ms")
                exit(0)
            }
            print("page                                 chars  open(ms) again(ms)  height  views  scroll avg/p95/max(ms)  slow frames  key(ms)")
            for lp in big.filter({ only == nil || $0.page.title.contains(only!) }).prefix(limit) {
                _ = await open(small.id)
                await settle()
                let first = await open(lp.id)
                await settle()
                _ = await open(small.id)
                await settle()
                let again = await open(lp.id)
                await settle()
                guard let sv = scroller(), let doc = sv.documentView else { print("no scroll view"); continue }
                let clip = sv.contentView
                // Down the page and back up at a brisk 60 points per frame, as a flick does.
                var frames: [CFTimeInterval] = []
                let bottom = max(0, doc.frame.height - clip.bounds.height), step: CGFloat = 60
                let n = min(420, Int(bottom / step))
                for i in 0..<(n + n / 2) {
                    let y = i < n ? CGFloat(i) * step : CGFloat(n - (i - n)) * step
                    let t = CACurrentMediaTime()
                    clip.scroll(to: NSPoint(x: 0, y: min(y, max(0, doc.frame.height - clip.bounds.height))))
                    sv.reflectScrolledClipView(clip)
                    await Task.yield()
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    CATransaction.flush()
                    frames.append(CACurrentMediaTime() - t)
                    try? await Task.sleep(for: .milliseconds(1))
                }
                let s = frames.sorted()
                let avg = s.isEmpty ? 0 : s.reduce(0, +) / Double(s.count)
                let count = views(window.contentView!)
                clip.scroll(to: .zero)
                sv.reflectScrolledClipView(clip)
                await settle()
                // Type into the first paragraph.
                var key = 0.0
                if let i = model.editor.blocks.firstIndex(where: { $0.kind == .paragraph && !$0.text.isEmpty }) {
                    model.editor.focus(EditorCaret(index: i, offset: 0))
                    await settle()
                    if let tv = window.firstResponder as? BlockNSTextView {
                        let t = CACurrentMediaTime()
                        for ch in "typing here" {
                            tv.insertText(String(ch), replacementRange: tv.selectedRange())
                            await Task.yield()
                            window.contentView?.layoutSubtreeIfNeeded()
                            window.displayIfNeeded()
                            CATransaction.flush()
                        }
                        key = (CACurrentMediaTime() - t) / 11
                    }
                }
                await settle()
                let slow = frames.filter { $0 > 0.0167 }.count
                let name = lp.page.displayTitle.prefix(34).padding(toLength: 34, withPad: " ", startingAt: 0)
                print("\(name) \(String(format: "%7d", lp.page.content.count))   \(ms(first))   \(ms(again))  \(Int(doc.frame.height))  \(count)   \(ms(avg)) /\(ms(s.isEmpty ? 0 : s[Int(Double(s.count - 1) * 0.95)])) /\(ms(s.last ?? 0))    \(slow)/\(frames.count)   \(ms(key))")
            }
            exit(0)
        }
    }
}

/// `NOTESSYNC_PERF_MODE=lists`: how long the sidebar takes to open the biggest workspace and to scroll.
extension Perf {
    @MainActor
    static func runLists(_ model: AppModel, window: NSWindow, settle: @MainActor (CFTimeInterval) async -> Void) async {
        /// Draws what is waiting and returns how long the main thread was busy.
        func draw(_ change: () -> Void) async -> CFTimeInterval {
            let t = CACurrentMediaTime()
            change()
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            var busy = CACurrentMediaTime() - t
            var last = CACurrentMediaTime()
            let end = last + 0.3
            while CACurrentMediaTime() < end {
                try? await Task.sleep(for: .milliseconds(2))
                let now = CACurrentMediaTime()
                if now - last > 0.010 { busy += now - last }
                last = now
            }
            return busy
        }
        func scrollers() -> [NSScrollView] {
            var all: [NSScrollView] = [], stack = [window.contentView!]
            while let v = stack.popLast() { if let s = v as? NSScrollView { all.append(s) }; stack += v.subviews }
            return all
        }
        func scroll(_ s: NSScrollView) async -> (CFTimeInterval, CFTimeInterval) {
            let h = max(0, (s.documentView?.frame.height ?? 0) - s.contentView.bounds.height)
            var times: [CFTimeInterval] = []
            for i in 0..<60 {
                let t = CACurrentMediaTime()
                s.contentView.scroll(to: NSPoint(x: 0, y: h * Double(i) / 59))
                s.reflectScrolledClipView(s.contentView)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
                times.append(CACurrentMediaTime() - t)
                try? await Task.sleep(for: .milliseconds(8))
            }
            return (times.reduce(0, +) / 60, times.max()!)
        }
        let all = model.store.liveWorkspaces().sorted { model.tree.pageCount(inWorkspace: $0.id) > model.tree.pageCount(inWorkspace: $1.id) }
        guard let big = all.first else { print("no workspaces"); return }
        print("biggest: \(model.tree.pageCount(inWorkspace: big.id)) pages")
        var opens: [CFTimeInterval] = []
        for _ in 0..<8 {
            _ = await draw { model.collapsedWorkspaces.insert(big.id) }
            await settle(0.15)
            opens.append(await draw { model.collapsedWorkspaces.remove(big.id) })
            await settle(0.15)
        }
        print("sidebar, open it: \(ms(opens.sorted()[4])) ms")
        var refresh = 0.0
        for _ in 0..<10 { refresh += await draw { model.refreshTree() } }
        print("sidebar, a sync came in: \(ms(refresh / 10)) ms")
        if let side = scrollers().filter({ $0.frame.width < 400 }).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
            let (mean, worst) = await scroll(side)
            print("sidebar, scroll: \(ms(mean)) ms a step, worst \(ms(worst)) ms, \(Int(side.documentView?.frame.height ?? 0)) pt high")
        }
        for mode in [SpaceLook.Mode.cards, .list] {
            model.store.setLook(SpaceLook(mode: mode, sort: .index), of: big.id)
            model.openWorkspace(big.id)
            await settle(0.3)
            model.select(.trash)
            await settle(0.3)
            let t = await draw { model.openWorkspace(big.id) }
            await settle(0.3)
            guard let s = scrollers().filter({ $0.frame.width > 500 }).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { continue }
            let (mean, worst) = await scroll(s)
            print("as a page, \(mode.rawValue): opens in \(ms(t)) ms, scrolls \(ms(mean)) ms a step, worst \(ms(worst)) ms, \(Int(s.documentView?.frame.height ?? 0)) pt high")
        }
        exit(0)
    }
}
