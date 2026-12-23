import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import NotesSyncCore

/// PDFs opened recently, so going back to a page shows them at once.
@MainActor
enum PDFStore {
    private static let documents: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 12
        return c
    }()

    static func cached(_ id: String) -> PDFDocument? { documents.object(forKey: id as NSString) }

    static func open(_ id: String, api: APIClient?) async throws -> PDFDocument {
        if let d = cached(id) { return d }
        let data: Data
        if let d = await FileCache.shared.cachedData(id: id) { data = d }
        else if let api { data = try await FileCache.shared.data(id: id, api: api) }
        else { throw APIError.offline("not signed in") }
        guard let d = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        documents.setObject(d, forKey: id as NSString)
        return d
    }
}

/// A PDF in the page: a bar with its name, page number and actions, and the document itself to read,
/// select and copy from. The wheel scrolls the page around it until the PDF is clicked.
struct PDFBlockView: View {
    @Environment(AppModel.self) private var app
    let editor: EditorModel
    let blockID: UUID
    let name: String
    let fileID: String
    /// Near the part of the page on screen: only then is the document loaded.
    let near: Bool

    @State private var document: PDFDocument?
    @State private var problem: String?
    @State private var pageIndex = 0
    @State private var reading = false
    @State private var full = false
    @State private var open: Bool
    @State private var hovering = false

    static let barHeight: CGFloat = 40
    static let readerHeight: CGFloat = 560

    init(editor: EditorModel, blockID: UUID, name: String, fileID: String, near: Bool) {
        self.editor = editor
        self.blockID = blockID
        self.name = name
        self.fileID = fileID
        self.near = near
        _open = State(initialValue: !UserDefaults.standard.bool(forKey: "pdf.closed.\(fileID)"))
        _document = State(initialValue: PDFStore.cached(fileID))
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if open {
                Divider()
                reader.frame(height: Self.readerHeight)
            }
        }
        .background(Color(nsColor: Theme.codeBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(reading ? Theme.accent.opacity(0.7) : Color(nsColor: Theme.hairline), lineWidth: reading ? 1.5 : 1))
        .task(id: near && open) { if near, open { await load() } }
        .sheet(isPresented: $full) { fullSize }
        .contextMenu { actions }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PDF, \(name)")
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 8) {
            Button { setOpen(!open) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 18, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Close the PDF" : "Read the PDF here")
            Image(systemName: "doc.richtext").font(.system(size: 14)).foregroundStyle(Color(nsColor: .systemRed))
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if open, let document {
                iconButton("chevron.up", "Previous page") { pageIndex = max(0, pageIndex - 1) }.disabled(pageIndex == 0)
                Text("\(pageIndex + 1) of \(document.pageCount)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                iconButton("chevron.down", "Next page") { pageIndex = min(document.pageCount - 1, pageIndex + 1) }.disabled(pageIndex >= document.pageCount - 1)
                iconButton("arrow.up.left.and.arrow.down.right", "Read it full size") { full = true }
            }
            iconButton("arrow.up.forward.app", "Open in Preview") { app.openFile(fileID) }
            Menu { actions } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("PDF options")
        }
        .padding(.leading, 8).padding(.trailing, 12)
        .frame(height: Self.barHeight)
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    @ViewBuilder
    private var actions: some View {
        Button("Open in Preview") { app.openFile(fileID) }
        if document != nil { Button("Read Full Size") { full = true } }
        Button("Save a Copy…") { save() }
        if !editor.readOnly {
            Divider()
            Button("Insert Its Text Below") { app.importText(ofFile: fileID, name: name, below: blockID) }
            Button("Delete PDF", role: .destructive) { editor.deleteBlock(blockID) }
        }
    }

    // MARK: Reader

    @ViewBuilder
    private var reader: some View {
        if let document, near {
            PDFReader(document: document, pageIndex: $pageIndex, reading: $reading, alwaysScrolls: false)
                .overlay(alignment: .bottom) {
                    if hovering, !reading {
                        Text("Click to scroll the PDF")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 10)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        } else if let problem {
            VStack(spacing: 10) {
                Text(problem).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { Task { await load() } }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var fullSize: some View {
        VStack(spacing: 0) {
            HStack {
                Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let document { Text("\(pageIndex + 1) of \(document.pageCount)").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                Button("Done") { full = false }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
            Divider()
            if let document { PDFReader(document: document, pageIndex: $pageIndex, reading: .constant(true), alwaysScrolls: true) }
        }
        .frame(minWidth: 760, idealWidth: 1060, minHeight: 560, idealHeight: 860)
    }

    private func setOpen(_ o: Bool) {
        withAnimation(.easeOut(duration: 0.18)) { open = o }
        UserDefaults.standard.set(!o, forKey: "pdf.closed.\(fileID)")
    }

    private func load() async {
        guard document == nil else { return }
        problem = nil
        do { document = try await PDFStore.open(fileID, api: app.api) } catch {
            if !Task.isCancelled { problem = AppModel.describe(error, verb: "open this PDF") }
        }
    }

    private func save() {
        Task {
            do {
                let d = try await PDFStore.open(fileID, api: app.api)
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = name.lowercased().hasSuffix(".pdf") ? name : name + ".pdf"
                guard panel.runModal() == .OK, let url = panel.url, let data = d.dataRepresentation() else { return }
                try data.write(to: url, options: .atomic)
            } catch { app.showToast(AppModel.describe(error, verb: "save the PDF")) }
        }
    }
}

/// PDFKit's view. In a page it lets the wheel through until it is clicked, so scrolling past never gets stuck.
private struct PDFReader: NSViewRepresentable {
    let document: PDFDocument
    @Binding var pageIndex: Int
    @Binding var reading: Bool
    let alwaysScrolls: Bool

    func makeNSView(context: Context) -> InlinePDFView {
        let v = InlinePDFView()
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.pageBreakMargins = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        v.autoScales = true
        v.backgroundColor = .windowBackgroundColor
        v.alwaysScrolls = alwaysScrolls
        v.document = document
        v.onActive = { [reading = $reading] on in DispatchQueue.main.async { if reading.wrappedValue != on { reading.wrappedValue = on } } }
        context.coordinator.watch(v)
        if pageIndex > 0, let p = document.page(at: pageIndex) { DispatchQueue.main.async { v.go(to: p) } }
        return v
    }

    func updateNSView(_ v: InlinePDFView, context: Context) {
        context.coordinator.parent = self
        if v.document !== document { v.document = document }
        guard let now = v.currentPage, document.index(for: now) != pageIndex, context.coordinator.shown != pageIndex,
              let p = document.page(at: pageIndex) else { return }
        context.coordinator.shown = pageIndex
        v.go(to: p)
    }

    static func dismantleNSView(_ v: InlinePDFView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator {
        var parent: PDFReader
        /// The page last scrolled to by the reader or by a button, so the two don't answer each other.
        var shown: Int
        private var observer: NSObjectProtocol?

        init(_ p: PDFReader) { parent = p; shown = p.pageIndex }

        func watch(_ v: InlinePDFView) {
            observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { [weak self, weak v] _ in
                MainActor.assumeIsolated {
                    guard let self, let v, let p = v.currentPage, let i = v.document?.index(for: p), i != self.shown else { return }
                    self.shown = i
                    self.parent.pageIndex = i
                }
            }
        }

        func stop() { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}

final class InlinePDFView: PDFView {
    var alwaysScrolls = false
    var onActive: ((Bool) -> Void)?
    private var monitor: Any?
    private(set) var active = false { didSet { if active != oldValue { onActive?(active) } } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { active = false; return }
        // A click on the PDF starts reading it, a click anywhere else (or Escape) stops.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            if e.type == .keyDown { if e.keyCode == 53 { self.active = false } }
            else { self.active = self.bounds.contains(self.convert(e.locationInWindow, from: nil)) }
            return e
        }
        for s in scrollViews(in: self) { s.verticalScrollElasticity = .none }
    }

    private func scrollViews(in v: NSView) -> [NSScrollView] { v.subviews.flatMap { ([$0 as? NSScrollView].compactMap { $0 }) + scrollViews(in: $0) } }

    /// The wheel goes to the view under the pointer, which is deep inside PDFKit; while the PDF isn't being
    /// read, answer for it here and hand the event to the page.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if !alwaysScrolls, !active, NSApp.currentEvent?.type == .scrollWheel, super.hitTest(point) != nil { return self }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        if alwaysScrolls || active { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}
